// Layout (PF, director 2.0): every on-screen text gets a measured box before anything is drawn.
//
//   * the disclosure tag is one persistent corner label for the whole video (top-left, inside the safe area),
//     drawn from frame 0 to the last frame; per-shot "Animated concept, not gameplay" badges are folded into it
//   * every overlay is placed by scoring candidate slots: inside the safe area (top 12.5 % / bottom 22 % /
//     right 14 % reserved for the platform UI), not over another text, not over the disclosure tag, not over
//     the caption band while captions run, and not over the camera target's projected screen box
//   * anything that still collides is reported as a QA issue (the render warns loudly, --strict fails)
//
// All boxes are normalized 0..1 frame coordinates { x0, y0, x1, y1 }. Sizes are computed in PlayRes pixels
// (1080x1920 vertical) with the same text metrics ass.mjs uses, so what is measured here is what is drawn.
import { fitText, textWidth, FONTS } from './ass.mjs';

export const DISCLOSURE = { animated: 'Animated concept, not gameplay', real: 'Real game footage, in development' };
const norm = (s) => String(s ?? '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
/** True for any per-shot badge that is a disclosure label (folded into the persistent corner tag). */
export const isDisclosureText = (text) => {
  const n = norm(text);
  return /animated concept|not gameplay|real game footage|in game capture/.test(n);
};

/** Minimum font sizes (PlayRes px at 1080 wide). Secondary text below this is unreadable on a phone. */
export const MIN_PX = { secondary: 48, sign: 40, caption: 60, disclosure: 44 };

export const area = (b) => Math.max(0, b.x1 - b.x0) * Math.max(0, b.y1 - b.y0);
export function intersect(a, b) {
  const x0 = Math.max(a.x0, b.x0); const y0 = Math.max(a.y0, b.y0);
  const x1 = Math.min(a.x1, b.x1); const y1 = Math.min(a.y1, b.y1);
  return x1 > x0 && y1 > y0 ? { x0, y0, x1, y1 } : null;
}
const overlapFrac = (a, b) => { const i = intersect(a, b); return i ? area(i) / Math.max(1e-9, area(a)) : 0; };
export const insideSafe = (b, safe, eps = 0.002) => b.x0 >= safe.x0 - eps && b.x1 <= safe.x1 + eps && b.y0 >= safe.y0 - eps && b.y1 <= safe.y1 + eps;
const boxAt = (cx, cy, w, h) => ({ x0: cx - w / 2, y0: cy - h / 2, x1: cx + w / 2, y1: cy + h / 2 });
const timeOverlap = (a0, a1, b0, b1) => a0 < b1 - 1e-6 && b0 < a1 - 1e-6;

/** The persistent disclosure tag: text size, top-left position and box (normalized). */
export function tagLayout(L, text) {
  const W = L.playW; const H = L.playH;
  const size = L.vertical ? 46 : 40;
  const pad = 12;
  const w = textWidth(text, size, FONTS.caption) + 2 * pad;
  const h = size * 1.05 + 2 * pad;
  const x0 = L.safe.x0; const y0 = L.safe.y0 + (L.vertical ? 0.01 : 0.005);
  return { text, size, pad, px: Math.round(x0 * W + pad), py: Math.round(y0 * H + pad), box: { x0, y0, x1: x0 + w / W, y1: y0 + h / H } };
}

/** Measure an overlay at a scale: { w, h } in normalized units plus what ass.mjs needs to draw it. */
export function measure(o, L, scale = 1) {
  const W = L.playW; const H = L.playH;
  const k = (L.vertical ? 1 : 0.8) * scale;
  const safeW = (L.safe.x1 - L.safe.x0) * W;
  const lineW = (lines, size, font) => Math.max(...lines.map((l) => textWidth(l, size, font)));
  switch (o.kind) {
    case 'bigText': {
      const fit = fitText(o.text, { size: 140 * k, font: FONTS.punch, maxWidth: safeW - 24, maxLines: 3, minSize: 72 * k });
      return { w: (lineW(fit.lines, fit.size, FONTS.punch) + 26) / W, h: (fit.lines.length * fit.size * 1.0 + 26) / H, fit };
    }
    case 'badge': {
      const fit = fitText(o.text, { size: 74 * k, font: FONTS.caption, maxWidth: safeW * 0.9 - 32, maxLines: 2, minSize: MIN_PX.secondary });
      return { w: (lineW(fit.lines, fit.size, FONTS.caption) + 36) / W, h: (fit.lines.length * fit.size * 1.05 + 36) / H, fit };
    }
    case 'counter': {
      const finalText = o._finalText ?? String(o.to);
      const size = Math.min(170 * k, ((safeW - 24) / Math.max(1, textWidth(finalText, 1, FONTS.punch))) * 0.95);
      const labelSize = Math.max(MIN_PX.secondary + 8, 64 * (L.vertical ? 1 : 0.8));
      const labelH = o.label ? labelSize * 1.1 + 10 : 0;
      const w = Math.max(textWidth(finalText, size, FONTS.punch), o.label ? textWidth(o.label, labelSize, FONTS.caption) : 0) + 26;
      return { w: w / W, h: (size * 1.0 + labelH + 26) / H, size, labelSize, labelH: labelH / H };
    }
    case 'gradeStamp': {
      const r = (L.vertical ? 0.2 : 0.12) * scale;
      const d = 2 * r * W + 0.022 * W;
      return { w: d / W, h: d / H, r };
    }
    case 'progress': {
      const bw = safeW * 0.86;
      const labelSize = 64 * (L.vertical ? 1 : 0.8);
      const pctW = textWidth('100%', labelSize, FONTS.caption);
      const fit = fitText(o.label, { size: labelSize, font: FONTS.caption, maxWidth: bw - pctW - 36, maxLines: 2, minSize: MIN_PX.secondary });
      const barH = (L.vertical ? 0.024 : 0.04) * H;
      const labelH = fit.lines.length * fit.size * 1.1;
      return { w: (bw + 16) / W, h: (labelH + 14 + barH + 12) / H, fit, bw: bw / W, barH: barH / H, labelH: labelH / H, pctW: pctW / W };
    }
    case 'lowerThird': {
      const hh = (o.sub ? 0.085 : 0.06) * (L.vertical ? 1 : 1.6);
      return { w: (safeW * 0.92) / W, h: hh };
    }
    default:
      return { w: 0.5, h: 0.08 };
  }
}

/** End-card panel: lines and size. `lines` = [{ text, role: 'main'|'sub'|'avail' }]. */
export function measureCta(o, L) {
  const W = L.playW; const H = L.playH;
  const k = L.vertical ? 1 : 0.8;
  const safeW = (L.safe.x1 - L.safe.x0) * W;
  const fit = fitText(o.text, { size: 112 * k, font: FONTS.punch, maxWidth: safeW * 0.86, maxLines: 2, minSize: 64 * k });
  const subs = (o._lines ?? []).map((t) => fitText(t, { size: 64 * k, font: FONTS.caption, maxWidth: safeW * 0.86, maxLines: 1, minSize: MIN_PX.secondary }));
  const mainH = fit.lines.length * fit.size * 1.05;
  const subH = subs.reduce((s, f) => s + f.size * 1.3, 0);
  const h = Math.min((L.vertical ? 0.26 : 0.4) * H, mainH + subH + 70);
  return { w: (safeW * 0.98) / W, h: h / H, fit, subs, mainH: mainH / H };
}

/**
 * Place every overlay of the timeline. Mutates each overlay with `layout = { cx, cy, w, h, scale, box, ... }`.
 * @param {object} tl        timeline (buildTimeline)
 * @param {{ subjectBox?: (shotIndex:number, t0:number, t1:number) => object|null, captions?: boolean, log?: object }} opts
 * @returns {{ tag, bands, issues: string[], collides: (box, t0, t1) => boolean }}
 */
export function layoutTimeline(tl, opts = {}) {
  const L = tl.layout;
  const issues = [];
  const tags = tl.disclosure ?? [];
  const tagBoxes = tags.map((d) => ({ ...tagLayout(L, d.text), start: d.start, end: d.end }));
  const tagBottom = Math.max(L.safe.y0, ...tagBoxes.map((t) => t.box.y1));
  const bandTop = tagBottom + 0.012;
  const capH = L.vertical ? 0.1 : 0.12;
  const capBand = { x0: L.safe.x0, x1: L.safe.x1, y0: L.captionY - capH / 2, y1: L.captionY + capH / 2 };
  const captionIntervals = opts.captions === false ? [] : tl.shots.filter((s) => s.narration).map((s) => [s.narration.start, Math.min(s.end, s.narration.end + 0.15)]);
  const captionsAt = (t0, t1) => captionIntervals.some(([a, b]) => timeOverlap(t0, t1, a, b));
  const bottomLimit = (t0, t1) => (captionsAt(t0, t1) ? capBand.y0 - 0.008 : L.safe.y1);
  const placed = [];
  const fmtT = (t) => `${t.toFixed(1)}s`;

  // 1) end cards first: they own their panel
  for (const o of tl.overlays.filter((x) => x.kind === 'cta')) {
    const m = measureCta(o, L);
    let cy = o.at === 'top' ? bandTop + m.h / 2 : o.at === 'bottom' ? Math.min(L.y.bottom, bottomLimit(o.start, o.end) - m.h / 2) : L.y.center;
    cy = Math.max(bandTop + m.h / 2, Math.min(cy, L.safe.y1 - m.h / 2));
    o.layout = { cx: L.cx, cy, w: m.w, h: m.h, scale: 1, box: boxAt(L.cx, cy, m.w, m.h), m };
    placed.push(o);
  }

  // 2) the rest in time order (the auto hook is first at t = 0)
  const rest = tl.overlays.filter((x) => x.kind !== 'cta').sort((a, b) => a.start - b.start || (a.auto ? -1 : 0));
  const drop = new Set();
  for (const o of rest) {
    const subj = opts.subjectBox ? opts.subjectBox(o.shot, o.start, o.end) : null;
    const scales = o.kind === 'gradeStamp' ? [1, 0.72, 0.56] : o.kind === 'lowerThird' || o.kind === 'progress' ? [1] : [1, 0.86, 0.72];
    const pref = o.at ?? 'top';
    const active = placed.filter((p) => timeOverlap(o.start, o.end, p.start, p.end));
    const limit = bottomLimit(o.start, o.end);
    const best = { score: Infinity };
    for (const scale of scales) {
      const m = measure(o, L, scale);
      // vertical candidates, preferred slot first
      const ys = [];
      const topY = bandTop + m.h / 2;
      const stackYs = active.filter((p) => p.layout && p.layout.box.y0 < L.y.center).map((p) => p.layout.box.y1 + 0.01 + m.h / 2);
      const centerY = L.y.center; const upperY = (bandTop + L.y.center) / 2; const lowY = Math.min(L.y.bottom, limit - m.h / 2);
      if (pref === 'top') ys.push(['top', topY], ...stackYs.map((y) => ['stack', y]), ['upper', upperY], ['center', centerY], ['bottom', lowY]);
      else if (pref === 'center') ys.push(['center', centerY], ['upper', upperY], ['top', topY], ...stackYs.map((y) => ['stack', y]), ['bottom', lowY]);
      else ys.push(['bottom', lowY], ['center', centerY], ['top', topY], ...stackYs.map((y) => ['stack', y]));
      const xs = [['mid', L.cx]];
      if (o.kind === 'gradeStamp' || o.kind === 'counter' || o.kind === 'badge') xs.push(['right', L.safe.x1 - m.w / 2 - 0.005], ['left', L.safe.x0 + m.w / 2 + 0.005]);
      ys.forEach(([slot, y0], yi) => xs.forEach(([side, x0], xi) => {
        const cy = Math.max(L.safe.y0 + m.h / 2, Math.min(y0, L.safe.y1 - m.h / 2));
        const cx = Math.max(L.safe.x0 + m.w / 2, Math.min(x0, L.safe.x1 - m.w / 2));
        const box = boxAt(cx, cy, m.w, m.h);
        let textHit = 0;
        for (const p of active) textHit += overlapFrac(box, p.layout.box);
        for (const t of tagBoxes) if (timeOverlap(o.start, o.end, t.start, t.end)) textHit += overlapFrac(box, t.box);
        const capHit = captionsAt(o.start, o.end) ? overlapFrac(box, capBand) : 0;
        const subjHit = subj ? overlapFrac(box, subj) : 0;
        const outside = insideSafe(box, L.safe) ? 0 : 1;
        const score = 12 * textHit + 5 * capHit + 2.2 * subjHit + 50 * outside + 0.06 * yi + 0.05 * xi + (1 - scale) * 0.9;
        if (score < best.score) Object.assign(best, { score, cx, cy, box, m, scale, slot, side, textHit, capHit, subjHit });
      }));
    }
    const where = `shot ${o.shot + 1} ${o.kind}${o.text ? ` "${o.text}"` : o.label ? ` "${o.label}"` : ''} at ${fmtT(o.start)}`;
    if (o.auto && (best.textHit > 0.02 || best.capHit > 0.05)) {
      drop.add(o);
      issues.push({ level: 'info', msg: `${where}: auto hook dropped, no free slot (the shot's own text already hooks)` });
      continue;
    }
    o.layout = { cx: best.cx, cy: best.cy, w: best.m.w, h: best.m.h, scale: best.scale, box: best.box, m: best.m, slot: best.slot };
    // no text may overflow its box: a fit that still breaks the width or line limit at its minimum size is an error
    const fit = best.m.fit;
    if (fit) {
      const font = o.kind === 'bigText' ? FONTS.punch : FONTS.caption;
      const maxW = (best.m.w * L.playW) + 2;
      if (fit.lines.some((l) => textWidth(l, fit.size, font) > maxW) || (o.kind === 'bigText' && fit.lines.length > 3)) issues.push({ level: 'error', msg: `${where}: text overflows its box even at ${fit.size} px; shorten it` });
    }
    placed.push(o);
    if (best.textHit > 0.02) issues.push({ level: 'error', msg: `${where}: overlaps other text (${Math.round(best.textHit * 100)} %)` });
    if (best.capHit > 0.05) issues.push({ level: 'warn', msg: `${where}: touches the caption band` });
    if (best.subjHit > 0.12) issues.push({ level: 'warn', msg: `${where}: covers ${Math.round(best.subjHit * 100)} % of its box over the shot's subject` });
    if (best.slot !== pref || best.scale !== 1 || best.side !== 'mid') issues.push({ level: 'info', msg: `${where}: placed ${best.slot}${best.side !== 'mid' ? `-${best.side}` : ''}${best.scale !== 1 ? ` at ${Math.round(best.scale * 100)} %` : ''} (asked ${pref})` });
  }
  if (drop.size) { tl.overlays = tl.overlays.filter((o) => !drop.has(o)); if ([...drop].includes(tl.hook)) tl.hook = null; }

  /** Is a box free of placed text, the tag and (optionally) the caption band during [t0, t1)? */
  const collides = (box, t0, t1, { captions = true } = {}) => {
    if (!insideSafe(box, L.safe)) return 'outside the safe area';
    for (const p of placed) if (p.layout && timeOverlap(t0, t1, p.start, p.end) && intersect(box, p.layout.box)) return `overlaps ${p.kind}`;
    for (const t of tagBoxes) if (timeOverlap(t0, t1, t.start, t.end) && intersect(box, t.box)) return 'overlaps the disclosure tag';
    if (captions && captionsAt(t0, t1) && intersect(box, capBand)) return 'overlaps captions';
    return null;
  };
  return { tags: tagBoxes, bandTop, capBand, issues, collides };
}
