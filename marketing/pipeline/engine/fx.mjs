// Effects. 3D particles (confetti, coins) go into the dynamic triangle list (lit, no shadows); billboards
// (hearts, sparkles, dust, glows) are collected as sprites and drawn depth-tested after the geometry.
// Everything is a pure function of (fx.seed, particle index, age): frames can be rendered in any order.
import { lin, rng } from './core.mjs';

const C = (h) => lin(h);
const CONFETTI = ['#C8372D', '#D4A537', '#F5EEDC', '#2B4162', '#6A994E', '#E88FA8', '#3A9FD5'].map(C);
const COIN = C('#E2B23C'), COIN_RIM = C('#B8861E'), HEART = C('#F0476E'), DUST = C('#CDB48C');
export const FX_KINDS = ['confetti', 'coins', 'hearts', 'sparkles', 'dust'];

/** origin: [x,y,z] of the anchor (actor feet or a point); top: height of the actor (0 for points). */
export function buildFx(B, f, origin, top, sprites) {
  const age = Math.max(0, f.age ?? 0), dur = Math.max(0.05, f.dur ?? 1.5);
  if (age > dur + 2.5) return; // particles linger a little after dur (falling confetti, settling coins)
  const seed = (f.seed ?? 1) >>> 0;
  const [ox, oy, oz] = origin;
  const fadeOut = Math.min(1, Math.max(0, (dur + 0.6 - age) / 0.6));
  const cast = B.cast, ao = B.ao; B.cast = false; B.ao = false;
  switch (f.kind) {
    case 'confetti': {
      const n = 110, k = 2.2, g = 7.5;
      for (let i = 0; i < n; i++) {
        const R = rng(seed * 7919 + i * 31 + 1);
        const birth = R() * Math.min(0.35, dur * 0.3), a = age - birth;
        if (a < 0) continue;
        const ang = R() * Math.PI * 2, sp = 1.5 + R() * 4.5;
        const vx = Math.cos(ang) * sp, vz = Math.sin(ang) * sp * 0.6, vy = 5 + R() * 6;
        const e = (1 - Math.exp(-k * a)) / k;
        const x = ox + vx * e + Math.sin(a * 4 + i) * 0.25, z = oz + vz * e, y = Math.max(0.02, oy + top * 0.6 + 0.5 + (vy + g / k) * e - (g / k) * a);
        const s = fadeOut * (y <= 0.03 ? 0.8 : 1);
        if (s <= 0.01) continue;
        B.push(); B.translate(x, y, z); B.rotY(a * (3 + R() * 5) + i); B.rotX(a * (4 + R() * 6)); B.scale(s);
        const w = 0.09, h = 0.06;
        B.quad([-w, -h, 0], [w, -h, 0], [w, h, 0], [-w, h, 0], CONFETTI[i % CONFETTI.length]);
        B.pop();
      }
      break;
    }
    case 'coins': {
      const n = 18, g = 11;
      for (let i = 0; i < n; i++) {
        const R = rng(seed * 104729 + i * 17 + 3);
        const birth = (i / n) * Math.min(0.5, dur * 0.4), a = age - birth;
        if (a < 0) continue;
        const ang = R() * Math.PI * 2, sp = 1.2 + R() * 2.2, vy = 5.5 + R() * 3;
        const y0 = oy + top * 0.7 + 0.4;
        let y = y0 + vy * a - 0.5 * g * a * a, x = ox + Math.cos(ang) * sp * a, z = oz + Math.sin(ang) * sp * a * 0.7;
        let landed = false;
        const tLand = (vy + Math.sqrt(vy * vy + 2 * g * (y0 - 0.03))) / g;
        if (a > tLand) { landed = true; y = oy + 0.03; x = ox + Math.cos(ang) * sp * tLand; z = oz + Math.sin(ang) * sp * tLand * 0.7; }
        const s = fadeOut;
        if (s <= 0.01) continue;
        B.push(); B.translate(x, y, z); B.scale(s);
        if (!landed) { B.rotY(a * 9 + i); B.rotX(Math.PI / 2); } else B.rotY(i);
        const e0 = B.emit; B.emit = 0.35;
        B.cyl(0, -0.025, 0, 0.17, 0.05, 12, COIN_RIM, COIN);
        B.emit = e0;
        B.pop();
        if (!landed && ((a * 3 + i * 0.37) % 1) < 0.25) sprites.push({ shape: 2, p: [x, y + 0.1, z], r: 0.22 * s, col: [1.6, 1.4, 0.8], a: 1, add: true, rot: a * 3, front: 0.2 });
      }
      break;
    }
    case 'hearts': {
      const n = 7;
      for (let i = 0; i < n; i++) {
        const R = rng(seed * 6007 + i * 13 + 5);
        const birth = (i / n) * Math.max(0.2, dur * 0.6), a = age - birth, life = 1.4 + R() * 0.5;
        if (a < 0 || a > life) continue;
        const pop = a < 0.25 ? Math.sin((a / 0.25) * Math.PI * 0.65) / Math.sin(Math.PI * 0.65) : 1;
        const fade = a > life * 0.7 ? 1 - (a - life * 0.7) / (life * 0.3) : 1;
        const x = ox + (R() - 0.5) * 1.2 + Math.sin(a * 3 + i) * 0.18, y = oy + top + 0.1 + a * (0.8 + R() * 0.4), z = oz + (R() - 0.5) * 0.6;
        sprites.push({ shape: 1, p: [x, y, z], r: (0.26 + R() * 0.1) * pop, col: HEART, a: fade, add: false, rot: Math.sin(a * 4 + i) * 0.25, front: 0.3 });
      }
      break;
    }
    case 'sparkles': {
      const n = 16;
      for (let i = 0; i < n; i++) {
        const R = rng(seed * 3001 + i * 7 + 11);
        const start = R() * dur * 0.8, a = age - start, life = 0.45 + R() * 0.35;
        if (a < 0 || a > life) continue;
        const k = a / life, th = R() * Math.PI * 2, rr = 0.3 + R() * 0.9;
        const x = ox + Math.cos(th) * rr, y = oy + 0.3 + R() * Math.max(1.2, top * 1.1), z = oz + Math.sin(th) * rr * 0.7;
        const gold = R() < 0.6;
        sprites.push({ shape: 2, p: [x, y, z], r: (0.18 + R() * 0.18) * Math.sin(k * Math.PI), col: gold ? [1.7, 1.3, 0.55] : [1.4, 1.4, 1.5], a: 1, add: true, rot: k * 1.5, front: 0.4 });
        sprites.push({ shape: 3, p: [x, y, z], r: 0.3 * Math.sin(k * Math.PI), col: [1.0, 0.8, 0.4], a: 0.35, add: true, front: 0.4 });
      }
      break;
    }
    case 'dust': {
      const n = 12;
      for (let i = 0; i < n; i++) {
        const R = rng(seed * 2003 + i * 19 + 7);
        const birth = R() * Math.min(0.4, dur * 0.4), a = age - birth, life = 0.7 + R() * 0.6;
        if (a < 0 || a > life) continue;
        const k = a / life, th = R() * Math.PI * 2, sp = 0.6 + R() * 1.0;
        const x = ox + Math.cos(th) * (0.3 + sp * k), z = oz + Math.sin(th) * (0.3 + sp * k) * 0.6, y = oy + 0.15 + k * 0.5 + R() * 0.2;
        sprites.push({ shape: 4, p: [x, y, z], r: 0.4 + k * 0.7, col: DUST, a: 0.9 * (1 - k) * Math.min(1, k * 6 + 0.2), add: false, front: 0.2 });
      }
      break;
    }
  }
  B.cast = cast; B.ao = ao;
}
