// Stub render engine: same API as MARKETING_FRAME section 4.1, but only flat colours, a ground band and moving
// rectangles. Lets the director chain run end to end before PV1's engine lands. Also the reference for the
// HUD convention the director emits (see timeline.mjs header).
import { REQUIRED_VOCAB } from './vocab.mjs';

const SKY = { dawn: [0xf2, 0xb8, 0x8f], day: [0x9c, 0xd3, 0xf0], sunset: [0xe0, 0x7a, 0x4f], night: [0x1d, 0x2a, 0x4a] };
const GROUND = {
  ranch_small: [0x6a, 0x99, 0x4e], ranch_big: [0x5c, 0x8f, 0x45], barn_interior: [0x8b, 0x5e, 0x3c], auction_hall: [0x7a, 0x4a, 0x3a],
  town: [0x9a, 0x92, 0x88], butchery_shop: [0xd8, 0xd0, 0xc4], lab: [0xc8, 0xd8, 0xe0], title_card: [0xf5, 0xee, 0xdc],
};
const COAT = { black: [0x26, 0x22, 0x20], brown: [0x7b, 0x4a, 0x2b], red: [0xa0, 0x3a, 0x28], white: [0xee, 0xea, 0xe2], silver: [0xb8, 0xbe, 0xc6], gold: [0xd4, 0xa5, 0x37] };
const TYPE_COL = { rancher: [0xc8, 0x37, 0x2d], judge: [0x2b, 0x41, 0x62], chef: [0xff, 0xff, 0xff], crowd: [0x55, 0x55, 0x70], truck: [0x2b, 0x41, 0x62], crate: [0xa0, 0x78, 0x48], trophy: [0xd4, 0xa5, 0x37], signboard: [0xf5, 0xee, 0xdc] };
const FX_COL = { confetti: [0xd4, 0xa5, 0x37], coins: [0xf0, 0xc0, 0x30], hearts: [0xe0, 0x50, 0x70], sparkles: [0xff, 0xff, 0xd0], dust: [0xb0, 0xa0, 0x80] };
const hexRgb = (h) => { const n = parseInt(String(h).replace('#', ''), 16); return [(n >> 16) & 255, (n >> 8) & 255, n & 255]; };

export function describe() {
  const anchors = { center: [0, 0], pen: [-5, 3], gate: [7, 5], barn: [-8, -6], stage: [0, -4] };
  return {
    ...structuredClone(REQUIRED_VOCAB),
    scenes: REQUIRED_VOCAB.scenes.map((id) => ({ id, bounds: { minX: -12, maxX: 12, minZ: -12, maxZ: 12 }, anchors })),
    stub: true,
  };
}

export function createEngine({ width, height, ssaa = 1, seed = 1 } = {}) {
  void ssaa; void seed;
  const W = width;
  const H = height;
  const buf = new Uint8Array(W * H * 4);
  const px = new Uint32Array(buf.buffer);
  let bg = new Uint32Array(W * H);
  let cast = [];
  const pack = (r, g, b) => (255 << 24) | (b << 16) | (g << 8) | r; // little-endian RGBA

  function blend(i, r, g, b, a) {
    if (a >= 1) { px[i] = pack(r, g, b); return; }
    const o = i * 4;
    buf[o] = buf[o] + (r - buf[o]) * a;
    buf[o + 1] = buf[o + 1] + (g - buf[o + 1]) * a;
    buf[o + 2] = buf[o + 2] + (b - buf[o + 2]) * a;
    buf[o + 3] = 255;
  }
  function rect(x0, y0, x1, y1, [r, g, b], a = 1) {
    const ax = Math.max(0, Math.round(x0)); const bx = Math.min(W, Math.round(x1));
    const ay = Math.max(0, Math.round(y0)); const by = Math.min(H, Math.round(y1));
    for (let y = ay; y < by; y++) for (let x = ax; x < bx; x++) blend(y * W + x, r, g, b, a);
  }
  function disc(cx, cy, rad, col, a = 1, inner = 0) {
    const r2 = rad * rad; const i2 = inner * inner;
    for (let y = Math.max(0, Math.floor(cy - rad)); y < Math.min(H, Math.ceil(cy + rad)); y++) {
      for (let x = Math.max(0, Math.floor(cx - rad)); x < Math.min(W, Math.ceil(cx + rad)); x++) {
        const d = (x - cx) ** 2 + (y - cy) ** 2;
        if (d <= r2 && d >= i2) blend(y * W + x, col[0], col[1], col[2], a);
      }
    }
  }

  return {
    describe,
    setScene({ scene, time }) {
      const sky = SKY[time] ?? SKY.day;
      const gr = GROUND[scene] ?? GROUND.ranch_small;
      const horizon = Math.round(H * 0.42);
      bg = new Uint32Array(W * H);
      for (let y = 0; y < H; y++) {
        const k = y < horizon ? y / horizon : (y - horizon) / (H - horizon);
        const c = y < horizon ? sky.map((v) => Math.round(v * (0.85 + 0.15 * k))) : gr.map((v) => Math.round(v * (1.0 - 0.25 * k)));
        bg.fill(pack(c[0], c[1], c[2]), y * W, (y + 1) * W);
      }
    },
    setActors(actors) { cast = actors.map((a) => ({ ...a })); },
    /** Optional API used by the director for signboard labels: world point -> [sx, sy] in 0..1 (or null). */
    project([x, y, z], camera = {}, t = 0) {
      const pr = camXform(camera, t);
      const [sx, sy] = pr(x, z);
      return [sx / W, (sy - y * H * 0.03 * pr.zoom) / H];
    },
    frame({ t, camera = {}, actors = {}, fx = [], hud = [] }) {
      px.set(bg);
      const project = camXform(camera, t);
      const zoom = project.zoom;
      // sun / moon disc drifts with t (ambient motion)
      disc(W * (0.15 + 0.02 * Math.sin(t * 0.3)), H * 0.12, W * 0.05, [0xff, 0xf0, 0xc0], 0.8);
      const order = cast.slice().sort((a, b) => (actors[a.id]?.z ?? 0) - (actors[b.id]?.z ?? 0));
      for (const a of order) {
        const s = actors[a.id];
        if (!s || s.visible === false) continue;
        const [sx, sy] = project(s.x, s.z);
        const size = (a.size ?? 1) * (s.scale ?? 1) * zoom;
        const bob = ['walk', 'run', 'happy', 'cheer'].includes(s.action) ? Math.abs(Math.sin(s.actionT * 8)) * H * 0.01 : 0;
        const col = a.type === 'cow' ? (COAT[a.coat] ?? COAT.black) : (TYPE_COL[a.type] ?? [0x80, 0x80, 0x80]);
        let w = W * 0.1 * size; let h = H * 0.05 * size;
        if (['rancher', 'judge', 'chef'].includes(a.type)) { w = W * 0.045 * size; h = H * 0.08 * size; }
        if (a.type === 'truck') { w = W * 0.22 * zoom; h = H * 0.07 * zoom; }
        if (a.type === 'crowd') { w = W * 0.5 * zoom; h = H * 0.06 * zoom; }
        if (a.type === 'signboard') { w = W * 0.2 * zoom; h = H * 0.06 * zoom; rect(sx - W * 0.006, sy - h * 0.6, sx + W * 0.006, sy, [0x6b, 0x4a, 0x2b]); }
        rect(sx - w / 2 + 3, sy - 2, sx + w / 2 + 3, sy + 4, [0, 0, 0], 0.25); // shadow
        const lift = a.type === 'signboard' ? h * 0.5 : 0;
        rect(sx - w / 2, sy - h - bob - lift, sx + w / 2, sy - bob - lift, col);
        if (a.type !== 'signboard') {
          // heading marker: a small head block on the facing side
          const dir = Math.sin((s.heading * Math.PI) / 180) >= 0 ? 1 : -1;
          rect(sx + (dir * w) / 2 - (dir > 0 ? 0 : w * 0.25), sy - h * 1.15 - bob, sx + (dir * w) / 2 + (dir > 0 ? w * 0.25 : 0), sy - h * 0.55 - bob, col.map((v) => Math.min(255, v + 30)));
        }
        if (a.stars >= 5) disc(sx, sy - h * 1.4 - bob, W * 0.012, [0xff, 0xd7, 0x40], 0.9);
      }
      for (const f of fx) {
        const pos = typeof f.at === 'string' ? actors[f.at] : { x: f.at[0], z: f.at[2] ?? f.at[1] };
        if (!pos) continue;
        const [sx, sy] = project(pos.x, pos.z);
        const col = FX_COL[f.kind] ?? [255, 255, 255];
        for (let k = 0; k < 14; k++) {
          const ang = (k / 14) * Math.PI * 2 + f.seed;
          const d = f.age * W * 0.12;
          disc(sx + Math.cos(ang) * d, sy - H * 0.06 - Math.sin(ang) * d * 0.7 + f.age * f.age * H * 0.05, W * 0.008, col, Math.max(0, 1 - f.age / f.dur));
        }
      }
      for (const hd of hud) {
        const col = hexRgb(hd.color ?? '#ffffff');
        const a = hd.alpha ?? 1;
        if (hd.kind === 'circle') disc(hd.x * W, hd.y * H, hd.r * W, col, a);
        else if (hd.kind === 'ring') disc(hd.x * W, hd.y * H, hd.r * W, col, a, (hd.r - (hd.w ?? 0.02)) * W);
        else rect(hd.x * W, hd.y * H, (hd.x + hd.w) * W, (hd.y + hd.h) * H, col, a);
      }
      return buf;
    },
  };

  /** Camera transform for the stub: a tilted top-down orthographic view. Returns project(x, z) -> [px, py]. */
  function camXform(camera, t) {
    const p = camera.progress ?? 0;
    const I = camera.intensity ?? 0.5;
    let zoom = 1; let panX = 0; let shakeX = 0; let shakeY = 0; let lift = 0;
    switch (camera.move) {
      case 'push_in': zoom = 1 + 0.6 * I * p; break;
      case 'pull_out': zoom = 1 + 0.6 * I * (1 - p); break;
      case 'pan_left': panX = 0.25 * I * p; break;
      case 'pan_right': panX = -0.25 * I * p; break;
      case 'crane_up': lift = 0.12 * I * p; break;
      case 'shake': shakeX = Math.sin(t * 61) * 0.012 * I; shakeY = Math.cos(t * 47) * 0.01 * I; break;
      case 'orbit': panX = Math.sin(p * Math.PI) * 0.1 * I; break;
      default: break;
    }
    const fn = (x, z) => [W * (0.5 + panX + shakeX + (x / 26) * zoom), H * (0.6 + lift + shakeY + (z / 26) * 0.35 * zoom)];
    fn.zoom = zoom;
    return fn;
  }
}
