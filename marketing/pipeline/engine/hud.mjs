// Screen-space HUD shapes drawn on the final RGBA output with analytic anti-aliasing (signed distances).
// Coordinates are 0..1 of the frame: x, w as fractions of the WIDTH, y, h as fractions of the HEIGHT;
// radii r (and ring thickness `thick`) as fractions of the WIDTH so circles stay round.
//   rect      { x, y, w, h }                       top-left + size
//   roundRect { x, y, w, h, r }                    r = corner radius
//   circle    { x, y, r }                          x, y = centre
//   ring      { x, y, r, thick=0.012, value=1 }    value < 1 draws a clockwise arc from 12 o'clock
//   bar       { x, y, w, h, value=1, bg='#1F1B18', bgAlpha=0.55 }  rounded track + fill (progress bars)
// color: palette name | '#RRGGBB' | [r,g,b]; alpha 0..1 (default 1).
import { srgb, clamp } from './core.mjs';

export const HUD_KINDS = ['rect', 'roundRect', 'circle', 'ring', 'bar'];

function fill(out, W, H, x0, y0, x1, y1, cov, rgb, alpha) {
  const ix0 = clamp(Math.floor(x0) - 1, 0, W - 1), ix1 = clamp(Math.ceil(x1) + 1, 0, W - 1);
  const iy0 = clamp(Math.floor(y0) - 1, 0, H - 1), iy1 = clamp(Math.ceil(y1) + 1, 0, H - 1);
  const [r, g, b] = rgb;
  for (let y = iy0; y <= iy1; y++) {
    let o = (y * W + ix0) * 4;
    for (let x = ix0; x <= ix1; x++, o += 4) {
      const c = cov(x + 0.5, y + 0.5);
      if (c <= 0) continue;
      const a = (c > 1 ? 1 : c) * alpha;
      out[o] += (r - out[o]) * a; out[o + 1] += (g - out[o + 1]) * a; out[o + 2] += (b - out[o + 2]) * a;
    }
  }
}
const sdRound = (px, py, cx, cy, hw, hh, r) => {
  const qx = Math.abs(px - cx) - hw + r, qy = Math.abs(py - cy) - hh + r;
  return Math.hypot(Math.max(qx, 0), Math.max(qy, 0)) + Math.min(Math.max(qx, qy), 0) - r;
};

export function drawHud(out, W, H, list) {
  if (!Array.isArray(list)) return;
  for (const s of list) {
    if (!s || typeof s !== 'object') continue;
    const alpha = clamp(s.alpha ?? 1, 0, 1);
    if (alpha <= 0) continue;
    const rgb = srgb(s.color ?? '#F5EEDC');
    const x = (s.x ?? 0) * W, y = (s.y ?? 0) * H, w = (s.w ?? 0) * W, h = (s.h ?? 0) * H, r = (s.r ?? 0) * W;
    switch (s.kind) {
      case 'rect':
        fill(out, W, H, x, y, x + w, y + h, (px, py) => Math.min(px - x + 0.5, x + w - px + 0.5, py - y + 0.5, y + h - py + 0.5), rgb, alpha); break;
      case 'roundRect': {
        const rr = Math.min(r, w / 2, h / 2);
        fill(out, W, H, x, y, x + w, y + h, (px, py) => 0.5 - sdRound(px, py, x + w / 2, y + h / 2, w / 2, h / 2, rr), rgb, alpha); break;
      }
      case 'circle':
        fill(out, W, H, x - r, y - r, x + r, y + r, (px, py) => 0.5 - (Math.hypot(px - x, py - y) - r), rgb, alpha); break;
      case 'ring': {
        const th = Math.max(1, (s.thick ?? 0.012) * W) / 2, v = clamp(s.value ?? 1, 0, 1);
        fill(out, W, H, x - r - th, y - r - th, x + r + th, y + r + th, (px, py) => {
          let c = 0.5 - (Math.abs(Math.hypot(px - x, py - y) - r) - th);
          if (v < 1) { let ang = Math.atan2(px - x, -(py - y)); if (ang < 0) ang += Math.PI * 2; if (ang > v * Math.PI * 2) c = 0; }
          return c;
        }, rgb, alpha);
        break;
      }
      case 'bar': {
        const v = clamp(s.value ?? 1, 0, 1), rr = Math.min(h / 2, r || h / 2);
        const bg = srgb(s.bg ?? '#1F1B18'), bga = clamp(s.bgAlpha ?? 0.55, 0, 1) * alpha;
        fill(out, W, H, x, y, x + w, y + h, (px, py) => 0.5 - sdRound(px, py, x + w / 2, y + h / 2, w / 2, h / 2, rr), bg, bga);
        const ins = Math.max(1, h * 0.14), fw = (w - ins * 2) * v;
        if (fw > 0.5) {
          const fx0 = x + ins, fy0 = y + ins, fh = h - ins * 2, fr = Math.min(fh / 2, fw / 2, rr);
          fill(out, W, H, fx0, fy0, fx0 + fw, fy0 + fh, (px, py) => 0.5 - sdRound(px, py, fx0 + fw / 2, fy0 + fh / 2, fw / 2, fh / 2, fr), rgb, alpha);
        }
        break;
      }
    }
  }
}
