// Scenes (static geometry, anchors, bounds, default framing) and times of day.
// World: 1 unit = 1 m, ground y = 0, default camera looks from +z toward -z, so set dressing sits at -z and
// at the sides, and the stage (bounds) stays open toward the camera.
import { lin, rng, vnoise, hash, norm3, mul3, DEG } from './core.mjs';

const C = (h) => lin(h);
const WOOD = C('#8A5A3B'), WOOD_D = C('#5A3B28'), WOOD_L = C('#B07D52'), STRAW = C('#E2C47E'), STRAW_D = C('#B8963F');
const VERM = C('#C8372D'), VERM_D = C('#8E2620'), GOLD = C('#D4A537'), INDIGO = C('#2B4162'), WASHI = C('#F5EEDC');
const SUMI = C('#2A2420'), STONE = C('#A8A39A'), STONE_D = C('#7E7A73'), PLASTER = C('#EDE6D6'), ROOF = C('#4A5363');
const PINE = C('#2F5D3A'), PINE_L = C('#3D7247'), TRUNK = C('#6B4A33'), SAKURA = [C('#F4B6C8'), C('#EFA0B7'), C('#F8CCD8')];
const WHITE = C('#F7F4EE'), METAL = C('#B8C2C9'), METAL_D = C('#87939C'), DIRT = C('#B08D62'), WATER = C('#5FA3C8');

// ---- times of day ------------------------------------------------------------------------------------------
export const TIMES = {
  dawn: {
    sun: norm3([-0.9, 0.34, 0.5]), sunCol: mul3(C('#FFC9A0'), 2.0), sky: mul3(C('#C2B2D8'), 0.62), ground: mul3(C('#8A6A58'), 0.42),
    zenith: C('#5F7EC0'), horizon: C('#F8CBAA'), below: C('#C9B79A'), band: mul3(C('#FFB07A'), 0.22),
    discDir: norm3([-0.55, 0.07, -1]), discColor: [2.4, 1.85, 1.3], discCos: Math.cos(2.0 * DEG), glowColor: [1.0, 0.62, 0.42], glowAmount: 0.7,
    fog: C('#EBC9B8'), fogStart: 38, fogEnd: 300, fogMax: 0.8, cloud: C('#FBE3D6'), cloudShade: C('#C9A3B8'), night: false, windows: C('#FFD7A8'),
  },
  day: {
    sun: norm3([-0.45, 0.86, 0.55]), sunCol: mul3(C('#FFF4DE'), 2.05), sky: mul3(C('#A9C4E2'), 0.74), ground: mul3(C('#8E8466'), 0.45),
    zenith: C('#3F7FD0'), horizon: C('#CFE5F2'), below: C('#BFD3AE'), band: [0.05, 0.05, 0.04],
    discDir: norm3([-0.3, 0.75, 0.6]), discColor: [3, 2.9, 2.6], discCos: Math.cos(1.6 * DEG), glowColor: [1.0, 0.96, 0.85], glowAmount: 0.3,
    fog: C('#CCDDEA'), fogStart: 45, fogEnd: 340, fogMax: 0.72, cloud: C('#FFFFFF'), cloudShade: C('#B9C9DC'), night: false, windows: C('#D9EEFF'),
  },
  sunset: {
    sun: norm3([0.95, 0.27, 0.35]), sunCol: mul3(C('#FFA868'), 2.05), sky: mul3(C('#B693B8'), 0.58), ground: mul3(C('#7A5040'), 0.42),
    zenith: C('#3E4C90'), horizon: C('#FF9C5E'), below: C('#B78A70'), band: mul3(C('#FF6A3A'), 0.28),
    discDir: norm3([0.6, 0.06, -1]), discColor: [2.6, 1.55, 0.75], discCos: Math.cos(2.4 * DEG), glowColor: [1.0, 0.52, 0.26], glowAmount: 0.9,
    fog: C('#E8A283'), fogStart: 38, fogEnd: 300, fogMax: 0.8, cloud: C('#FFC6A0'), cloudShade: C('#A86A88'), night: false, windows: C('#FFB070'),
  },
  night: {
    sun: norm3([-0.35, 0.8, 0.5]), sunCol: mul3(C('#A9BCEB'), 0.62), sky: mul3(C('#41558C'), 0.62), ground: mul3(C('#2C2C44'), 0.42),
    zenith: C('#0B1333'), horizon: C('#2E4374'), below: C('#1C2238'), band: [0.02, 0.03, 0.06],
    discDir: norm3([-0.32, 0.3, -1]), discColor: [1.7, 1.7, 1.55], discCos: Math.cos(2.3 * DEG), glowColor: [0.45, 0.55, 0.85], glowAmount: 0.3,
    fog: C('#1E2A4C'), fogStart: 30, fogEnd: 240, fogMax: 0.82, cloud: C('#5A6A96'), cloudShade: C('#2A3258'), night: true, windows: C('#FFC66E'),
  },
};
export const TIME_NAMES = Object.keys(TIMES);

/** Interior lighting derived from the time (key light from front-left above, warm bounce). */
function interiorLight(T) {
  const n = T.night;
  return {
    sun: norm3([-0.42, 0.88, 0.5]), sunCol: mul3(C(n ? '#FFD9A8' : '#FFF0D8'), n ? 1.2 : 1.3),
    sky: mul3(C(n ? '#B09A88' : '#C8C0B4'), 0.72), ground: mul3(C('#7A6248'), 0.5),
  };
}

// ---- shared set dressing ------------------------------------------------------------------------------------
function groundGrid(B, ctx, base, alt, extent = 260, fine = 2, noiseScale = 0.09, isStone = false) {
  const xs = [];
  for (let v = 0; v <= 18; v += fine) xs.push(v);
  for (let v = 24; v < extent; v = Math.round(v * 1.45)) xs.push(v);
  xs.push(extent);
  const coords = [...xs.slice(1).map((v) => -v).reverse(), ...xs];
  const seed = ctx.seed;
  const colAt = (x, z) => {
    let n = vnoise(x * noiseScale, z * noiseScale, seed) * 0.65 + vnoise(x * 0.37, z * 0.37, seed + 7) * 0.35;
    if (isStone) n = n * 0.5 + hash(Math.floor(x / 1.5), Math.floor(z / 1.5), seed) * 0.5;
    return [base[0] + (alt[0] - base[0]) * n, base[1] + (alt[1] - base[1]) * n, base[2] + (alt[2] - base[2]) * n];
  };
  const ao = B.ao; B.ao = false; B.cast = false;
  for (let i = 0; i + 1 < coords.length; i++) for (let j = 0; j + 1 < coords.length; j++) {
    const x0 = coords[i], x1 = coords[i + 1], z0 = coords[j], z1 = coords[j + 1];
    const c00 = colAt(x0, z0), c10 = colAt(x1, z0), c01 = colAt(x0, z1), c11 = colAt(x1, z1);
    B.tri(x0, 0, z0, x0, 0, z1, x1, 0, z1, c00, c01, c11);
    B.tri(x0, 0, z0, x1, 0, z1, x1, 0, z0, c00, c11, c10);
  }
  B.ao = ao; B.cast = true;
}

/** Flat strip on the ground (paths, rugs), polyline of [x,z], width w. */
function strip(B, pts, w, col, y = 0.025) {
  const ao = B.ao; B.ao = false;
  for (let i = 0; i + 1 < pts.length; i++) {
    const [ax, az] = pts[i], [bx, bz] = pts[i + 1];
    const dx = bx - ax, dz = bz - az, l = Math.hypot(dx, dz) || 1, nx = -dz / l * w / 2, nz = dx / l * w / 2;
    B.tri(ax - nx, y, az - nz, bx + nx, y, bz + nz, bx - nx, y, bz - nz, col);
    B.tri(ax - nx, y, az - nz, ax + nx, y, az + nz, bx + nx, y, bz + nz, col);
    B.cyl(bx, y - 0.02, bz, w / 2, 0.02, 8, col, col);
  }
  B.ao = ao;
}

function fence(B, x0, z0, x1, z1, col = WOOD_L, post = WOOD) {
  const dx = x1 - x0, dz = z1 - z0, len = Math.hypot(dx, dz), n = Math.max(1, Math.round(len / 2.4));
  B.push(); B.translate(x0, 0, z0); B.rotY(Math.atan2(dx, dz));
  for (let i = 0; i <= n; i++) B.boxb(0, 0, (i * len) / n, 0.22, 1.2, 0.22, post, WOOD_D);
  B.box(0, 0.55, len / 2, 0.1, 0.16, len, col);
  B.box(0, 0.95, len / 2, 0.1, 0.16, len, col);
  B.pop();
}
function fenceRect(B, x0, z0, x1, z1, gateSide = null) {
  const g = 1.6;
  if (gateSide === 'open') { /* pens stay open toward the camera so close-ups are never blocked */ } else if (gateSide === 'front') { const mx = (x0 + x1) / 2; fence(B, x0, z1, mx - g, z1); fence(B, mx + g, z1, x1, z1); } else fence(B, x0, z1, x1, z1);
  fence(B, x0, z0, x1, z0); fence(B, x0, z0, x0, z1); fence(B, x1, z0, x1, z1);
}

function pine(B, x, z, s = 1) {
  B.push(); B.translate(x, 0, z); B.scale(s);
  B.cyl(0, 0, 0, 0.28, 1.4, 6, TRUNK);
  B.cone(0, 1.1, 0, 1.9, 2.6, 7, PINE, 0.3);
  B.cone(0, 2.4, 0, 1.5, 2.3, 7, PINE_L, 0.7);
  B.cone(0, 3.6, 0, 1.05, 2.1, 7, PINE, 0.1);
  B.pop();
}
function sakura(B, ctx, x, z, s = 1) {
  const R = rng(Math.floor(x * 13 + z * 7) + ctx.seed);
  B.push(); B.translate(x, 0, z); B.scale(s);
  B.cyl(0, 0, 0, 0.32, 2.2, 7, TRUNK);
  B.push(); B.translate(0, 2.0, 0); B.rotZ(0.6); B.cyl(0, 0, 0, 0.18, 1.6, 6, TRUNK); B.pop();
  B.push(); B.translate(0, 2.0, 0); B.rotZ(-0.55); B.cyl(0, 0, 0, 0.18, 1.5, 6, TRUNK); B.pop();
  const blobs = [[0, 3.6, 0, 2.0], [-1.5, 3.1, 0.3, 1.4], [1.5, 3.2, -0.2, 1.5], [0.4, 4.4, 0.4, 1.3], [-0.7, 3.4, 1.2, 1.1], [0.8, 3.0, 1.0, 1.0]];
  for (const [bx, by, bz, r] of blobs) B.ico(bx, by, bz, r * (0.9 + R() * 0.2), r * 0.78, r * (0.9 + R() * 0.2), SAKURA[Math.floor(R() * 3)], 1);
  B.pop();
  ctx.petals.push({ x, z, r: 3.2 * s, h: 4.2 * s });
}
function stoneLantern(B, ctx, x, z, s = 1) {
  B.push(); B.translate(x, 0, z); B.scale(s);
  B.cyl(0, 0, 0, 0.45, 0.25, 6, STONE_D);
  B.cyl(0, 0.25, 0, 0.18, 1.0, 6, STONE);
  B.cyl(0, 1.25, 0, 0.38, 0.15, 6, STONE_D);
  const e = B.emit; B.emit = ctx.T.night ? 1.6 : 0.25;
  B.boxb(0, 1.4, 0, 0.42, 0.42, 0.42, C('#FFD58A'));
  B.emit = e;
  B.cone(0, 1.82, 0, 0.62, 0.42, 6, STONE_D, 0.5);
  B.ico(0, 2.3, 0, 0.1, 0.1, 0.1, STONE_D);
  B.pop();
  ctx.glows.push({ p: [x, 1.62 * s, z], r: 0.9 * s, col: [1.0, 0.7, 0.35], amt: 0.85, nightOnly: true });
}
function paperLantern(B, ctx, x, y, z, s = 1, col = VERM, always = false) {
  B.push(); B.translate(x, y, z); B.scale(s);
  const e = B.emit; B.emit = ctx.T.night || always ? 1.15 : 0.12;
  B.cast = false;
  B.frustum(0, -0.3, 0, 0.22, 0.3, 0.3, 8, col);
  B.frustum(0, 0, 0, 0.3, 0.22, 0.3, 8, col);
  B.emit = e;
  B.cyl(0, -0.38, 0, 0.18, 0.08, 8, SUMI); B.cyl(0, 0.3, 0, 0.18, 0.08, 8, SUMI);
  B.cast = true;
  B.pop();
  ctx.glows.push({ p: [x, y, z], r: 0.85 * s, col: [1.0, 0.55, 0.3], amt: always ? 0.65 : 0.8, nightOnly: !always });
}
function haybale(B, x, z, rot = 0, y = 0) {
  B.push(); B.translate(x, y, z); B.rotY(rot);
  B.boxb(0, 0, 0, 1.25, 0.62, 0.78, STRAW, C('#EBD291'));
  B.boxb(-0.3, -0.005, 0, 0.06, 0.635, 0.795, STRAW_D); B.boxb(0.3, -0.005, 0, 0.06, 0.635, 0.795, STRAW_D);
  B.pop();
}
function trough(B, x, z, rot = 0, water = true, len = 2.4) {
  B.push(); B.translate(x, 0, z); B.rotY(rot);
  B.boxb(0, 0, 0, len, 0.55, 0.8, WOOD, WOOD_L);
  if (water) { B.boxb(0, 0.5, 0, len - 0.2, 0.08, 0.6, WATER); }
  else B.boxb(0, 0.5, 0, len - 0.2, 0.1, 0.6, C('#C9A85A'));
  B.pop();
}
export function crateMesh(B, x, y, z, s = 1, rot = 0, band = VERM) {
  B.push(); B.translate(x, y, z); B.rotY(rot); B.scale(s);
  B.boxb(0, 0, 0, 0.8, 0.62, 0.8, WOOD_L, C('#C99A6A'));
  for (const sx of [-1, 1]) for (const sz of [-1, 1]) B.boxb(sx * 0.37, -0.005, sz * 0.37, 0.09, 0.635, 0.09, WOOD_D);
  B.boxb(0, 0.27, 0, 0.82, 0.1, 0.82, band);
  B.pop();
}
function grassTufts(B, ctx, n, x0, x1, z0, z1, avoid = () => false) {
  const R = rng(ctx.seed * 31 + 5);
  const g1 = C('#5E9445'), g2 = C('#7DB356'), fl = [C('#FFFFFF'), C('#F6D55C'), C('#F4A6C0')];
  const cast = B.cast; B.cast = false; B.detail = true;
  for (let i = 0; i < n; i++) {
    const x = x0 + R() * (x1 - x0), z = z0 + R() * (z1 - z0);
    if (avoid(x, z)) continue;
    B.cone(x, 0, z, 0.16 + R() * 0.1, 0.28 + R() * 0.25, 3, R() < 0.5 ? g1 : g2, R() * 6);
    if (R() < 0.22) { B.box(x + 0.1, 0.32, z, 0.12, 0.08, 0.12, fl[Math.floor(R() * 3)]); }
  }
  B.cast = cast; B.detail = false;
}
function mountains(B, ctx, T) {
  const R = rng(ctx.seed * 17 + 3);
  const save = [B.ao, B.cast, B.recv]; B.ao = false; B.cast = false; B.recv = false;
  const cols = T.night ? [C('#2C3A5E'), C('#34446A')] : [C('#5D7F88'), C('#6E8F8A'), C('#7F9A94')];
  for (let i = 0; i < 16; i++) {
    const a = (-80 + (i / 15) * 160 + (R() - 0.5) * 8) * DEG;
    const dist = 150 + R() * 70, h = 26 + R() * 34, r = 32 + R() * 26;
    B.cone(Math.sin(a) * dist, -2, -Math.cos(a) * dist, r, h, 7, cols[i % cols.length], R() * 3);
  }
  // one tall snow-capped peak, a little left of centre
  B.cone(-55, -2, -230, 70, 78, 9, T.night ? C('#30406A') : C('#6A8796'), 0.2);
  B.push(); B.translate(-55, 0, -230);
  B.cone(0, 54.5, 0, 21.4, 21.5, 9, T.night ? C('#8C9CC4') : WHITE, 0.2);
  B.pop();
  [B.ao, B.cast, B.recv] = save;
}

function barn(B, ctx, x, z, w, d, h, opts = {}) {
  const wall = opts.wall ?? C('#A8432F'), roof = opts.roof ?? C('#5A4A44'), trim = opts.trim ?? WHITE;
  const rh = w * 0.36;
  B.push(); B.translate(x, 0, z); B.rotY(opts.rot ?? 0);
  B.boxb(0, 0, 0, w, h, d, wall);
  B.push(); B.rotY(Math.PI / 2); B.wedge(0, h + rh / 2, 0, d, rh, w, wall); B.pop();
  const a = Math.atan2(rh, w / 2), sl = Math.hypot(rh, w / 2) + 0.7;
  for (const s of [-1, 1]) { B.push(); B.translate(s * w / 4, h + rh / 2, 0); B.rotZ(-s * a); B.box(0, 0.16, 0, sl, 0.26, d + 0.9, roof); B.pop(); }
  B.box(0, h + rh + 0.12, 0, 0.5, 0.3, d + 0.95, roof);
  // corner trims
  for (const sx of [-1, 1]) for (const sz of [-1, 1]) B.boxb(sx * (w / 2), 0, sz * (d / 2), 0.25, h, 0.25, trim);
  // big door with X braces
  const dw = Math.min(w * 0.42, 3.6), dh = Math.min(h * 0.72, 3.4), fz = d / 2 + 0.06;
  B.boxb(0, 0, fz, dw, dh, 0.12, opts.door ?? C('#8E3426'));
  B.boxb(0, dh - 0.12, fz + 0.05, dw + 0.2, 0.2, 0.06, trim); B.boxb(-dw / 2, 0, fz + 0.05, 0.18, dh, 0.06, trim); B.boxb(dw / 2, 0, fz + 0.05, 0.18, dh, 0.06, trim);
  B.boxb(0, 0, fz + 0.05, 0.12, dh, 0.06, trim);
  for (const s of [-1, 1]) { B.push(); B.translate(s * dw / 4, dh / 2, fz + 0.07); B.rotZ(Math.atan2(dh, dw / 2) * s); B.box(0, 0, 0, Math.hypot(dh, dw / 2) - 0.1, 0.14, 0.05, trim); B.pop(); }
  // loft window
  const e = B.emit; B.emit = ctx.T.night ? 1.1 : 0;
  B.box(0, h + rh * 0.35, fz - 0.02, 1.1, 1.0, 0.1, ctx.T.night ? ctx.T.windows : C('#3A2A22'));
  B.emit = e;
  B.box(0, h + rh * 0.35, fz + 0.02, 1.3, 0.14, 0.08, trim); B.box(0, h + rh * 0.35, fz + 0.02, 0.14, 1.2, 0.08, trim);
  B.pop();
}
function jpHouse(B, ctx, x, z, w, d, h, rot = 0) {
  B.push(); B.translate(x, 0, z); B.rotY(rot);
  B.boxb(0, 0, 0, w + 0.6, 0.5, d + 0.6, STONE_D);                    // stone base
  B.boxb(0, 0.5, 0, w, h, d, PLASTER);
  B.boxb(0, 0.5, d / 2 + 0.6, w + 0.4, 0.18, 1.2, WOOD);               // engawa porch
  for (let i = 0; i <= 4; i++) { const px = -w / 2 + (w * i) / 4; B.boxb(px, 0.5, d / 2 + 0.02, 0.22, h, 0.12, WOOD_D); }
  B.box(0, 0.5 + h * 0.55, d / 2 + 0.03, w, 0.16, 0.1, WOOD_D);
  const e = B.emit; B.emit = ctx.T.night ? 1.0 : 0.05;
  for (let i = 0; i < 4; i++) { const px = -w / 2 + (w * (i + 0.5)) / 4; B.box(px, 0.5 + h * 0.3, d / 2 + 0.01, w / 4 - 0.4, h * 0.42, 0.06, ctx.T.night ? ctx.T.windows : C('#F2EAD6')); }
  B.emit = e;
  const rh = d * 0.42;
  B.wedge(0, 0.5 + h + rh / 2, 0, w + 1.6, rh, d + 1.8, ROOF, ROOF);
  B.box(0, 0.5 + h + rh + 0.1, 0, w + 1.0, 0.25, 0.4, C('#363E4C'));
  B.pop();
}
function silo(B, x, z) {
  B.push(); B.translate(x, 0, z);
  B.cyl(0, 0, 0, 2.1, 9.5, 14, METAL);
  for (let y = 1.6; y < 9.4; y += 2.2) B.cyl(0, y, 0, 2.14, 0.18, 14, METAL_D);
  B.ico(0, 9.5, 0, 2.12, 1.5, 2.12, C('#C8372D'), 1);
  for (let y = 0.4; y < 9.2; y += 0.6) B.box(0, y, 2.2, 0.6, 0.07, 0.07, METAL_D);
  B.box(-0.3, 4.8, 2.2, 0.07, 9.6, 0.07, METAL_D); B.box(0.3, 4.8, 2.2, 0.07, 9.6, 0.07, METAL_D);
  B.pop();
}
function torii(B, x, z, s = 1, rot = 0) {
  B.push(); B.translate(x, 0, z); B.rotY(rot); B.scale(s);
  for (const sx of [-1, 1]) {
    B.cyl(sx * 2.2, 0, 0, 0.36, 0.55, 10, SUMI);
    B.cyl(sx * 2.2, 0.55, 0, 0.27, 4.9, 10, VERM);
  }
  B.box(0, 4.25, 0, 5.9, 0.34, 0.3, VERM);
  B.box(0, 4.85, 0, 0.32, 0.9, 0.26, VERM);
  B.box(0, 4.85, 0.16, 0.7, 0.9, 0.07, SUMI);
  B.box(0, 5.42, 0, 6.6, 0.36, 0.5, VERM);
  B.box(0, 5.7, 0, 7.0, 0.24, 0.62, SUMI);
  for (const sx of [-1, 1]) { B.push(); B.translate(sx * 3.55, 5.78, 0); B.rotZ(sx * 0.22); B.box(0, 0, 0, 0.8, 0.24, 0.62, SUMI); B.pop(); }
  B.pop();
}
function shopFront(B, ctx, x, z, w, rot, noren, sign) {
  const h1 = 3.0, h2 = 2.6, d = 5;
  B.push(); B.translate(x, 0, z); B.rotY(rot);
  B.boxb(0, 0, 0, w, h1, d, WOOD_D);
  const e = B.emit; B.emit = ctx.T.night ? 0.9 : 0;
  B.boxb(0, 0.05, d / 2 - 0.25, w - 1.0, h1 - 0.5, 0.5, ctx.T.night ? C('#FFB86A') : C('#2A1E18'));
  B.emit = e;
  B.boxb(0, h1, 0, w, h2, d - 0.6, PLASTER);
  for (let i = 0; i < 5; i++) B.box(-w / 2 + 0.7 + i * (w - 1.4) / 4, h1 + h2 / 2, d / 2 - 0.28, 0.12, h2, 0.08, WOOD_D);
  B.box(0, h1 + 0.1, d / 2 + 0.3, w + 0.6, 0.2, 1.4, ROOF);                       // small eave
  const rh = 1.6;
  B.wedge(0, h1 + h2 + rh / 2, -0.2, w + 0.8, rh, d + 0.6, ROOF, ROOF);
  // noren: three cloth strips
  for (let i = -1; i <= 1; i++) B.box(i * 0.62, h1 - 0.75, d / 2 + 0.08, 0.56, 1.0, 0.05, noren);
  B.box(0, h1 - 0.75, d / 2 + 0.12, 0.42, 0.42, 0.03, WASHI);
  // hanging sign board (kanban)
  B.box(0, h1 + h2 * 0.62, d / 2 - 0.15, w * 0.55, 0.7, 0.1, sign);
  B.box(0, h1 + h2 * 0.62, d / 2 - 0.1, w * 0.5, 0.55, 0.06, WASHI);
  B.pop();
  paperLantern(B, ctx, x + Math.cos(rot) * (w / 2 - 0.5) + Math.sin(rot) * (d / 2 + 0.4), h1 - 0.5, z + Math.cos(rot) * (d / 2 + 0.4) - Math.sin(rot) * (w / 2 - 0.5), 1.1, VERM, false);
}
function bench(B, x, z, w, rot = 0) {
  B.push(); B.translate(x, 0, z); B.rotY(rot);
  B.boxb(0, 0.42, 0, w, 0.12, 0.6, WOOD_L);
  for (const sx of [-1, 1]) B.boxb(sx * (w / 2 - 0.3), 0, 0, 0.14, 0.42, 0.5, WOOD_D);
  B.pop();
}
function room(B, ctx, x0, x1, z0, z1, h, floorA, floorB, wall, opts = {}) {
  groundGrid(B, ctx, floorA, floorB, 60, 2, opts.floorNoise ?? 0.5, true);
  const save = [B.cast, B.ao]; B.cast = false;
  B.boxb((x0 + x1) / 2, 0, z0 - 0.25, x1 - x0 + 1, h, 0.5, wall);               // back wall
  B.boxb(x0 - 0.25, 0, (z0 + z1) / 2, 0.5, h, z1 - z0, wall);                  // left wall
  B.boxb(x1 + 0.25, 0, (z0 + z1) / 2, 0.5, h, z1 - z0, wall);                  // right wall
  B.ao = false;
  B.boxb((x0 + x1) / 2, h, (z0 + z1) / 2, x1 - x0 + 1, 0.3, z1 - z0, opts.ceiling ?? wall);
  [B.cast, B.ao] = save;
  // skirting / wainscot
  const sk = opts.skirting ?? WOOD_D;
  B.boxb((x0 + x1) / 2, 0, z0 + 0.02, x1 - x0, 0.25, 0.08, sk);
  B.boxb(x0 + 0.02, 0, (z0 + z1) / 2, 0.08, 0.25, z1 - z0, sk);
  B.boxb(x1 - 0.02, 0, (z0 + z1) / 2, 0.08, 0.25, z1 - z0, sk);
}
function windowPane(B, ctx, x, y, z, w, h, rot) {
  B.push(); B.translate(x, y, z); B.rotY(rot);
  const e = B.emit; B.emit = ctx.T.night ? 0.25 : 1.1;
  B.cast = false;
  B.box(0, 0, 0, w, h, 0.12, ctx.T.night ? C('#22335C') : ctx.T.windows);
  B.emit = e;
  B.box(0, 0, 0.05, w + 0.2, 0.14, 0.1, WOOD_D); B.box(0, 0, 0.05, 0.12, h, 0.1, WOOD_D);
  B.box(0, h / 2, 0.05, w + 0.3, 0.16, 0.12, WOOD_D); B.box(0, -h / 2, 0.05, w + 0.3, 0.16, 0.12, WOOD_D);
  B.cast = true;
  B.pop();
}

// ---- scene definitions ---------------------------------------------------------------------------------------
const flat0 = () => 0;

export const SCENES = {
  ranch_small: {
    desc: 'A small, slightly run-down starter ranch: two fenced pens, a weathered red barn, trough, hay bales, sakura and pines, mountains behind.',
    bounds: { minX: -12, maxX: 12, minZ: -9, maxZ: 12 },
    anchors: { center: [0, 0, 0], lane: [0, 0, -2], pen1: [-7, 0, -1], pen2: [7, 0, -1], barn_door: [-9, 0, -8.6], trough: [7, 0, -3.4], hay: [-9.3, 0, -3.4], path: [6, 0, 9], front: [0, 0, 7] },
    camera: { target: [0, 0.8, -0.5], dist: 15, elev: 19, az: 6 }, shadowHalf: 26,
    // PF: parts a shot can leave out ("set": { "omit": [...] }) so one ranch can visibly gain buildings shot by shot
    optional: ['barn', 'pen_left', 'pen_right', 'troughs', 'hay'],
    build(B, ctx) {
      const has = (k) => !ctx.omit.has(k);
      groundGrid(B, ctx, C('#6A994E'), C('#8DBA5E'));
      strip(B, [[14, 16], [7, 9], [1.5, 6], [0, 3], [0, -6], [-9, -8.5]], 1.8, DIRT);
      if (has('barn')) barn(B, ctx, -9, -13, 7, 8, 4.2, { wall: C('#9C4A36') });
      if (has('pen_left')) fenceRect(B, -11, -6, -3, 4, 'open');
      if (has('pen_right')) fenceRect(B, 3, -6, 11, 4, 'open');
      if (has('troughs')) { trough(B, 7, -4.4, 0, true); trough(B, -6, -4.6, 0, false, 2.0); }
      if (has('hay')) { haybale(B, -9.6, -5.0, 0.2); haybale(B, -9.7, -4.2, -0.1); haybale(B, -9.6, -4.6, 0.1, 0.62); }
      haybale(B, 12.5, -6, 1.2);
      sakura(B, ctx, 13.5, -9, 1.0); sakura(B, ctx, -14, 4, 0.9);
      for (const [px, pz, s] of [[-17, -10, 1.2], [-15.5, -14, 1.5], [17, -13, 1.4], [19, -8, 1.1], [-20, -4, 1.3], [8, -19, 1.5], [2, -22, 1.3], [-24, -18, 1.6], [24, -18, 1.5]]) pine(B, px, pz, s);
      stoneLantern(B, ctx, 10.5, 8.5, 0.9);
      grassTufts(B, ctx, 260, -18, 18, -12, 14, (x, z) => Math.abs(x) < 2.8 || (x > -11.4 && x < 11.4 && z > -6.4 && z < 4.4));
      mountains(B, ctx, ctx.T);
    },
    floor: flat0,
  },
  ranch_big: {
    desc: 'A thriving ranch: big vermilion barn, silo, Japanese ranch house, three pens, stone lanterns along the path, rows of sakura and pines.',
    bounds: { minX: -12, maxX: 12, minZ: -8, maxZ: 12 },
    anchors: { center: [0, 0, 0], pen_a: [-7, 0, -2], pen_b: [0, 0, -2], pen_c: [7, 0, -2], path: [0, 0, 6], barn_door: [-10, 0, -10.5], house: [10, 0, -12], silo: [-17, 0, -15], truck_spot: [8, 0, 8], front: [0, 0, 9] },
    camera: { target: [0, 1.0, -2], dist: 20, elev: 22, az: -8 }, shadowHalf: 34,
    build(B, ctx) {
      groundGrid(B, ctx, C('#6A994E'), C('#94C063'));
      strip(B, [[0, 18], [0, 5], [-6, 4], [-10, -9]], 2.4, DIRT); strip(B, [[0, 5], [9, 4.5], [10, -9]], 2.2, DIRT);
      barn(B, ctx, -11, -17, 11, 10, 5.8, { wall: C('#C23B2C'), roof: C('#3E4552'), door: C('#7A2A20') });
      silo(B, -19, -15);
      jpHouse(B, ctx, 11, -17, 9, 6, 3.0, 0);
      fenceRect(B, -11, -6, -3.6, 2, 'open'); fenceRect(B, -3.4, -6, 3.4, 2, 'open'); fenceRect(B, 3.6, -6, 11, 2, 'open');
      trough(B, -7, -5, 0, true); trough(B, 0, -5, 0, false); trough(B, 7, -5, 0, true);
      haybale(B, -14, -9, 0.3); haybale(B, -14.2, -8.1, -0.2); haybale(B, -14.1, -8.6, 0, 0.62); haybale(B, 15, -6, 1.3); haybale(B, 15.4, -5, 1.1);
      for (const [lx, lz] of [[-4.6, -10.5], [4.8, -11], [-15, -3], [15.5, -2.5]]) stoneLantern(B, ctx, lx, lz, 0.85);
      for (const [sx, sz, s] of [[-15, 4, 1.0], [15, 3, 1.05], [-16, 10, 0.95], [16, 10, 1.0], [5, -22, 1.1]]) sakura(B, ctx, sx, sz, s);
      for (const [px, pz, s] of [[-24, -8, 1.5], [-22, -22, 1.7], [22, -24, 1.6], [26, -10, 1.4], [-4, -27, 1.6], [0, -30, 1.8], [-28, 2, 1.4], [28, 4, 1.4]]) pine(B, px, pz, s);
      grassTufts(B, ctx, 240, -22, 22, -12, 18, (x, z) => (z > -6.4 && z < 2.4 && x > -11.4 && x < 11.4) || Math.abs(x) < 1.6);
      mountains(B, ctx, ctx.T);
    },
    floor: flat0,
  },
  barn_interior: {
    desc: 'Inside a warm wooden barn: plank floor with straw, three stalls along the back wall, hay stacks, hanging lanterns, windows tinted by the time of day.',
    interior: true,
    bounds: { minX: -8.5, maxX: 8.5, minZ: -5, maxZ: 8 },
    anchors: { center: [0, 0, 0], stall_left: [-5.4, 0, -5.8], stall_mid: [0, 0, -5.8], stall_right: [5.4, 0, -5.8], hay: [-7.5, 0, 2], door: [0, 0, 9], front: [0, 0, 5] },
    camera: { target: [0, 1.2, -2], dist: 9, elev: 12, az: 0 }, shadowHalf: 16,
    build(B, ctx) {
      room(B, ctx, -10, 10, -9, 14, 6.5, C('#8C6440'), C('#A87C52'), C('#7A5236'), { ceiling: C('#5C3D28'), floorNoise: 0.9 });
      // plank seams on back + side walls
      for (let x = -9; x <= 9; x += 1.5) B.boxb(x, 0, -8.97, 0.06, 6.5, 0.04, WOOD_D);
      // straw patches on the floor
      const R = rng(ctx.seed + 99);
      B.cast = false;
      for (let i = 0; i < 70; i++) { const x = -9.5 + R() * 19, z = -8.5 + R() * 15; B.push(); B.translate(x, 0, z); B.rotY(R() * 3); B.boxb(0, 0, 0, 0.25 + R() * 0.5, 0.03, 0.05 + R() * 0.08, R() < 0.5 ? STRAW : STRAW_D); B.pop(); }
      B.cast = true;
      // stalls: dividers + gates + feed troughs
      for (const x of [-8, -2.7, 2.7, 8]) { B.boxb(x, 0, -6.5, 0.22, 1.5, 5, WOOD); B.boxb(x, 1.5, -4.1, 0.3, 0.2, 0.3, WOOD_D); }
      for (const x of [-5.4, 0, 5.4]) { trough(B, x, -8.3, 0, false, 2.6); B.box(x, 3.6, -8.85, 1.6, 0.5, 0.08, WASHI); }
      // beams + posts
      for (const z of [-6, 0, 6]) { B.boxb(0, 5.2, z, 20, 0.35, 0.35, WOOD_D); }
      for (const x of [-8.6, 8.6]) for (const z of [-3, 3]) B.boxb(x, 0, z, 0.4, 5.3, 0.4, WOOD_D);
      // windows
      windowPane(B, ctx, -9.72, 3.3, -2, 1.6, 1.4, Math.PI / 2); windowPane(B, ctx, 9.72, 3.3, -2, 1.6, 1.4, -Math.PI / 2);
      windowPane(B, ctx, -9.72, 3.3, 4, 1.6, 1.4, Math.PI / 2); windowPane(B, ctx, 9.72, 3.3, 4, 1.6, 1.4, -Math.PI / 2);
      // hay stacks + tools
      haybale(B, -8.4, 1.5, Math.PI / 2); haybale(B, -8.4, 2.8, Math.PI / 2); haybale(B, -8.4, 2.1, Math.PI / 2, 0.62);
      haybale(B, 8.3, 3.5, Math.PI / 2); haybale(B, 7.4, 4.6, 0.2);
      crateMesh(B, 8.2, 0, 0.5, 1, 0.3); crateMesh(B, 8.2, 0.62, 0.5, 0.9, 0.1);
      B.box(-9.6, 2.0, 5.5, 0.1, 0.12, 1.6, WOOD_D);             // tool rack
      for (const dz of [-0.5, 0, 0.5]) B.box(-9.5, 1.5, 5.5 + dz, 0.06, 1.0, 0.06, WOOD_L);
      // lanterns
      for (const [x, z] of [[-5, -3], [5, -3], [-5, 3], [5, 3], [0, 0]]) { B.box(x, 4.9, z, 0.04, 0.6, 0.04, SUMI); paperLantern(B, ctx, x, 4.3, z, 1.0, C('#F2D9A0'), true); }
    },
    floor: flat0,
  },
  auction_hall: {
    desc: 'A grand auction hall: raised wooden stage, big indigo-and-gold banner board, judge podium, red pillars, paper lanterns, benches for the crowd.',
    interior: true,
    bounds: { minX: -10, maxX: 10, minZ: -9, maxZ: 10 },
    anchors: { center: [0, 0, 1], stage_center: [0, 0.7, -6], stage_left: [-4, 0.7, -6], stage_right: [4, 0.7, -6], podium: [5.2, 0.7, -5.4], banner: [0, 4.6, -10.6], crowd_front: [0, 0, 4], crowd_back: [0, 0, 8], aisle: [0, 0, 6] },
    camera: { target: [0, 1.8, -4.5], dist: 12.5, elev: 12, az: 0 }, shadowHalf: 18,
    panels: { banner: { c: [0, 4.6, -10.55], w: 10.2, h: 3.4 } },
    build(B, ctx) {
      room(B, ctx, -13, 13, -11.5, 16, 9, C('#9A6B45'), C('#B5845A'), C('#E9DFC9'), { ceiling: C('#5C3D28'), floorNoise: 0.4, skirting: WOOD_D });
      // wainscot + slats
      B.boxb(0, 0, -11.45, 26, 1.4, 0.12, WOOD); B.boxb(-12.95, 0, 2, 0.12, 1.4, 27, WOOD); B.boxb(12.95, 0, 2, 0.12, 1.4, 27, WOOD);
      // stage
      B.boxb(0, 0, -6.6, 16, 0.7, 8.2, WOOD_D, C('#A8754B'));
      B.boxb(0, 0, -2.5, 16.2, 0.72, 0.12, GOLD);
      for (let i = 0; i < 3; i++) B.boxb(0, 0, -2.2 + i * 0.32 - 0.6, 4, 0.7 - (i + 1) * 0.22 + 0.22, 0.35, WOOD);
      // banner board (text area for the director)
      B.box(0, 4.6, -11.0, 11.2, 4.4, 0.3, GOLD);
      B.box(0, 4.6, -10.82, 10.4, 3.6, 0.1, INDIGO);
      B.box(0, 6.62, -10.8, 11.2, 0.36, 0.12, VERM); B.box(0, 2.58, -10.8, 11.2, 0.36, 0.12, VERM);
      // PF: a populated price board instead of an empty indigo field: a washi lot placard on the left, price rows
      // (gold bars of different lengths) and a vermilion seal on the right. Purely decorative, no text.
      B.box(-3.7, 4.6, -10.74, 2.2, 2.6, 0.06, WASHI); B.box(-3.7, 5.5, -10.7, 1.4, 0.3, 0.04, VERM); B.box(-3.7, 4.4, -10.7, 1.0, 1.0, 0.04, SUMI);
      for (let i = 0; i < 4; i++) { const y = 5.65 - i * 0.68, len = [3.6, 2.9, 3.3, 2.4][i]; B.box(-1.9 + len / 2 + 0.3, y, -10.74, len, 0.26, 0.05, i === 0 ? GOLD : WASHI); }
      B.push(); B.translate(3.85, 4.6, -10.74); B.rotX(Math.PI / 2); B.cyl(0, 0, 0, 0.95, 0.06, 18, VERM); B.cyl(0, 0.03, 0, 0.62, 0.06, 18, GOLD); B.pop();
      // pillars
      for (const x of [-11, -7.8, 7.8, 11]) { B.cyl(x, 0, -10.2, 0.4, 9, 10, VERM); B.cyl(x, 0, -10.2, 0.5, 0.5, 10, SUMI); }
      // podium
      B.push(); B.translate(5.2, 0.7, -4.8);
      B.boxb(0, 0, 0, 1.4, 1.15, 0.8, WOOD_D); B.boxb(0, 1.15, 0, 1.6, 0.12, 1.0, WOOD_L); B.box(0, 0.65, 0.42, 1.0, 0.5, 0.05, GOLD);
      B.pop();
      // gong / bell stand at stage left
      B.push(); B.translate(-5.6, 0.7, -8.4);
      B.boxb(-0.9, 0, 0, 0.16, 2.6, 0.16, WOOD_D); B.boxb(0.9, 0, 0, 0.16, 2.6, 0.16, WOOD_D); B.box(0, 2.55, 0, 2.1, 0.16, 0.18, WOOD_D);
      B.push(); B.translate(0, 1.5, 0); B.rotX(Math.PI / 2); B.cyl(0, -0.05, 0, 0.75, 0.1, 14, GOLD); B.pop();
      B.pop();
      // benches for the crowd
      for (let r = 0; r < 4; r++) for (const sx of [-1, 1]) bench(B, sx * 5.2, 3.3 + r * 2.0, 7.2);
      // aisle runner
      strip(B, [[0, 15], [0, -2.4]], 1.6, VERM_D, 0.03);
      // windows on side walls
      for (const z of [-4, 2, 8]) { windowPane(B, ctx, -12.72, 4.6, z, 1.6, 2.6, Math.PI / 2); windowPane(B, ctx, 12.72, 4.6, z, 1.6, 2.6, -Math.PI / 2); }
      // lantern rows + stage lamps
      for (let i = 0; i < 9; i++) { paperLantern(B, ctx, -8 + i * 2, 7.9, -1.5, 1.0, VERM, true); paperLantern(B, ctx, -8 + i * 2, 7.4, -8.6, 1.0, VERM, true); }
      for (const x of [-5, 0, 5]) { B.box(x, 8.5, -6, 0.8, 0.4, 0.8, SUMI); ctx.glows.push({ p: [x, 8.2, -6], r: 1.4, col: [1.0, 0.85, 0.6], amt: 0.7 }); }
      B.box(0, 8.9, -6, 18, 0.15, 0.15, SUMI);
    },
    floor: (x, z) => (Math.abs(x) <= 8 && z <= -2.5 && z >= -10.7 ? 0.7 : 0),
  },
  town: {
    desc: 'Mizuho market town: stone street, vermilion torii gate leading to a shrine, shop fronts with noren curtains, market stalls, lantern strings, sakura.',
    bounds: { minX: -12, maxX: 12, minZ: -7, maxZ: 10 },
    anchors: { center: [0, 0, 0], torii: [0, 0, -9], street_left: [-7, 0, 0], street_right: [7, 0, 0], shop_a: [-8.5, 0, -6], shop_b: [8.5, 0, -6], stall_left: [-10, 0, 3.4], stall_right: [10, 0, 3.4], front: [0, 0, 8] },
    camera: { target: [0, 1.3, -1.5], dist: 15, elev: 13, az: 0 }, shadowHalf: 28,
    build(B, ctx) {
      groundGrid(B, ctx, C('#6A994E'), C('#8DBA5E'));
      // stone paving: street along x and a path to the torii
      const sa = C('#B5AEA2'), sb = C('#9C958A');
      const ao = B.ao; B.ao = false; B.cast = false;
      for (let x = -26; x < 26; x += 2) for (let z = -4; z < 11; z += 2) {
        const c = hash(x, z, ctx.seed) < 0.5 ? sa : sb;
        B.tri(x + 0.05, 0.02, z + 0.05, x + 0.05, 0.02, z + 1.95, x + 1.95, 0.02, z + 1.95, c); B.tri(x + 0.05, 0.02, z + 0.05, x + 1.95, 0.02, z + 1.95, x + 1.95, 0.02, z + 0.05, c);
      }
      for (let z = -24; z < -4; z += 2) for (let x = -2; x < 2; x += 2) {
        const c = hash(x, z, ctx.seed + 1) < 0.5 ? sa : sb;
        B.tri(x + 0.05, 0.02, z + 0.05, x + 0.05, 0.02, z + 1.95, x + 1.95, 0.02, z + 1.95, c); B.tri(x + 0.05, 0.02, z + 0.05, x + 1.95, 0.02, z + 1.95, x + 1.95, 0.02, z + 0.05, c);
      }
      B.tri(-30, 0.01, -4.2, -30, 0.01, 11.2, 30, 0.01, 11.2, C('#8A8378')); B.tri(-30, 0.01, -4.2, 30, 0.01, 11.2, 30, 0.01, -4.2, C('#8A8378'));
      B.ao = ao; B.cast = true;
      torii(B, 0, -9, 1.1);
      // shrine far behind the gate
      B.push(); B.translate(0, 0, -26);
      B.boxb(0, 0, 0, 7, 0.8, 5, STONE_D); B.boxb(0, 0.8, 0, 5, 3, 3.6, WOOD); B.boxb(0, 0.8, 1.81, 3.6, 2.4, 0.06, VERM_D);
      B.wedge(0, 4.6, 0, 7, 1.6, 5.4, ROOF, ROOF); B.pop();
      for (const [x, z] of [[-1.6, -14], [1.6, -14], [-1.6, -19], [1.6, -19]]) stoneLantern(B, ctx, x, z, 0.9);
      shopFront(B, ctx, -15.5, -10, 6.5, 0, C('#2B4162'), WOOD_D);
      shopFront(B, ctx, -8.5, -10.5, 6.2, 0, C('#C8372D'), SUMI);
      shopFront(B, ctx, 8.5, -10.5, 6.2, 0, C('#6A994E'), WOOD_D);
      shopFront(B, ctx, 15.5, -10, 6.5, 0, C('#D4A537'), SUMI);
      // market stalls with striped awnings
      for (const sx of [-1, 1]) {
        B.push(); B.translate(sx * 11, 0, 6.2); B.rotY(sx * -0.35);
        B.boxb(0, 0, 0, 3.2, 1.0, 1.3, WOOD_L, WOOD);
        for (const px of [-1.5, 1.5]) for (const pz of [-0.6, 0.6]) B.boxb(px, 0, pz, 0.12, 2.6, 0.12, WOOD_D);
        for (let i = 0; i < 6; i++) { B.push(); B.translate(-1.45 + i * 0.58, 2.65, 0.1); B.rotX(-0.22); B.box(0, 0, 0, 0.58, 0.1, 1.9, i % 2 ? WASHI : VERM); B.pop(); }
        for (let i = 0; i < 3; i++) crateMesh(B, -1 + i * 1.0, 1.0, 0, 0.55, i * 0.3);
        B.pop();
      }
      // lantern strings across the street
      for (const z of [-2.5, 3.5]) {
        B.cyl(-12.5, 0, z, 0.14, 5.0, 6, WOOD_D); B.cyl(12.5, 0, z, 0.14, 5.0, 6, WOOD_D);
        B.cast = false; B.box(0, 4.75, z, 25, 0.04, 0.04, SUMI); B.cast = true;
        for (let i = 0; i < 12; i++) paperLantern(B, ctx, -11 + i * 2, 4.25 - Math.sin((i / 11) * Math.PI) * 0.35, z, 0.75, i % 3 === 1 ? C('#F2D9A0') : VERM, false);
      }
      for (const [x, z, s] of [[-4.5, -9.5, 0.9], [4.5, -9.5, 0.95], [-19, 2, 1.0], [19, 1, 1.0]]) sakura(B, ctx, x, z, s);
      for (const [x, z, s] of [[-6, -22, 1.6], [6, -23, 1.7], [-24, -16, 1.5], [24, -15, 1.5], [0, -34, 2.0]]) pine(B, x, z, s);
      grassTufts(B, ctx, 80, -24, 24, 11.5, 18, () => false);
      mountains(B, ctx, ctx.T);
    },
    floor: flat0,
  },
  butchery_shop: {
    desc: 'A clean craft butchery: tiled floor, long counter with a lit display of marbled cuts, crates stacked by the wall, menu board, indigo noren over the back door.',
    interior: true,
    // integration fix: minZ was -1.2, which excluded the scene's own `behind_counter` (z -4.2) and `crates`
    // (z -2.5) anchors. The counter itself occupies x -5..5, z -3.25..-1.95: keep actors out of that box.
    bounds: { minX: -8, maxX: 8, minZ: -7, maxZ: 8 },
    anchors: { center: [0, 0, 2], counter_front: [0, 0, -0.6], behind_counter: [0, 0, -4.2], crates: [-6.5, 0, -2.5], door: [0, 0, 9], menu_board: [4.6, 3.6, -7.7], front: [0, 0, 5] },
    camera: { target: [0, 1.3, -2.2], dist: 9, elev: 13, az: 0 }, shadowHalf: 14,
    panels: { menu_board: { c: [4.6, 3.6, -7.62], w: 4.0, h: 2.0 } },
    build(B, ctx) {
      room(B, ctx, -9, 9, -8, 12, 5.5, C('#CDBFA8'), C('#B3A58E'), C('#F3EEE4'), { ceiling: C('#D8CFBF'), floorNoise: 1.0, skirting: INDIGO });
      // tiled back wall band + wood band
      for (let x = -8.5; x <= 8.5; x += 0.85) for (let y = 0.3; y < 2.4; y += 0.85) B.box(x, y + 0.4, -7.96, 0.8, 0.8, 0.05, (Math.round(x / 0.85 + y / 0.85) & 1) ? C('#DCE6EA') : C('#C9D7DE'));
      B.box(0, 2.75, -7.94, 18, 0.25, 0.1, WOOD_D);
      // counter
      B.boxb(0, 0, -2.6, 10, 1.05, 1.3, WOOD, WOOD_L, WOOD_D);
      B.boxb(0, 0, -1.93, 10, 0.2, 0.06, GOLD);
      // display case (glass box, lit) with marbled cuts
      const e = B.emit; B.emit = 0.35;
      B.boxb(-1.5, 1.05, -2.6, 6, 0.08, 1.1, C('#EAF4F6'));
      B.emit = e;
      B.boxb(-4.45, 1.05, -2.6, 0.08, 0.7, 1.1, C('#9FC4CF')); B.boxb(1.45, 1.05, -2.6, 0.08, 0.7, 1.1, C('#9FC4CF'));
      B.boxb(-1.5, 1.73, -2.6, 6, 0.06, 1.1, C('#CFE6EC'));
      for (let i = 0; i < 6; i++) {
        const x = -4 + i * 0.95;
        B.push(); B.translate(x, 1.14, -2.55); B.rotY((i % 2 ? 0.2 : -0.15));
        B.boxb(0, 0, 0, 0.72, 0.12, 0.5, C('#D9707A'));
        for (let k = 0; k < 4; k++) B.boxb(-0.28 + k * 0.19, 0.115, (k % 2 ? 0.08 : -0.08), 0.06, 0.02, 0.4, C('#F6E9E4'));
        B.boxb(0.33, 0, 0, 0.08, 0.125, 0.5, C('#F3E6DA'));
        B.pop();
      }
      // scale + register
      B.boxb(3, 1.05, -2.6, 0.8, 0.12, 0.6, METAL); B.boxb(3, 1.17, -2.75, 0.5, 0.45, 0.1, METAL_D); B.box(3, 1.45, -2.69, 0.36, 0.2, 0.03, C('#9EE6B0'));
      B.boxb(4.4, 1.05, -2.7, 0.7, 0.4, 0.55, SUMI);
      // back shelves + door with noren
      B.boxb(-5.2, 0, -7.4, 5, 2.4, 0.9, WOOD_D);
      for (let i = 0; i < 4; i++) B.boxb(-6.8 + i * 1.1, 2.4, -7.4, 0.7, 0.5, 0.6, i % 2 ? STRAW : WASHI);
      B.boxb(0.6, 0, -7.95, 2.2, 3.4, 0.1, SUMI);
      for (let i = -1; i <= 1; i++) B.box(0.6 + i * 0.72, 2.7, -7.85, 0.66, 1.2, 0.05, INDIGO);
      B.box(0.6, 2.8, -7.8, 0.5, 0.5, 0.03, WASHI);
      // menu board (text area for the director)
      B.box(4.6, 3.6, -7.86, 4.4, 2.4, 0.12, WOOD_D); B.box(4.6, 3.6, -7.78, 4.0, 2.0, 0.06, C('#24302A'));
      // crates stacked by the walls
      crateMesh(B, -7.4, 0, -3.2, 1.1, 0.1); crateMesh(B, -6.4, 0, -3.4, 1.1, -0.15); crateMesh(B, -6.9, 0.68, -3.3, 1.05, 0.2);
      crateMesh(B, -7.5, 0, -1.6, 1.1, 0.3); crateMesh(B, 7.4, 0, -3.0, 1.1, 0); crateMesh(B, 7.4, 0.68, -3.0, 1.0, 0.3);
      // hanging lamps
      for (const x of [-3, 0, 3]) { B.box(x, 5.0, -2.6, 0.03, 0.9, 0.03, SUMI); B.push(); B.translate(x, 4.4, -2.6); const e2 = B.emit; B.emit = 1.2; B.cast = false; B.frustum(0, -0.25, 0, 0.42, 0.12, 0.35, 10, C('#FFE2A8')); B.emit = e2; B.cast = true; B.pop(); ctx.glows.push({ p: [x, 4.2, -2.6], r: 1.0, col: [1, 0.85, 0.6], amt: 0.55 }); }
      // potted plant + windows
      B.cyl(8, 0, 4, 0.4, 0.6, 8, VERM_D); B.ico(8, 1.1, 4, 0.6, 0.7, 0.6, PINE_L);
      windowPane(B, ctx, -9.22, 3, 3, 2.4, 1.8, Math.PI / 2); windowPane(B, ctx, 9.22, 3, 0, 2.4, 1.8, -Math.PI / 2);
    },
    floor: flat0,
  },
  lab: {
    desc: 'The genetics lab: white benches with indigo cabinets, racks of glowing tubes, wall monitors showing gene bars, a frosty storage tank, open floor in the middle.',
    interior: true,
    bounds: { minX: -8.5, maxX: 8.5, minZ: -4.5, maxZ: 9 },
    anchors: { center: [0, 0, 1], bench_left: [-6.5, 0, -2], bench_back: [0, 0, -5.6], tube_rack: [-2.6, 1.0, -7.2], monitor: [3.5, 3.4, -8.4], tank: [7, 0, -5.5], front: [0, 0, 6] },
    camera: { target: [0, 1.3, -2.2], dist: 9.5, elev: 14, az: 0 }, shadowHalf: 15,
    panels: { monitor: { c: [3.5, 3.4, -8.82], w: 3.6, h: 1.9 } },
    build(B, ctx) {
      room(B, ctx, -10, 10, -9, 12, 5.8, C('#C3CCD3'), C('#AEB8C1'), C('#F1F0EC'), { ceiling: C('#E3E2DD'), floorNoise: 1.0, skirting: INDIGO });
      B.box(0, 1.0, -8.95, 20, 2.0, 0.06, C('#DCE3EA'));
      B.box(0, 2.05, -8.93, 20, 0.1, 0.06, INDIGO);
      // back bench
      B.boxb(0, 0, -7.6, 12, 0.9, 1.3, INDIGO); B.boxb(0, 0.9, -7.6, 12.3, 0.12, 1.45, WHITE);
      for (let i = 0; i < 6; i++) B.box(-5 + i * 2, 0.45, -6.93, 1.6, 0.7, 0.04, C('#3A5580'));
      // side benches
      for (const sx of [-1, 1]) { B.boxb(sx * 8.8, 0, -2, 1.3, 0.9, 7, INDIGO); B.boxb(sx * 8.8, 0.9, -2, 1.45, 0.12, 7.2, WHITE); }
      // tube racks (glowing)
      const tubeCols = [C('#5CE1E6'), C('#7CFC9A'), C('#FF8FC8'), C('#FFD36E')];
      const rack = (x, z, rot) => {
        B.push(); B.translate(x, 1.02, z); B.rotY(rot);
        B.boxb(0, 0, 0, 1.5, 0.12, 0.45, METAL_D); B.boxb(0, 0.28, 0, 1.5, 0.06, 0.45, METAL);
        for (let i = 0; i < 6; i++) {
          const c = tubeCols[(((i + Math.round(x)) % 4) + 4) % 4];
          const e = B.emit; B.emit = 1.4; B.cyl(-0.6 + i * 0.24, 0.1, 0, 0.07, 0.42, 6, c); B.emit = e;
          B.cyl(-0.6 + i * 0.24, 0.52, 0, 0.075, 0.06, 6, WHITE);
          const wp = B.point(-0.6 + i * 0.24, 0.3, 0);
          if (i % 2 === 0) ctx.glows.push({ p: wp, r: 0.45, col: [c[0] * 1.4 + 0.1, c[1] * 1.4 + 0.1, c[2] * 1.4 + 0.1], amt: 0.7 });
        }
        B.pop();
      };
      rack(-2.6, -7.4, 0); rack(-4.6, -7.4, 0); rack(1.0, -7.5, 0); rack(-8.7, -3, Math.PI / 2); rack(8.7, -1, -Math.PI / 2);
      // microscopes
      for (const [x, z] of [[3.4, -7.5], [-8.6, -0.2]]) { B.push(); B.translate(x, 1.02, z); B.boxb(0, 0, 0, 0.5, 0.08, 0.5, SUMI); B.boxb(0, 0.08, -0.15, 0.12, 0.6, 0.12, WHITE); B.push(); B.translate(0, 0.62, -0.05); B.rotX(0.5); B.cyl(0, -0.2, 0, 0.07, 0.4, 6, SUMI); B.pop(); B.pop(); }
      // wall monitors
      for (const [x, w] of [[3.5, 3.6], [-4.5, 3.0]]) {
        B.box(x, 3.4, -8.9, w + 0.3, 2.2, 0.12, SUMI);
        const e = B.emit; B.emit = 0.9; B.box(x, 3.4, -8.83, w, 1.9, 0.04, C('#1B3A5C'));
        for (let i = 0; i < 9; i++) { const hh = 0.3 + hash(i, Math.round(x), 3) * 1.2; B.box(x - w / 2 + 0.3 + i * (w - 0.6) / 8, 2.6 + hh / 2, -8.8, 0.18, hh, 0.03, tubeCols[i % 4]); }
        B.emit = e;
      }
      // storage tank
      B.push(); B.translate(7, 0, -6);
      B.cyl(0, 0, 0, 0.9, 1.8, 12, METAL); B.cyl(0, 1.8, 0, 0.5, 0.3, 12, METAL_D);
      const e = B.emit; B.emit = 1.2; B.cyl(0, 1.0, 0, 0.93, 0.14, 12, C('#7FD8FF')); B.emit = e;
      B.pop(); ctx.glows.push({ p: [7, 1.07, -5.05], r: 0.9, col: [0.4, 0.8, 1.0], amt: 0.4 });
      // ceiling light panels
      for (const x of [-4, 0, 4]) for (const z of [-4, 2]) { const e2 = B.emit; B.emit = 1.0; B.cast = false; B.box(x, 5.62, z, 2.2, 0.06, 0.8, WHITE); B.cast = true; B.emit = e2; }
      // plant + stools
      B.cyl(-8.4, 0, 6, 0.4, 0.6, 8, INDIGO); B.ico(-8.4, 1.1, 6, 0.6, 0.7, 0.6, PINE_L);
      for (const x of [-3, 3]) { B.cyl(x, 0, -5.6, 0.06, 0.7, 6, METAL_D); B.cyl(x, 0.7, -5.6, 0.32, 0.1, 10, INDIGO); }
    },
    floor: flat0,
  },
  title_card: {
    desc: 'Title stage: a round washi-topped pedestal on a grassy rise, a great vermilion sun disc behind, sakura framing the top, stone lanterns, mountains. Empty sky above for the logo.',
    bounds: { minX: -8, maxX: 8, minZ: -4, maxZ: 8 },
    anchors: { center: [0, 0, 0], pedestal: [0, 0.5, 0], left: [-3.6, 0, 1.2], right: [3.6, 0, 1.2], front: [0, 0, 4], sun_disc: [0, 7.2, -16] },
    camera: { target: [0, 2.3, 0], dist: 11, elev: 7, az: 0 }, shadowHalf: 18,
    build(B, ctx) {
      groundGrid(B, ctx, C('#6A994E'), C('#94C063'));
      B.ao = false; B.ico(0, -2.2, -2, 13, 2.6, 9, C('#79A855'), 1); B.ao = true;
      B.cyl(0, 0, 0, 3.0, 0.5, 20, WOOD_D, WASHI);
      B.cyl(0, 0.36, 0, 3.06, 0.1, 20, GOLD);
      // vermilion sun disc
      B.push(); B.translate(0, 7.2, -16); B.rotX(Math.PI / 2);
      const e = B.emit; B.emit = ctx.T.night ? 0.35 : 0.55; B.cast = false; B.recv = false;
      B.cyl(0, -0.15, 0, 6.2, 0.3, 40, VERM);
      B.emit = ctx.T.night ? 0.2 : 0.3; B.cyl(0, -0.3, 0, 6.8, 0.3, 40, WASHI);
      B.emit = e; B.cast = true; B.recv = true;
      B.pop();
      sakura(B, ctx, -7.5, -3, 1.25); sakura(B, ctx, 7.8, -2.5, 1.2);
      stoneLantern(B, ctx, -4.2, 0.5, 1.0); stoneLantern(B, ctx, 4.2, 0.5, 1.0);
      for (const [x, z, s] of [[-12, -10, 1.6], [12, -11, 1.6], [-16, -4, 1.4], [16, -5, 1.4], [-6, -22, 1.8], [6, -24, 1.9]]) pine(B, x, z, s);
      grassTufts(B, ctx, 120, -14, 14, -6, 10, (x, z) => x * x + z * z < 11);
      mountains(B, ctx, ctx.T);
    },
    floor: (x, z) => (x * x + z * z <= 9 ? 0.5 : 0),
  },
};
export const SCENE_NAMES = Object.keys(SCENES);

export function buildScene(B, name, T, seed, omit = []) {
  const S = SCENES[name];
  const ctx = { T, seed, glows: [], petals: [], omit: new Set(omit ?? []) };
  const light = S.interior ? interiorLight(T) : { sun: T.sun, sunCol: T.sunCol, sky: T.sky, ground: T.ground };
  B.setLight(light);
  S.build(B, ctx);
  return { ctx, light };
}
