// Software rasterizer: z-buffered (1/w depth), perspective-correct, shadow-mapped (2x2 PCF), fogged.
// Colour buffer holds packed sRGB (tone-mapped through LIN_TO_SRGB); resolve() box-filters the supersampled
// buffer in LINEAR space and re-encodes, so anti-aliasing is gamma-correct.
import { SRGB_TO_LIN, LIN_TO_SRGB, LUT_SCALE } from './core.mjs';
import { STRIDE, F_RECV, F_CAST, F_DOUBLE, F_NOFOG, F_DETAIL } from './mesh.mjs';

const CV = 12; // clip-space vertex: vx vy vz | su sv sd | Lr Lg Lb | Sr Sg Sb
const PV = 12; // projected vertex: sx sy iw | su sv sd | Lr Lg Lb | Sr Sg Sb  (attributes * iw)
const NA = 10; // interpolated attributes (iw + 9)

// pure sRGB encode for the resolve (no shoulder; values there are already tone-mapped)
const ENC = new Uint8Array(4096);
for (let i = 0; i < 4096; i++) { const x = i / 4095; ENC[i] = Math.round((x <= 0.0031308 ? x * 12.92 : 1.055 * Math.pow(x, 1 / 2.4) - 0.055) * 255); }

export class Raster {
  constructor(W, H, smSize) {
    this.W = W; this.H = H;
    this.color = new Uint32Array(W * H);
    this.depth = new Float32Array(W * H);
    this.SM = smSize;
    this.sm = new Float32Array(smSize * smSize);
    this.smStatic = new Float32Array(smSize * smSize);
    this.cin = new Float64Array(CV * 4);
    this.cout = new Float64Array(CV * 5);
    this.pv = new Float64Array(PV * 5);
    this.gx = new Float64Array(NA); this.gy = new Float64Array(NA); this.g0 = new Float64Array(NA);
    this.shadowOn = true;
    this.fogCol = [0.6, 0.7, 0.8]; this.fogStart = 40; this.fogEnd = 300; this.fogMax = 0.85;
    this.stats = { tris: 0, drawn: 0 };
  }

  setCamera(eye, r, u, f, tanH, tanV, near = 0.08) {
    this.eye = eye; this.cr = r; this.cu = u; this.cf = f; this.tanH = tanH; this.tanV = tanV; this.near = near;
    this.kx = (this.W / 2) / tanH; this.ky = (this.H / 2) / tanV;
  }
  /** Orthographic shadow basis. sunDir points TO the sun. */
  setLight(sunDir, center, half) {
    const lz = [-sunDir[0], -sunDir[1], -sunDir[2]];
    let lx = [lz[2], 0, -lz[0]];
    let l = Math.hypot(lx[0], lx[2]);
    if (l < 1e-4) { lx = [1, 0, 0]; l = 1; }
    lx = [lx[0] / l, 0, lx[2] / l];
    const ly = [lz[1] * lx[2] - lz[2] * lx[1], lz[2] * lx[0] - lz[0] * lx[2], lz[0] * lx[1] - lz[1] * lx[0]];
    const k = this.SM / (2 * half);
    this.lx = lx; this.ly = ly; this.lz = lz; this.lk = k;
    this.lox = this.SM / 2 - (center[0] * lx[0] + center[1] * lx[1] + center[2] * lx[2]) * k;
    this.loy = this.SM / 2 - (center[0] * ly[0] + center[1] * ly[1] + center[2] * ly[2]) * k;
    this.bias = 1.8 / k + 0.025;
  }
  setFog(col, start, end, max) { this.fogCol = col; this.fogStart = start; this.fogEnd = end; this.fogMax = max; }

  // ---- shadow map ----------------------------------------------------------------------------------------
  shadowClear() { this.sm.fill(1e9); }
  shadowSaveStatic() { this.smStatic.set(this.sm); }
  shadowRestoreStatic() { this.sm.set(this.smStatic); }
  shadowDraw(list) {
    const d = list.data, n = list.n, SM = this.SM, sm = this.sm;
    const lx = this.lx, ly = this.ly, lz = this.lz, k = this.lk, ox = this.lox, oy = this.loy;
    const X = [0, 0, 0], Y = [0, 0, 0], Z = [0, 0, 0];
    for (let t = 0; t < n; t++) {
      const o = t * STRIDE;
      if (!(d[o + 27] & F_CAST)) continue;
      for (let v = 0; v < 3; v++) {
        const px = d[o + v * 3], py = d[o + v * 3 + 1], pz = d[o + v * 3 + 2];
        X[v] = (px * lx[0] + py * lx[1] + pz * lx[2]) * k + ox;
        Y[v] = (px * ly[0] + py * ly[1] + pz * ly[2]) * k + oy;
        Z[v] = px * lz[0] + py * lz[1] + pz * lz[2];
      }
      const x0 = X[0], y0 = Y[0], x1 = X[1], y1 = Y[1], x2 = X[2], y2 = Y[2];
      const area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0);
      if (area === 0) continue;
      let minY = Math.max(0, Math.ceil(Math.min(y0, y1, y2) - 0.5)), maxY = Math.min(SM - 1, Math.floor(Math.max(y0, y1, y2) - 0.5));
      const minX = Math.max(0, Math.ceil(Math.min(x0, x1, x2) - 0.5)), maxX = Math.min(SM - 1, Math.floor(Math.max(x0, x1, x2) - 0.5));
      if (minY > maxY || minX > maxX) continue;
      const inv = 1 / area, z0 = Z[0];
      const dzx = ((Z[1] - z0) * (y2 - y0) - (Z[2] - z0) * (y1 - y0)) * inv;
      const dzy = ((Z[2] - z0) * (x1 - x0) - (Z[1] - z0) * (x2 - x0)) * inv;
      const s = area > 0 ? 1 : -1;
      for (let y = minY; y <= maxY; y++) {
        const py = y + 0.5;
        let xl = minX - 0.5, xr = maxX + 0.5 + 1e-9;
        // edges 0-1, 1-2, 2-0
        for (let e = 0; e < 3; e++) {
          const ax = e === 0 ? x0 : e === 1 ? x1 : x2, ay = e === 0 ? y0 : e === 1 ? y1 : y2;
          const bx = e === 0 ? x1 : e === 1 ? x2 : x0, by = e === 0 ? y1 : e === 1 ? y2 : y0;
          const dy = by - ay, C = (bx - ax) * (py - ay) + dy * ax, sd = s * dy;
          if (sd > 0) { const v = C / dy; if (v < xr) xr = v; } else if (sd < 0) { const v = C / dy; if (v > xl) xl = v; } else if (s * C < 0) { xr = -1e9; }
        }
        const ix0 = Math.max(minX, Math.ceil(xl - 0.5)), ix1 = Math.min(maxX, Math.floor(xr - 0.5));
        if (ix0 > ix1) continue;
        let z = z0 + dzx * (ix0 + 0.5 - x0) + dzy * (py - y0);
        let idx = y * SM + ix0;
        for (let x = ix0; x <= ix1; x++, idx++) { if (z < sm[idx]) sm[idx] = z; z += dzx; }
      }
    }
  }

  clear() { this.depth.fill(0); }

  // ---- main pass -----------------------------------------------------------------------------------------
  draw(list) {
    const d = list.data, n = list.n, cin = this.cin;
    const eye = this.eye, r = this.cr, u = this.cu, f = this.cf, tH = this.tanH, tV = this.tanV, near = this.near;
    const lx = this.lx, ly = this.ly, lz = this.lz, k = this.lk, ox = this.lox, oy = this.loy;
    const ex = eye[0], ey = eye[1], ez = eye[2];
    for (let t = 0; t < n; t++) {
      const o = t * STRIDE, flags = d[o + 27];
      const ax = d[o], ay = d[o + 1], az = d[o + 2];
      if (!(flags & F_DOUBLE)) {
        const ux = d[o + 3] - ax, uy = d[o + 4] - ay, uz = d[o + 5] - az, vx = d[o + 6] - ax, vy = d[o + 7] - ay, vz = d[o + 8] - az;
        const nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
        if (nx * (ex - ax) + ny * (ey - ay) + nz * (ez - az) <= 0) continue;
      }
      let behind = 0, outL = 0, outR = 0, outT = 0, outB = 0;
      for (let v = 0; v < 3; v++) {
        const px = d[o + v * 3] - ex, py = d[o + v * 3 + 1] - ey, pz = d[o + v * 3 + 2] - ez;
        const X = px * r[0] + py * r[1] + pz * r[2], Y = px * u[0] + py * u[1] + pz * u[2], Z = px * f[0] + py * f[1] + pz * f[2];
        const c = v * CV;
        cin[c] = X; cin[c + 1] = Y; cin[c + 2] = Z;
        if (Z < near) behind++;
        const zx = Z * tH, zy = Z * tV;
        if (X > zx) outR++; else if (X < -zx) outL++;
        if (Y > zy) outT++; else if (Y < -zy) outB++;
      }
      if (behind === 3 || outR === 3 || outL === 3 || outT === 3 || outB === 3) continue;
      if ((flags & F_DETAIL) && (cin[2] < 3.5 || cin[CV + 2] < 3.5 || cin[2 * CV + 2] < 3.5)) continue;
      for (let v = 0; v < 3; v++) {
        const c = v * CV, wx = d[o + v * 3], wy = d[o + v * 3 + 1], wz = d[o + v * 3 + 2];
        cin[c + 3] = (wx * lx[0] + wy * lx[1] + wz * lx[2]) * k + ox;
        cin[c + 4] = (wx * ly[0] + wy * ly[1] + wz * ly[2]) * k + oy;
        cin[c + 5] = wx * lz[0] + wy * lz[1] + wz * lz[2];
        for (let a = 0; a < 6; a++) cin[c + 6 + a] = d[o + 9 + v * 3 + (a < 3 ? a : 6 + a)];
      }
      this.stats.tris++;
      if (behind === 0) { this._project(cin, 3); this._raster(0, PV, 2 * PV, flags); }
      else {
        const m = this._clipNear(near);
        if (m < 3) continue;
        this._project(this.cout, m);
        for (let i = 1; i + 1 < m; i++) this._raster(0, i * PV, (i + 1) * PV, flags);
      }
    }
  }
  _clipNear(near) {
    const a = this.cin, b = this.cout; let m = 0;
    for (let i = 0; i < 3; i++) {
      const j = (i + 1) % 3, ci = i * CV, cj = j * CV;
      const zi = a[ci + 2], zj = a[cj + 2], ini = zi >= near, inj = zj >= near;
      if (ini) { for (let q = 0; q < CV; q++) b[m * CV + q] = a[ci + q]; m++; }
      if (ini !== inj) {
        const s = (near - zi) / (zj - zi);
        for (let q = 0; q < CV; q++) b[m * CV + q] = a[ci + q] + (a[cj + q] - a[ci + q]) * s;
        m++;
      }
    }
    return m;
  }
  _project(src, m) {
    const pv = this.pv, cx = this.W / 2, cy = this.H / 2, kx = this.kx, ky = this.ky;
    for (let i = 0; i < m; i++) {
      const s = i * CV, p = i * PV, iw = 1 / src[s + 2];
      pv[p] = cx + src[s] * iw * kx; pv[p + 1] = cy - src[s + 1] * iw * ky; pv[p + 2] = iw;
      for (let q = 3; q < 12; q++) pv[p + q] = src[s + q] * iw;
    }
  }
  _raster(i0, i1, i2, flags) {
    const pv = this.pv, W = this.W, H = this.H;
    const x0 = pv[i0], y0 = pv[i0 + 1], x1 = pv[i1], y1 = pv[i1 + 1], x2 = pv[i2], y2 = pv[i2 + 1];
    const area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0);
    if (!(area > 1e-9 || area < -1e-9)) return;
    const minY = Math.max(0, Math.ceil(Math.min(y0, y1, y2) - 0.5)), maxY = Math.min(H - 1, Math.floor(Math.max(y0, y1, y2) - 0.5));
    const minX = Math.max(0, Math.ceil(Math.min(x0, x1, x2) - 0.5)), maxX = Math.min(W - 1, Math.floor(Math.max(x0, x1, x2) - 0.5));
    if (minY > maxY || minX > maxX) return;
    this.stats.drawn++;
    const inv = 1 / area, gx = this.gx, gy = this.gy, g0 = this.g0;
    const dy1 = y1 - y0, dy2 = y2 - y0, dx1 = x1 - x0, dx2 = x2 - x0;
    for (let a = 0; a < NA; a++) {
      const a0 = pv[i0 + 2 + a], d1 = pv[i1 + 2 + a] - a0, d2 = pv[i2 + 2 + a] - a0;
      const ddx = (d1 * dy2 - d2 * dy1) * inv, ddy = (d2 * dx1 - d1 * dx2) * inv;
      gx[a] = ddx; gy[a] = ddy; g0[a] = a0 - ddx * x0 - ddy * y0;
    }
    const s = area > 0 ? 1 : -1;
    const color = this.color, depth = this.depth;
    const recv = (flags & F_RECV) && this.shadowOn, fogOn = !(flags & F_NOFOG);
    const sm = this.sm, SM = this.SM, bias = this.bias;
    const fs = this.fogStart, fk = 1 / (this.fogEnd - this.fogStart), fmax = this.fogMax;
    const fr = this.fogCol[0], fg = this.fogCol[1], fb = this.fogCol[2];
    const lut = LIN_TO_SRGB, LS = LUT_SCALE;
    const dIw = gx[0], dSu = gx[1], dSv = gx[2], dSd = gx[3], dLr = gx[4], dLg = gx[5], dLb = gx[6], dSr = gx[7], dSg = gx[8], dSb = gx[9];
    for (let y = minY; y <= maxY; y++) {
      const py = y + 0.5;
      let xl = minX - 0.5, xr = maxX + 0.5 + 1e-9;
      { const dy = y1 - y0, C = (x1 - x0) * (py - y0) + dy * x0, sd = s * dy;
        if (sd > 0) { const v = C / dy; if (v < xr) xr = v; } else if (sd < 0) { const v = C / dy; if (v > xl) xl = v; } else if (s * C < 0) continue; }
      { const dy = y2 - y1, C = (x2 - x1) * (py - y1) + dy * x1, sd = s * dy;
        if (sd > 0) { const v = C / dy; if (v < xr) xr = v; } else if (sd < 0) { const v = C / dy; if (v > xl) xl = v; } else if (s * C < 0) continue; }
      { const dy = y0 - y2, C = (x0 - x2) * (py - y2) + dy * x2, sd = s * dy;
        if (sd > 0) { const v = C / dy; if (v < xr) xr = v; } else if (sd < 0) { const v = C / dy; if (v > xl) xl = v; } else if (s * C < 0) continue; }
      const ix0 = Math.max(minX, Math.ceil(xl - 0.5)), ix1 = Math.min(maxX, Math.floor(xr - 0.5));
      if (ix0 > ix1) continue;
      const px = ix0 + 0.5;
      let iw = g0[0] + gx[0] * px + gy[0] * py, su = g0[1] + gx[1] * px + gy[1] * py, sv = g0[2] + gx[2] * px + gy[2] * py, sdd = g0[3] + gx[3] * px + gy[3] * py;
      let Lr = g0[4] + gx[4] * px + gy[4] * py, Lg = g0[5] + gx[5] * px + gy[5] * py, Lb = g0[6] + gx[6] * px + gy[6] * py;
      let Sr = g0[7] + gx[7] * px + gy[7] * py, Sg = g0[8] + gx[8] * px + gy[8] * py, Sb = g0[9] + gx[9] * px + gy[9] * py;
      let idx = y * W + ix0;
      for (let x = ix0; x <= ix1; x++, idx++) {
        if (iw > depth[idx]) {
          const w = 1 / iw;
          let r, g, b;
          if (recv) {
            let vis = 1;
            const fx = su * w - 0.5, fy = sv * w - 0.5;
            if (fx >= 0 && fy >= 0 && fx < SM - 1 && fy < SM - 1) {
              const ix = fx | 0, iy = fy | 0, tx = fx - ix, ty = fy - iy, dd = sdd * w - bias, si = iy * SM + ix;
              const s00 = dd <= sm[si] ? 1 : 0, s10 = dd <= sm[si + 1] ? 1 : 0, s01 = dd <= sm[si + SM] ? 1 : 0, s11 = dd <= sm[si + SM + 1] ? 1 : 0;
              vis = (s00 + (s10 - s00) * tx) * (1 - ty) + (s01 + (s11 - s01) * tx) * ty;
            }
            const sr = Sr * w, sg = Sg * w, sb = Sb * w;
            r = sr + (Lr * w - sr) * vis; g = sg + (Lg * w - sg) * vis; b = sb + (Lb * w - sb) * vis;
          } else { r = Lr * w; g = Lg * w; b = Lb * w; }
          if (fogOn && w > fs) {
            let fv = (w - fs) * fk; if (fv > 1) fv = 1; fv = fv * (2 - fv) * fmax;
            r += (fr - r) * fv; g += (fg - g) * fv; b += (fb - b) * fv;
          }
          const ri = r >= 2 ? 4095 : r <= 0 ? 0 : (r * LS) | 0, gi = g >= 2 ? 4095 : g <= 0 ? 0 : (g * LS) | 0, bi = b >= 2 ? 4095 : b <= 0 ? 0 : (b * LS) | 0;
          color[idx] = 0xff000000 | (lut[bi] << 16) | (lut[gi] << 8) | lut[ri];
          depth[idx] = iw;
        }
        iw += dIw; su += dSu; sv += dSv; sdd += dSd; Lr += dLr; Lg += dLg; Lb += dLb; Sr += dSr; Sg += dSg; Sb += dSb;
      }
    }
  }

  // ---- sky (fills pixels no geometry touched) ------------------------------------------------------------
  sky(S) {
    const W = this.W, H = this.H, depth = this.depth, color = this.color, lut = LIN_TO_SRGB, LS = LUT_SCALE;
    const r = this.cr, u = this.cu, f = this.cf, tH = this.tanH, tV = this.tanV;
    const zen = S.zenith, hor = S.horizon, gnd = S.below, sd = S.discDir, disc = S.discColor, glow = S.glowColor;
    const dCos = S.discCos, glowAmt = S.glowAmount, band = S.band;
    const dEdge = (1 - dCos) * 0.18;
    for (let y = 0; y < H; y++) {
      const ny = (1 - (y + 0.5) / H * 2) * tV;
      const bx = f[0] + u[0] * ny, by = f[1] + u[1] * ny, bz = f[2] + u[2] * ny;
      let idx = y * W;
      for (let x = 0; x < W; x++, idx++) {
        if (depth[idx] !== 0) continue;
        const nx = ((x + 0.5) / W * 2 - 1) * tH;
        const dx = bx + r[0] * nx, dy = by + r[1] * nx, dz = bz + r[2] * nx;
        const il = 1 / Math.sqrt(dx * dx + dy * dy + dz * dz);
        const e = dy * il;
        let cr, cg, cb;
        if (e >= 0) {
          let t = Math.sqrt(e) * 1.15; if (t > 1) t = 1;
          cr = hor[0] + (zen[0] - hor[0]) * t; cg = hor[1] + (zen[1] - hor[1]) * t; cb = hor[2] + (zen[2] - hor[2]) * t;
          const hb = 1 - e * 9; if (hb > 0) { cr += band[0] * hb; cg += band[1] * hb; cb += band[2] * hb; }
        } else {
          let t = -e * 5; if (t > 1) t = 1;
          cr = hor[0] + (gnd[0] - hor[0]) * t; cg = hor[1] + (gnd[1] - hor[1]) * t; cb = hor[2] + (gnd[2] - hor[2]) * t;
        }
        const cs = (dx * sd[0] + dy * sd[1] + dz * sd[2]) * il;
        if (cs > 0) {
          let g = cs * cs; g *= g; g *= g; g *= g; // cs^16
          const gg = g * glowAmt + cs * cs * cs * glowAmt * 0.18;
          cr += glow[0] * gg; cg += glow[1] * gg; cb += glow[2] * gg;
          if (cs > dCos - dEdge) {
            let a = (cs - (dCos - dEdge)) / dEdge; if (a > 1) a = 1;
            cr += (disc[0] - cr) * a; cg += (disc[1] - cg) * a; cb += (disc[2] - cb) * a;
          }
        }
        const ri = cr >= 2 ? 4095 : cr <= 0 ? 0 : (cr * LS) | 0, gi = cg >= 2 ? 4095 : cg <= 0 ? 0 : (cg * LS) | 0, bi = cb >= 2 ? 4095 : cb <= 0 ? 0 : (cb * LS) | 0;
        color[idx] = 0xff000000 | (lut[bi] << 16) | (lut[gi] << 8) | lut[ri];
      }
    }
  }

  /** world point -> [sx, sy, iw] in internal pixels, or null when behind the camera */
  project(x, y, z) {
    const e = this.eye, px = x - e[0], py = y - e[1], pz = z - e[2];
    const Z = px * this.cf[0] + py * this.cf[1] + pz * this.cf[2];
    if (Z < this.near) return null;
    const X = px * this.cr[0] + py * this.cr[1] + pz * this.cr[2], Y = px * this.cu[0] + py * this.cu[1] + pz * this.cu[2];
    return [this.W / 2 + X / Z * this.kx, this.H / 2 - Y / Z * this.ky, 1 / Z];
  }

  /** Stars: tiny additive points on sky pixels only. */
  stars(dirs, bright, t) {
    const W = this.W, H = this.H, depth = this.depth;
    for (let i = 0; i < dirs.length; i++) {
      const s = dirs[i];
      const Z = s[0] * this.cf[0] + s[1] * this.cf[1] + s[2] * this.cf[2];
      if (Z <= 0.05) continue;
      const X = s[0] * this.cr[0] + s[1] * this.cr[1] + s[2] * this.cr[2], Y = s[0] * this.cu[0] + s[1] * this.cu[1] + s[2] * this.cu[2];
      const sx = W / 2 + X / Z * this.kx, sy = H / 2 - Y / Z * this.ky;
      if (sx < 1 || sy < 1 || sx >= W - 1 || sy >= H - 1) continue;
      const tw = bright * s[3] * (0.65 + 0.35 * Math.sin(t * (1.3 + s[3] * 2) + i));
      const rad = Math.max(0.8, W / 900 * (0.8 + s[3]));
      this.sprite(3, sx, sy, 0, rad * 1.6, 0, [tw, tw, tw * 0.95], 1, true, true);
    }
  }

  /**
   * Screen-space sprite with depth test against the z-buffer.
   * shape: 0 solid disc, 1 heart (outlined), 2 sparkle star, 3 soft glow, 4 soft puff
   * col: linear rgb; additive adds light; skyOnly limits to sky pixels.
   */
  sprite(shape, sx, sy, iw, rad, rot, col, alpha, additive = false, skyOnly = false) {
    if (rad < 0.3 || alpha <= 0.002) return;
    const W = this.W, H = this.H, depth = this.depth, color = this.color, lut = LIN_TO_SRGB, LS = LUT_SCALE, dec = SRGB_TO_LIN;
    const x0 = Math.max(0, Math.floor(sx - rad)), x1 = Math.min(W - 1, Math.ceil(sx + rad));
    const y0 = Math.max(0, Math.floor(sy - rad)), y1 = Math.min(H - 1, Math.ceil(sy + rad));
    if (x0 > x1 || y0 > y1) return;
    const ir = 1 / rad, cs = Math.cos(rot), sn = Math.sin(rot);
    const aa = Math.min(1, 1.4 * ir);
    for (let y = y0; y <= y1; y++) {
      let idx = y * W + x0;
      for (let x = x0; x <= x1; x++, idx++) {
        const dz = depth[idx];
        if (skyOnly ? dz !== 0 : dz > iw) continue;
        const ux0 = (x + 0.5 - sx) * ir, uy0 = (sy - (y + 0.5)) * ir;
        const ux = ux0 * cs - uy0 * sn, uy = ux0 * sn + uy0 * cs;
        let a = 0, cr = col[0], cg = col[1], cb = col[2];
        if (shape === 0) { const dd = Math.sqrt(ux * ux + uy * uy); a = (1 - dd) / aa; }
        else if (shape === 3) { const dd = ux * ux + uy * uy; if (dd < 1) { a = 1 - Math.sqrt(dd); a *= a; } }
        else if (shape === 4) { const dd = ux * ux + uy * uy; if (dd < 1) { a = 1 - dd; a *= a; } }
        else if (shape === 2) {
          const q = Math.sqrt(Math.abs(ux)) + Math.sqrt(Math.abs(uy));
          a = (1 - q) * 3; const dd = ux * ux + uy * uy; if (dd < 0.2) a += (0.2 - dd) * 5;
        } else if (shape === 1) {
          // heart implicit (x^2+y^2-1)^3 - x^2 y^3 <= 0 ; outer = outline, inner = fill
          const hx = ux * 1.22, hy = uy * 1.22 + 0.22;
          const q = hx * hx + hy * hy - 1, fo = q * q * q - hx * hx * hy * hy * hy;
          if (fo <= 0) {
            a = 1;
            const ix = hx * 1.16, iy = (hy - 0.04) * 1.16;
            const qi = ix * ix + iy * iy - 1, fi = qi * qi * qi - ix * ix * iy * iy * iy;
            if (fi > 0) { cr *= 0.42; cg *= 0.42; cb *= 0.42; }
            else { const hlx = ux + 0.36, hly = uy - 0.28; if (hlx * hlx * 1.6 + hly * hly * 3 < 0.035) { cr = cr * 0.3 + 0.75; cg = cg * 0.3 + 0.72; cb = cb * 0.3 + 0.72; } }
          }
        }
        if (a <= 0) continue;
        if (a > 1) a = 1;
        a *= alpha;
        const c = color[idx];
        let r = dec[c & 255], g = dec[(c >> 8) & 255], b = dec[(c >> 16) & 255];
        if (additive) { r += cr * a; g += cg * a; b += cb * a; }
        else { r += (cr - r) * a; g += (cg - g) * a; b += (cb - b) * a; }
        const ri = r >= 2 ? 4095 : (r * LS) | 0, gi = g >= 2 ? 4095 : (g * LS) | 0, bi = b >= 2 ? 4095 : (b * LS) | 0;
        color[idx] = 0xff000000 | (lut[bi] << 16) | (lut[gi] << 8) | lut[ri];
      }
    }
  }

  /** Box-filter ss x ss in linear light into out (RGBA bytes, top row first). */
  resolve(ss, out) {
    const W = this.W, color = this.color;
    if (ss === 1) { out.set(new Uint8Array(color.buffer, 0, out.length)); return out; }
    const ow = (W / ss) | 0, oh = (this.H / ss) | 0, dec = SRGB_TO_LIN, k = 4095 / (ss * ss);
    let o = 0;
    for (let oy = 0; oy < oh; oy++) {
      for (let ox = 0; ox < ow; ox++) {
        let r = 0, g = 0, b = 0;
        for (let sy = 0; sy < ss; sy++) {
          let idx = (oy * ss + sy) * W + ox * ss;
          for (let sx = 0; sx < ss; sx++, idx++) { const c = color[idx]; r += dec[c & 255]; g += dec[(c >> 8) & 255]; b += dec[(c >> 16) & 255]; }
        }
        out[o] = ENC[(r * k) | 0]; out[o + 1] = ENC[(g * k) | 0]; out[o + 2] = ENC[(b * k) | 0]; out[o + 3] = 255;
        o += 4;
      }
    }
    return out;
  }
}
