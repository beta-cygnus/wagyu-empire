#!/usr/bin/env node
// Storyboard validator (MARKETING_FRAME section 4.2), checked against engine.describe() when the engine is
// on disk, else against the required vocabulary of section 4.1.
//
//   node marketing/pipeline/validate.mjs <storyboard.json | folder> [--json] [--strict] [--quiet] [--engine auto|real|stub]
//   exit code 0 = all valid, 1 = at least one error (or a warning with --strict), 2 = bad usage
//
// As a module:
//   import { validateFile, validateStoryboard, formatReport } from './validate.mjs';
//   const r = await validateFile('story_001.json');   // { ok, errors, warnings, storyboard, file, vocabSource }
//
// Every issue carries { severity, path, line, col, message }. `storyboard` is a normalized deep copy with
// defaults filled in (camera, voice rate, overlay timing) that the director renders from.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseWithPositions, JsonSyntaxError, positionOf } from './director/jsonpos.mjs';
import {
  FORMATS, MUSIC, VOICES, CAPTION_MODES, OVERLAY_KINDS, OVERLAY_AT, SFX, CAMERA_EASES, LIMITS, DEFAULT_BOUNDS, loadVocab,
} from './director/vocab.mjs';
import { countWords, suggest } from './director/util.mjs';

// ------------------------------------------------------------------------------------------ constants
const TOP_KEYS = ['id', 'title', 'format', 'pillar', 'hook', 'music', 'voice', 'captions', 'post', 'shots', 'cover', 'seed'];
const REQUIRED_TOP = ['id', 'title', 'format', 'pillar', 'hook', 'music', 'voice', 'captions', 'post', 'shots'];
const POST_KEYS = ['caption', 'hashtags', 'cta', 'aiDisclosure', 'platformNotes'];
const SHOT_KEYS = ['dur', 'scene', 'time', 'camera', 'actors', 'narration', 'overlay', 'fx', 'sfx', 'label'];
const CAMERA_KEYS = ['move', 'target', 'intensity', 'ease'];
const ACTOR_BASE_KEYS = ['id', 'type', 'action', 'at', 'path', 'heading', 'pathStart', 'pathDur', 'cues', 'scale', 'visible'];
const OVERLAY_FIELDS = {
  bigText: { req: ['text'], opt: ['color'] },
  counter: { req: ['from', 'to'], opt: ['prefix', 'suffix', 'decimals', 'compact', 'label'] },
  badge: { req: ['text'], opt: ['color'] },
  gradeStamp: { req: ['text'], opt: [] },
  progress: { req: ['label', 'from', 'to'], opt: [] },
  lowerThird: { req: ['text'], opt: ['sub'] },
  cta: { req: [], opt: ['text', 'sub'] },
};
const OVERLAY_COMMON = ['kind', 'at', 'start', 'dur'];
const GRADE_RE = /^[ABC][1-5]$/;
const COLOR_NAMES = ['white', 'gold', 'vermilion', 'red', 'indigo', 'green', 'washi', 'ink', 'blue', 'purple', 'grey'];

// Lines we do not cross (MARKETING_FRAME section 1 + GAME_FRAME section 1): hard errors anywhere in text.
const BANNED = [
  [/free\s*robux/i, 'no "free Robux" bait'],
  [/\bgive\s*-?away\b/i, 'no giveaways (fake-giveaway risk; a real one needs owner approval outside the pipeline)'],
  [/\b(kobe|matsusaka|omi|ohmi|yonezawa|miyazaki\s*beef)\b/i, 'real protected beef brand names are never used'],
  [/\b(slaughter|kill(ed|ing)?|blood|gore)\b/i, 'all-ages tone: no slaughter / blood wording'],
  [/\broblox\s+(official|corporation|team)\b/i, 'do not imply Roblox endorsement'],
];
// Soft warnings: direct exhortation to buy, pressure tactics aimed at a young audience.
const PRESSURE = [
  [/\b(buy|purchase|spend)\s+(now|today|robux)\b/i, 'no direct exhortation to buy'],
  [/\b(last chance|hurry|only \d+ left|limited time)\b/i, 'no high-pressure / fake-urgency wording'],
  [/\b(game ?pass|developer product|robux)\b/i, 'mentions paid items or Robux: make sure it is not a call to buy'],
];

// ------------------------------------------------------------------------------------------ helpers
const isObj = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const isNum = (v) => typeof v === 'number' && Number.isFinite(v);
const isStr = (v) => typeof v === 'string';
const kindOf = (v) => (v === null ? 'null' : Array.isArray(v) ? 'array' : typeof v);

/** Rough narration length before TTS exists: ~2.7 words/s at rate 1, plus a little for punctuation. */
export function estimateSpeechSeconds(text, rate = 1) {
  if (!text) return 0;
  const words = countWords(text);
  const pauses = (text.match(/[.,!?;:]/g) || []).length * 0.12;
  return (words / 2.7 + pauses + 0.2) / Math.max(0.3, rate);
}

/** Reading-time estimate used when voice is "none" (captions carry the video). */
export function estimateReadSeconds(text) {
  if (!text) return 0;
  return Math.max(1.0, countWords(text) / 3.2 + 0.4);
}

class Collector {
  constructor(positions, keyPositions) {
    this.positions = positions;
    this.keyPositions = keyPositions;
    this.errors = [];
    this.warnings = [];
  }
  _push(list, severity, p, message, useKey) {
    const pos = (useKey && this.keyPositions?.get(p)) || positionOf(this.positions, p);
    list.push({ severity, path: p || '(root)', line: pos?.line ?? null, col: pos?.col ?? null, message });
  }
  err(p, message, useKey = false) { this._push(this.errors, 'error', p, message, useKey); }
  warn(p, message, useKey = false) { this._push(this.warnings, 'warning', p, message, useKey); }
}

function didYouMean(value, list) {
  const s = isStr(value) ? suggest(value, list) : null;
  return s ? ` (did you mean "${s}"?)` : '';
}
const listText = (list) => [...list].map((v) => `"${v}"`).join(', ');

function checkEnum(c, p, value, list, what) {
  if (!isStr(value)) { c.err(p, `${what} must be a string, one of ${listText(list)}; got ${kindOf(value)}`); return false; }
  const arr = [...list];
  if (!arr.includes(value)) { c.err(p, `unknown ${what} "${value}"${didYouMean(value, arr)}; allowed: ${listText(arr)}`); return false; }
  return true;
}

function checkKeys(c, p, obj, allowed, what) {
  for (const k of Object.keys(obj)) {
    if (k.startsWith('_')) continue; // "_note" etc. are free-form comments
    if (!allowed.includes(k)) {
      c.err(p ? `${p}.${k}` : k, `unknown key "${k}" in ${what}${didYouMean(k, allowed)}`, true);
    }
  }
}

function checkNumber(c, p, v, { min = -Infinity, max = Infinity, what = 'value', integer = false, required = true } = {}) {
  if (v === undefined) { if (required) c.err(p, `${what} is required`); return false; }
  if (!isNum(v)) { c.err(p, `${what} must be a number; got ${kindOf(v)}`); return false; }
  if (integer && !Number.isInteger(v)) { c.err(p, `${what} must be a whole number; got ${v}`); return false; }
  if (v < min || v > max) { c.err(p, `${what} ${v} is out of range ${min}..${max}`); return false; }
  return true;
}

function checkText(c, p, v, { what = 'text', maxWords = LIMITS.lineWords, required = true } = {}) {
  if (v === undefined) { if (required) c.err(p, `${what} is required`); return false; }
  if (!isStr(v) || !v.trim()) { c.err(p, `${what} must be a non-empty string`); return false; }
  const n = countWords(v);
  if (maxWords && n > maxWords) c.err(p, `${what} has ${n} words; on-screen lines are at most ${maxWords} words ("${v}")`);
  return true;
}

function scanContent(c, p, text) {
  if (!isStr(text)) return;
  for (const [re, why] of BANNED) if (re.test(text)) c.err(p, `${why}: "${text.match(re)[0]}"`);
  for (const [re, why] of PRESSURE) if (re.test(text)) c.warn(p, `${why}: "${text.match(re)[0]}"`);
}

function checkPoint2(c, p, v, bounds, what) {
  if (!Array.isArray(v) || v.length !== 2 || !v.every(isNum)) {
    c.err(p, `${what} must be [x, z] (two numbers); got ${JSON.stringify(v)}`);
    return false;
  }
  const [x, z] = v;
  if (bounds && (x < bounds.minX || x > bounds.maxX || z < bounds.minZ || z > bounds.maxZ)) {
    c.err(p, `${what} [${x}, ${z}] is outside the stage (x ${bounds.minX}..${bounds.maxX}, z ${bounds.minZ}..${bounds.maxZ})`);
  }
  return true;
}

// ------------------------------------------------------------------------------------------ core
/**
 * Validate a storyboard.
 * @param {string|object} input  JSON text (gives line numbers) or an already-parsed object
 * @param {{ file?: string, vocab?: object, engine?: string, partial?: boolean }} [opts]
 */
export async function validateStoryboard(input, opts = {}) {
  let data;
  let positions = null;
  let keyPositions = null;
  const c0 = new Collector(null, null);
  if (typeof input === 'string') {
    try {
      const parsed = parseWithPositions(input);
      data = parsed.value;
      positions = parsed.positions;
      keyPositions = parsed.keyPositions;
      for (const d of parsed.duplicates) c0.errors.push({ severity: 'error', path: d.path, line: d.line, col: d.col, message: `duplicate key "${d.path.split('.').pop()}" (the later value silently wins in JSON)` });
    } catch (e) {
      if (e instanceof JsonSyntaxError) {
        return { ok: false, file: opts.file ?? null, errors: [{ severity: 'error', path: '(json)', line: e.line, col: e.col, message: `JSON syntax: ${e.message}` }], warnings: [], storyboard: null, vocabSource: null };
      }
      throw e;
    }
  } else {
    data = input;
  }
  const vocab = opts.vocab ?? (await loadVocab({ engine: opts.engine }));
  const c = new Collector(positions, keyPositions);
  c.errors.push(...c0.errors);
  if (vocab.note) c.warn('', vocab.note);

  if (!isObj(data)) {
    c.err('', `a storyboard must be a JSON object; got ${kindOf(data)}`);
    return finish(c, opts, null, vocab);
  }
  const sb = structuredClone(data);

  // ---- top level
  checkKeys(c, '', sb, TOP_KEYS, 'the storyboard');
  for (const k of REQUIRED_TOP) if (sb[k] === undefined) c.err('', `missing required key "${k}"`);

  if (sb.id !== undefined) {
    if (!isStr(sb.id) || !/^[a-z0-9][a-z0-9_]*$/.test(sb.id)) c.err('id', `id must be lower_snake_case letters/digits/underscores; got ${JSON.stringify(sb.id)}`);
    else if (opts.file && path.basename(opts.file, '.json') !== sb.id) c.warn('id', `id "${sb.id}" differs from the file name "${path.basename(opts.file)}"`);
  }
  if (sb.title !== undefined) { if (!isStr(sb.title) || !sb.title.trim()) c.err('title', 'title must be a non-empty string'); else scanContent(c, 'title', sb.title); }
  if (sb.format !== undefined) checkEnum(c, 'format', sb.format, FORMATS, 'format');
  if (sb.pillar !== undefined && (!isStr(sb.pillar) || !sb.pillar.trim())) c.err('pillar', 'pillar must be a non-empty content pillar id from STRATEGY.md');
  if (sb.hook !== undefined) { checkText(c, 'hook', sb.hook, { what: 'hook', maxWords: LIMITS.hookWords }); scanContent(c, 'hook', sb.hook); }
  if (sb.music !== undefined) checkEnum(c, 'music', sb.music, MUSIC, 'music preset');
  if (sb.captions !== undefined) checkEnum(c, 'captions', sb.captions, CAPTION_MODES, 'captions mode');
  if (sb.cover !== undefined) checkNumber(c, 'cover', sb.cover, { min: 0, max: LIMITS.totalMax, what: 'cover time (seconds)' });
  if (sb.seed !== undefined) checkNumber(c, 'seed', sb.seed, { min: 0, max: 2 ** 31, integer: true, what: 'seed' });

  // voice
  if (sb.voice !== undefined) {
    if (!isObj(sb.voice)) c.err('voice', `voice must be an object like { "name": "zira", "rate": 1.0 }; got ${kindOf(sb.voice)}`);
    else {
      checkKeys(c, 'voice', sb.voice, ['name', 'rate'], 'voice');
      checkEnum(c, 'voice.name', sb.voice.name, VOICES, 'voice name');
      if (sb.voice.rate === undefined) sb.voice.rate = 1.0;
      else checkNumber(c, 'voice.rate', sb.voice.rate, { min: 0.6, max: 1.6, what: 'voice rate' });
    }
  }

  // post
  if (sb.post !== undefined) {
    if (!isObj(sb.post)) c.err('post', 'post must be an object');
    else {
      const post = sb.post;
      checkKeys(c, 'post', post, POST_KEYS, 'post');
      if (!isStr(post.caption) || !post.caption.trim()) c.err('post.caption', 'post.caption is required (a non-empty string)');
      else {
        if (post.caption.length > LIMITS.captionChars) c.err('post.caption', `post.caption is ${post.caption.length} characters; max ${LIMITS.captionChars} before hashtags`);
        if (/#\w/.test(post.caption)) c.warn('post.caption', 'put hashtags in post.hashtags, not in the caption');
        scanContent(c, 'post.caption', post.caption);
      }
      if (!Array.isArray(post.hashtags)) c.err('post.hashtags', 'post.hashtags must be an array of strings like "#roblox"');
      else {
        const seen = new Set();
        post.hashtags.forEach((h, i) => {
          const p = `post.hashtags[${i}]`;
          if (!isStr(h) || !/^#[\p{L}\p{N}_]+$/u.test(h)) c.err(p, `hashtag must start with "#" and contain no spaces or punctuation; got ${JSON.stringify(h)}`);
          else if (seen.has(h.toLowerCase())) c.warn(p, `duplicate hashtag ${h}`);
          else { seen.add(h.toLowerCase()); scanContent(c, p, h); }
        });
        if (post.hashtags.length === 0) c.warn('post.hashtags', 'no hashtags');
        if (post.hashtags.length > 30) c.err('post.hashtags', `${post.hashtags.length} hashtags; Instagram allows at most 30`);
        else if (post.hashtags.length > 6) c.warn('post.hashtags', `${post.hashtags.length} hashtags; 3-6 focused tags read better than a wall`);
      }
      if (post.cta === undefined) c.err('post.cta', 'post.cta (the end card text) is required');
      else { checkText(c, 'post.cta', post.cta, { what: 'post.cta' }); scanContent(c, 'post.cta', post.cta); }
      if (typeof post.aiDisclosure !== 'boolean') c.err('post.aiDisclosure', 'post.aiDisclosure must be true or false');
      else if (post.aiDisclosure === false) c.warn('post.aiDisclosure', 'aiDisclosure is false, but our narration is synthetic TTS and visuals are generated: platforms expect the AI label');
    }
  }

  // ---- shots
  let estTotal = 0;
  if (sb.shots !== undefined) {
    if (!Array.isArray(sb.shots)) c.err('shots', 'shots must be an array');
    else {
      const n = sb.shots.length;
      if (!opts.partial && (n < LIMITS.shotsMin || n > LIMITS.shotsMax)) c.err('shots', `${n} shots; a video has ${LIMITS.shotsMin}-${LIMITS.shotsMax} shots`);
      const voiceName = isObj(sb.voice) ? sb.voice.name : 'none';
      const rate = isObj(sb.voice) && isNum(sb.voice.rate) ? sb.voice.rate : 1;
      sb.shots.forEach((shot, i) => {
        const est = checkShot(c, `shots[${i}]`, shot, i, n, vocab, voiceName, rate, sb);
        estTotal += est;
      });
      // first shot must hook within 1.5 s
      const first = sb.shots[0];
      if (isObj(first)) {
        const early = (Array.isArray(first.overlay) ? first.overlay : []).some((o) => isObj(o) && (o.start ?? 0) <= LIMITS.hookWithin);
        if (!early && !(isStr(sb.hook) && sb.hook.trim()) && !(isStr(first.narration) && first.narration.trim())) {
          c.err('shots[0]', `the first shot must hook within ${LIMITS.hookWithin}s: add an overlay starting by ${LIMITS.hookWithin}s or narration`);
        }
      }
      // last shot is the call to action
      const last = sb.shots[n - 1];
      if (!opts.partial && isObj(last) && !(Array.isArray(last.overlay) && last.overlay.some((o) => isObj(o) && o.kind === 'cta'))) {
        c.err(`shots[${n - 1}]`, 'the last shot is the call to action: it needs an overlay of kind "cta"');
      }
      if (!opts.partial) {
        const t = Math.round(estTotal * 10) / 10;
        if (estTotal > LIMITS.totalMax) c.err('shots', `estimated total ${t}s exceeds the hard cap of ${LIMITS.totalMax}s`);
        else if (estTotal > LIMITS.totalTarget) c.warn('shots', `estimated total ${t}s is over the ${LIMITS.totalTarget}s target`);
        else if (estTotal < LIMITS.totalMin) c.err('shots', `estimated total ${t}s is under the ${LIMITS.totalMin}s minimum`);
      }
    }
  }
  return finish(c, opts, sb, vocab, estTotal);
}

function checkShot(c, p, shot, index, count, vocab, voiceName, rate, sb) {
  if (!isObj(shot)) { c.err(p, `a shot must be an object; got ${kindOf(shot)}`); return 0; }
  checkKeys(c, p, shot, SHOT_KEYS, 'a shot');
  checkNumber(c, `${p}.dur`, shot.dur, { min: LIMITS.shotDurMin, max: LIMITS.shotDurMax, what: 'dur (seconds)' });
  let sceneInfo = null;
  if (shot.scene === undefined) c.err(p, 'missing "scene"');
  else if (checkEnum(c, `${p}.scene`, shot.scene, vocab.scenes.keys(), 'scene')) sceneInfo = vocab.scenes.get(shot.scene);
  if (shot.time === undefined) shot.time = 'day';
  else checkEnum(c, `${p}.time`, shot.time, vocab.times, 'time of day');

  // narration first: it decides the real duration
  let speech = 0;
  if (shot.narration !== undefined) {
    if (!isStr(shot.narration)) c.err(`${p}.narration`, 'narration must be a string');
    else {
      scanContent(c, `${p}.narration`, shot.narration);
      speech = voiceName === 'none' ? estimateReadSeconds(shot.narration) : estimateSpeechSeconds(shot.narration, rate);
      if (/[{}\\]/.test(shot.narration)) c.warn(`${p}.narration`, 'braces and backslashes are stripped from captions');
    }
  }
  const dur = isNum(shot.dur) ? shot.dur : 0;
  const realDur = Math.max(dur, speech ? speech + LIMITS.narrationPad : 0);
  if (speech && speech + LIMITS.narrationPad > dur + 1.5) {
    c.warn(`${p}.narration`, `narration (~${speech.toFixed(1)}s) is longer than dur ${dur}s; the shot will be stretched to about ${realDur.toFixed(1)}s`);
  }

  // actors
  const ids = new Set();
  const actors = shot.actors === undefined ? (shot.actors = []) : shot.actors;
  if (!Array.isArray(actors)) c.err(`${p}.actors`, 'actors must be an array');
  else actors.forEach((a, j) => checkActor(c, `${p}.actors[${j}]`, a, vocab, sceneInfo, ids, realDur));

  // camera
  if (shot.camera === undefined) shot.camera = { move: 'static' };
  if (!isObj(shot.camera)) c.err(`${p}.camera`, 'camera must be an object like { "move": "push_in", "target": "cow1", "intensity": 0.5 }');
  else {
    const cam = shot.camera;
    checkKeys(c, `${p}.camera`, cam, CAMERA_KEYS, 'camera');
    if (cam.move === undefined) cam.move = 'static';
    else checkEnum(c, `${p}.camera.move`, cam.move, vocab.cameraMoves, 'camera move');
    if (cam.intensity === undefined) cam.intensity = 0.5;
    else checkNumber(c, `${p}.camera.intensity`, cam.intensity, { min: 0, max: 1, what: 'camera intensity' });
    if (cam.ease === undefined) cam.ease = cam.move === 'shake' ? 'linear' : 'inOut';
    else checkEnum(c, `${p}.camera.ease`, cam.ease, CAMERA_EASES, 'camera ease');
    if (cam.target === undefined) cam.target = null;
    else if (cam.target !== null) {
      if (isStr(cam.target)) { if (!ids.has(cam.target)) c.err(`${p}.camera.target`, `camera target "${cam.target}" is not an actor in this shot${didYouMean(cam.target, [...ids])}`); }
      else if (!(Array.isArray(cam.target) && cam.target.length === 3 && cam.target.every(isNum))) c.err(`${p}.camera.target`, 'camera target must be an actor id, [x, y, z] or null');
    }
    if (cam.move === 'follow' && !isStr(cam.target)) c.err(`${p}.camera.target`, 'camera move "follow" needs an actor id as target');
  }

  // overlays
  if (shot.overlay === undefined) shot.overlay = [];
  if (!Array.isArray(shot.overlay)) c.err(`${p}.overlay`, 'overlay must be an array');
  else shot.overlay.forEach((o, j) => checkOverlay(c, `${p}.overlay[${j}]`, o, realDur, sb, index, count));

  // fx
  if (shot.fx === undefined) shot.fx = [];
  if (!Array.isArray(shot.fx)) c.err(`${p}.fx`, 'fx must be an array');
  else shot.fx.forEach((f, j) => {
    const q = `${p}.fx[${j}]`;
    if (!isObj(f)) { c.err(q, 'an fx entry must be an object'); return; }
    checkKeys(c, q, f, ['kind', 'at', 'start', 'dur', 'seed'], 'an fx entry');
    checkEnum(c, `${q}.kind`, f.kind, vocab.fx, 'fx kind');
    if (f.at === undefined) c.err(q, 'fx needs "at": an actor id or [x, z] / [x, y, z]');
    else if (isStr(f.at)) { if (!ids.has(f.at)) c.err(`${q}.at`, `fx target "${f.at}" is not an actor in this shot${didYouMean(f.at, [...ids])}`); }
    else if (!(Array.isArray(f.at) && (f.at.length === 2 || f.at.length === 3) && f.at.every(isNum))) c.err(`${q}.at`, 'fx "at" must be an actor id, [x, z] or [x, y, z]');
    if (f.start === undefined) f.start = 0; else checkNumber(c, `${q}.start`, f.start, { min: 0, max: LIMITS.shotDurMax, what: 'fx start' });
    if (f.dur === undefined) f.dur = 1.5; else checkNumber(c, `${q}.dur`, f.dur, { min: 0.1, max: LIMITS.shotDurMax, what: 'fx dur' });
    if (isNum(f.start) && f.start >= realDur) c.err(`${q}.start`, `fx starts at ${f.start}s but the shot lasts about ${realDur.toFixed(1)}s`);
  });

  // sfx
  if (shot.sfx === undefined) shot.sfx = [];
  if (!Array.isArray(shot.sfx)) c.err(`${p}.sfx`, 'sfx must be an array');
  else shot.sfx.forEach((s, j) => {
    const q = `${p}.sfx[${j}]`;
    if (!isObj(s)) { c.err(q, 'an sfx entry must be an object like { "name": "moo", "at": 0.3 }'); return; }
    checkKeys(c, q, s, ['name', 'at', 'gain'], 'an sfx entry');
    checkEnum(c, `${q}.name`, s.name, SFX, 'sound effect');
    if (s.at === undefined) s.at = 0; else checkNumber(c, `${q}.at`, s.at, { min: 0, max: LIMITS.shotDurMax, what: 'sfx at' });
    if (s.gain !== undefined) checkNumber(c, `${q}.gain`, s.gain, { min: 0, max: 2, what: 'sfx gain' });
    if (isNum(s.at) && s.at >= realDur) c.err(`${q}.at`, `sfx at ${s.at}s is after the shot ends (~${realDur.toFixed(1)}s)`);
  });
  if (shot.label !== undefined && !isStr(shot.label)) c.err(`${p}.label`, 'label must be a string');
  return realDur;
}

function checkActor(c, p, a, vocab, sceneInfo, ids, realDur) {
  if (!isObj(a)) { c.err(p, `an actor must be an object; got ${kindOf(a)}`); return; }
  if (!isStr(a.id) || !a.id) c.err(`${p}.id`, 'actor needs a string "id"');
  else if (ids.has(a.id)) c.err(`${p}.id`, `duplicate actor id "${a.id}" in this shot`);
  else ids.add(a.id);
  if (!checkEnum(c, `${p}.type`, a.type, vocab.actorTypes.keys(), 'actor type')) return;
  const spec = vocab.actorTypes.get(a.type);
  checkKeys(c, p, a, [...ACTOR_BASE_KEYS, ...Object.keys(spec.props)], `a ${a.type}`);
  for (const [prop, ps] of Object.entries(spec.props)) {
    const v = a[prop];
    if (v === undefined) continue;
    const q = `${p}.${prop}`;
    if (ps.enum) checkEnum(c, q, v, ps.enum, `${a.type} ${prop}`);
    else if (ps.type === 'number') checkNumber(c, q, v, { min: ps.min ?? -Infinity, max: ps.max ?? Infinity, integer: ps.integer, what: `${a.type} ${prop}` });
    else if (ps.type === 'string') { if (!isStr(v)) c.err(q, `${a.type} ${prop} must be a string`); }
    else if (ps.type === 'boolean' && typeof v !== 'boolean') c.err(q, `${a.type} ${prop} must be true or false`);
  }
  if (a.type === 'signboard' && isStr(a.label)) { if (countWords(a.label) > 4) c.warn(`${p}.label`, 'signboard labels read best at 1-4 words'); scanContent(c, `${p}.label`, a.label); }
  if (a.action === undefined) a.action = 'idle';
  else checkEnum(c, `${p}.action`, a.action, spec.actions, `${a.type} action`);
  const bounds = sceneInfo?.bounds ?? DEFAULT_BOUNDS;
  const anchors = sceneInfo?.anchors ?? {};
  if (a.at === undefined && a.path === undefined) c.err(p, 'actor needs "at" ([x, z] or an anchor name) or "path" ([[x, z], ...])');
  if (a.at !== undefined) {
    if (isStr(a.at)) { if (!(a.at in anchors)) c.err(`${p}.at`, `unknown anchor "${a.at}" for this scene${didYouMean(a.at, Object.keys(anchors))}${Object.keys(anchors).length ? '' : ' (the scene exposes no named anchors; use [x, z])'}`); }
    else checkPoint2(c, `${p}.at`, a.at, bounds, 'position');
  }
  if (a.path !== undefined) {
    if (!Array.isArray(a.path) || a.path.length < 2) c.err(`${p}.path`, 'path must be an array of at least two [x, z] points');
    else a.path.forEach((pt, k) => checkPoint2(c, `${p}.path[${k}]`, pt, bounds, 'path point'));
    if (a.pathStart !== undefined) checkNumber(c, `${p}.pathStart`, a.pathStart, { min: 0, max: LIMITS.shotDurMax, what: 'pathStart' });
    if (a.pathDur !== undefined) checkNumber(c, `${p}.pathDur`, a.pathDur, { min: 0.1, max: LIMITS.shotDurMax, what: 'pathDur' });
  }
  if (a.heading !== undefined) checkNumber(c, `${p}.heading`, a.heading, { min: -360, max: 360, what: 'heading (degrees)' });
  if (a.scale !== undefined) checkNumber(c, `${p}.scale`, a.scale, { min: 0.1, max: 4, what: 'scale' });
  if (a.visible !== undefined && typeof a.visible !== 'boolean') c.err(`${p}.visible`, 'visible must be true or false');
  if (a.cues !== undefined) {
    if (!Array.isArray(a.cues)) c.err(`${p}.cues`, 'cues must be an array of { "at": seconds, "action": name }');
    else a.cues.forEach((cue, k) => {
      const q = `${p}.cues[${k}]`;
      if (!isObj(cue)) { c.err(q, 'a cue must be an object'); return; }
      checkKeys(c, q, cue, ['at', 'action'], 'a cue');
      checkNumber(c, `${q}.at`, cue.at, { min: 0, max: realDur, what: 'cue time' });
      checkEnum(c, `${q}.action`, cue.action, spec.actions, `${a.type} action`);
    });
  }
}

function checkOverlay(c, p, o, realDur, sb, shotIndex, shotCount) {
  if (!isObj(o)) { c.err(p, `an overlay must be an object; got ${kindOf(o)}`); return; }
  if (!checkEnum(c, `${p}.kind`, o.kind, OVERLAY_KINDS, 'overlay kind')) return;
  const f = OVERLAY_FIELDS[o.kind];
  checkKeys(c, p, o, [...OVERLAY_COMMON, ...f.req, ...f.opt], `a ${o.kind} overlay`);
  for (const k of f.req) if (o[k] === undefined) c.err(p, `${o.kind} overlay needs "${k}"`);
  if (o.at === undefined) o.at = o.kind === 'cta' || o.kind === 'gradeStamp' ? 'center' : o.kind === 'lowerThird' ? 'bottom' : 'top';
  else checkEnum(c, `${p}.at`, o.at, OVERLAY_AT, 'overlay position');
  if (o.start === undefined) o.start = 0;
  else checkNumber(c, `${p}.start`, o.start, { min: 0, max: LIMITS.shotDurMax, what: 'overlay start' });
  if (o.dur !== undefined) checkNumber(c, `${p}.dur`, o.dur, { min: 0.2, max: LIMITS.shotDurMax, what: 'overlay dur' });
  if (isNum(o.start) && o.start >= realDur) c.err(`${p}.start`, `overlay starts at ${o.start}s but the shot lasts about ${realDur.toFixed(1)}s`);
  if (o.color !== undefined) checkEnum(c, `${p}.color`, o.color, COLOR_NAMES, 'colour');
  switch (o.kind) {
    case 'bigText': case 'badge':
      checkText(c, `${p}.text`, o.text, { what: `${o.kind} text` }); scanContent(c, `${p}.text`, o.text); break;
    case 'lowerThird':
      checkText(c, `${p}.text`, o.text, { what: 'lowerThird text' }); scanContent(c, `${p}.text`, o.text);
      if (o.sub !== undefined) { checkText(c, `${p}.sub`, o.sub, { what: 'lowerThird sub' }); scanContent(c, `${p}.sub`, o.sub); }
      break;
    case 'cta':
      if (o.text !== undefined) { checkText(c, `${p}.text`, o.text, { what: 'cta text' }); scanContent(c, `${p}.text`, o.text); }
      if (o.sub !== undefined) { checkText(c, `${p}.sub`, o.sub, { what: 'cta sub' }); scanContent(c, `${p}.sub`, o.sub); }
      if (shotIndex !== shotCount - 1) c.warn(p, 'cta overlays belong on the last shot');
      break;
    case 'gradeStamp':
      if (!isStr(o.text) || !GRADE_RE.test(o.text)) c.err(`${p}.text`, `gradeStamp text must be a real grade label A1..A5, B1..B5 or C1..C5; got ${JSON.stringify(o.text)}`);
      break;
    case 'counter': {
      const okF = checkNumber(c, `${p}.from`, o.from, { what: 'counter from' });
      const okT = checkNumber(c, `${p}.to`, o.to, { what: 'counter to' });
      for (const k of ['prefix', 'suffix', 'label']) if (o[k] !== undefined && !isStr(o[k])) c.err(`${p}.${k}`, `${k} must be a string`);
      if (o.label !== undefined) checkText(c, `${p}.label`, o.label, { what: 'counter label', maxWords: 4 });
      if (o.decimals !== undefined) checkNumber(c, `${p}.decimals`, o.decimals, { min: 0, max: 3, integer: true, what: 'decimals' });
      if (o.compact !== undefined && typeof o.compact !== 'boolean') c.err(`${p}.compact`, 'compact must be true or false');
      // GAME_FRAME economy sanity: a perfect elite A5 can exceed ¥50M; lifetime earnings reach ~¥1B at the first Legacy.
      if (okF && okT && isStr(o.prefix) && o.prefix.includes('¥') && Math.max(Math.abs(o.from), Math.abs(o.to)) > 2e11) {
        c.warn(p, 'yen amount is far beyond the game economy (first Legacy is around ¥1B lifetime); check it is true');
      }
      break;
    }
    case 'progress':
      checkText(c, `${p}.label`, o.label, { what: 'progress label' }); scanContent(c, `${p}.label`, o.label);
      checkNumber(c, `${p}.from`, o.from, { min: 0, max: 1, what: 'progress from' });
      checkNumber(c, `${p}.to`, o.to, { min: 0, max: 1, what: 'progress to' });
      break;
    default: break;
  }
  void sb;
}

function finish(c, opts, sb, vocab, estTotal = 0) {
  const sortKey = (i) => (i.line ?? 1e9) * 1e4 + (i.col ?? 0);
  c.errors.sort((a, b) => sortKey(a) - sortKey(b));
  c.warnings.sort((a, b) => sortKey(a) - sortKey(b));
  return {
    ok: c.errors.length === 0,
    file: opts.file ?? null,
    errors: c.errors,
    warnings: c.warnings,
    storyboard: c.errors.length === 0 ? sb : null,
    draft: sb,
    estimatedSeconds: Math.round(estTotal * 10) / 10,
    vocabSource: vocab?.source ?? null,
  };
}

export async function validateFile(file, opts = {}) {
  let text;
  try { text = fs.readFileSync(file, 'utf8'); } catch (e) {
    return { ok: false, file, errors: [{ severity: 'error', path: '(file)', line: null, col: null, message: `cannot read file: ${e.message}` }], warnings: [], storyboard: null };
  }
  return validateStoryboard(text, { ...opts, file });
}

/** Expand a file or folder into the list of storyboard JSON files (folders: *.json, non-recursive, sorted). */
export function listStoryboards(target) {
  const st = fs.statSync(target);
  if (st.isDirectory()) {
    return fs.readdirSync(target).filter((f) => f.toLowerCase().endsWith('.json') && !f.endsWith('.post.json'))
      .sort().map((f) => path.join(target, f));
  }
  return [target];
}

export function formatIssue(file, i) {
  const loc = i.line ? `${i.line}:${i.col}` : '-';
  return `${file ? path.basename(file) : '<input>'}:${loc}  ${i.severity}  ${i.path}: ${i.message}`;
}

export function formatReport(result, { quiet = false } = {}) {
  const lines = [];
  for (const i of result.errors) lines.push(formatIssue(result.file, i));
  if (!quiet) for (const i of result.warnings) lines.push(formatIssue(result.file, i));
  const status = result.ok ? 'OK' : 'INVALID';
  lines.push(`${result.file ? path.basename(result.file) : '<input>'}: ${status} (${result.errors.length} error(s), ${result.warnings.length} warning(s)${result.estimatedSeconds ? `, ~${result.estimatedSeconds}s` : ''}${result.vocabSource ? `, vocabulary: ${result.vocabSource}` : ''})`);
  return lines.join('\n');
}

// ------------------------------------------------------------------------------------------ CLI
async function main(argv) {
  const args = argv.slice(2);
  const flags = { json: false, strict: false, quiet: false, engine: 'auto' };
  const targets = [];
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (a === '--json') flags.json = true;
    else if (a === '--strict') flags.strict = true;
    else if (a === '--quiet' || a === '-q') flags.quiet = true;
    else if (a === '--engine') flags.engine = args[++i];
    else if (a === '-h' || a === '--help') { process.stdout.write('usage: node validate.mjs <storyboard.json | folder> [...] [--json] [--strict] [--quiet] [--engine auto|real|stub]\n'); return 0; }
    else if (a.startsWith('--')) { process.stderr.write(`unknown flag ${a}\n`); return 2; }
    else targets.push(a);
  }
  if (!targets.length) { process.stderr.write('usage: node validate.mjs <storyboard.json | folder> [--json] [--strict] [--quiet]\n'); return 2; }
  const vocab = await loadVocab({ engine: flags.engine });
  const files = [];
  for (const t of targets) {
    try { files.push(...listStoryboards(t)); } catch (e) { process.stderr.write(`cannot open ${t}: ${e.message}\n`); return 2; }
  }
  if (!files.length) { process.stderr.write('no .json storyboards found\n'); return 1; }
  let bad = 0;
  const results = [];
  for (const f of files) {
    const r = await validateFile(f, { vocab });
    results.push(r);
    if (!r.ok || (flags.strict && r.warnings.length)) bad++;
    if (!flags.json) process.stdout.write(`${formatReport(r, flags)}\n`);
  }
  if (flags.json) process.stdout.write(`${JSON.stringify(results.map(({ storyboard, draft, ...rest }) => rest), null, 2)}\n`);
  else if (files.length > 1) process.stdout.write(`\n${files.length - bad}/${files.length} storyboards valid\n`);
  return bad ? 1 : 0;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv).then((code) => { process.exitCode = code; }, (e) => { process.stderr.write(`validate: ${e.stack || e}\n`); process.exitCode = 1; });
}
