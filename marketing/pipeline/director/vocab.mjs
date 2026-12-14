// Vocabulary the storyboard validator checks against.
//  * REQUIRED_VOCAB is MARKETING_FRAME section 4.1 verbatim: the fallback while the engine is not on disk.
//  * normalizeDescribe() turns whatever engine.describe() returns into the same internal shape. It is
//    deliberately tolerant about the exact layout (arrays of names, arrays of objects, keyed maps), because
//    the frame only fixes the top-level keys.
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { PIPELINE_DIR } from './util.mjs';

export const ENGINE_ENTRY = path.join(PIPELINE_DIR, 'engine', 'index.mjs');

// ---- storyboard-level constants (MARKETING_FRAME section 4.2) -------------------------------------
export const FORMATS = ['story', 'gameplay', 'tips', 'satisfying', 'meme'];
export const MUSIC = ['calm_koto', 'upbeat_festival', 'tension_build', 'triumphant', 'lofi_farm', 'none'];
export const VOICES = ['david', 'zira', 'none'];
export const CAPTION_MODES = ['word', 'line', 'none'];
export const OVERLAY_KINDS = ['bigText', 'counter', 'badge', 'gradeStamp', 'progress', 'lowerThird', 'cta'];
export const OVERLAY_AT = ['top', 'center', 'bottom'];
export const SFX = ['moo', 'coin', 'stamp', 'whoosh', 'pop', 'sparkle', 'cheer', 'click', 'drum'];
export const CAMERA_EASES = ['linear', 'in', 'out', 'inOut'];

export const LIMITS = {
  hookWords: 8,
  lineWords: 6,
  captionChars: 150,
  shotsMin: 4,
  shotsMax: 14,
  totalMin: 12,
  totalTarget: 45,
  totalMax: 60,
  hookWithin: 1.5,
  narrationPad: 0.25,
  shotDurMin: 0.4,
  shotDurMax: 20,
};

export const DEFAULT_BOUNDS = { minX: -12, maxX: 12, minZ: -12, maxZ: 12 };

const HUMAN_ACTIONS = ['idle', 'walk', 'cheer', 'point'];

export const REQUIRED_VOCAB = Object.freeze({
  scenes: ['ranch_small', 'ranch_big', 'barn_interior', 'auction_hall', 'town', 'butchery_shop', 'lab', 'title_card'],
  times: ['dawn', 'day', 'sunset', 'night'],
  actorTypes: {
    cow: {
      actions: ['idle', 'graze', 'walk', 'run', 'happy', 'sleep', 'eat', 'moo'],
      props: {
        coat: { enum: ['black', 'brown', 'red', 'white', 'silver', 'gold'] },
        size: { type: 'number', min: 0.5, max: 1.5 },
        stars: { type: 'number', min: 1, max: 5, integer: true },
        accessory: { enum: ['none', 'ribbon', 'crown', 'bell'] },
      },
    },
    rancher: {
      actions: ['idle', 'walk', 'wave', 'brush', 'cheer', 'carry', 'point', 'shocked'],
      props: { outfit: { type: 'string' }, hat: { enum: ['straw', 'cap', 'none'] } },
    },
    judge: { actions: HUMAN_ACTIONS, props: {} },
    chef: { actions: HUMAN_ACTIONS, props: {} },
    crowd: { actions: ['idle', 'cheer'], props: { count: { type: 'number', min: 1, max: 200, integer: true } } },
    truck: { actions: ['idle', 'drive'], props: {} },
    crate: { actions: ['idle'], props: {} },
    trophy: { actions: ['idle'], props: {} },
    signboard: { actions: ['idle'], props: { label: { type: 'string' } } },
  },
  cameraMoves: ['static', 'orbit', 'push_in', 'pull_out', 'pan_left', 'pan_right', 'follow', 'crane_up', 'shake'],
  fx: ['confetti', 'coins', 'hearts', 'sparkles', 'dust'],
  hudKinds: ['rect', 'roundRect', 'circle', 'ring', 'bar'],
});

// ---- internal vocabulary shape ------------------------------------------------------------------
/**
 * @typedef {{ source: 'engine'|'fallback', scenes: Map<string,{bounds:object, anchors:Record<string,number[]>, exactBounds:boolean}>,
 *   times: Set<string>, actorTypes: Map<string,{actions:string[], props:Record<string,object>}>,
 *   cameraMoves: Set<string>, fx: Set<string>, hudKinds: Set<string>, conformance: string[], raw: any }} Vocab
 */

function specFromLoose(spec) {
  // Accepts: ['a','b'] (enum) | [min,max] | {enum|values|options|oneOf:[...]} | {min,max,type,integer} | 'string' | 'number'
  if (spec == null) return { type: 'any' };
  if (Array.isArray(spec)) {
    if (spec.length === 2 && spec.every((v) => typeof v === 'number')) return { type: 'number', min: spec[0], max: spec[1] };
    if (spec.every((v) => typeof v === 'string' || typeof v === 'number' || typeof v === 'boolean')) return { enum: spec.slice() };
    return { type: 'any' };
  }
  if (typeof spec === 'string') {
    const s = spec.toLowerCase();
    if (s.includes('|')) return { enum: spec.split('|').map((v) => v.trim()).filter(Boolean) };
    if (['number', 'int', 'integer', 'float'].includes(s)) return { type: 'number', integer: s.startsWith('int') };
    if (['string', 'text', 'color', 'colour'].includes(s)) return { type: 'string' };
    if (['bool', 'boolean'].includes(s)) return { type: 'boolean' };
    return { type: 'any' };
  }
  if (typeof spec === 'object') {
    const list = spec.enum ?? spec.values ?? spec.options ?? spec.oneOf ?? spec.choices;
    if (Array.isArray(list)) return { enum: list.slice() };
    const out = {};
    const range = spec.range ?? spec.bounds;
    if (Array.isArray(range) && range.length === 2) { out.type = 'number'; out.min = range[0]; out.max = range[1]; }
    if (typeof spec.min === 'number') { out.type = 'number'; out.min = spec.min; }
    if (typeof spec.max === 'number') { out.type = 'number'; out.max = spec.max; }
    if (typeof spec.type === 'string') {
      const t = spec.type.toLowerCase();
      if (['number', 'int', 'integer', 'float'].includes(t)) { out.type = 'number'; if (t.startsWith('int')) out.integer = true; }
      else if (['string', 'text', 'color', 'colour'].includes(t)) out.type = 'string';
      else if (['bool', 'boolean'].includes(t)) out.type = 'boolean';
      else if (t === 'enum' && !out.enum) out.type = 'any';
    }
    if (spec.integer === true || spec.int === true) out.integer = true;
    if (!out.type && !out.enum) out.type = 'any';
    return out;
  }
  return { type: 'any' };
}

function boundsFromLoose(b) {
  if (!b) return null;
  if (Array.isArray(b) && b.length === 4 && b.every((v) => typeof v === 'number')) {
    return { minX: Math.min(b[0], b[2]), minZ: Math.min(b[1], b[3]), maxX: Math.max(b[0], b[2]), maxZ: Math.max(b[1], b[3]) };
  }
  if (typeof b !== 'object') return null;
  const pick = (...names) => { for (const n of names) if (typeof b[n] === 'number') return b[n]; return undefined; };
  let minX = pick('minX', 'xMin', 'x0', 'left');
  let maxX = pick('maxX', 'xMax', 'x1', 'right');
  let minZ = pick('minZ', 'zMin', 'z0', 'back', 'near');
  let maxZ = pick('maxZ', 'zMax', 'z1', 'front', 'far');
  if (Array.isArray(b.x) && b.x.length === 2) [minX, maxX] = b.x;
  if (Array.isArray(b.z) && b.z.length === 2) [minZ, maxZ] = b.z;
  if (Array.isArray(b.min) && Array.isArray(b.max)) {
    minX = b.min[0]; maxX = b.max[0];
    minZ = b.min[b.min.length - 1]; maxZ = b.max[b.max.length - 1];
  }
  if ([minX, maxX, minZ, maxZ].every((v) => typeof v === 'number' && Number.isFinite(v))) {
    return { minX: Math.min(minX, maxX), maxX: Math.max(minX, maxX), minZ: Math.min(minZ, maxZ), maxZ: Math.max(minZ, maxZ) };
  }
  return null;
}

function anchorsFromLoose(a) {
  const out = {};
  if (!a) return out;
  const put = (name, p) => {
    if (typeof name !== 'string' || !name) return;
    if (Array.isArray(p) && p.length >= 2 && p.every((v) => typeof v === 'number')) out[name] = p.slice();
    else if (p && typeof p === 'object' && typeof p.x === 'number' && typeof p.z === 'number') out[name] = [p.x, p.z];
    else if (p && typeof p === 'object') put(name, p.at ?? p.pos ?? p.position ?? p.point);
  };
  if (Array.isArray(a)) for (const item of a) put(item?.name ?? item?.id, item);
  else if (typeof a === 'object') for (const [k, v] of Object.entries(a)) put(k, v);
  return out;
}

const nameOf = (item) => (typeof item === 'string' ? item : item && (item.id ?? item.name ?? item.scene ?? item.kind ?? item.move ?? item.type));

function nameSet(list) {
  const out = new Set();
  if (Array.isArray(list)) for (const item of list) { const n = nameOf(item); if (typeof n === 'string') out.add(n); }
  else if (list && typeof list === 'object') for (const k of Object.keys(list)) out.add(k);
  return out;
}

/** Build the internal vocabulary from a plain description object (REQUIRED_VOCAB or engine.describe()). */
export function normalizeDescribe(desc, source = 'engine') {
  const vocab = {
    source,
    scenes: new Map(),
    times: nameSet(desc.times),
    actorTypes: new Map(),
    cameraMoves: nameSet(desc.cameraMoves ?? desc.camera ?? desc.cameras),
    fx: nameSet(desc.fx),
    hudKinds: nameSet(desc.hudKinds ?? desc.hud),
    conformance: [],
    raw: desc,
  };

  // scenes: names + optional bounds / anchors, either inline or in side tables keyed by scene name
  const sideBounds = desc.bounds ?? desc.sceneBounds ?? null;
  const sideAnchors = desc.anchors ?? desc.sceneAnchors ?? null;
  const sideInfo = desc.sceneInfo ?? desc.sceneDetails ?? desc.stages ?? null;
  const addScene = (name, info) => {
    if (typeof name !== 'string') return;
    const inline = info && typeof info === 'object' ? info : {};
    const extra = (sideInfo && sideInfo[name]) || {};
    const perScene = sideBounds && typeof sideBounds === 'object' && !Array.isArray(sideBounds) ? sideBounds[name] : null;
    const exact = boundsFromLoose(inline.bounds ?? inline.stage ?? extra.bounds ?? extra.stage ?? perScene)
      ?? (boundsFromLoose(sideBounds) /* one global bounds object */);
    vocab.scenes.set(name, {
      bounds: exact ?? { ...DEFAULT_BOUNDS },
      exactBounds: Boolean(exact),
      anchors: { ...anchorsFromLoose(extra.anchors), ...anchorsFromLoose(sideAnchors && sideAnchors[name]), ...anchorsFromLoose(inline.anchors) },
    });
  };
  if (Array.isArray(desc.scenes)) for (const item of desc.scenes) addScene(nameOf(item), item);
  else if (desc.scenes && typeof desc.scenes === 'object') for (const [k, v] of Object.entries(desc.scenes)) addScene(k, v);

  // actor types
  const types = desc.actorTypes ?? desc.actors ?? {};
  const addType = (name, info) => {
    if (typeof name !== 'string') return;
    const actions = Array.isArray(info?.actions) ? info.actions.map(nameOf).filter((a) => typeof a === 'string') : [];
    const props = {};
    const rawProps = info?.props;
    if (Array.isArray(rawProps)) for (const p of rawProps) { const n = nameOf(p); if (typeof n === 'string') props[n] = specFromLoose(typeof p === 'string' ? null : p); }
    else if (rawProps && typeof rawProps === 'object') for (const [k, v] of Object.entries(rawProps)) props[k] = specFromLoose(v);
    vocab.actorTypes.set(name, { actions: actions.length ? actions : ['idle'], props });
  };
  if (Array.isArray(types)) for (const item of types) addType(nameOf(item), item);
  else for (const [k, v] of Object.entries(types)) addType(k, v);

  if (source === 'engine') vocab.conformance = conformanceGaps(vocab);
  return vocab;
}

/** What an engine's describe() is missing compared with the required vocabulary (empty = conforming). */
function conformanceGaps(vocab) {
  const gaps = [];
  const need = (label, have, list) => { for (const item of list) if (!have.has(item)) gaps.push(`${label} "${item}"`); };
  need('scene', vocab.scenes, REQUIRED_VOCAB.scenes);
  need('time', vocab.times, REQUIRED_VOCAB.times);
  need('camera move', vocab.cameraMoves, REQUIRED_VOCAB.cameraMoves);
  need('fx', vocab.fx, REQUIRED_VOCAB.fx);
  need('hud kind', vocab.hudKinds, REQUIRED_VOCAB.hudKinds);
  for (const [type, spec] of Object.entries(REQUIRED_VOCAB.actorTypes)) {
    const have = vocab.actorTypes.get(type);
    if (!have) { gaps.push(`actor type "${type}"`); continue; }
    for (const a of spec.actions) if (!have.actions.includes(a)) gaps.push(`action "${a}" of ${type}`);
    for (const p of Object.keys(spec.props)) if (!(p in have.props)) gaps.push(`prop "${p}" of ${type}`);
  }
  return gaps;
}

let fallbackCache = null;
export function fallbackVocab() {
  if (!fallbackCache) fallbackCache = normalizeDescribe(REQUIRED_VOCAB, 'fallback');
  return fallbackCache;
}

export function engineOnDisk() {
  return fs.existsSync(ENGINE_ENTRY);
}

/**
 * Vocabulary for validation: engine.describe() when the engine is on disk and loads, else the fallback.
 * @param {{ engine?: 'auto'|'real'|'stub'|'none', describe?: object }} [opts]
 * @returns {Promise<Vocab & { note?: string }>}
 */
export async function loadVocab(opts = {}) {
  if (opts.describe) return normalizeDescribe(opts.describe, 'engine');
  const mode = opts.engine ?? 'auto';
  if (mode === 'none' || mode === 'stub' || !engineOnDisk()) {
    const v = fallbackVocab();
    return mode === 'real' ? { ...v, note: `engine not found at ${ENGINE_ENTRY}; using the required vocabulary` } : v;
  }
  try {
    const mod = await import(pathToFileURL(ENGINE_ENTRY).href);
    let desc = null;
    if (typeof mod.describe === 'function') desc = mod.describe();
    if (!desc && typeof mod.createEngine === 'function') {
      const engine = mod.createEngine({ width: 32, height: 32, ssaa: 1, seed: 1 });
      desc = engine.describe();
    }
    if (!desc || typeof desc !== 'object') throw new Error('describe() returned nothing');
    const vocab = normalizeDescribe(desc, 'engine');
    if (!vocab.scenes.size || !vocab.actorTypes.size) throw new Error('describe() has no scenes or actor types');
    return vocab;
  } catch (err) {
    return { ...fallbackVocab(), note: `engine found but describe() failed (${err.message}); using the required vocabulary` };
  }
}
