// All on-screen text as one ASS script, burned in by ffmpeg's `ass` filter (libass).
//   * word-by-word highlighted captions timed from the narration (or plain line captions)
//   * bigText punch lines with a pop-in scale, counters that tick frame by frame, badges, the grade stamp slam,
//     progress labels + percent, lower thirds, the end-card call to action, signboard labels
// PlayRes is fixed (1080x1920 vertical, 1920x1080 wide) so layouts are resolution independent; libass scales
// to the real output size. Positions come from timeline.layoutFor() and stay inside the platform-safe box.
import { EASE, clamp01, formatCompact, formatFull } from './util.mjs';
import { PALETTE, gradeColor } from './timeline.mjs';

// Fonts by family name (installed set, MARKETING_FRAME section 2).
export const FONTS = { punch: 'Arial Black', caption: 'Segoe UI Black', label: 'Segoe UI Bold', ui: 'Bahnschrift' };

/** "#RRGGBB" -> ASS "&HAABBGGRR" (alpha 0 = opaque). */
export function assColor(hex, alpha = 0) {
  const h = hex.replace('#', '');
  const a = Math.round(clamp01(alpha) * 255).toString(16).padStart(2, '0');
  return `&H${a}${h.slice(4, 6)}${h.slice(2, 4)}${h.slice(0, 2)}`.toUpperCase();
}
const tagColor = (hex) => { const h = hex.replace('#', ''); return `&H${h.slice(4, 6)}${h.slice(2, 4)}${h.slice(0, 2)}&`.toUpperCase(); };

/** Escape user text for an ASS Dialogue line: no override braces, no backslash commands, real newlines -> \N. */
export function assEscape(text) {
  return String(text ?? '')
    .replace(/\r?\n/g, ' ')
    .replace(/\\/g, '/')
    .replace(/\{/g, '(')
    .replace(/\}/g, ')')
    .replace(/\s+/g, ' ')
    .trim();
}

export function assTime(t) {
  const cs = Math.max(0, Math.round(t * 100));
  const h = Math.floor(cs / 360000);
  const m = Math.floor((cs % 360000) / 6000);
  const s = Math.floor((cs % 6000) / 100);
  const c = cs % 100;
  return `${h}:${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}.${String(c).padStart(2, '0')}`;
}

// Rough advance widths (em fractions) for the heavy fonts; slightly generous so text never overflows.
function charWidth(ch, font) {
  const heavy = font === FONTS.punch;
  if (ch === ' ') return 0.3;
  if (/[A-Z0-9¥$%#@&]/.test(ch)) return heavy ? 0.8 : 0.7;
  if (/[mwMW]/.test(ch)) return heavy ? 1.0 : 0.9;
  if (/[a-z]/.test(ch)) return heavy ? 0.68 : 0.6;
  if (/[.,:;!'|il]/.test(ch)) return 0.34;
  return heavy ? 0.75 : 0.65;
}
// libass font size is the line height (ascent + descent), about 1.38 em for these faces, hence the divisor.
export function textWidth(text, size, font) {
  let w = 0;
  for (const ch of String(text)) w += charWidth(ch, font);
  return (w * size) / 1.38;
}

/** Greedy word wrap at `size`; shrinks the size until it fits in maxLines and no word overflows. */
export function fitText(text, { size, font, maxWidth, maxLines = 3, minSize = 40 }) {
  const words = assEscape(text).split(' ').filter(Boolean);
  const greedy = (s, limit) => {
    const lines = [];
    let cur = '';
    for (const w of words) {
      const cand = cur ? `${cur} ${w}` : w;
      if (cur && textWidth(cand, s, font) > limit) { lines.push(cur); cur = w; } else cur = cand;
    }
    if (cur) lines.push(cur);
    return lines;
  };
  let s = size;
  for (;;) {
    let lines = greedy(s, maxWidth);
    const fits = lines.length <= maxLines && lines.every((l) => textWidth(l, s, font) <= maxWidth);
    if (fits || s <= minSize) {
      // fewer lines read faster: accept up to 14 % smaller type if it saves a line
      const smaller = Math.max(minSize, s * 0.86);
      const alt = greedy(smaller, maxWidth);
      if (lines.length > 1 && alt.length < lines.length) { s = smaller; lines = alt; }
      // balance: shrink the wrap width while the line count stays the same (avoids a lone last word)
      for (let lim = maxWidth * 0.95; lines.length > 1 && lim > maxWidth * 0.4; lim *= 0.95) {
        const b = greedy(s, lim);
        if (b.length !== lines.length) break;
        lines = b;
      }
      return { lines, size: Math.round(s) };
    }
    s *= 0.92;
  }
}

/**
 * @param {object} tl   timeline from buildTimeline()
 * @param {object} sb   storyboard
 * @param {{ captions?: 'word'|'line'|'none', signboards?: {start,end,x,y,text}[] }} [opts]
 */
export function buildAss(tl, sb, opts = {}) {
  const L = tl.layout;
  const W = L.playW;
  const H = L.playH;
  const k = L.vertical ? 1 : 0.8; // type scale for the wide layout
  const px = (nx) => Math.round(nx * W);
  const py = (ny) => Math.round(ny * H);
  const cx = px(L.cx);
  const safeW = (L.safe.x1 - L.safe.x0) * W;
  const ink = PALETTE.ink;
  const ev = [];
  const push = (layer, start, end, style, text) => {
    if (end - start < 0.01) return;
    ev.push({ layer, start, end, line: `Dialogue: ${layer},${assTime(start)},${assTime(end)},${style},,0,0,0,,${text}` });
  };

  // ---- styles
  const style = (name, font, size, primary, outlineCol, outline, shadow, align = 5, borderStyle = 1, bold = -1, back = '#000000', backAlpha = 0.5) =>
    `Style: ${name},${font},${Math.round(size * k)},${assColor(primary)},${assColor(PALETTE.gold)},${assColor(outlineCol)},${assColor(back, backAlpha)},${bold},0,0,0,100,100,0,0,${borderStyle},${outline},${shadow},${align},40,40,40,1`;
  const styles = [
    style('Caption', FONTS.caption, 96, PALETTE.white, ink, 8, 3),
    style('Big', FONTS.punch, 150, PALETTE.white, ink, 11, 5),
    style('Counter', FONTS.punch, 170, PALETTE.gold, ink, 11, 5),
    style('CounterLabel', FONTS.caption, 56, PALETTE.washi, ink, 6, 2),
    style('Badge', FONTS.caption, 74, PALETTE.white, PALETTE.vermilion, 16, 0, 5, 3),
    style('Stamp', FONTS.punch, 250, PALETTE.gold, ink, 12, 6),
    style('Label', FONTS.caption, 66, PALETTE.white, ink, 7, 2),
    style('Lower', FONTS.caption, 74, PALETTE.white, ink, 3, 0, 4),
    style('LowerSub', FONTS.caption, 54, PALETTE.washi, ink, 3, 0, 4), // 42 px was unreadable on a phone
    style('Cta', FONTS.punch, 112, PALETTE.ink, PALETTE.washi, 2, 0),
    style('CtaSub', FONTS.caption, 56, PALETTE.vermilion, PALETTE.washi, 2, 0),
    style('Sign', FONTS.caption, 46, PALETTE.ink, PALETTE.washi, 3, 0),
  ];

  // ---- overlays
  for (const o of tl.overlays) {
    const y = py(L.y[o.at] ?? L.y.center);
    const dur = o.end - o.start;
    const outMs = Math.min(180, Math.round(dur * 300));
    if (o.kind === 'bigText') {
      const fit = fitText(o.text, { size: 150 * k, font: FONTS.punch, maxWidth: safeW, maxLines: 3, minSize: 72 * k });
      const color = o.color ? `\\1c${tagColor(PALETTE[o.color] ?? PALETTE.white)}` : '';
      const fs = `\\fs${fit.size}`;
      push(5, o.start, o.end, 'Big', `{\\an5\\pos(${cx},${y})${fs}${color}\\fscx30\\fscy30\\t(0,110,\\fscx118\\fscy118)\\t(110,200,\\fscx100\\fscy100)\\fad(0,${outMs})}${fit.lines.join('\\N')}`);
    } else if (o.kind === 'badge') {
      const fit = fitText(o.text, { size: 74 * k, font: FONTS.caption, maxWidth: safeW * 0.9, maxLines: 2, minSize: 40 * k });
      const box = o.color ? `\\3c${tagColor(PALETTE[o.color] ?? PALETTE.vermilion)}` : '';
      push(6, o.start, o.end, 'Badge', `{\\an5\\pos(${cx},${y})\\fs${fit.size}${box}\\frz3\\fscx0\\fscy0\\t(0,140,\\fscx112\\fscy112)\\t(140,230,\\fscx100\\fscy100)\\fad(0,${outMs})}${fit.lines.join('\\N')}`);
    } else if (o.kind === 'gradeStamp') {
      const col = tagColor(gradeColor(o.text));
      const size = Math.round((L.vertical ? 250 : 200) * k);
      push(8, o.start, o.end, 'Stamp', `{\\an5\\pos(${cx},${y})\\fs${size}\\1c${col}\\alpha&HFF&\\frz-16\\fscx260\\fscy260\\t(0,160,\\alpha&H00&\\fscx100\\fscy100\\frz-8)\\t(160,240,\\fscx110\\fscy110)\\t(240,330,\\fscx100\\fscy100)\\fad(0,${outMs})}${assEscape(o.text)}`);
    } else if (o.kind === 'counter') {
      counterEvents(o, { push, cx, y, fps: tl.fps, k, safeW, L, H });
    } else if (o.kind === 'progress') {
      const bw = safeW * 0.86;
      const barH = (L.vertical ? 0.024 : 0.04) * H;
      const labelY = Math.round(y - barH / 2 - 44 * k);
      push(6, o.start, o.end, 'Label', `{\\an1\\pos(${Math.round(cx - bw / 2)},${labelY})\\fad(120,${outMs})}${assEscape(o.label)}`);
      // percent readout ticks with the bar (same easing as timeline.hudAt)
      const step = 1 / Math.min(tl.fps, 30);
      let prev = null;
      let segStart = o.start;
      for (let t = o.start; t < o.end + 1e-6; t += step) {
        const kk = EASE.outCubic(clamp01((t - o.start - 0.25) / Math.max(0.3, dur * 0.6)));
        const pct = `${Math.round((o.from + (o.to - o.from) * kk) * 100)}%`;
        if (prev !== null && pct !== prev) { push(6, segStart, t, 'Label', `{\\an3\\pos(${Math.round(cx + bw / 2)},${labelY})\\1c${tagColor(PALETTE.gold)}}${prev}`); segStart = t; }
        prev = pct;
      }
      if (prev !== null) push(6, segStart, o.end, 'Label', `{\\an3\\pos(${Math.round(cx + bw / 2)},${labelY})\\1c${tagColor(PALETTE.gold)}\\fad(0,${outMs})}${prev}`);
    } else if (o.kind === 'lowerThird') {
      const x0 = px(L.safe.x0) + Math.round(34 * k);
      const hasSub = Boolean(o.sub);
      const fit = fitText(o.text, { size: 74 * k, font: FONTS.caption, maxWidth: safeW * 0.85, maxLines: 1, minSize: 40 * k });
      const ty = hasSub ? y - Math.round(24 * k) : y;
      push(7, o.start, o.end, 'Lower', `{\\an4\\fs${fit.size}\\move(${x0 - 80},${ty},${x0},${ty},0,260)\\fad(80,${outMs})}${fit.lines.join(' ')}`);
      if (hasSub) push(7, o.start + 0.1, o.end, 'LowerSub', `{\\an4\\move(${x0 - 80},${y + Math.round(34 * k)},${x0},${y + Math.round(34 * k)},0,260)\\fad(80,${outMs})}${assEscape(o.sub)}`);
    } else if (o.kind === 'cta') {
      const text = o.text ?? sb.post?.cta ?? '';
      const fit = fitText(text, { size: 112 * k, font: FONTS.punch, maxWidth: safeW * 0.88, maxLines: 2, minSize: 56 * k });
      // stack main text and sub line around the panel centre so they never overlap
      const mainH = fit.lines.length * fit.size * 1.05;
      const subH = o.sub ? 56 * k * 1.3 : 0;
      // lifted by half the vermilion foot strip (0.012 of height) so the sub line never touches it
      const lift = Math.round(0.006 * H);
      const ty = Math.round(y - (mainH + subH) / 2 + mainH / 2) - lift;
      const subY = Math.round(y - (mainH + subH) / 2 + mainH + subH / 2) - lift;
      // pop in, then a gentle heartbeat pulse every 1.2 s
      let pulse = '';
      const ms = Math.round(dur * 1000);
      for (let t = 600; t + 600 < ms && pulse.length < 900; t += 1200) pulse += `\\t(${t},${t + 300},\\fscx106\\fscy106)\\t(${t + 300},${t + 600},\\fscx100\\fscy100)`;
      push(9, o.start + 0.05, o.end, 'Cta', `{\\an5\\pos(${cx},${ty})\\fs${fit.size}\\fscx20\\fscy20\\t(0,220,\\fscx100\\fscy100)${pulse}\\fad(0,${outMs})}${fit.lines.join('\\N')}`);
      if (o.sub) push(9, o.start + 0.2, o.end, 'CtaSub', `{\\an5\\pos(${cx},${subY})\\fad(150,${outMs})}${assEscape(o.sub)}`);
    }
  }

  // ---- signboard labels (positions supplied by the director when the engine can project points)
  // When the engine reports the board's panel size, the label is fitted inside it (it shrinks and grows with
  // the camera); otherwise the fixed Sign style size is used.
  for (const s of opts.signboards ?? []) {
    let fsTag = '';
    let text = assEscape(s.text);
    if (s.w > 0 && s.h > 0) {
      const fit = fitText(s.text, { size: Math.min(110, s.h * H * 0.42), font: FONTS.caption, maxWidth: s.w * W * 0.88, maxLines: 2, minSize: 14 });
      if (fit.size < 16) continue; // too small to read: skip rather than draw a smudge
      fsTag = `\\fs${fit.size}\\bord${Math.max(1, Math.round(fit.size / 22))}`;
      text = fit.lines.join('\\N');
    }
    push(3, s.start, s.end, 'Sign', `{\\an5\\pos(${px(s.x)},${py(s.y)})${fsTag}}${text}`);
  }

  // ---- captions
  const mode = opts.captions ?? sb.captions ?? 'word';
  if (mode !== 'none') {
    const capY = py(L.captionY);
    for (const shot of tl.shots) {
      const n = shot.narration;
      if (!n) continue;
      const chunks = chunkWords(n.words, mode === 'line' ? 6 : 3, mode === 'line' ? 34 : 20);
      for (const [ci, chunk] of chunks.entries()) {
        // linger 0.12 s, but never into the next chunk: two caption events on screen at once overprint
        const next = chunks[ci + 1];
        const cEnd = Math.min(shot.end, chunk.end + 0.12, next ? next.start : Infinity);
        const fit = fitText(chunk.words.map((w) => w.word).join(' '), { size: 96 * k, font: FONTS.caption, maxWidth: safeW, maxLines: 2, minSize: 60 * k });
        const words = chunk.words.map((w) => assEscape(w.word));
        if (mode === 'line') {
          push(4, chunk.start, cEnd, 'Caption', `{\\an5\\pos(${cx},${capY})\\fs${fit.size}\\fad(60,60)}${fit.lines.join('\\N')}`);
          continue;
        }
        // word mode: one event per spoken word with that word highlighted gold and slightly larger
        const breaks = lineBreakIndices(fit.lines);
        chunk.words.forEach((w, i) => {
          const s = i === 0 ? chunk.start : w.start;
          const e = i === chunk.words.length - 1 ? cEnd : chunk.words[i + 1].start;
          const body = words.map((ww, j) => {
            const sep = j === 0 ? '' : breaks.has(j) ? '\\N' : ' ';
            return j === i ? `${sep}{\\1c${tagColor(PALETTE.gold)}\\fscx108\\fscy108}${ww}{\\r}` : `${sep}${ww}`;
          }).join('');
          const intro = i === 0 ? '\\fscx88\\fscy88\\t(0,90,\\fscx100\\fscy100)' : '';
          push(4, s, e, 'Caption', `{\\an5\\pos(${cx},${capY})\\fs${fit.size}${intro}}${body.replace(/\{\\r\}/g, `{\\r\\fs${fit.size}}`)}`);
        });
      }
    }
  }

  ev.sort((a, b) => a.start - b.start || a.layer - b.layer);
  const header = [
    '[Script Info]',
    '; Generated by the Wagyu Empire director: all text in this video, burned in by ffmpeg ass filter',
    'ScriptType: v4.00+',
    `PlayResX: ${W}`,
    `PlayResY: ${H}`,
    'WrapStyle: 2',
    'ScaledBorderAndShadow: yes',
    'YCbCr Matrix: TV.709',
    '',
    '[V4+ Styles]',
    'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding',
    ...styles,
    '',
    '[Events]',
    'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text',
  ];
  return `${header.join('\n')}\n${ev.map((e) => e.line).join('\n')}\n`;
}

/** Group timed words into caption chunks: <= maxWords, <= maxChars, break after sentence punctuation. */
export function chunkWords(words, maxWords = 3, maxChars = 20) {
  const chunks = [];
  let cur = [];
  const flush = () => { if (cur.length) chunks.push({ words: cur, start: cur[0].start, end: cur[cur.length - 1].end }); cur = []; };
  for (const w of words) {
    const len = cur.map((x) => x.word).join(' ').length + w.word.length + 1;
    if (cur.length && (cur.length >= maxWords || len > maxChars)) flush();
    cur.push(w);
    if (/[.!?;:]$/.test(w.word) || (/,$/.test(w.word) && cur.length >= 2)) flush();
  }
  flush();
  return chunks;
}

function lineBreakIndices(lines) {
  const set = new Set();
  let idx = 0;
  for (let i = 0; i < lines.length; i++) {
    if (i > 0) set.add(idx);
    idx += lines[i].split(' ').filter(Boolean).length;
  }
  return set;
}

function counterEvents(o, { push, cx, y, fps, k, safeW, H, L }) {
  const dur = o.end - o.start;
  const countDur = Math.min(2.5, Math.max(0.4, dur * 0.7));
  const decimals = o.decimals ?? 0;
  const compact = o.compact ?? Math.max(Math.abs(o.from), Math.abs(o.to)) >= 1e6;
  const fmt = (v) => `${o.prefix ?? ''}${compact ? formatCompact(v) : formatFull(v, decimals)}${o.suffix ?? ''}`;
  const finalText = assEscape(fmt(o.to));
  const size = Math.min(170 * k, (safeW / Math.max(1, textWidth(finalText, 1, FONTS.punch))) * 0.95);
  const fs = `\\fs${Math.round(size)}`;
  const step = 1 / Math.min(fps, 30);
  let prev = null;
  let segStart = o.start;
  const tEnd = o.start + countDur;
  for (let t = o.start; t < tEnd; t += step) {
    const v = o.from + (o.to - o.from) * EASE.outCubic(clamp01((t - o.start) / countDur));
    const txt = assEscape(fmt(v));
    if (prev !== null && txt !== prev) { push(6, segStart, t, 'Counter', `{\\an5\\pos(${cx},${y})${fs}}${prev}`); segStart = t; }
    prev = txt;
  }
  if (prev !== null && prev !== finalText) push(6, segStart, tEnd, 'Counter', `{\\an5\\pos(${cx},${y})${fs}}${prev}`);
  // landing: final value pops
  push(6, prev !== null && prev !== finalText ? tEnd : segStart, o.end, 'Counter', `{\\an5\\pos(${cx},${y})${fs}\\t(0,90,\\fscx115\\fscy115)\\t(90,200,\\fscx100\\fscy100)\\fad(0,150)}${finalText}`);
  if (o.label) push(6, o.start, o.end, 'CounterLabel', `{\\an5\\pos(${cx},${Math.round(y + size * 0.62 + 30 * k)})\\fad(120,150)}${assEscape(o.label)}`);
  void H; void L;
}
