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
import { buildTimeline, frameArgs, shotCast, hudAt } from './timeline.mjs';
import { buildAss } from './ass.mjs';
import { layoutTimeline, tagLayout, measure } from './layout.mjs';
import { realFrame, realSubjectBox } from './realshot.mjs';
import { drawHud } from '../engine/hud.mjs';
import { loadRelease } from './release.mjs';
import { SR, SYNTH_VERSION, music as synthMusic, sfx as synthSfx } from './synth.mjs';
import { writeWav, readWav, mixInto } from './wav.mjs';
import { requireFfmpeg, mixAudio, startEncoder, extractFrame, measureAudio, runFfmpeg, filterPath } from './ffmpeg.mjs';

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

/**
 * PF: framing hints per shot. With an actor camera target the subject is centred in the free band between the
 * top text (tag + top-slot overlays) and the caption band, and kept small enough to fit in it.
 */
function planFraming(tl, sb, captionsOn) {
  const L = tl.layout;
  const tagBottom = tagLayout(L, 'Animated concept, not gameplay').box.y1;
  const bandTop = tagBottom + 0.012;
  for (const s of tl.shots) {
    const cam = s.src.camera ?? {};
    if (!s.real && typeof cam.target !== 'string') continue;
    const tops = tl.overlays.filter((o) => o.shot === s.index && o.kind !== 'cta' && (o.at === 'top' || o.auto) && o.kind !== 'gradeStamp');
    let upper = bandTop;
    for (const o of tops) upper = Math.max(upper, bandTop + measure(o, L).h + 0.012);
    const lower = captionsOn && s.narration ? L.captionY - 0.05 - 0.01 : L.safe.y1;
    if (s.real) {
      // the screenshot panel sits in the free band under the top text, at least 0.24 of the frame tall
      if (!L.vertical) continue;
      const y0 = Math.max(0.235, Math.min(upper, 0.7 - 0.24));
      s.src.real._panel = { y0, y1: Math.max(Math.min(lower, 0.7), y0 + 0.24) };
      continue;
    }
    const band = Math.max(0.22, lower - upper);
    const mid = upper + (lower - upper) / 2;
    s.cam = { ...(s.cam ?? {}), frameY: Math.max(0.42, Math.min(0.62, mid)), maxFill: band * 0.9 };
  }
}

/** PF: sample the camera target's screen box per shot, so the layout keeps text off the subject. */
function subjectSampler(tl, engine, engineKind, anchors) {
  const samples = new Map();
  return {
    prepare() {
      for (const s of tl.shots) {
        const list = [];
        if (s.real) {
          for (let t = s.start; t < s.end; t += 0.25) {
            const b = realSubjectBox(s.src.real, tl.width, tl.height, (t - s.start) / s.dur);
            if (b) list.push({ t, box: b });
          }
        } else if (engineKind === 'real' && typeof s.src.camera?.target === 'string' && typeof engine.project === 'function') {
          engine.setScene({ scene: s.src.scene, time: s.src.time, omit: s.src.set?.omit });
          engine.setActors(shotCast(s));
          for (let t = s.start; t < s.end - 1e-6; t += 0.2) {
            const { args } = frameArgs(tl, t + 1e-6, anchors);
            const r = engine.project(s.src.camera.target, args.camera, t, args.actors);
            if (r && r.box) list.push({ t, box: { x0: Math.max(0, r.box.x0), y0: Math.max(0, r.box.y0), x1: Math.min(1, r.box.x1), y1: Math.min(1, r.box.y1) } });
          }
        }
        samples.set(s.index, list);
      }
    },
    box(shotIndex, t0, t1) {
      const list = (samples.get(shotIndex) ?? []).filter((x) => x.t >= t0 - 0.2 && x.t <= t1);
      if (!list.length) return null;
      return list.reduce((u, { box: b }) => ({ x0: Math.min(u.x0, b.x0), y0: Math.min(u.y0, b.y0), x1: Math.max(u.x1, b.x1), y1: Math.max(u.y1, b.y1) }), { ...list[0].box });
    },
  };
}

/** PF: one composed RGBA frame (engine or real screenshot, plus HUD shapes). */
function composeFrame(tl, t, engine, anchors, state) {
  const { shot, args } = frameArgs(tl, t, anchors);
  if (shot.real) {
    const px = realFrame(shot.src.real, tl.width, tl.height, (t - shot.start) / shot.dur, t);
    if (args.hud.length) drawHud(px, tl.width, tl.height, args.hud);
    return { shot, px };
  }
  if (shot.index !== state.cur) {
    engine.setScene({ scene: shot.src.scene, time: shot.src.time, omit: shot.src.set?.omit });
    engine.setActors(shotCast(shot));
    state.cur = shot.index;
  }
  return { shot, px: engine.frame(args) };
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
    qa: meta.qa ?? null,
    publishBlockers: meta.blockers ?? [],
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
    const release = loadRelease();
    const capMode = opts.captions ?? sb.captions;
    const tl = buildTimeline(sb, narr, { width: preset.width, height: preset.height, fps: preset.fps, shotOffset: from - 1, captions: capMode, release });
    if (tl.total > LIMITS.totalMax + 1e-6) throw new DirectorError(`after narration the video is ${tl.total.toFixed(1)}s, over the ${LIMITS.totalMax}s hard cap: shorten narration or shots`);
    // --seconds N (integrator addition): render only the first N seconds, e.g. to check the final preset cheaply
    if (opts.seconds && opts.seconds < tl.total) {
      tl.total = opts.seconds;
      tl.frames = Math.max(1, Math.round(tl.total * preset.fps));
    }
    if (!partial && tl.total > LIMITS.totalTarget) log.warn(`video is ${tl.total.toFixed(1)}s, over the ${LIMITS.totalTarget}s target`);
    if (!partial && tl.total < LIMITS.totalMin) log.warn(`video is ${tl.total.toFixed(1)}s, under the ${LIMITS.totalMin}s minimum`);
    log.info(`  timeline: ${tl.shots.length} shots, ${tl.total.toFixed(2)}s, ${tl.frames} frames${tl.hook ? `, hook shown as ${tl.hook.at} text` : ''}`);

    // ---- layout (PF): framing hints -> subject boxes -> every text box placed and checked
    const anchors = (scene) => vocab.scenes.get(scene)?.anchors ?? {};
    const captionsOn = capMode !== 'none';
    planFraming(tl, sb, captionsOn);
    const subj = subjectSampler(tl, engine, engineKind, anchors);
    subj.prepare();
    const lay = layoutTimeline(tl, { subjectBox: (i, t0, t1) => subj.box(i, t0, t1), captions: captionsOn });
    const qa = [...lay.issues];
    const total = tl.total;
    if (opts.stills) return await renderStills({ tl, sb, opts, preset, engine, engineKind, anchors, lay, qa, capMode, paths, work, log, full });

    // ---- audio: narration track, effects track, music bed -> ffmpeg mix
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
    const mixed = await mixAudio({ voice: voiceWav, music: musicWav, effects: fxWav, out: mixWav, duration: total, hasVoice: tl.shots.some((s) => s.narration?.samples), cwd: work });
    log.info(`  audio: mixed (${tl.sfx.length} effects, music ${sb.music}, loudnorm ${mixed.mode}: ${mixed.I} LUFS, TP ${mixed.TP} dBFS)`);

    // ---- text layer
    const signboards = collectSignboards(tl, engine, engineKind, anchors, preset, log);
    const assText = buildAss(tl, sb, { captions: capMode, signboards, tags: lay.tags.map((d) => ({ ...d })), collides: lay.collides, qa });
    reportQa(qa, full.id, log);
    const assFile = path.join(work, 'text.ass');
    fs.writeFileSync(assFile, `\ufeff${assText}`, 'utf8');
    if (opts.keep) fs.copyFileSync(assFile, paths.ass);
    if (opts.strict && qa.some((q) => q.level === 'error')) throw new DirectorError(`layout QA failed (--strict): ${qa.filter((q) => q.level === 'error').map((q) => q.msg).join('; ')}`);

    // ---- frames -> encoder
    encoder = startEncoder({
      width: preset.width, height: preset.height, fps: preset.fps, audio: mixWav, assFile,
      fontsDir: fs.existsSync(FONTS_DIR) ? FONTS_DIR : null, out: paths.mp4, preset: preset.preset, crf: preset.crf,
      duration: total, threads: opts.threads ?? 2, cwd: work,
    });
    const frameBytes = preset.width * preset.height * 4;
    const tty = process.stdout.isTTY && !log.quiet;
    const state = { cur: -1 };
    let lastReport = Date.now();
    let lastPct = -1;
    const tf = Date.now();
    for (let f = 0; f < tl.frames; f++) {
      const t = f / preset.fps;
      const { shot, px } = composeFrame(tl, t, engine, anchors, state);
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
    // PF: measure what was actually encoded (AAC can overshoot the true peak)
    const audio = await measureAudio(paths.mp4);
    if (audio.I !== null && (Math.abs(audio.I + 14) > 0.5 || audio.TP > -1.0)) {
      qa.push({ level: 'warn', msg: `audio ${audio.I} LUFS / TP ${audio.TP} dBFS is outside -14 +-0.5 LU / -1 dBTP` });
      log.warn(`  audio QA: ${audio.I} LUFS, true peak ${audio.TP} dBFS (target -14 +-0.5, <= -1)`);
    } else log.info(`  audio QA: ${audio.I} LUFS, true peak ${audio.TP} dBFS`);
    const post = postJson(full, tl, paths, preset, { engineKind, presetName, partial, blockers: v.gates ?? [], qa: { layout: qa, audio } });
    fs.writeFileSync(paths.post, `${JSON.stringify(post, null, 2)}\n`, 'utf8');
    const secs = ((Date.now() - t0) / 1000).toFixed(1);
    log.info(`  done in ${secs}s -> ${paths.mp4}`);
    return { ok: true, file, id: full.id, out: paths.mp4, cover: paths.cover, post: paths.post, duration: total, frames: tl.frames, preset: presetName, engine: engineKind, warnings: v.warnings, qa, audio, blockers: v.gates ?? [], seconds: (Date.now() - t0) / 1000 };
  } catch (e) {
    if (encoder) encoder.kill();
    throw e;
  } finally {
    if (!opts.keep) rmrf(work);
    else log.info(`  work files kept in ${work}`);
  }
}

function collectSignboards(tl, engine, engineKind, anchors, preset, log) {
  // Signboard labels are text, so the director draws them; their screen position comes from the optional
  // engine.project(...). Sampled at up to 15 Hz so moving cameras track.
  const signboards = [];
  const signShots = tl.shots.filter((s) => !s.real && s.src.actors.some((a) => a.type === 'signboard' && a.label));
  if (signShots.length && typeof engine.project !== 'function') { log.warn('signboard labels need engine.project(); labels skipped'); return signboards; }
  for (const s of signShots) {
    engine.setScene({ scene: s.src.scene, time: s.src.time, omit: s.src.set?.omit });
    engine.setActors(shotCast(s));
    const step = 1 / Math.min(preset.fps, 15);
    for (let t = s.start; t < s.end - 1e-6; t += step) {
      const { args } = frameArgs(tl, t + 1e-6, anchors);
      for (const a of s.src.actors) {
        if (a.type !== 'signboard' || !a.label) continue;
        const st = args.actors[a.id];
        if (!st.visible) continue;
        const raw = engineKind === 'real'
          ? engine.project(a.id, args.camera, t, args.actors)
          : engine.project([st.x, 1.6 * (st.scale ?? 1), st.z], args.camera, t);
        let p = null;
        if (Array.isArray(raw)) p = { x: raw[0], y: raw[1] };
        else if (raw && raw.visible !== false && Number.isFinite(raw.x)) p = { x: raw.panel?.cx ?? raw.x, y: raw.panel?.cy ?? raw.y, w: raw.panel?.w, h: raw.panel?.h };
        if (p && p.x > 0 && p.x < 1 && p.y > 0 && p.y < 1) signboards.push({ start: t, end: Math.min(s.end, t + step), x: p.x, y: p.y, w: p.w, h: p.h, text: a.label });
      }
    }
  }
  return signboards;
}

/** Print the layout QA loudly: errors and warnings always, placement notes only without --quiet. */
function reportQa(qa, id, log) {
  const bad = qa.filter((q) => q.level !== 'info');
  for (const q of qa) {
    if (q.level === 'info') log.info(`  layout: ${q.msg}`);
    else log.warn(`LAYOUT ${q.level.toUpperCase()} ${id}: ${q.msg}`);
  }
  log.info(`  layout QA: ${bad.length ? `${bad.length} issue(s)` : 'clean'} (${qa.length - bad.length} placement note(s))`);
}

/**
 * PF: render single frames (text burned in) instead of a video: `--still 1.0,4.5` -> <name>_t1.0.png ...
 * No audio, no cover, no post.json. TTS still runs (cached) because narration decides the timing.
 */
async function renderStills({ tl, sb, opts, preset, engine, engineKind, anchors, lay, qa, capMode, paths, work, log, full }) {
  const signboards = collectSignboards(tl, engine, engineKind, anchors, preset, log);
  const assText = buildAss(tl, sb, { captions: capMode, signboards, tags: lay.tags.map((d) => ({ ...d })), collides: lay.collides, qa });
  reportQa(qa, full.id, log);
  const assFile = path.join(work, 'text.ass');
  fs.writeFileSync(assFile, `\ufeff${assText}`, 'utf8');
  if (opts.keep) fs.copyFileSync(assFile, paths.ass);
  const outs = [];
  const state = { cur: -1 };
  const base = paths.mp4.replace(/\.mp4$/i, '');
  for (const t0 of opts.stills) {
    const t = Math.max(0, Math.min(tl.total - 1 / preset.fps, t0));
    const { px } = composeFrame(tl, t, engine, anchors, state);
    const raw = path.join(work, 'still.rgba');
    fs.writeFileSync(raw, px);
    const png = `${base}_t${t0.toFixed(2)}.png`;
    // the ass filter renders text at the input's timestamp: shift the single frame to time t
    await runFfmpeg(['-hide_banner', '-loglevel', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'rgba', '-s', `${preset.width}x${preset.height}`, '-i', raw,
      '-vf', `setpts=PTS+${t.toFixed(3)}/TB,ass=filename=${filterPath(assFile)}${fs.existsSync(FONTS_DIR) ? `:fontsdir=${filterPath(FONTS_DIR)}` : ''}`, '-frames:v', '1', '-update', '1', png], { cwd: work, label: 'still' });
    outs.push(png);
    log.info(`  still ${t.toFixed(2)}s -> ${png}`);
  }
  return { ok: true, stills: outs, qa, id: full.id, duration: tl.total };
}
