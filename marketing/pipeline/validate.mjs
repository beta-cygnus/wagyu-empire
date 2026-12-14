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
import { loadRelease } from './director/release.mjs';
import { REAL_MOVES, REAL_FITS, resolveImage } from './director/realshot.mjs';

// ------------------------------------------------------------------------------------------ constants
const TOP_KEYS = ['id', 'title', 'format', 'pillar', 'hook', 'music', 'voice', 'captions', 'post', 'shots', 'cover', 'seed'];
const REQUIRED_TOP = ['id', 'title', 'format', 'pillar', 'hook', 'music', 'voice', 'captions', 'post', 'shots'];
const POST_KEYS = ['caption', 'hashtags', 'cta', 'aiDisclosure', 'platformNotes'];
const SHOT_KEYS = ['dur', 'scene', 'time', 'camera', 'actors', 'narration', 'overlay', 'fx', 'sfx', 'label', 'real', 'set'];
const REAL_KEYS = ['image', 'crop', 'fit', 'move', 'intensity', 'focus', 'highlight', 'caption', 'chrome'];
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

/** Reading-time estimate used when voice is "none" (captions carry the video): at least 0.065 s per character. */
export function estimateReadSeconds(text) {
  if (!text) return 0;
  return Math.max(1.0, countWords(text) / 3.2 + 0.4, String(text).length * 0.068 + 0.2);
}

// ------------------------------------------------------------------------------------------ compliance gate
// STRATEGY section 5 compliance lint (C9) and section 9 checklist. These are PUBLISH BLOCKERS ("gates"): they do
// not stop a draft render for the owner's review, but `--publish` turns them into errors (exit 1) and every
// post.json lists them under publishBlockers.
const GATE_PHRASES = [
  [/\bfree\s*robux\b|\brobux\b.{0,20}\b(prize|reward|win)\b/i, '"Robux" as a prize'],
  [/\b(give\s*-?away|promo\s*code|redeem|use\s+(my\s+)?code)\b/i, 'giveaway / codes'],
  [/\b(like|follow|favou?rite|subscribe|comment)\s+(this|us|for|and|now|below|if)\b|\b(tag a friend|share this|duet this|turn on notifications)\b/i, 'asks for engagement'],
  [/\b(buy|spend)\b|\b(only today|limited time|last chance|don'?t miss)\b/i, 'buy / urgency wording'],
  [/\b(mystery|random|gacha|loot)\s+(box|crate|pack|egg)\b/i, 'chance-based purchase wording'],
  [/\b(kids|for all ages|ask your parents)\b/i, 'child-directed wording'],
];
const FIRST_PERSON = /(^|[^\p{L}])(I|I'm|I've|I'll|my|me|mine)(?![\p{L}'])|\bPOV\b|\bday\s+\d+\s+of\s+playing\b/u;
const YEN = /¥|\byen\b/i;
const MINUTES = /\b\d+(\.\d+)?\s*(-\s*)?(min|mins|minute|minutes|hr|hrs|hour|hours)\b|\/\s*min\b|\bminute\s+(one|two|three|four|five|six|seven|eight|nine|ten|\d+)\b/i;
const TREND_TAGS = /^#(fyp|foryou|foryoupage|viral|trending|xyzbca|adoptme|bloxfruits|brookhaven|petsimulator\w*)$/i;

export function complianceGates(sb, release = loadRelease()) {
  const g = [];
  const add = (p, message) => g.push({ severity: 'gate', path: p, line: null, col: null, message });
  if (!isObj(sb)) return g;
  const texts = [];
  const pushT = (p, t) => { if (isStr(t) && t.trim()) texts.push([p, t]); };
  pushT('title', sb.title); pushT('hook', sb.hook);
  if (isObj(sb.post)) { pushT('post.caption', sb.post.caption); pushT('post.cta', sb.post.cta); }
  (Array.isArray(sb.shots) ? sb.shots : []).forEach((shot, i) => {
    if (!isObj(shot)) return;
    pushT(`shots[${i}].narration`, shot.narration);
    if (isObj(shot.real)) pushT(`shots[${i}].real.caption`, shot.real.caption);
    (Array.isArray(shot.overlay) ? shot.overlay : []).forEach((o, j) => {
      if (!isObj(o)) return;
      for (const k of ['text', 'sub', 'label']) pushT(`shots[${i}].overlay[${j}].${k}`, o[k]);
      if (o.kind === 'counter') pushT(`shots[${i}].overlay[${j}]`, `${o.prefix ?? ''}${o.to}${o.suffix ?? ''}`);
    });
    (Array.isArray(shot.actors) ? shot.actors : []).forEach((a, j) => { if (isObj(a)) pushT(`shots[${i}].actors[${j}].label`, a.label); });
  });
  for (const [p, t] of texts) {
    for (const [re, why] of GATE_PHRASES) if (re.test(t)) add(p, `compliance (C9): ${why}: "${t.match(re)[0]}"`);
    if (/roblox/i.test(t) && !/\bon roblox\b/i.test(t)) add(p, 'compliance (C9): "Roblox" only as plain "on Roblox"');
    if (!release.gameStatusExists) {
      if (YEN.test(t)) add(p, `facts gate (C4): yen figure while ${release.gameStatusFile} does not exist: "${t}"`);
      else if (MINUTES.test(t)) add(p, `facts gate (C4): minute / hour count while ${release.gameStatusFile} does not exist: "${t}"`);
    }
    if (/narration|caption|hook|title|text/.test(p) && FIRST_PERSON.test(t) && !/post\.caption/.test(p)) add(p, `honesty rule: first-person or POV wording in rendered content: "${t}"`);
  }
  if (isObj(sb.voice) && sb.voice.name !== 'none' && !release.ttsTermsConfirmed) add('voice.name', `voice "${sb.voice.name}": TTS voices are blocked until the owner confirms the Windows TTS terms (C18); use "none" or set ttsTermsConfirmed in pipeline/release.json`);
  if (isObj(sb.post)) {
    if (sb.post.aiDisclosure !== true) add('post.aiDisclosure', 'aiDisclosure must be true');
    const cap = isStr(sb.post.caption) ? sb.post.caption : '';
    const shots = Array.isArray(sb.shots) ? sb.shots.filter(isObj) : [];
    const nReal = shots.filter((s) => isObj(s.real)).length;
    const first = cap.trim().split(/[.\n]/)[0];
    if (nReal === 0 && !/^animated concept, not gameplay/i.test(cap.trim())) add('post.caption', 'caption must start with "Animated concept, not gameplay." (section 9)');
    else if (nReal > 0 && nReal < shots.length && !(/animated concept/i.test(first) && /real game footage/i.test(first))) add('post.caption', 'a video that mixes real footage and rendered shots says both in the caption\'s first line ("Real game footage and animated concept, in development.")');
    else if (nReal === shots.length && !/^real game footage/i.test(cap.trim())) add('post.caption', 'caption must start with "Real game footage, in development."');
    if (!/made with code and ai tools\.?\s*$/i.test(cap.trim())) add('post.caption', 'caption must end with "Made with code and AI tools." (section 9)');
    const tags = Array.isArray(sb.post.hashtags) ? sb.post.hashtags : [];
    if (tags.length > 5) add('post.hashtags', `${tags.length} hashtags; at most 5 (C16)`);
    for (const h of tags) if (isStr(h) && TREND_TAGS.test(h)) add('post.hashtags', `trend or other-game hashtag ${h} (C16)`);
  }
  const last = Array.isArray(sb.shots) ? sb.shots[sb.shots.length - 1] : null;
  const cta = isObj(last) && Array.isArray(last.overlay) ? last.overlay.find((o) => isObj(o) && o.kind === 'cta') : null;
  const ctaText = cta ? (cta.text ?? sb.post?.cta ?? '') : '';
  if (cta && !/wagyu empire/i.test(ctaText)) add('post.cta', 'end card must carry the exact game name "Wagyu Empire"');
  return g;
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
  const release = loadRelease();
  // untrue next-step wording while the game is not public is a plain error, not only a publish gate
  if (!release.gamePublic) {
    const bad = /\b(search|play)\b[^.]*\bon roblox\b|\bnow on roblox\b|\bplay (it )?now\b|\bout now\b/i;
    const scanNext = (p, t) => { if (isStr(t) && bad.test(t)) c.err(p, `"${t.match(bad)[0]}" is untrue while the game is not public (pipeline/release.json gamePublic false); keep "In development" or "Coming to Roblox"`); };
    if (isObj(sb.post)) { scanNext('post.cta', sb.post.cta); scanNext('post.caption', sb.post.caption); }
    (Array.isArray(sb.shots) ? sb.shots : []).forEach((shot, i) => (isObj(shot) && Array.isArray(shot.overlay) ? shot.overlay : []).forEach((o, j) => { if (isObj(o)) { scanNext(`shots[${i}].overlay[${j}].text`, o.text); scanNext(`shots[${i}].overlay[${j}].sub`, o.sub); } }));
  }
  if (isObj(sb.voice) && sb.voice.name === 'none' && sb.music === 'none') c.err('music', 'music "none" with voice "none" leaves the video silent between effects (platforms penalize dead air): pick a music preset');
  const res = finish(c, opts, sb, vocab, estTotal);
  res.gates = complianceGates(data, release);
  return res;
}

function checkShot(c, p, shot, index, count, vocab, voiceName, rate, sb) {
  if (!isObj(shot)) { c.err(p, `a shot must be an object; got ${kindOf(shot)}`); return 0; }
  checkKeys(c, p, shot, SHOT_KEYS, 'a shot');
  checkNumber(c, `${p}.dur`, shot.dur, { min: LIMITS.shotDurMin, max: LIMITS.shotDurMax, what: 'dur (seconds)' });
  let sceneInfo = null;
  const isReal = shot.real !== undefined;
  if (isReal) {
    checkReal(c, `${p}.real`, shot.real);
    for (const k of ['scene', 'time', 'camera', 'fx']) if (shot[k] !== undefined) c.err(`${p}.${k}`, `a real-footage shot has no "${k}" (the screenshot is the picture)`);
    if (Array.isArray(shot.actors) && shot.actors.length) c.err(`${p}.actors`, 'a real-footage shot has no actors');
  } else if (shot.scene === undefined) c.err(p, 'missing "scene" (or "real" for a real-footage shot)');
  else if (checkEnum(c, `${p}.scene`, shot.scene, vocab.scenes.keys(), 'scene')) sceneInfo = vocab.scenes.get(shot.scene);
  if (shot.set !== undefined) {
    const optional = vocab.raw?.scenes?.[shot.scene]?.optional ?? [];
    if (!isObj(shot.set)) c.err(`${p}.set`, 'set must be an object like { "omit": ["barn"] }');
    else {
      checkKeys(c, `${p}.set`, shot.set, ['omit'], 'set');
      if (!Array.isArray(shot.set.omit)) c.err(`${p}.set.omit`, 'set.omit must be an array of part names');
      else shot.set.omit.forEach((k, j) => checkEnum(c, `${p}.set.omit[${j}]`, k, optional.length ? optional : ['(this scene has no optional parts)'], `optional part of ${shot.scene}`));
    }
  }
  if (isReal) { /* no time of day */ } else if (shot.time === undefined) shot.time = 'day';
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
    // PF: renderer traps the reviewers hit
    if (isStr(cam.target) && Array.isArray(actors)) {
      const tgt = actors.find((a) => isObj(a) && a.id === cam.target);
      if (tgt && ['rancher', 'judge', 'chef'].includes(tgt.type) && isNum(tgt.heading) && tgt.path === undefined) {
        const h = ((tgt.heading % 360) + 360) % 360;
        if (h >= 120 && h <= 240) c.warn(`${p}.actors`, `camera target "${tgt.id}" has heading ${tgt.heading}: the camera sees its back (heading 0 faces the camera, 180 faces away)`);
      }
      const tz = tgt && Array.isArray(tgt.at) ? tgt.at[1] : null;
      for (const a of actors) {
        if (!isObj(a) || a.type !== 'crowd' || a.id === cam.target || tz === null) continue;
        const cz = Array.isArray(a.at) ? a.at[1] : null;
        if (cz !== null && cz > tz + 1) c.warn(`${p}.actors`, `crowd "${a.id}" at z ${cz} stands between the camera (+z) and "${cam.target}" (z ${tz}); the engine hides members in front of the subject, so place the crowd behind it (z < ${tz}) to see it. Rows build toward -z (away from the camera).`);
      }
    }
  }

  // overlays
  if (shot.overlay === undefined) shot.overlay = [];
  if (!Array.isArray(shot.overlay)) c.err(`${p}.overlay`, 'overlay must be an array');
  else {
    shot.overlay.forEach((o, j) => checkOverlay(c, `${p}.overlay[${j}]`, o, realDur, sb, index, count));
    const nn = (t) => String(t ?? '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
    if (isStr(shot.narration) && shot.overlay.some((o) => isObj(o) && o.kind === 'bigText' && nn(o.text) && nn(o.text) === nn(shot.narration))) {
      c.warn(`${p}.narration`, 'narration repeats a bigText of this shot word for word; the director suppresses the duplicate caption, but the line is still spoken (or, with voice "none", only shown once)');
    }
  }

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

function checkReal(c, p, r) {
  if (!isObj(r)) { c.err(p, 'real must be an object like { "image": "design/studio/shots/x.jpg", "crop": [0, 0.12, 0.91, 0.82] }'); return; }
  checkKeys(c, p, r, REAL_KEYS, 'a real-footage shot');
  if (!isStr(r.image) || !/\.(jpe?g|png)$/i.test(r.image)) c.err(`${p}.image`, 'image must be a .jpg or .png path (relative to the project root)');
  else if (!fs.existsSync(resolveImage(r.image))) c.err(`${p}.image`, `image not found: ${r.image}`);
  const rect = (k, req) => {
    const v = r[k];
    if (v === undefined) return;
    if (!Array.isArray(v) || v.length !== req || !v.every((x) => isNum(x) && x >= 0 && x <= 1)) c.err(`${p}.${k}`, `${k} must be ${req} numbers in 0..1`);
    else if (req === 4 && (v[0] + v[2] > 1.0001 || v[1] + v[3] > 1.0001 || v[2] <= 0 || v[3] <= 0)) c.err(`${p}.${k}`, `${k} [x, y, w, h] must lie inside the image`);
  };
  rect('crop', 4); rect('highlight', 4); rect('focus', 2);
  if (r.fit !== undefined) checkEnum(c, `${p}.fit`, r.fit, REAL_FITS, 'real fit');
  if (r.move !== undefined) checkEnum(c, `${p}.move`, r.move, REAL_MOVES, 'real move');
  if (r.intensity !== undefined) checkNumber(c, `${p}.intensity`, r.intensity, { min: 0, max: 1, what: 'real intensity' });
  if (r.caption !== undefined) { checkText(c, `${p}.caption`, r.caption, { what: 'real caption' }); scanContent(c, `${p}.caption`, r.caption); }
  // Studio screenshots carry the editor chrome (title bar with the local file path, toolbars): crop it away
  if (isStr(r.image) && /studio/i.test(r.image) && r.crop === undefined && r.chrome !== 'none') {
    c.err(`${p}.crop`, 'Studio screenshots show the editor title bar (local paths) and toolbars: give "crop" [x, y, w, h] around the game view, or "chrome": "none" if the image has none');
  }
  if (r.chrome !== undefined && r.chrome !== 'none') c.err(`${p}.chrome`, 'chrome may only be "none"');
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

export function formatReport(result, { quiet = false, showGates = false } = {}) {
  const lines = [];
  for (const i of result.errors) lines.push(formatIssue(result.file, i));
  if (!quiet) for (const i of result.warnings) lines.push(formatIssue(result.file, i));
  const gates = result.gates ?? [];
  if (gates.length && showGates) for (const i of gates) lines.push(formatIssue(result.file, i));
  const status = result.ok ? (gates.length ? 'OK (draft only)' : 'OK') : 'INVALID';
  lines.push(`${result.file ? path.basename(result.file) : '<input>'}: ${status} (${result.errors.length} error(s), ${result.warnings.length} warning(s)${gates.length ? `, ${gates.length} publish gate(s)${showGates ? '' : ' - list with --publish'}` : ''}${result.estimatedSeconds ? `, ~${result.estimatedSeconds}s` : ''}${result.vocabSource ? `, vocabulary: ${result.vocabSource}` : ''})`);
  return lines.join('\n');
}

// ------------------------------------------------------------------------------------------ CLI
async function main(argv) {
  const args = argv.slice(2);
  const flags = { json: false, strict: false, quiet: false, engine: 'auto', publish: false };
  const targets = [];
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (a === '--json') flags.json = true;
    else if (a === '--strict') flags.strict = true;
    else if (a === '--quiet' || a === '-q') flags.quiet = true;
    else if (a === '--publish' || a === '--gates') flags.publish = true;
    else if (a === '--engine') flags.engine = args[++i];
    else if (a === '-h' || a === '--help') { process.stdout.write('usage: node validate.mjs <storyboard.json | folder> [...] [--json] [--strict] [--quiet] [--publish] [--engine auto|real|stub]\n'); return 0; }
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
    if (!r.ok || (flags.strict && r.warnings.length) || (flags.publish && r.gates?.length)) bad++;
    if (!flags.json) process.stdout.write(`${formatReport(r, { ...flags, showGates: flags.publish })}\n`);
  }
  if (flags.json) process.stdout.write(`${JSON.stringify(results.map(({ storyboard, draft, ...rest }) => rest), null, 2)}\n`);
  else if (files.length > 1) {
    const gated = results.filter((r) => r.ok && r.gates?.length).length;
    process.stdout.write(`\n${files.length - bad}/${files.length} storyboards ${flags.publish ? 'cleared for publishing' : 'valid'}${!flags.publish && gated ? ` (${gated} blocked for publishing by the compliance gate; --publish lists why)` : ''}\n`);
  }
  return bad ? 1 : 0;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv).then((code) => { process.exitCode = code; }, (e) => { process.stderr.write(`validate: ${e.stack || e}\n`); process.exitCode = 1; });
}
