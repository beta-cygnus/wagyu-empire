// Actors: articulated rigs of boxes / low-poly solids, animated procedurally from actionT (seconds since the
// action started) and t (video time, for ambient motion). Our own chunky toy style: round-headed peg-doll
// people (inspired by wooden folk toys, not by any game avatar) and big-eyed block cattle.
import { lin, clamp, hash, strHash, PALETTE } from './core.mjs';
import { crateMesh } from './scenes.mjs';

const C = (h) => lin(h);
const TAU = Math.PI * 2;
const SUMI = C('#241E1B'), WHITE = C('#F7F4EE'), GOLD = C('#D4A537'), GOLD_L = C('#F0CF6A'), VERM = C('#C8372D');
const SKIN = C('#F2C9A0'), CHEEK = C('#EE9A8E'), BOOT = C('#4A3324'), HAIR = C('#3B2A20'), STRAWC = C('#E6C57F');
const WOOD = C('#8A5A3B'), WOOD_D = C('#4E3426'), WASHI = C('#F5EEDC'), INDIGO = C('#2B4162'), HORN = C('#EFE3C2');

export const COATS = {
  black: { body: C('#463C37'), top: C('#5A4E47'), muzzle: C('#D2AE9E'), ear: C('#9A6F66'), tuft: C('#1C1816'), hoof: C('#171310'), emit: 0 },
  brown: { body: C('#8B5A2B'), top: C('#9D6B39'), muzzle: C('#EBC7AB'), ear: C('#C98E78'), tuft: C('#5E3A1C'), hoof: C('#2A1D14'), emit: 0 },
  red: { body: C('#A4472E'), top: C('#B6573B'), muzzle: C('#F0C4AA'), ear: C('#D98B78'), tuft: C('#6E2C1C'), hoof: C('#2A1D14'), emit: 0 },
  white: { body: C('#EEE8DD'), top: C('#F8F4EB'), muzzle: C('#F2BDB4'), ear: C('#F0A8A2'), tuft: C('#D9CFC0'), hoof: C('#6B5A50'), emit: 0 },
  silver: { body: C('#B4BCC5'), top: C('#D3D9DF'), muzzle: C('#E8CCC4'), ear: C('#D6A9A4'), tuft: C('#8D96A1'), hoof: C('#4E5560'), emit: 0.06 },
  gold: { body: C('#C99A2E'), top: C('#E2B84E'), muzzle: C('#F4DBA6'), ear: C('#E8B88A'), tuft: C('#9A6E16'), hoof: C('#5A4420'), emit: 0.12 },
};
const CROWD_COLS = ['#C8372D', '#2B4162', '#6A994E', '#D4A537', '#E07B39', '#7B4F9E', '#3A6EA5', '#E88FA8', '#2F8F83', '#F5EEDC'].map(C);

export const ACTOR_TYPES = {
  cow: {
    actions: ['idle', 'graze', 'walk', 'run', 'happy', 'sleep', 'eat', 'moo'],
    props: { coat: { enum: Object.keys(COATS) }, size: { type: 'number', min: 0.5, max: 1.5 }, stars: { type: 'number', min: 1, max: 5, integer: true }, accessory: { enum: ['none', 'ribbon', 'crown', 'bell'] } },
  },
  rancher: { actions: ['idle', 'walk', 'wave', 'brush', 'cheer', 'carry', 'point', 'shocked'], props: { outfit: { type: 'string' }, hat: { enum: ['straw', 'cap', 'none'] } } },
  judge: { actions: ['idle', 'walk', 'cheer', 'point'], props: {} },
  chef: { actions: ['idle', 'walk', 'cheer', 'point'], props: {} },
  crowd: { actions: ['idle', 'cheer'], props: { count: { type: 'number', min: 1, max: 200, integer: true } } },
  truck: { actions: ['idle', 'drive'], props: { color: { type: 'string' } } },
  crate: { actions: ['idle'], props: { stack: { type: 'number', min: 1, max: 4, integer: true } } },
  trophy: { actions: ['idle'], props: {} },
  signboard: { actions: ['idle'], props: { label: { type: 'string' }, w: { type: 'number', min: 1, max: 6 }, h: { type: 'number', min: 0.6, max: 3 } } },
};
const HEIGHT = { cow: 1.85, rancher: 2.0, judge: 2.0, chef: 2.35, crowd: 1.9, truck: 2.0, crate: 0.65, trophy: 1.4, signboard: 2.4 };
export const actorHeight = (a) => (HEIGHT[a.type] ?? 1.5) * (a.type === 'cow' ? clamp(a.size ?? 1, 0.5, 1.5) : 1);

/**
 * Build one actor. st = { x, y, z, heading (deg), action, actionT, scale, speed }.
 * fx = { sprites: [] } collects screen sprites (shimmer, headlight glows). Returns { top: [x,y,z], panel? }.
 */
export function buildActor(B, a, st, t, fx, night) {
  const ph = (strHash(String(a.id ?? 'x')) % 1000) / 1000 * TAU;
  B.push();
  B.translate(st.x, st.y, st.z);
  B.rotY((st.heading ?? 0) * Math.PI / 180);
  const sc = st.scale ?? 1;
  if (sc !== 1) B.scale(sc);
  B.aoBase = st.y;
  const wrap0 = B.wrap, sk0 = B.shadowK; B.wrap = 0.45; B.shadowK = 0.7;
  let info;
  switch (a.type) {
    case 'cow': info = cow(B, a, st, t, ph, fx); break;
    case 'rancher': info = figure(B, rancherLook(a), humanPose(st, t, ph, 'rancher')); break;
    case 'judge': info = figure(B, JUDGE_LOOK, humanPose(st, t, ph, 'judge')); break;
    case 'chef': info = figure(B, CHEF_LOOK, humanPose(st, t, ph, 'chef')); break;
    case 'crowd': info = crowd(B, a, st, t, fx); break;
    case 'truck': info = truck(B, a, st, t, fx, night); break;
    case 'crate': { const n = clamp(Math.round(a.stack ?? 1), 1, 4); for (let i = 0; i < n; i++) crateMesh(B, 0, i * 0.63, 0, 1, (hash(i, 7) - 0.5) * 0.4, VERM); info = { h: 0.63 * n }; break; }
    case 'trophy': info = trophy(B, st, t, fx); break;
    case 'signboard': info = signboard(B, a); break;
    default: B.boxb(0, 0, 0, 0.8, 0.8, 0.8, VERM); info = { h: 0.8 };
  }
  const top = B.point(0, info.h ?? 1.5, 0);
  let panel = null;
  if (info.panel) { const p = info.panel; panel = { c: B.point(p.c[0], p.c[1], p.c[2]), r: B.point(p.c[0] + p.w / 2, p.c[1], p.c[2]), u: B.point(p.c[0], p.c[1] + p.h / 2, p.c[2]) }; }
  B.pop();
  B.aoBase = 0; B.wrap = wrap0; B.shadowK = sk0;
  return { top, panel };
}

// ---- cow ---------------------------------------------------------------------------------------------------
function cow(B, a, st, t, ph, fx) {
  const coat = COATS[a.coat] ?? COATS.black;
  const s = clamp(a.size ?? 1, 0.5, 1.5);
  const stars = clamp(Math.round(a.stars ?? 1), 1, 5);
  let act = st.action ?? 'idle';
  const at = Math.max(0, st.actionT ?? 0);
  if (act === 'idle' && st.speed > 0.35) act = st.speed > 3 ? 'run' : 'walk';
  const legs = [0, 0, 0, 0]; // FL FR BL BR (rotX, + swings the hoof backward)
  let bodyY = 0, bodyPitch = 0, headPitch = 0.06, headYaw = 0, tailSwing = Math.sin(t * 1.7 + ph) * 0.25, tailLift = 0.1, earRot = 0, jaw = 0, eyes = 1, breathe = Math.sin(t * 2.1 + ph) * 0.012;
  const twitch = ((t * 0.37 + ph) % 1);
  if (twitch < 0.07) earRot = Math.sin(twitch / 0.07 * Math.PI * 3) * 0.45;
  switch (act) {
    case 'idle': headYaw = Math.sin(t * 0.45 + ph) * 0.18; headPitch = 0.04 + Math.sin(t * 0.7 + ph) * 0.04; break;
    case 'graze': {
      const cyc = (at + ph) % 6, up = cyc > 4.8 ? Math.sin((cyc - 4.8) / 1.2 * Math.PI) : 0;
      headPitch = 1.0 + 0.09 * Math.sin(at * 6.5) - up * 0.95; headYaw = Math.sin(at * 0.8 + ph) * 0.12; bodyPitch = 0.04;
      tailSwing = Math.sin(t * 2.3 + ph) * 0.4; jaw = Math.max(0, Math.sin(at * 9)) * 0.12; break;
    }
    case 'eat': headPitch = 0.72 + 0.08 * Math.abs(Math.sin(at * 7)); jaw = Math.max(0, Math.sin(at * 10)) * 0.16; tailSwing = Math.sin(t * 2.6 + ph) * 0.35; break;
    case 'walk': {
      const p = at * TAU * 1.4, sw = Math.sin(p) * 0.42;
      legs[0] = sw; legs[3] = sw; legs[1] = -sw; legs[2] = -sw;
      bodyY = Math.abs(Math.sin(p)) * 0.04; headPitch = 0.14 + Math.sin(p * 2) * 0.05; tailSwing = Math.sin(p) * 0.25; break;
    }
    case 'run': {
      const p = at * TAU * 2.4;
      legs[0] = Math.sin(p) * 0.8; legs[1] = Math.sin(p + 0.5) * 0.8; legs[2] = Math.sin(p + Math.PI) * 0.75; legs[3] = Math.sin(p + Math.PI + 0.5) * 0.75;
      bodyY = 0.1 + Math.abs(Math.sin(p)) * 0.12; bodyPitch = Math.sin(p) * 0.08; headPitch = -0.05 + Math.sin(p) * 0.08; tailLift = 0.9; tailSwing = Math.sin(p * 2) * 0.2; break;
    }
    case 'happy': {
      const k = (at * 1.7) % 1, hop = Math.sin(k * Math.PI);
      bodyY = 0.6 * hop; legs[0] = legs[1] = -0.55 * hop; legs[2] = legs[3] = 0.55 * hop;
      bodyPitch = -Math.cos(k * Math.PI) * 0.12; headPitch = -0.3; tailLift = 1.3; tailSwing = Math.sin(t * 16) * 0.35; earRot = -0.35 + Math.sin(t * 12) * 0.15; jaw = 0.1; break;
    }
    case 'sleep': {
      bodyY = -0.47; legs[0] = legs[1] = -1.5; legs[2] = legs[3] = 1.5; headPitch = 0.42; headYaw = 0.25; eyes = 0; tailSwing = 0.6; tailLift = 0.05;
      breathe = Math.sin(t * 1.1 + ph) * 0.03; earRot = 0.25; break;
    }
    case 'moo': {
      const k = (at % 2.6) / 2.6, env = k < 0.6 ? Math.sin(k / 0.6 * Math.PI) : 0;
      headPitch = 0.05 - 0.55 * env; jaw = 0.42 * env; bodyPitch = -0.05 * env; earRot = -0.3 * env; tailLift = 0.1 + 0.4 * env; break;
    }
  }
  B.scale(s);
  const emit0 = B.emit;
  const shimmer = stars >= 5 ? 0.5 + 0.5 * Math.sin(t * 5 + ph) : 0;
  B.emit = coat.emit + shimmer * (a.coat === 'gold' || a.coat === 'silver' || a.coat === 'white' ? 0.22 : 0.08);
  const legCol = coat.body, legTop = 0.62;
  // legs (pivot at the hip, + rotX swings the hoof backward)
  const LP = [[0.3, 0.47], [-0.3, 0.47], [0.3, -0.47], [-0.3, -0.47]];
  for (let i = 0; i < 4; i++) {
    B.push(); B.translate(LP[i][0], legTop + bodyY, LP[i][1]); B.rotX(legs[i]);
    B.box(0, -0.26, 0, 0.3, 0.54, 0.3, legCol);
    B.box(0, -0.55, 0, 0.32, 0.13, 0.32, coat.hoof);
    B.pop();
  }
  // body
  B.push(); B.translate(0, 1.0 + bodyY, 0); B.rotX(bodyPitch); B.scale(1, 1 + breathe, 1);
  B.box(0, 0, 0, 1.0, 0.84, 1.48, coat.body, coat.top);
  B.box(0, -0.33, 0.04, 0.86, 0.22, 1.1, coat.body);
  if (a.coat === 'black' || a.coat === 'brown' || a.coat === 'red') B.box(0, 0.43, -0.08, 0.52, 0.04, 0.85, coat.top);
  // tail
  B.push(); B.translate(0, 0.32, -0.75); B.rotX(-tailLift); B.rotZ(tailSwing);
  B.box(0, -0.28, -0.02, 0.09, 0.56, 0.09, coat.body); B.box(0, -0.62, -0.02, 0.17, 0.19, 0.17, coat.tuft);
  B.pop();
  // head: big and chunky (toy proportions)
  B.push(); B.translate(0, 0.22, 0.72); B.rotY(headYaw); B.rotX(headPitch);
  B.box(0, 0.2, 0.32, 0.8, 0.7, 0.62, coat.body, coat.top);
  B.box(0, 0.58, 0.34, 0.4, 0.08, 0.34, coat.tuft);                                  // forelock
  // muzzle with a hinged jaw
  B.box(0, 0.06, 0.7, 0.64, 0.27, 0.2, coat.muzzle);
  B.push(); B.translate(0, -0.06, 0.58); B.rotX(jaw); B.box(0, -0.04, 0.12, 0.58, 0.1, 0.24, coat.muzzle); B.pop();
  B.box(0.15, 0.11, 0.805, 0.1, 0.08, 0.02, SUMI); B.box(-0.15, 0.11, 0.805, 0.1, 0.08, 0.02, SUMI);
  for (const sx of [1, -1]) {
    // eyes sit on the front corners of the head so one eye per side reads from the front AND in profile
    if (eyes) {
      B.box(sx * 0.345, 0.31, 0.585, 0.14, 0.22, 0.14, WHITE);
      B.box(sx * 0.37, 0.3, 0.61, 0.11, 0.15, 0.11, SUMI);
      B.box(sx * 0.405, 0.35, 0.645, 0.045, 0.05, 0.045, WHITE);
    } else B.box(sx * 0.36, 0.28, 0.6, 0.13, 0.04, 0.13, SUMI);
    // ears
    B.push(); B.translate(sx * 0.4, 0.38, 0.27); B.rotZ(sx * (-0.35 + earRot));
    B.box(sx * 0.17, 0, 0, 0.34, 0.09, 0.22, coat.body); B.box(sx * 0.2, 0.035, 0.01, 0.24, 0.04, 0.14, coat.ear);
    B.pop();
    // horns
    B.push(); B.translate(sx * 0.29, 0.55, 0.24); B.rotZ(sx * -0.5); B.box(0, 0.08, 0, 0.11, 0.18, 0.11, HORN); B.pop();
  }
  B.emit = emit0;
  // accessories
  const acc = a.accessory ?? 'none';
  if (acc === 'ribbon') {
    for (const sx of [1, -1]) { B.push(); B.translate(sx * 0.15, 0.66, 0.2); B.rotZ(sx * -0.35); B.box(0, 0, 0, 0.26, 0.19, 0.09, VERM); B.pop(); }
    B.box(0, 0.66, 0.2, 0.1, 0.11, 0.11, C('#A82820'));
  } else if (acc === 'crown') {
    const e = B.emit; B.emit = 0.25;
    B.box(0, 0.63, 0.42, 0.46, 0.13, 0.08, GOLD); B.box(0, 0.63, 0.2, 0.46, 0.13, 0.06, GOLD);
    B.box(0.21, 0.63, 0.31, 0.06, 0.13, 0.22, GOLD); B.box(-0.21, 0.63, 0.31, 0.06, 0.13, 0.22, GOLD);
    for (const [cx, cz] of [[0.2, 0.43], [-0.2, 0.43], [0, 0.43], [0.2, 0.2], [-0.2, 0.2]]) B.cone(cx, 0.69, cz, 0.065, 0.17, 4, GOLD_L);
    B.emit = e;
    B.box(0, 0.65, 0.465, 0.09, 0.09, 0.03, VERM);
  } else if (acc === 'bell') {
    B.box(0, -0.08, 0.1, 0.84, 0.14, 0.36, VERM);
    const e = B.emit; B.emit = 0.2;
    B.push(); B.translate(0, -0.15, 0.3); B.rotZ(Math.sin(t * 5 + ph) * 0.25);
    B.frustum(0, -0.22, 0, 0.14, 0.075, 0.2, 8, GOLD); B.ico(0, -0.24, 0, 0.055, 0.045, 0.055, C('#6B4A1A'));
    B.pop(); B.emit = e;
  }
  B.pop(); // head
  B.pop(); // body
  if (stars >= 5) {
    // gold shimmer: a soft aura behind the silhouette + twinkling sparkles
    const c = B.point(0, 1.1, 0);
    fx.sprites.push({ shape: 3, p: c, r: 1.7 * s, col: [1.0, 0.7, 0.16], a: 0.55 + 0.25 * shimmer, add: true, behind: 1.2 * s });
    for (let i = 0; i < 7; i++) {
      const k = (t * 0.9 + i * 0.37 + ph) % 1;
      const sp = B.point((hash(i, Math.floor(t * 0.9 + i * 0.37 + ph), 3) - 0.5) * 1.3, 0.8 + hash(i, Math.floor(t * 0.9 + i * 0.37 + ph), 5) * 1.1, (hash(i, Math.floor(t * 0.9 + i * 0.37 + ph), 9) - 0.5) * 1.9);
      fx.sprites.push({ shape: 2, p: sp, r: 0.3 * s * Math.sin(k * Math.PI), col: [1.8, 1.4, 0.55], a: 1, add: true, rot: t * 2 + i, front: 0.6 * s });
    }
  }
  return { h: (act === 'sleep' ? 1.3 : 1.85) };
}

// ---- people --------------------------------------------------------------------------------------------------
function colorFrom(v, fallback) {
  if (typeof v !== 'string' && !Array.isArray(v)) return C(fallback);
  if (typeof v === 'string' && !PALETTE[v.toLowerCase()] && !/^#?[0-9a-f]{3}([0-9a-f]{3})?$/i.test(v)) return C(fallback);
  return lin(v, fallback);
}
function rancherLook(a) {
  const outfit = colorFrom(a.outfit, '#C8372D');
  return { outfit, pants: C('#3A4F7A'), hat: a.hat ?? 'straw', hatCol: outfit, extra: 'scarf', hair: HAIR };
}
const JUDGE_LOOK = { outfit: C('#2B4162'), pants: C('#2A2A33'), hat: 'judge', extra: 'judge', hair: C('#8C8A88') };
const CHEF_LOOK = { outfit: C('#F4F1EA'), pants: C('#3B3B44'), hat: 'chef', extra: 'chef', hair: HAIR };

/** Pose for figure(): arms are [rotX, rotZ] (rotX < 0 = forward, rotZ < 0 raises the RIGHT arm, > 0 the LEFT). */
function humanPose(st, t, ph, kind) {
  let act = st.action ?? 'idle';
  const at = Math.max(0, st.actionT ?? 0);
  const moving = st.speed > 0.3;
  if (act === 'idle' && moving) act = 'walk';
  const P = { legL: 0, legR: 0, armL: [0, 0.1], armR: [0, -0.1], bodyY: Math.sin(t * 2 + ph) * 0.008, lean: 0, headPitch: Math.sin(t * 0.6 + ph) * 0.04, headYaw: Math.sin(t * 0.4 + ph) * 0.12, mouth: 0, eyes: 1, prop: null };
  const walkLegs = (f) => { const p = at * TAU * f, s = Math.sin(p); P.legL = s * 0.55; P.legR = -s * 0.55; P.bodyY = Math.abs(Math.cos(p)) * 0.045; return s; };
  if ((t * 0.31 + ph) % 1 < 0.025) P.eyes = 0; // blink
  switch (act) {
    case 'walk': { const s = walkLegs(1.7); P.armL = [-s * 0.5, 0.1]; P.armR = [s * 0.5, -0.1]; P.headYaw = 0; break; }
    case 'wave': P.armR = [-0.2, -(2.55 + 0.38 * Math.sin(at * 9))]; P.headYaw = 0.1; P.mouth = 1; P.lean = -0.04; break;
    case 'brush': P.armR = [-1.15 + 0.3 * Math.sin(at * 7), -0.15]; P.armL = [-0.3, 0.25]; P.lean = 0.12; P.headPitch = 0.2; P.prop = 'brush'; P.mouth = 1; break;
    case 'cheer': {
      const k = (at * 1.6) % 1; P.bodyY = 0.3 * Math.sin(k * Math.PI);
      P.armR = [0, -(2.75 + 0.2 * Math.sin(at * 12))]; P.armL = [0, 2.75 + 0.2 * Math.sin(at * 12 + 1)]; P.mouth = 2; P.headPitch = -0.15;
      P.legL = 0.25 * Math.sin(k * Math.PI); P.legR = -0.25 * Math.sin(k * Math.PI); break;
    }
    case 'carry': { if (moving) walkLegs(1.5); P.armR = [-1.3, 0.15]; P.armL = [-1.3, -0.15]; P.prop = kind === 'rancher' ? 'bale' : 'crate'; P.lean = -0.05; break; }
    case 'point': P.armR = [-1.65, -0.05]; P.armL = [0.2, 0.55]; P.lean = 0.05; P.mouth = 1; P.headYaw = 0; break;
    case 'shocked': {
      const j = at < 0.4 ? Math.sin(at / 0.4 * Math.PI) : 0;
      P.bodyY = 0.22 * j; P.lean = -0.16; P.armR = [-0.3, -1.9 - Math.sin(at * 20) * 0.08]; P.armL = [-0.3, 1.9 + Math.sin(at * 20) * 0.08]; P.mouth = 3; P.eyes = 2; P.headPitch = -0.1; P.headYaw = 0; break;
    }
  }
  return P;
}

function figure(B, L, P) {
  const legLen = 0.46;
  // legs + boots
  for (const [sx, rot] of [[0.14, P.legL], [-0.14, P.legR]]) {
    B.push(); B.translate(sx, 0.52 + P.bodyY, 0); B.rotX(rot);
    B.cyl(0, -legLen, 0, 0.105, legLen, 7, L.pants);
    B.box(0, -0.47, 0.05, 0.21, 0.14, 0.32, BOOT);
    B.pop();
  }
  B.push(); B.translate(0, 0.5 + P.bodyY, 0); B.rotX(P.lean);
  // body: tapered peg-doll torso
  B.frustum(0, 0, 0, 0.32, 0.25, 0.68, 8, L.outfit, null, Math.PI / 8);
  B.frustum(0, 0.1, 0, 0.325, 0.31, 0.1, 8, L.extra === 'chef' ? C('#C8372D') : C('#3A2A22'), null, Math.PI / 8);
  if (L.extra === 'scarf') B.frustum(0, 0.6, 0, 0.27, 0.2, 0.1, 8, C('#F5EEDC'), null, Math.PI / 8);
  if (L.extra === 'chef') { B.frustum(0, 0.58, 0, 0.27, 0.21, 0.12, 8, VERM, null, Math.PI / 8); B.box(0, 0.32, 0.27, 0.06, 0.06, 0.04, SUMI); B.box(0, 0.44, 0.25, 0.06, 0.06, 0.04, SUMI); }
  if (L.extra === 'judge') { B.box(0.09, 0.36, 0.265, 0.07, 0.6, 0.04, GOLD); B.box(-0.09, 0.36, 0.265, 0.07, 0.6, 0.04, GOLD); }
  B.cyl(0, 0.66, 0, 0.12, 0.08, 6, SKIN);
  // arms
  for (const side of [1, -1]) {
    const arm = side > 0 ? P.armL : P.armR; // character's left is +x (facing +z)
    B.push(); B.translate(side * 0.3, 0.6, 0); B.rotZ(arm[1]); B.rotX(arm[0]);
    B.cyl(0, -0.44, 0, 0.078, 0.44, 6, L.outfit);
    B.ico(0, -0.5, 0, 0.1, 0.1, 0.1, SKIN);
    if (side < 0 && P.prop === 'brush') { B.box(0, -0.58, 0.08, 0.1, 0.08, 0.3, WOOD); B.box(0, -0.64, 0.08, 0.14, 0.06, 0.32, C('#D9C9A0')); }
    if (side > 0 && L.extra === 'judge' && P.armL[1] < 1.5) { B.box(0.02, -0.5, 0.14, 0.04, 0.42, 0.32, WOOD_D); B.box(0.045, -0.5, 0.14, 0.02, 0.36, 0.27, WASHI); }
    B.pop();
  }
  if (P.prop === 'bale' || P.prop === 'crate') {
    if (P.prop === 'bale') { B.box(0, 0.42, 0.55, 0.8, 0.42, 0.5, STRAWC, C('#EED596')); B.box(0.18, 0.42, 0.55, 0.05, 0.43, 0.51, C('#B8963F')); B.box(-0.18, 0.42, 0.55, 0.05, 0.43, 0.51, C('#B8963F')); }
    else crateMesh(B, 0, 0.18, 0.55, 0.65, 0, VERM);
  }
  // head
  B.push(); B.translate(0, 0.98, 0); B.rotY(P.headYaw); B.rotX(P.headPitch);
  B.ico(0, 0, 0, 0.35, 0.34, 0.34, SKIN, 1);
  const ew = P.eyes === 2 ? 0.1 : 0.075, eh = P.eyes === 0 ? 0.025 : P.eyes === 2 ? 0.13 : 0.105;
  B.box(0.12, 0.03, 0.315, ew, eh, 0.04, SUMI); B.box(-0.12, 0.03, 0.315, ew, eh, 0.04, SUMI);
  if (P.eyes) { B.box(0.135, 0.06, 0.335, 0.025, 0.025, 0.02, WHITE); B.box(-0.105, 0.06, 0.335, 0.025, 0.025, 0.02, WHITE); }
  B.box(0.21, -0.07, 0.27, 0.1, 0.055, 0.04, CHEEK); B.box(-0.21, -0.07, 0.27, 0.1, 0.055, 0.04, CHEEK);
  if (P.mouth === 1) B.box(0, -0.12, 0.31, 0.1, 0.03, 0.04, SUMI);
  else if (P.mouth === 2) { B.box(0, -0.13, 0.305, 0.15, 0.08, 0.04, C('#7A2A22')); }
  else if (P.mouth === 3) B.box(0, -0.14, 0.31, 0.08, 0.11, 0.04, C('#5A1E18'));
  else B.box(0, -0.12, 0.315, 0.06, 0.025, 0.03, C('#8A4A3A'));
  if (L.extra === 'judge') B.box(0, -0.06, 0.33, 0.2, 0.05, 0.04, C('#9A958E'));
  // hair + hat
  if (L.hat !== 'chef') B.ico(0, 0.15, -0.09, 0.355, 0.27, 0.32, L.hair, 1);
  if (L.hat === 'straw') {
    B.cyl(0, 0.24, 0, 0.6, 0.05, 14, STRAWC, C('#EBD08E'));
    B.frustum(0, 0.28, 0, 0.28, 0.23, 0.22, 10, STRAWC, C('#EBD08E'));
    B.cyl(0, 0.29, 0, 0.285, 0.07, 10, VERM);
  } else if (L.hat === 'cap') {
    B.ico(0, 0.2, -0.02, 0.36, 0.22, 0.36, L.hatCol, 1);
    B.box(0, 0.2, 0.34, 0.42, 0.05, 0.3, L.hatCol);
    B.box(0, 0.39, -0.02, 0.07, 0.05, 0.07, WHITE);
  } else if (L.hat === 'chef') {
    B.ico(0, 0.15, -0.09, 0.355, 0.27, 0.32, HAIR, 1);
    B.cyl(0, 0.22, 0, 0.3, 0.34, 12, WHITE);
    B.ico(0, 0.62, 0, 0.4, 0.22, 0.4, WHITE, 1);
  } else if (L.hat === 'judge') {
    B.cyl(0, 0.25, 0, 0.42, 0.04, 12, SUMI);
    B.frustum(0, 0.28, 0, 0.27, 0.25, 0.2, 12, SUMI, null);
    B.cyl(0, 0.29, 0, 0.275, 0.05, 12, GOLD);
  }
  B.pop(); // head
  B.pop(); // body
  return { h: L.hat === 'chef' ? 2.35 : 2.0 };
}

// ---- crowd ----------------------------------------------------------------------------------------------------
function crowd(B, a, st, t, fx) {
  // PF: rows build away from the default camera (-z, "behind the anchor"); members between the lens and a camera
  // target that is not this crowd are skipped, as are members closer than 1.6 m to the lens.
  const cam = fx?.cam;
  const occludes = (lx, lz) => {
    if (!cam) return false;
    const p = B.point(lx, 1.0, lz);
    const d = (p[0] - cam.eye[0]) * cam.f[0] + (p[1] - cam.eye[1]) * cam.f[1] + (p[2] - cam.eye[2]) * cam.f[2];
    if (d < 1.6) return true;
    return Boolean(cam.targetId && cam.targetId !== fx.selfId && d < cam.targetDepth * 0.72);
  };
  const n = clamp(Math.round(a.count ?? 12), 1, 200);
  const cols = Math.min(n, n > 40 ? 12 : 8), rows = Math.ceil(n / cols);
  const cheer = st.action === 'cheer', at = Math.max(0, st.actionT ?? 0);
  const seed = strHash(String(a.id ?? 'crowd'));
  for (let i = 0; i < n; i++) {
    const r = Math.floor(i / cols), c = i % cols, rowCount = r === rows - 1 ? n - r * cols : cols;
    const x = (c - (rowCount - 1) / 2) * 0.82 + (hash(i, seed, 1) - 0.5) * 0.25 + (r % 2) * 0.2;
    const z = -r * 0.95 + (hash(i, seed, 2) - 0.5) * 0.2;
    if (occludes(x, z)) continue;
    const ph = hash(i, seed, 3) * TAU, col = CROWD_COLS[Math.floor(hash(i, seed, 4) * CROWD_COLS.length)];
    const hgt = 0.88 + hash(i, seed, 5) * 0.2;
    let bob = Math.sin(t * 1.6 + ph) * 0.01, armZ = 0.15, armX = 0;
    if (cheer) { const k = (at * (1.4 + hash(i, seed, 6) * 0.6) + ph) % 1; bob = 0.18 * Math.sin(k * Math.PI); armZ = 2.5 + 0.3 * Math.sin(t * 10 + ph); }
    B.push(); B.translate(x, bob, z); B.rotY((hash(i, seed, 7) - 0.5) * 0.5); B.scale(hgt);
    B.boxb(0, 0, 0, 0.36, 0.5, 0.22, C('#3A3A46'));
    B.frustum(0, 0.48, 0, 0.29, 0.22, 0.6, 6, col, null, Math.PI / 6);
    for (const sd of [1, -1]) { B.push(); B.translate(sd * 0.27, 1.02, 0); B.rotZ(sd * armZ); B.rotX(armX); B.box(0, -0.2, 0, 0.13, 0.42, 0.13, col); B.box(0, -0.44, 0, 0.14, 0.12, 0.14, SKIN); B.pop(); }
    B.ico(0, 1.38, 0, 0.3, 0.29, 0.29, SKIN);
    B.ico(0, 1.47, -0.05, 0.31, 0.24, 0.29, hash(i, seed, 8) < 0.5 ? HAIR : C('#6B4A33'));
    B.box(0.1, 1.4, 0.27, 0.06, 0.08, 0.03, SUMI); B.box(-0.1, 1.4, 0.27, 0.06, 0.08, 0.03, SUMI);
    if (cheer) B.box(0, 1.27, 0.27, 0.1, 0.06, 0.03, C('#7A2A22'));
    B.pop();
  }
  return { h: 1.9 };
}

// ---- vehicles and props -------------------------------------------------------------------------------------
function truck(B, a, st, t, fx, night) {
  const body = colorFrom(a.color, '#F1EFEA');
  const drive = st.action === 'drive' || st.speed > 0.5, at = Math.max(0, st.actionT ?? 0);
  const glass = C('#2E4660'), tire = C('#232022'), hub = C('#B8C2C9'), grey = C('#6E6E73');
  const bob = drive ? Math.sin(t * 13) * 0.018 : Math.sin(t * 38) * 0.006;
  const spin = drive ? at * 9 : 0;
  for (const [x, z] of [[0.74, 1.1], [-0.74, 1.1], [0.74, -1.05], [-0.74, -1.05]]) {
    B.push(); B.translate(x, 0.34, z); B.rotX(spin); B.rotZ(Math.PI / 2);
    B.cyl(0, -0.13, 0, 0.34, 0.26, 10, tire, hub);
    B.pop();
  }
  B.push(); B.translate(0, bob, 0);
  B.box(0, 0.55, 0, 1.5, 0.22, 3.3, grey);
  B.boxb(0, 0.62, 1.08, 1.58, 1.18, 1.22, body, body, body);
  B.box(0, 1.84, 1.0, 1.5, 0.1, 1.12, body);
  const e = B.emit; B.emit = 0.15;
  B.box(0, 1.37, 1.695, 1.36, 0.52, 0.04, glass); B.box(0.8, 1.37, 1.02, 0.04, 0.46, 0.85, glass); B.box(-0.8, 1.37, 1.02, 0.04, 0.46, 0.85, glass);
  B.emit = night ? 1.6 : 0.3;
  B.box(0.56, 0.9, 1.7, 0.28, 0.18, 0.04, C('#FFF4C8')); B.box(-0.56, 0.9, 1.7, 0.28, 0.18, 0.04, C('#FFF4C8'));
  B.emit = e;
  B.box(0, 0.62, 1.74, 1.64, 0.18, 0.12, grey);
  B.box(0, 1.02, 1.71, 0.6, 0.1, 0.03, VERM);
  // bed
  B.boxb(0, 0.66, -0.66, 1.6, 0.1, 2.1, body);
  B.box(0.77, 0.98, -0.66, 0.06, 0.44, 2.1, body); B.box(-0.77, 0.98, -0.66, 0.06, 0.44, 2.1, body); B.box(0, 0.98, -1.69, 1.6, 0.44, 0.06, body);
  B.box(0, 0.98, 0.39, 1.6, 0.44, 0.06, body);
  crateMesh(B, 0.35, 0.76, -0.3, 0.75, 0.1, VERM); crateMesh(B, -0.35, 0.76, -1.0, 0.75, -0.2, VERM); B.box(-0.3, 0.98, -0.25, 0.75, 0.42, 0.55, STRAWC);
  B.pop();
  if (night) for (const sx of [0.56, -0.56]) fx.sprites.push({ shape: 3, p: B.point(sx, 0.9, 1.78), r: 0.7, col: [1.0, 0.92, 0.7], a: 0.8, add: true, front: 0.1 });
  return { h: 2.0 };
}

function trophy(B, st, t, fx) {
  const e = B.emit;
  B.boxb(0, 0, 0, 0.75, 0.38, 0.75, WOOD_D, C('#6A4A36'));
  B.boxb(0, 0.12, 0, 0.77, 0.1, 0.77, GOLD);
  B.push(); B.translate(0, 0.38, 0); B.rotY(t * 0.6);
  B.emit = 0.22;
  B.frustum(0, 0, 0, 0.22, 0.12, 0.12, 10, GOLD);
  B.cyl(0, 0.12, 0, 0.06, 0.3, 8, GOLD);
  B.frustum(0, 0.42, 0, 0.12, 0.34, 0.5, 12, GOLD_L, GOLD);
  for (const sx of [1, -1]) { B.box(sx * 0.37, 0.75, 0, 0.07, 0.3, 0.07, GOLD); B.box(sx * 0.3, 0.88, 0, 0.18, 0.06, 0.07, GOLD); B.box(sx * 0.3, 0.62, 0, 0.14, 0.06, 0.07, GOLD); }
  B.emit = e;
  B.box(0, 0.65, 0.27, 0.16, 0.16, 0.04, VERM);
  B.pop();
  const k = (t * 1.3) % 1;
  fx.sprites.push({ shape: 2, p: B.point(0.22, 1.2, 0.2), r: 0.22 * Math.sin(k * Math.PI), col: [1.6, 1.4, 0.8], a: 1, add: true, rot: t, front: 0.4 });
  return { h: 1.4 };
}

function signboard(B, a) {
  const w = clamp(a.w ?? 2.6, 1, 6), h = clamp(a.h ?? 1.3, 0.6, 3), y0 = 1.0;
  for (const sx of [1, -1]) B.boxb(sx * (w / 2 - 0.12), 0, -0.02, 0.16, y0 + h + 0.15, 0.16, WOOD_D);
  B.box(0, y0 + h / 2, 0, w, h, 0.12, WOOD);
  B.box(0, y0 + h / 2, 0.065, w - 0.22, h - 0.22, 0.03, WASHI);
  B.wedge(0, y0 + h + 0.2, 0, w + 0.3, 0.3, 0.5, C('#46505E'), C('#46505E'));
  return { h: y0 + h + 0.35, panel: { c: [0, y0 + h / 2, 0.085], w: w - 0.22, h: h - 0.22 } };
}
