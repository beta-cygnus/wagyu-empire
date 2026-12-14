// Timeline: resolves a validated storyboard + measured narration into absolute times, then answers
// "what does the engine draw on frame f" (camera progress with easing, actor positions / headings along paths,
// action clocks, fx ages, HUD shapes for progress bars, stamp rings, lower-third stripes and the end-card panel).
//
// HUD convention emitted by the director (all coordinates 0..1 of the frame, top-left origin):
//   rect / roundRect / bar : x, y = top-left corner, w, h = size, r = corner radius (fraction of frame width)
//   circle / ring          : x, y = centre, r = radius (fraction of frame WIDTH), w = ring stroke (fraction of width)
//   color = "#RRGGBB", alpha 0..1
import { EASE, clamp01, lerp, hash32 } from './util.mjs';
import { LIMITS } from './vocab.mjs';
import { wordTimings } from './narration.mjs';
import { estimateReadSeconds } from '../validate.mjs';

export const PALETTE = {
  washi: '#F5EEDC', ink: '#1F1B18', vermilion: '#C8372D', gold: '#D4A537', indigo: '#2B4162', green: '#6A994E',
  white: '#FFFFFF', red: '#C8372D', blue: '#3A7BD5', purple: '#8E44AD', grey: '#9E9E9E',
};
/** GAME_FRAME section 11: quality 1 grey, 2 green, 3 blue, 4 purple, 5 gold. */
export const GRADE_COLORS = { 1: PALETTE.grey, 2: PALETTE.green, 3: PALETTE.blue, 4: PALETTE.purple, 5: PALETTE.gold };
export const gradeColor = (label) => GRADE_COLORS[Number(String(label).slice(-1))] ?? PALETTE.gold;

/**
 * Layout in normalized coordinates. Vertical 9:16 keeps everything clear of the top 14 %, bottom 22 % and right
 * 14 % where TikTok / Reels / Shorts draw their interface; content is centred in the remaining safe box.
 */
export function layoutFor(width, height) {
  const vertical = height > width;
  if (vertical) {
    const safe = { x0: 0.06, x1: 0.86, y0: 0.14, y1: 0.78 };
    return { vertical, safe, cx: (safe.x0 + safe.x1) / 2, y: { top: 0.225, center: 0.43, bottom: 0.585 }, captionY: 0.695, playW: 1080, playH: 1920 };
  }
  const safe = { x0: 0.06, x1: 0.94, y0: 0.07, y1: 0.93 };
  return { vertical, safe, cx: 0.5, y: { top: 0.2, center: 0.45, bottom: 0.66 }, captionY: 0.85, playW: 1920, playH: 1080 };
}

const norm = (s) => String(s ?? '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim();

/**
 * @param {object} sb          validated storyboard (normalized by validate.mjs)
 * @param {(object|null)[]} narr  per shot: { samples, duration } from narration.mjs, or null
 * @param {{ width:number, height:number, fps:number, shotOffset?:number }} opts
 */
export function buildTimeline(sb, narr, opts) {
  const { width, height, fps } = opts;
  const layout = layoutFor(width, height);
  const voiceless = sb.voice?.name === 'none';
  const shots = [];
  const overlays = [];
  const sfx = [];
  const fx = [];
  let t = 0;
  sb.shots.forEach((shot, i) => {
    const n = narr[i];
    let speech = 0;
    if (shot.narration && shot.narration.trim()) speech = n ? n.duration : voiceless ? estimateReadSeconds(shot.narration) : 0;
    const dur = Math.max(shot.dur, speech ? speech + LIMITS.narrationPad : 0);
    const s = { index: i, number: (opts.shotOffset ?? 0) + i + 1, start: t, dur, end: t + dur, src: shot, narration: null };
    if (speech) {
      // narration starts with the shot (speech WAVs are trimmed, so the first word lands on the cut)
      const ns = t + 0.05;
      s.narration = { start: ns, end: ns + speech, text: shot.narration, samples: n ? n.samples : null, words: wordTimings(shot.narration, ns, ns + speech) };
    }
    shot.overlay.forEach((o, j) => {
      const start = t + o.start;
      const end = Math.min(t + dur, o.dur !== undefined ? start + o.dur : t + dur);
      if (end - start < 0.1) return;
      overlays.push({ ...o, shot: i, id: `${i}.${j}`, start, end });
    });
    shot.fx.forEach((f, j) => fx.push({ ...f, shot: i, start: t + f.start, end: Math.min(t + dur, t + f.start + f.dur), seed: hash32(`${sb.id}:${i}:${j}`) % 100000 }));
    shot.sfx.forEach((e) => sfx.push({ name: e.name, time: t + e.at, gain: e.gain ?? 1 }));
    shots.push(s);
    t += dur;
  });
  const total = t;

  // The hook is "the first on-screen line": show it unless shot 1 already shows the same words.
  let hook = null;
  if (opts.shotOffset === 0 || opts.shotOffset === undefined) {
    const s0 = shots[0];
    const first = overlays.filter((o) => o.shot === 0);
    const shown = first.some((o) => norm(o.text) && norm(o.text) === norm(sb.hook));
    if (!shown && sb.hook) {
      const hEnd = Math.min(s0.end, 2.6);
      const busy = (at) => first.some((o) => o.at === at && o.start < hEnd && o.end > 0.1);
      const at = ['top', 'center', 'bottom'].find((a) => !busy(a));
      if (at) { hook = { kind: 'bigText', text: sb.hook, at, start: 0.08, end: hEnd, shot: 0, id: 'hook', auto: true }; overlays.unshift(hook); }
    }
  }

  // A grade stamp slams with a "stamp" hit unless the writer already placed one in that shot.
  for (const o of overlays) {
    if (o.kind !== 'gradeStamp') continue;
    const shot = sb.shots[o.shot];
    if (!shot.sfx.some((e) => e.name === 'stamp')) sfx.push({ name: 'stamp', time: o.start + 0.16, gain: 1, auto: true });
  }
  sfx.sort((a, b) => a.time - b.time);

  return {
    id: sb.id, width, height, fps, layout, total,
    frames: Math.max(1, Math.round(total * fps)),
    shots, overlays, fx, sfx, hook,
  };
}

// ------------------------------------------------------------------------------------------ per-frame state
function shotAt(tl, t) {
  let lo = 0;
  let hi = tl.shots.length - 1;
  while (lo < hi) {
    const mid = (lo + hi + 1) >> 1;
    if (tl.shots[mid].start <= t) lo = mid; else hi = mid - 1;
  }
  return tl.shots[lo];
}

function pathPoint(points, u) {
  const segs = [];
  let total = 0;
  for (let i = 1; i < points.length; i++) {
    const len = Math.hypot(points[i][0] - points[i - 1][0], points[i][1] - points[i - 1][1]);
    segs.push(len);
    total += len;
  }
  if (total === 0) return { x: points[0][0], z: points[0][1], heading: null };
  let d = clamp01(u) * total;
  for (let i = 0; i < segs.length; i++) {
    if (d <= segs[i] || i === segs.length - 1) {
      const f = segs[i] ? Math.min(1, d / segs[i]) : 0;
      const a = points[i];
      const b = points[i + 1];
      // heading in degrees: 0 faces +z, 90 faces +x
      return { x: lerp(a[0], b[0], f), z: lerp(a[1], b[1], f), heading: (Math.atan2(b[0] - a[0], b[1] - a[1]) * 180) / Math.PI };
    }
    d -= segs[i];
  }
  const last = points[points.length - 1];
  return { x: last[0], z: last[1], heading: null };
}

/** Engine actor table for a shot (static props). Position fields are filled per frame. */
const DYNAMIC_KEYS = new Set(['at', 'path', 'cues', 'pathStart', 'pathDur', 'action', 'heading', 'scale', 'visible']);
export function shotCast(shot) {
  return shot.src.actors.map((a) => Object.fromEntries(Object.entries(a).filter(([k]) => !DYNAMIC_KEYS.has(k) && !k.startsWith('_'))));
}

function actorState(a, local, shotDur, anchors) {
  let x = 0;
  let z = 0;
  let heading = a.heading ?? 0;
  if (Array.isArray(a.path)) {
    const ps = a.pathStart ?? 0;
    const pd = a.pathDur ?? Math.max(0.1, shotDur - ps);
    const u = (local - ps) / pd;
    const p = pathPoint(a.path, u);
    x = p.x; z = p.z;
    if (p.heading !== null && a.heading === undefined) heading = p.heading;
  } else if (Array.isArray(a.at)) {
    [x, z] = a.at;
  } else if (typeof a.at === 'string' && anchors[a.at]) {
    const pt = anchors[a.at];
    x = pt[0]; z = pt[pt.length - 1];
  }
  let action = a.action ?? 'idle';
  let actionT = local;
  if (Array.isArray(a.cues)) {
    for (const c of a.cues) if (c.at <= local) { action = c.action; actionT = local - c.at; }
  }
  return { x, z, heading, action, actionT, visible: a.visible ?? true, scale: a.scale ?? 1 };
}

/**
 * Engine frame arguments for absolute time t.
 * @returns {{ shot: object, local: number, args: object }}
 */
export function frameArgs(tl, t, sceneAnchors = () => ({})) {
  const shot = shotAt(tl, t);
  const local = t - shot.start;
  const src = shot.src;
  const cam = src.camera;
  const ease = EASE[cam.ease] ?? EASE.inOut;
  const anchors = sceneAnchors(src.scene) || {};
  const actors = {};
  for (const a of src.actors) actors[a.id] = actorState(a, local, shot.dur, anchors);
  const fx = [];
  for (const f of tl.fx) {
    if (f.shot !== shot.index || t < f.start || t >= f.end) continue;
    // a 2D [x, z] is passed through: the engine puts it on the scene floor (auction stage y 0.7, pedestal y 0.5)
    const at = typeof f.at === 'string' ? f.at : f.at.slice();
    fx.push({ kind: f.kind, at, age: t - f.start, dur: f.end - f.start, seed: f.seed });
  }
  return {
    shot, local,
    args: {
      t,
      camera: { move: cam.move, target: cam.target ?? null, intensity: cam.intensity, progress: ease(clamp01(local / shot.dur)) },
      actors, fx, hud: hudAt(tl, t),
    },
  };
}

// ------------------------------------------------------------------------------------------ HUD shapes
export function hudAt(tl, t) {
  const { layout } = tl;
  const { safe } = layout;
  const out = [];
  for (const o of tl.overlays) {
    if (t < o.start || t >= o.end) continue;
    const age = t - o.start;
    const left = o.end - t;
    const fadeOut = clamp01(left / 0.15);
    const y = layout.y[o.at] ?? layout.y.center;
    if (o.kind === 'progress') {
      const w = (safe.x1 - safe.x0) * 0.86;
      const x = layout.cx - w / 2;
      const h = layout.vertical ? 0.024 : 0.04;
      const k = EASE.outCubic(clamp01((age - 0.25) / Math.max(0.3, (o.end - o.start) * 0.6)));
      const v = clamp01(lerp(o.from, o.to, k));
      const a = clamp01(age / 0.15) * fadeOut;
      out.push({ kind: 'roundRect', x: x - 0.006, y: y - h / 2 - 0.004, w: w + 0.012, h: h + 0.008, r: h * 0.6, color: PALETTE.ink, alpha: 0.75 * a });
      if (v > 0.005) out.push({ kind: 'roundRect', x, y: y - h / 2, w: w * v, h, r: h * 0.5, color: v >= 0.999 ? PALETTE.gold : PALETTE.green, alpha: a });
    } else if (o.kind === 'gradeStamp') {
      const slam = 0.16;
      const s = age < slam ? lerp(2.4, 1, EASE.in(age / slam)) : 1 + 0.06 * Math.sin(Math.min(1, (age - slam) / 0.25) * Math.PI);
      const a = clamp01(age / slam) * fadeOut;
      const r = (layout.vertical ? 0.2 : 0.12) * s;
      out.push({ kind: 'circle', x: layout.cx, y, r: r * 0.98, color: PALETTE.washi, alpha: 0.96 * a });
      // `thick` is the engine's name for the ring stroke (engine/hud.mjs); `w` is kept for the stub
      const thick = layout.vertical ? 0.022 : 0.014;
      out.push({ kind: 'ring', x: layout.cx, y, r, w: thick, thick, color: gradeColor(o.text), alpha: a });
    } else if (o.kind === 'lowerThird') {
      const slide = EASE.outCubic(clamp01(age / 0.3));
      const w = (safe.x1 - safe.x0) * 0.92;
      const h = o.sub ? 0.085 : 0.06;
      const hh = layout.vertical ? h : h * 1.6;
      out.push({ kind: 'rect', x: safe.x0 - (1 - slide) * (w + safe.x0), y: y - hh / 2, w, h: hh, r: 0, color: PALETTE.vermilion, alpha: 0.94 * fadeOut });
      out.push({ kind: 'rect', x: safe.x0 - (1 - slide) * (w + safe.x0), y: y - hh / 2, w: 0.012, h: hh, r: 0, color: PALETTE.gold, alpha: fadeOut });
    } else if (o.kind === 'cta') {
      const pop = age < 0.3 ? EASE.outBack(clamp01(age / 0.3)) : 1;
      const w = (safe.x1 - safe.x0) * 0.98 * pop;
      // integration fix: clamp the panel to the platform-safe box (a top-slot end card breached the top 14 %)
      const h = Math.min(layout.vertical ? 0.2 : 0.36, 2 * (y - safe.y0), 2 * (safe.y1 - y)) * pop;
      out.push({ kind: 'roundRect', x: layout.cx - w / 2, y: y - h / 2, w, h, r: 0.04, color: PALETTE.washi, alpha: 0.95 * fadeOut });
      out.push({ kind: 'rect', x: layout.cx - w / 2, y: y + h / 2 - 0.012, w, h: 0.012, r: 0, color: PALETTE.vermilion, alpha: fadeOut });
    }
  }
  return out;
}
