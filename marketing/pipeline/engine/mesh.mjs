// Triangle lists and the mesh builder (transform stack + chunky primitives + baked lighting).
//
// Lighting is baked per vertex at build time (the sun is fixed for a shot): every triangle stores, per vertex,
// a LIT colour L (ambient hemisphere + sun) and a SHADOW colour S (ambient only). The rasterizer blends
// S..L by the shadow-map visibility per pixel, which keeps cool blue-ish shadows under a warm sun.
// Triangles are flat-normal (low-poly look); vertex colours vary through a cheap height-based contact
// darkening ("ao") so objects sit on the ground.

export const F_RECV = 1, F_CAST = 2, F_DOUBLE = 4, F_NOFOG = 8, F_DETAIL = 16; // DETAIL: skipped when right in front of the lens
export const STRIDE = 28; // p0 p1 p2 (9) | L0 L1 L2 (9) | S0 S1 S2 (9) | flags (1)

export class TriList {
  constructor(cap = 4096) { this.cap = cap; this.data = new Float32Array(cap * STRIDE); this.n = 0; }
  reset() { this.n = 0; }
  alloc() {
    if (this.n >= this.cap) {
      const nd = new Float32Array(this.cap * 2 * STRIDE);
      nd.set(this.data); this.data = nd; this.cap *= 2;
    }
    return (this.n++) * STRIDE;
  }
}

// ---- unit icosphere data (computed once) ---------------------------------------------------------------
function makeIco(sub) {
  const t = (1 + Math.sqrt(5)) / 2;
  let v = [[-1, t, 0], [1, t, 0], [-1, -t, 0], [1, -t, 0], [0, -1, t], [0, 1, t], [0, -1, -t], [0, 1, -t], [t, 0, -1], [t, 0, 1], [-t, 0, -1], [-t, 0, 1]];
  let f = [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
    [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]];
  const nrm = (p) => { const l = Math.hypot(p[0], p[1], p[2]); return [p[0] / l, p[1] / l, p[2] / l]; };
  v = v.map(nrm);
  for (let s = 0; s < sub; s++) {
    const cache = new Map(); const nf = [];
    const mid = (a, b) => {
      const k = a < b ? a + ':' + b : b + ':' + a;
      if (cache.has(k)) return cache.get(k);
      const p = nrm([(v[a][0] + v[b][0]) / 2, (v[a][1] + v[b][1]) / 2, (v[a][2] + v[b][2]) / 2]);
      v.push(p); cache.set(k, v.length - 1); return v.length - 1;
    };
    for (const [a, b, c] of f) { const ab = mid(a, b), bc = mid(b, c), ca = mid(c, a); nf.push([a, ab, ca], [b, bc, ab], [c, ca, bc], [ab, bc, ca]); }
    f = nf;
  }
  return { v, f };
}
const ICO = [makeIco(0), makeIco(1)];

export class Builder {
  constructor(list, light) {
    this.list = list;
    this.setLight(light);
    this.m = new Float64Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0]);
    this.stack = [];
    this.cast = true; this.recv = true; this.ao = true; this.fog = true; this.double = false;
    this.emit = 0; this.aoBase = 0; this.aoH = 0.85; this.tint = null;
    this.wrap = 0;      // wrap lighting (0 = Lambert, 0.5 = soft toy shading)
    this.shadowK = 0.9; // how much of the sun a shadow removes (1 = all)
    this.detail = false;
    this._w = new Float64Array(3 * 64);
  }
  setLight(light) { this.light = light; }
  reset() { const m = this.m; m.fill(0); m[0] = m[5] = m[10] = 1; this.stack.length = 0; }
  push() { this.stack.push(Float64Array.from(this.m)); return this; }
  pop() { this.m.set(this.stack.pop()); return this; }
  translate(x, y, z) {
    const m = this.m;
    m[3] += m[0] * x + m[1] * y + m[2] * z; m[7] += m[4] * x + m[5] * y + m[6] * z; m[11] += m[8] * x + m[9] * y + m[10] * z;
    return this;
  }
  _rot(c0, c1, c, s) { // rotate columns c0,c1 of the 3x3 part: post-multiply by a rotation
    const m = this.m;
    for (let r = 0; r < 3; r++) {
      const a = m[r * 4 + c0], b = m[r * 4 + c1];
      m[r * 4 + c0] = a * c + b * s; m[r * 4 + c1] = -a * s + b * c;
    }
    return this;
  }
  rotY(a) { if (!a) return this; return this._rot(2, 0, Math.cos(a), Math.sin(a)); } // +a turns +z toward +x
  rotX(a) { if (!a) return this; return this._rot(1, 2, Math.cos(a), Math.sin(a)); } // +a tips +z (forward) down
  rotZ(a) { if (!a) return this; return this._rot(0, 1, Math.cos(a), Math.sin(a)); } // +a turns +x toward +y
  scale(x, y = x, z = x) {
    const m = this.m;
    for (let r = 0; r < 3; r++) { m[r * 4] *= x; m[r * 4 + 1] *= y; m[r * 4 + 2] *= z; }
    return this;
  }
  /** world position of a local point (allocates; for anchors only) */
  point(x, y, z) {
    const m = this.m;
    return [m[0] * x + m[1] * y + m[2] * z + m[3], m[4] * x + m[5] * y + m[6] * z + m[7], m[8] * x + m[9] * y + m[10] * z + m[11]];
  }

  // ---- emission -------------------------------------------------------------------------------------
  /** One world-space triangle with per-vertex linear colours (c1/c2 default to c0). */
  tri(ax, ay, az, bx, by, bz, cx, cy, cz, c0, c1 = c0, c2 = c0) {
    const ux = bx - ax, uy = by - ay, uz = bz - az, vx = cx - ax, vy = cy - ay, vz = cz - az;
    let nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
    const len = Math.sqrt(nx * nx + ny * ny + nz * nz);
    if (len < 1e-12) return;
    nx /= len; ny /= len; nz /= len;
    const L = this.light;
    let ndl = nx * L.sun[0] + ny * L.sun[1] + nz * L.sun[2];
    if (this.double) { ndl = Math.abs(ndl) * 0.85; ny = Math.abs(ny); }
    if (this.wrap) ndl = (ndl + this.wrap) / (1 + this.wrap);
    if (ndl < 0) ndl = 0;
    const ht = ny * 0.5 + 0.5;
    const hr = L.ground[0] + (L.sky[0] - L.ground[0]) * ht, hg = L.ground[1] + (L.sky[1] - L.ground[1]) * ht, hb = L.ground[2] + (L.sky[2] - L.ground[2]) * ht;
    const sr = L.sunCol[0] * ndl, sg = L.sunCol[1] * ndl, sb = L.sunCol[2] * ndl;
    const list = this.list, o = list.alloc(), d = list.data;
    d[o] = ax; d[o + 1] = ay; d[o + 2] = az; d[o + 3] = bx; d[o + 4] = by; d[o + 5] = bz; d[o + 6] = cx; d[o + 7] = cy; d[o + 8] = cz;
    const emit = this.emit, tint = this.tint, sk = this.shadowK, sk1 = 1 - sk;
    const ys = [ay, by, cy], cs = [c0, c1, c2];
    for (let k = 0; k < 3; k++) {
      const c = cs[k];
      let a = 1;
      if (this.ao) { const h = (ys[k] - this.aoBase) / this.aoH; if (h < 1) { const t = h < 0 ? 0 : h; a = 0.66 + 0.34 * t * (2 - t); } }
      let r = c[0] * a, g = c[1] * a, b = c[2] * a;
      if (tint) { r *= tint[0]; g *= tint[1]; b *= tint[2]; }
      const er = c[0] * emit, eg = c[1] * emit, eb = c[2] * emit;
      const lr = r * (hr + sr) + er, lg = g * (hg + sg) + eg, lb = b * (hb + sb) + eb;
      d[o + 9 + k * 3] = lr; d[o + 10 + k * 3] = lg; d[o + 11 + k * 3] = lb;
      d[o + 18 + k * 3] = (r * hr + er) * sk + lr * sk1; d[o + 19 + k * 3] = (g * hg + eg) * sk + lg * sk1; d[o + 20 + k * 3] = (b * hb + eb) * sk + lb * sk1;
    }
    d[o + 27] = (this.recv && ndl > 0.02 ? F_RECV : 0) | (this.cast ? F_CAST : 0) | (this.double ? F_DOUBLE : 0) | (this.fog ? 0 : F_NOFOG) | (this.detail ? F_DETAIL : 0);
  }

  /** Convex solid from local points + polygon faces; faces are re-wound to point away from the centroid. */
  convex(pts, faces, color, faceColors = null) {
    const m = this.m, n = pts.length;
    const w = n * 3 <= this._w.length ? this._w : new Float64Array(n * 3);
    let gx = 0, gy = 0, gz = 0;
    for (let i = 0; i < n; i++) {
      const p = pts[i];
      const x = m[0] * p[0] + m[1] * p[1] + m[2] * p[2] + m[3], y = m[4] * p[0] + m[5] * p[1] + m[6] * p[2] + m[7], z = m[8] * p[0] + m[9] * p[1] + m[10] * p[2] + m[11];
      w[i * 3] = x; w[i * 3 + 1] = y; w[i * 3 + 2] = z; gx += x; gy += y; gz += z;
    }
    gx /= n; gy /= n; gz /= n;
    for (let fi = 0; fi < faces.length; fi++) {
      const f = faces[fi];
      const col = faceColors && faceColors[fi] ? faceColors[fi] : color;
      // face centre and normal (first triangle)
      let fx = 0, fy = 0, fz = 0;
      for (let k = 0; k < f.length; k++) { fx += w[f[k] * 3]; fy += w[f[k] * 3 + 1]; fz += w[f[k] * 3 + 2]; }
      fx /= f.length; fy /= f.length; fz /= f.length;
      const a = f[0] * 3;
      let flip = false;
      for (let k = 1; k + 1 < f.length; k++) {
        const b = f[k] * 3, c = f[k + 1] * 3;
        const ux = w[b] - w[a], uy = w[b + 1] - w[a + 1], uz = w[b + 2] - w[a + 2];
        const vx = w[c] - w[a], vy = w[c + 1] - w[a + 1], vz = w[c + 2] - w[a + 2];
        const nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
        if (nx * nx + ny * ny + nz * nz > 1e-14) { flip = nx * (fx - gx) + ny * (fy - gy) + nz * (fz - gz) < 0; break; }
      }
      for (let k = 1; k + 1 < f.length; k++) {
        const b = (flip ? f[k + 1] : f[k]) * 3, c = (flip ? f[k] : f[k + 1]) * 3;
        this.tri(w[a], w[a + 1], w[a + 2], w[b], w[b + 1], w[b + 2], w[c], w[c + 1], w[c + 2], col);
      }
    }
    return this;
  }

  /** Axis-aligned (in local space) box centred at x,y,z. topCol colours the +y face. */
  box(x, y, z, sx, sy, sz, col, topCol = null, frontCol = null) {
    const hx = sx / 2, hy = sy / 2, hz = sz / 2;
    const P = BOX_P; let i = 0;
    for (let k = 0; k < 8; k++) { P[k][0] = x + (k & 1 ? hx : -hx); P[k][1] = y + (k & 2 ? hy : -hy); P[k][2] = z + (k & 4 ? hz : -hz); i++; }
    if (topCol || frontCol) { BOX_FC.fill(null); BOX_FC[2] = topCol; BOX_FC[4] = frontCol; return this.convex(P, BOX_F, col, BOX_FC); }
    return this.convex(P, BOX_F, col);
  }
  /** Box standing on y0. */
  boxb(x, y0, z, sx, sy, sz, col, topCol = null, frontCol = null) { return this.box(x, y0 + sy / 2, z, sx, sy, sz, col, topCol, frontCol); }

  /** Gable roof prism: ridge along local x at the top, eaves at the bottom spanning z. */
  wedge(x, y, z, sx, sy, sz, col, gableCol = null) {
    const hx = sx / 2, hy = sy / 2, hz = sz / 2;
    const P = [[x - hx, y - hy, z - hz], [x + hx, y - hy, z - hz], [x - hx, y - hy, z + hz], [x + hx, y - hy, z + hz], [x - hx, y + hy, z], [x + hx, y + hy, z]];
    const F = [[0, 1, 5, 4], [2, 3, 5, 4], [0, 2, 4], [1, 3, 5], [0, 1, 3, 2]];
    return this.convex(P, F, col, gableCol ? [null, null, gableCol, gableCol, null] : null);
  }

  /** Frustum along local y from y0 (radius r0) to y0+h (radius r1). r1 = 0 makes a cone. */
  frustum(x, y0, z, r0, r1, h, seg, col, capCol = null, rot = 0) {
    const P = [], F = [], top = [], bot = [];
    for (let i = 0; i < seg; i++) {
      const a = rot + (i / seg) * Math.PI * 2, c = Math.cos(a), s = Math.sin(a);
      P.push([x + c * r0, y0, z + s * r0]);
    }
    if (r1 > 0) for (let i = 0; i < seg; i++) { const a = rot + (i / seg) * Math.PI * 2; P.push([x + Math.cos(a) * r1, y0 + h, z + Math.sin(a) * r1]); }
    else P.push([x, y0 + h, z]);
    for (let i = 0; i < seg; i++) {
      const j = (i + 1) % seg;
      if (r1 > 0) F.push([i, j, seg + j, seg + i]); else F.push([i, j, seg]);
      bot.push(i); if (r1 > 0) top.push(seg + i);
    }
    F.push(bot); if (r1 > 0) F.push(top);
    let fc = null;
    if (capCol) { fc = new Array(F.length).fill(null); if (r1 > 0) fc[F.length - 1] = capCol; fc[seg] = capCol; }
    return this.convex(P, F, col, fc);
  }
  cyl(x, y0, z, r, h, seg, col, capCol = null, rot = 0) { return this.frustum(x, y0, z, r, r, h, seg, col, capCol, rot); }
  cone(x, y0, z, r, h, seg, col, rot = 0) { return this.frustum(x, y0, z, r, 0, h, seg, col, null, rot); }

  /** Low-poly ellipsoid (icosahedron, sub 0 = 20 faces, 1 = 80 faces). */
  ico(x, y, z, rx, ry, rz, col, sub = 0) {
    const I = ICO[sub ? 1 : 0];
    const P = I.v.map((p) => [x + p[0] * rx, y + p[1] * ry, z + p[2] * rz]);
    return this.convex(P, I.f, col);
  }

  /** Double-sided flat quad from 4 local points. */
  quad(p0, p1, p2, p3, col) {
    const m = this.m, d0 = this.double;
    const X = (p) => [m[0] * p[0] + m[1] * p[1] + m[2] * p[2] + m[3], m[4] * p[0] + m[5] * p[1] + m[6] * p[2] + m[7], m[8] * p[0] + m[9] * p[1] + m[10] * p[2] + m[11]];
    const a = X(p0), b = X(p1), c = X(p2), e = X(p3);
    this.double = true;
    this.tri(a[0], a[1], a[2], b[0], b[1], b[2], c[0], c[1], c[2], col);
    this.tri(a[0], a[1], a[2], c[0], c[1], c[2], e[0], e[1], e[2], col);
    this.double = d0;
    return this;
  }
  /** Flat panel in the local xy plane (facing +z) centred at x,y,z, slightly thick so it reads from both sides. */
  panel(x, y, z, w, h, col) { return this.box(x, y, z, w, h, 0.04, col); }
}
const BOX_P = Array.from({ length: 8 }, () => [0, 0, 0]);
// faces: +x, -x, +y, -y, +z, -z (corner index bits: 1=x+, 2=y+, 4=z+)
const BOX_F = [[1, 3, 7, 5], [0, 4, 6, 2], [2, 6, 7, 3], [0, 1, 5, 4], [4, 5, 7, 6], [0, 2, 3, 1]];
const BOX_FC = new Array(6).fill(null);
