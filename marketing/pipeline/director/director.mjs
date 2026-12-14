// The director: storyboard -> validated plan -> narration -> timeline -> audio mix -> ASS -> frames -> MP4,
// plus a cover PNG and <name>.post.json. One ffmpeg process at a time, each at below-normal priority.
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import {
  CACHE_DIR, WORK_DIR, DEFAULT_OUT_DIR, DirectorError, DIRECTOR_VERSION, ensureDir, rmrf, makeLogger, hash32,
} from './util.mjs';
import { ENGINE_ENTRY, engineOnDisk, normalizeDescribe, loadVocab, LIMITS } from './vocab.mjs';
import { validateStoryboard, formatIssue } from '../validate.mjs';
import { synthesizeLines } from './narration.mjs';
import { buildTimeline, frameArgs, shotCast } from './timeline.mjs';
import { buildAss } from './ass.mjs';
import { SR, SYNTH_VERSION, music as synthMusic, sfx as synthSfx } from './synth.mjs';
import { writeWav, readWav, mixInto } from './wav.mjs';
import { requireFfmpeg, mixAudio, startEncoder, extractFrame } from './ffmpeg.mjs';

export const PRESETS = {
  final: { width: 1080, height: 1920, fps: 30, preset: 'medium', crf: 18, ssaa: 2, suffix: '' },
  draft: { width: 540, height: 960, fps: 15, preset: 'veryfast', crf: 26, ssaa: 1, suffix: '_draft' },
  wide: { width: 1920, height: 1080, fps: 30, preset: 'medium', crf: 18, ssaa: 2, suffix: '_wide' },
  wideDraft: { width: 960, height: 540, fps: 15, preset: 'veryfast', crf: 26, ssaa: 1, suffix: '_wide_draft' },
};

const FONTS_DIR = 'C:/Windows/Fonts';

/** Load PV1's engine when present (mode auto|real), else the stub (mode auto|stub). */
export async function loadEngineModule(mode = 'auto', log = makeLogger()) {
  if (mode !== 'stub' && engineOnDisk()) {
    try {
      const mod = await import(pathToFileURL(ENGINE_ENTRY).href);
      if (typeof mod.createEngine !== 'function') throw new Error('index.mjs does not export createEngine');
      return { mod, kind: 'real' };
    } catch (e) {
      if (mode === 'real') throw new DirectorError(`engine failed to load: ${e.message}`);
      log.warn(`engine failed to load (${e.message}); falling back to the stub engine`);
    }
  } else if (mode === 'real') {
    throw new DirectorError(`engine not found at ${ENGINE_ENTRY}`);
  }
  const mod = await import('./stub_engine.mjs');
  return { mod, kind: 'stub' };
}

function outputPaths(sb, opts, preset) {
  let file;
  const partial = (opts.fromShot || opts.toShot ? `_s${opts.fromShot ?? 1}-${opts.toShot ?? sb.shots.length}` : '')
    + (opts.seconds ? `_${opts.seconds}s` : '');
  const name = `${sb.id}${preset.suffix}${partial}`;
  if (opts.out && /\.mp4$/i.test(opts.out)) file = path.resolve(opts.out);
  else file = path.join(path.resolve(opts.out ?? DEFAULT_OUT_DIR), `${name}.mp4`);
  const base = file.replace(/\.mp4$/i, '');
  return { mp4: file, cover: `${base}.cover.png`, post: `${base}.post.json`, ass: `${base}.ass` };
}

/** Music PCM for the whole video, cached on disk by preset/seed/length/synth version. */
function musicTrack(preset, seconds, seed, log) {
  const n = Math.round(seconds * SR);
  if (preset === 'none') return [new Float32Array(n), new Float32Array(n)];
  const dir = ensureDir(path.join(CACHE_DIR, 'music'));
  const file = path.join(dir, `${preset}_${seed}_${Math.round(seconds * 100)}_v${SYNTH_VERSION}.wav`);
  if (fs.existsSync(file)) {
    const w = readWav(file);
    if (w.sampleRate === SR && w.channels.length === 2) return w.channels;
  }
  const t0 = Date.now();
  const { L, R } = synthMusic(preset, seconds, seed);
  writeWav(file, [L, R], SR);
  log.info(`  music: synthesized "${preset}" (${seconds.toFixed(1)}s) in ${((Date.now() - t0) / 1000).toFixed(1)}s`);
  return [L, R];
}

function postJson(sb, tl, paths, preset, meta) {
  const tags = sb.post.hashtags ?? [];
  return {
    id: sb.id,
    title: sb.title,
    format: sb.format,
    pillar: sb.pillar,
    status: 'draft - needs owner approval before any posting',
    video: path.basename(paths.mp4),
    cover: path.basename(paths.cover),
    durationSec: Math.round(tl.total * 100) / 100,
    resolution: `${preset.width}x${preset.height}`,
    fps: preset.fps,
    caption: sb.post.caption,
    hashtags: tags,
    captionWithHashtags: `${sb.post.caption}${tags.length ? `\n\n${tags.join(' ')}` : ''}`,
    cta: sb.post.cta,
    aiDisclosure: sb.post.aiDisclosure,
    platformNotes: {
      tiktok: `Turn ON the "AI-generated content" label (synthetic voice and generated visuals).${tl.total > 60 ? '' : ' Under 60 s.'} Captions are burned in; keep TikTok auto-captions off to avoid doubles.`,
      instagram: 'Post as a Reel; use the cover PNG as the cover image. Apply the "AI info" label if Meta prompts for it. The first line of the caption is what shows in the feed.',
      general: 'Original synthesized music and Windows TTS narration; no third-party audio or footage. Nothing was posted by the pipeline.',
      ...(sb.post.platformNotes ?? {}),
    },
    narrationScript: sb.shots.map((s) => s.narration).filter(Boolean).join(' '),
    music: sb.music === 'none' ? 'none' : `${sb.music} (original, synthesized in pipeline)`,
    voice: sb.voice,
    render: {
      engine: meta.engineKind, director: DIRECTOR_VERSION, preset: meta.presetName, renderedAt: new Date().toISOString(),
      shots: tl.shots.map((s) => ({ n: s.number, start: Math.round(s.start * 100) / 100, dur: Math.round(s.dur * 100) / 100, scene: s.src.scene })),
      ...(meta.partial ? { partial: meta.partial } : {}),
    },
  };
}

/**
 * Render one storyboard.
 * @param {string} file
 * @param {{ draft?: boolean, wide?: boolean, out?: string, fromShot?: number, toShot?: number, engine?: 'auto'|'real'|'stub',
 *           keep?: boolean, log?: object, captions?: string }} opts
 */
export async function renderStoryboard(file, opts = {}) {
  const log = opts.log ?? makeLogger();
  const t0 = Date.now();
  const presetName = opts.wide ? (opts.draft ? 'wideDraft' : 'wide') : (opts.draft ? 'draft' : 'final');
  const preset = PRESETS[presetName];
  requireFfmpeg();

  // ---- engine + validation against what the engine says it can draw
  const { mod, kind: engineKind } = await loadEngineModule(opts.engine ?? 'auto', log);
  if (engineKind === 'stub') log.warn('rendering with the STUB engine (flat colours + rectangles): a test preview, not a deliverable');
  const text = fs.readFileSync(file, 'utf8');
  const seed0 = hash32(path.basename(file)) % 100000;
  const engine = mod.createEngine({ width: preset.width, height: preset.height, ssaa: opts.ssaa ?? preset.ssaa, seed: seed0 + 1 });
  // Integration fix: a stub render still validates against the REAL engine's vocabulary (anchors, extra props
  // such as crate `stack`), so a storyboard that is valid for production is also renderable with the stub.
  const vocab = engineKind === 'stub' && engineOnDisk()
    ? await loadVocab({ engine: 'auto' })
    : normalizeDescribe(engine.describe(), engineKind === 'stub' ? 'stub' : 'engine');
  if (engineKind === 'real' && vocab.conformance.length) log.warn(`engine.describe() lacks required vocabulary: ${vocab.conformance.slice(0, 8).join(', ')}${vocab.conformance.length > 8 ? ' ...' : ''}`);
  const v = await validateStoryboard(text, { file, vocab });
  for (const w of v.warnings) log.warn(formatIssue(file, w));
  if (!v.ok) {
    throw new DirectorError(`storyboard is invalid:\n${v.errors.map((e) => `  ${formatIssue(file, e)}`).join('\n')}`, { code: 'INVALID', details: v.errors });
  }
  const full = v.storyboard;
  const seed = full.seed ?? seed0;

  // ---- shot range for quick iteration
  const n = full.shots.length;
  const from = Math.max(1, Math.min(n, opts.fromShot ?? 1));
  const to = Math.max(from, Math.min(n, opts.toShot ?? n));
  let partial = from !== 1 || to !== n ? { fromShot: from, toShot: to } : null;
  if (opts.seconds) partial = { ...(partial ?? { fromShot: from, toShot: to }), seconds: opts.seconds };
  const sb = { ...full, shots: full.shots.slice(from - 1, to) };
  const paths = outputPaths(full, { ...opts, fromShot: from !== 1 || to !== n ? from : undefined, toShot: from !== 1 || to !== n ? to : undefined }, preset);
  ensureDir(path.dirname(paths.mp4));
  const work = ensureDir(path.join(WORK_DIR, `${full.id}_${process.pid}_${Date.now() % 1e6}`));
  log.info(`> ${full.id}: ${presetName} ${preset.width}x${preset.height}@${preset.fps}, shots ${from}-${to} of ${n}, engine ${engineKind}`);

  let encoder = null;
  try {
    // ---- narration (measured) -> timeline
    const narr = await synthesizeLines(sb.shots.map((s) => ({ text: s.narration })), sb.voice, log);
    const tl = buildTimeline(sb, narr, { width: preset.width, height: preset.height, fps: preset.fps, shotOffset: from - 1 });
    if (tl.total > LIMITS.totalMax + 1e-6) throw new DirectorError(`after narration the video is ${tl.total.toFixed(1)}s, over the ${LIMITS.totalMax}s hard cap: shorten narration or shots`);
    // --seconds N (integrator addition): render only the first N seconds, e.g. to check the final preset cheaply
    if (opts.seconds && opts.seconds < tl.total) {
      tl.total = opts.seconds;
      tl.frames = Math.max(1, Math.round(tl.total * preset.fps));
    }
    if (!partial && tl.total > LIMITS.totalTarget) log.warn(`video is ${tl.total.toFixed(1)}s, over the ${LIMITS.totalTarget}s target`);
    if (!partial && tl.total < LIMITS.totalMin) log.warn(`video is ${tl.total.toFixed(1)}s, under the ${LIMITS.totalMin}s minimum`);
    log.info(`  timeline: ${tl.shots.length} shots, ${tl.total.toFixed(2)}s, ${tl.frames} frames${tl.hook ? `, hook shown as ${tl.hook.at} text` : ''}`);

    // ---- audio: narration track, effects track, music bed -> ffmpeg mix
    const total = tl.total;
    const ns = Math.round((total + 0.1) * SR);
    const voiceTrack = new Float32Array(ns);
    for (const s of tl.shots) if (s.narration?.samples) mixInto(voiceTrack, s.narration.samples, s.narration.start * SR, 1);
    const fxTrack = new Float32Array(ns);
    const fxCache = new Map();
    for (const e of tl.sfx) {
      if (!fxCache.has(e.name)) fxCache.set(e.name, synthSfx(e.name, seed));
      mixInto(fxTrack, fxCache.get(e.name), e.time * SR, 0.7 * e.gain);
    }
    const [mL, mR] = musicTrack(sb.music, total + 0.1, seed, log);
    const voiceWav = path.join(work, 'voice.wav');
    const fxWav = path.join(work, 'sfx.wav');
    const musicWav = path.join(work, 'music.wav');
    const mixWav = path.join(work, 'mix.wav');
    writeWav(voiceWav, [voiceTrack], SR);
    writeWav(fxWav, [fxTrack], SR);
    writeWav(musicWav, [mL, mR], SR);
    await mixAudio({ voice: voiceWav, music: musicWav, effects: fxWav, out: mixWav, duration: total, hasVoice: tl.shots.some((s) => s.narration?.samples), cwd: work });
    log.info(`  audio: mixed (${tl.sfx.length} effects, music ${sb.music}, loudnorm -14 LUFS)`);

    // ---- text layer
    // Signboard labels are text, so the director draws them; their screen position comes from the optional
    // engine.project([x, y, z], camera, t) -> [sx, sy] (0..1). Sampled at up to 15 Hz so moving cameras track.
    const anchors = (scene) => vocab.scenes.get(scene)?.anchors ?? {};
    const signboards = [];
    const signShots = tl.shots.filter((s) => s.src.actors.some((a) => a.type === 'signboard' && a.label));
    if (signShots.length && typeof engine.project !== 'function') log.warn('signboard labels need engine.project(); labels skipped');
    else for (const s of signShots) {
      engine.setScene({ scene: s.src.scene, time: s.src.time });
      engine.setActors(shotCast(s));
      const step = 1 / Math.min(preset.fps, 15);
      for (let t = s.start; t < s.end - 1e-6; t += step) {
        const { args } = frameArgs(tl, t + 1e-6, anchors);
        for (const a of s.src.actors) {
          if (a.type !== 'signboard' || !a.label) continue;
          const st = args.actors[a.id];
          if (!st.visible) continue;
          // Integration fix: the real engine projects an actor id with the frame's camera and returns
          // { x, y, visible, panel: { w, h, ... } } (the board's text panel); the stub takes a world point and
          // returns [sx, sy]. Both are normalized to { x, y, w?, h? } here.
          const raw = engineKind === 'real'
            ? engine.project(a.id, args.camera, t, args.actors)
            : engine.project([st.x, 1.6 * (st.scale ?? 1), st.z], args.camera, t);
          let p = null;
          if (Array.isArray(raw)) p = { x: raw[0], y: raw[1] };
          else if (raw && raw.visible !== false && Number.isFinite(raw.x)) p = { x: raw.panel?.cx ?? raw.x, y: raw.panel?.cy ?? raw.y, w: raw.panel?.w, h: raw.panel?.h };
          if (p && p.x > 0.02 && p.x < 0.98 && p.y > 0.02 && p.y < 0.98) signboards.push({ start: t, end: Math.min(s.end, t + step), x: p.x, y: p.y, w: p.w, h: p.h, text: a.label });
        }
      }
    }
    const assText = buildAss(tl, sb, { captions: opts.captions ?? sb.captions, signboards });
    const assFile = path.join(work, 'text.ass');
    fs.writeFileSync(assFile, `\ufeff${assText}`, 'utf8');
    if (opts.keep) fs.copyFileSync(assFile, paths.ass);

    // ---- frames -> encoder
    encoder = startEncoder({
      width: preset.width, height: preset.height, fps: preset.fps, audio: mixWav, assFile,
      fontsDir: fs.existsSync(FONTS_DIR) ? FONTS_DIR : null, out: paths.mp4, preset: preset.preset, crf: preset.crf,
      duration: total, threads: opts.threads ?? 2, cwd: work,
    });
    const frameBytes = preset.width * preset.height * 4;
    const tty = process.stdout.isTTY && !log.quiet;
    let cur = -1;
    let lastReport = Date.now();
    let lastPct = -1;
    const tf = Date.now();
    for (let f = 0; f < tl.frames; f++) {
      const t = f / preset.fps;
      const { shot, args } = frameArgs(tl, t, anchors);
      if (shot.index !== cur) {
        engine.setScene({ scene: shot.src.scene, time: shot.src.time });
        engine.setActors(shotCast(shot));
        cur = shot.index;
      }
      const px = engine.frame(args);
      if (!px || px.length !== frameBytes) throw new DirectorError(`engine.frame() returned ${px ? px.length : 'nothing'} bytes; expected ${frameBytes}`);
      await encoder.write(px);
      const pct = Math.floor(((f + 1) / tl.frames) * 100);
      const now = Date.now();
      if (!log.quiet && (now - lastReport > 1500 || f === tl.frames - 1) && (tty || pct >= lastPct + 10 || f === tl.frames - 1)) {
        const rate = (f + 1) / Math.max(0.001, (now - tf) / 1000);
        const eta = (tl.frames - f - 1) / Math.max(0.001, rate);
        const msg = `  frames ${f + 1}/${tl.frames} (${pct}%) shot ${shot.number} ${rate.toFixed(1)} fps, eta ${eta.toFixed(0)}s`;
        if (tty) process.stdout.write(`\r${msg}   `); else log.info(msg);
        lastReport = now;
        lastPct = pct;
      }
    }
    if (tty) process.stdout.write('\n');
    await encoder.end();
    encoder = null;

    // ---- cover + post
    const coverT = Math.min(total - 0.05, sb.cover ?? Math.min(tl.shots[0].end - 0.05, 1.3));
    await extractFrame(paths.mp4, Math.max(0, coverT), paths.cover);
    const post = postJson(full, tl, paths, preset, { engineKind, presetName, partial });
    fs.writeFileSync(paths.post, `${JSON.stringify(post, null, 2)}\n`, 'utf8');
    const secs = ((Date.now() - t0) / 1000).toFixed(1);
    log.info(`  done in ${secs}s -> ${paths.mp4}`);
    return { ok: true, file, out: paths.mp4, cover: paths.cover, post: paths.post, duration: total, frames: tl.frames, preset: presetName, engine: engineKind, warnings: v.warnings };
  } catch (e) {
    if (encoder) encoder.kill();
    throw e;
  } finally {
    if (!opts.keep) rmrf(work);
    else log.info(`  work files kept in ${work}`);
  }
}
