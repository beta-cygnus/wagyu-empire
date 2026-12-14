// Timeline: resolves a validated storyboard + measured narration into absolute times, then answers
// "what does the engine draw on frame f" (camera progress with easing, actor positions / headings along paths,
// action clocks, fx ages, HUD shapes for progress bars, stamp rings, lower-third stripes and the end-card panel).
//
// HUD convention emitted by the director (all coordinates 0..1 of the frame, top-left origin):
//   rect / roundRect / bar : x, y = top-left corner, w, h = size, r = corner radius (fraction of frame width)
//   circle / ring          : x, y = centre, r = radius (fraction of frame WIDTH), w = ring stroke (fraction of width)
//   color = "#RRGGBB", alpha 0..1
import { EASE, clamp01, lerp, hash32, formatCompact, formatFull } from './util.mjs';
import { LIMITS } from './vocab.mjs';
import { wordTimings, chunkWords } from './narration.mjs';
import { estimateReadSeconds } from '../validate.mjs';
import { DISCLOSURE, isDisclosureText } from './layout.mjs';

/** Minimum time a caption chunk stays on screen, per character (PF rule). */
export const CAPTION_SEC_PER_CHAR = 0.06;
const INTERIOR_SETS = new Set(['auction_hall', 'butchery_shop', 'lab', 'barn_interior', 'title_card']);

/** Reading time for a captions-only line, long enough that every caption chunk gets >= 0.065 s per character. */
export function captionReadSeconds(text, mode = 'word') {
  let span = estimateReadSeconds(text);
  for (let i = 0; i < 6; i++) {
    const chunks = chunkWords(wordTimings(text, 0, span), mode === 'line' ? 6 : 3, mode === 'line' ? 34 : 20);
    const worst = Math.min(...chunks.map((c) => (c.end - c.start) / Math.max(1, c.words.map((w) => w.word).join(' ').length)));
    if (worst >= 0.065) break;
    span *= 0.066 / worst;
  }
  return span;
}

/** Counter text exactly as ass.mjs prints its final value. */
export function counterText(o, v) {
  const compact = o.compact ?? Math.max(Math.abs(o.from), Math.abs(o.to)) >= 1e6;
  return `${o.prefix ?? ''}${compact ? formatCompact(v) : formatFull(v, o.decimals ?? 0)}${o.suffix ?? ''}`;
}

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
    // PF: top 12.5 % (platform status bar, search, tabs), bottom 22 % (caption, buttons), right 14 % (actions)
    const safe = { x0: 0.06, x1: 0.86, y0: 0.125, y1: 0.78 };
    return { vertical, safe, cx: (safe.x0 + safe.x1) / 2, y: { top: 0.225, center: 0.43, bottom: 0.585 }, captionY: 0.695, playW: 1080, playH: 1920 };
  }
  const safe = { x0: 0.06, x1: 0.94, y0: 0.07, y1: 0.93 };
  return { vertical, safe, cx: 0.5, y: { top: 0.2, center: 0.45, bottom: 0.66 }, captionY: 0.85, playW: 1920, playH: 1080 };
}

const norm = (s) => String(s ?? '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim();

/**
 * @param {object} sb          validated storyboard (normalized by validate.mjs)
 * @param {(object|null)[]} narr  per shot: { samples, duration } from narration.mjs, or null
 * @param {{ width:number, height:number, fps:number, shotOffset?:number, captions?:string, release?:object }} opts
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
    if (shot.narration && shot.narration.trim()) speech = n ? n.duration : voiceless ? captionReadSeconds(shot.narration, opts.captions ?? sb.captions) : 0;
    const dur = Math.max(shot.dur, speech ? speech + LIMITS.narrationPad : 0);
    const s = { index: i, number: (opts.shotOffset ?? 0) + i + 1, start: t, dur, end: t + dur, src: shot, narration: null, real: Boolean(shot.real) };
    // PF: per-video camera variation on the shared sets (same set, different angle per video), and the framing
    // hints the layout pass fills in (frameY / maxFill keep the subject out of the text bands)
    const h = hash32(`${sb.id}:${shot.scene}`);
    const vary = !shot.real && INTERIOR_SETS.has(shot.scene);
    s.cam = { azOffset: vary ? ((h % 2001) / 1000 - 1) * 11 : 0, elOffset: vary ? (((h >>> 11) % 1001) / 1000 - 0.4) * 5 : 0 };
    if (speech) {
      // narration starts with the shot (speech WAVs are trimmed, so the first word lands on the cut)
      const ns = t + 0.05;
      s.narration = { start: ns, end: ns + speech, text: shot.narration, samples: n ? n.samples : null, words: wordTimings(shot.narration, ns, ns + speech) };
    }
    shot.overlay.forEach((o, j) => {
      // PF: disclosure badges are folded into the persistent corner tag (one label, every frame, never animated)
      if (o.kind === 'badge' && isDisclosureText(o.text)) return;
      // PF: the end card is complete on the first frame of its shot (no empty sun disc before a late pop-in)
      const start = o.kind === 'cta' ? t : t + o.start;
      const end = Math.min(t + dur, o.dur !== undefined ? start + o.dur : t + dur);
      if (end - start < 0.1) return;
      const ov = { ...o, shot: i, id: `${i}.${j}`, start, end, toCut: end >= t + dur - 1e-6 };
      if (o.kind === 'counter') ov._finalText = counterText(o, o.to);
      if (o.kind === 'cta') {
        const rel = opts.release ?? {};
        ov.text = o.text ?? sb.post?.cta ?? 'Wagyu Empire';
        ov._lines = rel.gamePublic ? [rel.searchLine, rel.availabilityLine].filter(Boolean) : (o.sub ? [o.sub] : []);
      }
      overlays.push(ov);
    });
    // PF: a real shot's caption is a callout badge in the top band
    if (shot.real?.caption) overlays.push({ kind: 'badge', text: shot.real.caption, at: 'top', color: 'ink', shot: i, id: `${i}.real`, start: t, end: t + dur, toCut: true });
    shot.fx.forEach((f, j) => fx.push({ ...f, shot: i, start: t + f.start, end: Math.min(t + dur, t + f.start + f.dur), seed: hash32(`${sb.id}:${i}:${j}`) % 100000 }));
    shot.sfx.forEach((e) => sfx.push({ name: e.name, time: t + e.at, gain: e.gain ?? 1 }));
    shots.push(s);
    t += dur;
  });
  const total = t;

  // PF: the persistent disclosure tag, one segment per run of rendered or real-footage shots, frame 0 to the end
  const disclosure = [];
  for (const s of shots) {
    const text = s.real ? DISCLOSURE.real : DISCLOSURE.animated;
    const last = disclosure[disclosure.length - 1];
    if (last && last.text === text) last.end = s.end; else disclosure.push({ text, start: s.start, end: s.end });
  }

  // The hook is "the first on-screen line": show it unless shot 1 already shows the same words. It starts on
  // frame 0 at full size (frame 0 feeds autoplay previews); the layout pass drops it if no slot is free.
  let hook = null;
  if (opts.shotOffset === 0 || opts.shotOffset === undefined) {
    const s0 = shots[0];
    const first = overlays.filter((o) => o.shot === 0);
    const shown = first.some((o) => norm(o.text) && (norm(o.text) === norm(sb.hook) || norm(o.text).includes(norm(sb.hook))));
    // PF: a hook that repeats the number a first-shot counter or text already shows is redundant (the same figure
    // twice on the opening frame): the writer's overlay is the hook then.
    const nums = (txt) => (String(txt ?? '').match(/\d[\d,.]*/g) ?? []).map((x) => x.replace(/[,.]/g, ''));
    const hookNums = nums(sb.hook);
    const repeatsNumber = hookNums.length > 0 && first.some((o) => o.start < 1.5 && nums(o.kind === 'counter' ? `${o._finalText} ${o.label ?? ''}` : `${o.text ?? ''} ${o.label ?? ''}`).some((n) => hookNums.includes(n)));
    if (!shown && !repeatsNumber && sb.hook) {
      const hEnd = Math.min(s0.end, 2.6);
      hook = { kind: 'bigText', text: sb.hook, at: 'top', start: 0, end: hEnd, shot: 0, id: 'hook', auto: true, toCut: hEnd >= s0.end - 1e-6 };
      overlays.unshift(hook);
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
    shots, overlays, fx, sfx, hook, disclosure,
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
      camera: { move: cam.move, target: cam.target ?? null, intensity: cam.intensity, progress: ease(clamp01(local / shot.dur)), ...(shot.cam ?? {}) },
      actors, fx, hud: hudAt(tl, t),
    },
  };
}

// ------------------------------------------------------------------------------------------ HUD shapes
export function hudAt(tl, t) {
  const { layout } = tl;
  const out = [];
  for (const o of tl.overlays) {
    if (t < o.start || t >= o.end || !o.layout) continue;
    const age = t - o.start;
    const left = o.end - t;
    // PF: an overlay that runs to the cut ends with the cut (no ghost over the next shot's first frames)
    const fadeOut = o.toCut ? 1 : clamp01(left / 0.15);
    const atZero = o.start <= 0.05;
    const { cx, cy, m } = o.layout;
    if (o.kind === 'progress') {
      const w = m.bw;
      const x = cx - w / 2;
      const h = m.barH;
      const y = o.layout.box.y1 - 0.006 - h / 2;
      const k = EASE.outCubic(clamp01((age - 0.25) / Math.max(0.3, (o.end - o.start) * 0.6)));
      const v = clamp01(lerp(o.from, o.to, k));
      const a = (atZero ? 1 : clamp01(age / 0.15)) * fadeOut;
      out.push({ kind: 'roundRect', x: x - 0.006, y: y - h / 2 - 0.004, w: w + 0.012, h: h + 0.008, r: h * 0.6, color: PALETTE.ink, alpha: 0.75 * a });
      if (v > 0.005) out.push({ kind: 'roundRect', x, y: y - h / 2, w: w * v, h, r: h * 0.5, color: v >= 0.999 ? PALETTE.gold : PALETTE.green, alpha: a });
    } else if (o.kind === 'gradeStamp') {
      const slam = 0.16;
      const s = age < slam ? lerp(2.4, 1, EASE.in(age / slam)) : 1 + 0.06 * Math.sin(Math.min(1, (age - slam) / 0.25) * Math.PI);
      const a = clamp01(age / slam) * fadeOut;
      const r = m.r * s;
      out.push({ kind: 'circle', x: cx, y: cy, r: r * 0.98, color: PALETTE.washi, alpha: 0.96 * a });
      // `thick` is the engine's name for the ring stroke (engine/hud.mjs); `w` is kept for the stub
      const thick = (layout.vertical ? 0.022 : 0.014) * o.layout.scale;
      out.push({ kind: 'ring', x: cx, y: cy, r, w: thick, thick, color: gradeColor(o.text), alpha: a });
    } else if (o.kind === 'lowerThird') {
      const slide = atZero ? 1 : EASE.outCubic(clamp01(age / 0.3));
      const { safe } = layout;
      const w = o.layout.w;
      const hh = o.layout.h;
      out.push({ kind: 'rect', x: safe.x0 - (1 - slide) * (w + safe.x0), y: cy - hh / 2, w, h: hh, r: 0, color: PALETTE.vermilion, alpha: 0.94 * fadeOut });
      out.push({ kind: 'rect', x: safe.x0 - (1 - slide) * (w + safe.x0), y: cy - hh / 2, w: 0.012, h: hh, r: 0, color: PALETTE.gold, alpha: fadeOut });
    } else if (o.kind === 'cta') {
      // PF: the panel is there from the shot's first frame, with only a slight settle (92 % -> 100 %)
      const pop = 0.92 + 0.08 * EASE.outCubic(clamp01(age / 0.25));
      const w = o.layout.w * pop;
      const h = o.layout.h * pop;
      out.push({ kind: 'roundRect', x: cx - w / 2, y: cy - h / 2, w, h, r: 0.04, color: PALETTE.washi, alpha: 0.96 * fadeOut });
      out.push({ kind: 'rect', x: cx - w / 2, y: cy + h / 2 - 0.012, w, h: 0.012, r: 0, color: PALETTE.vermilion, alpha: fadeOut });
    }
  }
  return out;
}
