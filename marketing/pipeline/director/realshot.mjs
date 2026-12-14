// Real game footage shots (PF): a still screenshot from Roblox Studio (design/studio/shots/*.jpg) shown in a panel
// with a slow push-in or pan, an optional highlight box, and the label "Real game footage, in development"
// instead of the animation disclosure. The image is decoded once by ffmpeg (crop applied, so editor chrome such as
// the Studio title bar with local paths never reaches the video); every frame is then composed in JS.
//
// Storyboard shot:  { "dur": 3, "real": { "image": "design/studio/shots/x.jpg", "crop": [x, y, w, h],
//                     "fit": "fill"|"width", "move": "static"|"push_in"|"pan_left"|"pan_right", "intensity": 0.5,
//                     "focus": [x, y], "highlight": [x, y, w, h], "caption": "text" }, "narration": "...", ... }
// crop / focus / highlight are fractions of the image (crop) or of the cropped image (focus, highlight).
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { requireFfmpeg } from './ffmpeg.mjs';
import { DirectorError, MARKETING_DIR, clamp, clamp01, EASE } from './util.mjs';

export const PROJECT_DIR = path.resolve(MARKETING_DIR, '..');
export const REAL_MOVES = ['static', 'push_in', 'pan_left', 'pan_right'];
export const REAL_FITS = ['fill', 'width'];
/** Panel occupied by the screenshot (fractions of the frame height), between the top text band and captions. */
export const PANEL = { vertical: { y0: 0.235, y1: 0.635 }, wide: { y0: 0.1, y1: 0.8 } };

export function resolveImage(p) { return path.isAbsolute(p) ? p : path.resolve(PROJECT_DIR, p); }

function decode(file, vf, w, h) {
  const { bin } = requireFfmpeg();
  const r = spawnSync(bin, ['-hide_banner', '-loglevel', 'error', '-threads', '2', '-i', file, '-vf', vf, '-frames:v', '1', '-f', 'rawvideo', '-pix_fmt', 'rgba', 'pipe:1'],
    { maxBuffer: 256 * 1024 * 1024, windowsHide: true });
  if (r.status !== 0 || !r.stdout || r.stdout.length < w * h * 4) throw new DirectorError(`could not decode ${file}: ${(r.stderr || '').toString().trim().slice(-300)}`);
  return new Uint8Array(r.stdout.buffer, r.stdout.byteOffset, w * h * 4);
}

function probeSize(file) {
  const { probe } = requireFfmpeg();
  const r = spawnSync(probe, ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=width,height', '-of', 'csv=p=0', file], { encoding: 'utf8', windowsHide: true });
  const m = /(\d+),(\d+)/.exec(r.stdout || '');
  if (!m) throw new DirectorError(`could not read the size of ${file}`);
  return [Number(m[1]), Number(m[2])];
}

const cache = new Map();
/** Decode (cached per image + crop + frame size): the cropped image at native size and a blurred backdrop. */
export function loadReal(spec, W, H) {
  const file = resolveImage(spec.image);
  const key = `${file}|${(spec.crop ?? []).join(',')}|${W}x${H}`;
  if (cache.has(key)) return cache.get(key);
  if (!fs.existsSync(file)) throw new DirectorError(`real shot image not found: ${spec.image}`);
  const [sw, sh] = probeSize(file);
  const [cx, cy, cw, ch] = spec.crop ?? [0, 0, 1, 1];
  const px = Math.round(cx * sw); const py = Math.round(cy * sh);
  const pw = Math.max(16, Math.round(cw * sw)) & ~1; const ph = Math.max(16, Math.round(ch * sh)) & ~1;
  const crop = `crop=${pw}:${ph}:${px}:${py}`;
  const img = { w: pw, h: ph, data: decode(file, crop, pw, ph) };
  const bg = decode(file, `${crop},scale=${W}:${H}:force_original_aspect_ratio=increase,crop=${W}:${H},boxblur=24:2,eq=brightness=-0.32:saturation=0.7`, W, H);
  const out = { img, bg };
  cache.set(key, out);
  return out;
}

/** Where the panel, the source window and the highlight are at shot progress p (0..1). All in output pixels. */
export function realGeometry(spec, img, W, H, p) {
  const P = spec._panel ?? (H > W ? PANEL.vertical : PANEL.wide);
  let py0 = P.y0 * H; let py1 = P.y1 * H;
  const fitW = (spec.fit ?? 'fill') === 'width';
  let sc = fitW ? W / img.w : Math.max(W / img.w, (py1 - py0) / img.h);
  if (fitW) { const hh = img.h * sc; const c = (py0 + py1) / 2; py0 = c - hh / 2; py1 = c + hh / 2; }
  const I = clamp(spec.intensity ?? 0.5, 0, 1);
  const move = spec.move ?? 'push_in';
  const e = EASE.inOutSine(clamp01(p));
  if (move === 'push_in') sc *= 1 + 0.22 * I * e;
  const hl = spec.highlight;
  const focus = spec.focus ?? (hl ? [hl[0] + hl[2] / 2, hl[1] + hl[3] / 2] : [0.5, 0.5]);
  const winW = W / sc; const winH = (py1 - py0) / sc;
  let fx = focus[0] * img.w; const fy = focus[1] * img.h;
  if (move === 'pan_left' || move === 'pan_right') {
    const span = Math.max(0, img.w - winW);
    const k = move === 'pan_right' ? e : 1 - e;
    fx = winW / 2 + span * (0.5 + (k - 0.5) * I * 1.6);
  }
  const sx0 = clamp(fx - winW / 2, 0, Math.max(0, img.w - winW));
  const sy0 = clamp(fy - winH / 2, 0, Math.max(0, img.h - winH));
  const toScreen = (ix, iy) => [(ix - sx0) * sc, py0 + (iy - sy0) * sc];
  let hlRect = null;
  if (hl) {
    const [ax, ay] = toScreen(hl[0] * img.w, hl[1] * img.h);
    const [bx, by] = toScreen((hl[0] + hl[2]) * img.w, (hl[1] + hl[3]) * img.h);
    hlRect = { x0: ax, y0: ay, x1: bx, y1: by };
  }
  return { py0, py1, sc, sx0, sy0, hl: hlRect };
}

/** Compose one RGBA frame for a real shot. */
export function realFrame(spec, W, H, p, t) {
  const { img, bg } = loadReal(spec, W, H);
  const out = new Uint8Array(bg);
  const g = realGeometry(spec, img, W, H, p);
  const y0 = Math.max(0, Math.floor(g.py0)); const y1 = Math.min(H, Math.ceil(g.py1));
  const src = img.data; const iw = img.w; const ih = img.h;
  const pulse = 0.75 + 0.25 * Math.sin(t * 5);
  for (let y = y0; y < y1; y++) {
    const sy = g.sy0 + (y + 0.5 - g.py0) / g.sc - 0.5;
    const yA = clamp(Math.floor(sy), 0, ih - 1); const yB = Math.min(ih - 1, yA + 1); const fyy = clamp01(sy - yA);
    for (let x = 0; x < W; x++) {
      const sx = g.sx0 + (x + 0.5) / g.sc - 0.5;
      const xA = clamp(Math.floor(sx), 0, iw - 1); const xB = Math.min(iw - 1, xA + 1); const fxx = clamp01(sx - xA);
      const a = (yA * iw + xA) * 4; const b = (yA * iw + xB) * 4; const c = (yB * iw + xA) * 4; const d = (yB * iw + xB) * 4;
      const o = (y * W + x) * 4;
      let dim = 1;
      if (g.hl && (x < g.hl.x0 || x > g.hl.x1 || y < g.hl.y0 || y > g.hl.y1)) dim = 0.62;
      for (let ch = 0; ch < 3; ch++) {
        const top = src[a + ch] + (src[b + ch] - src[a + ch]) * fxx;
        const bot = src[c + ch] + (src[d + ch] - src[c + ch]) * fxx;
        out[o + ch] = (top + (bot - top) * fyy) * dim;
      }
      out[o + 3] = 255;
    }
  }
  // thin washi frame lines above and below the panel
  for (const yy of [y0 - 4, y1]) for (let y = Math.max(0, yy); y < Math.min(H, yy + 4); y++) for (let x = 0; x < W; x++) { const o = (y * W + x) * 4; out[o] = 245; out[o + 1] = 238; out[o + 2] = 220; }
  if (g.hl) {
    // gold highlight outline, gently pulsing
    const th = Math.max(3, Math.round(W / 160));
    const draw = (x0, yA, x1, yB) => {
      for (let y = Math.max(0, Math.round(yA)); y < Math.min(H, Math.round(yB)); y++) for (let x = Math.max(0, Math.round(x0)); x < Math.min(W, Math.round(x1)); x++) {
        const o = (y * W + x) * 4; out[o] += (212 - out[o]) * pulse; out[o + 1] += (165 - out[o + 1]) * pulse; out[o + 2] += (55 - out[o + 2]) * pulse;
      }
    };
    const { x0, y0: hy0, x1, y1: hy1 } = g.hl;
    draw(x0 - th, hy0 - th, x1 + th, hy0); draw(x0 - th, hy1, x1 + th, hy1 + th); draw(x0 - th, hy0, x0, hy1); draw(x1, hy0, x1 + th, hy1);
  }
  return out;
}

/** Normalized subject box of a real shot (the highlight, else null) at progress p. */
export function realSubjectBox(spec, W, H, p) {
  const { img } = loadReal(spec, W, H);
  const g = realGeometry(spec, img, W, H, p);
  // without a highlight the whole screenshot panel is the subject: text stays off the real footage
  if (!spec.highlight) return { x0: 0, y0: g.py0 / H, x1: 1, y1: g.py1 / H };
  return { x0: g.hl.x0 / W, y0: g.hl.y0 / H, x1: g.hl.x1 / W, y1: g.hl.y1 / H };
}
