// Wagyu Empire marketing render engine (PV1). Pure JavaScript, zero dependencies, deterministic per seed.
// API: MARKETING_FRAME section 4.1. See README.md in this folder for the full contract.
import { clamp, rng, hash, lin, DEG, norm3 } from './core.mjs';
import { TriList, Builder } from './mesh.mjs';
import { Raster } from './raster.mjs';
import { SCENES, SCENE_NAMES, TIMES, TIME_NAMES, buildScene } from './scenes.mjs';
import { ACTOR_TYPES, buildActor, actorHeight } from './actors.mjs';
import { buildFx, FX_KINDS } from './fx.mjs';
import { drawHud, HUD_KINDS } from './hud.mjs';

export const VERSION = '1.0.0';
export const CAMERA_MOVES = ['static', 'orbit', 'push_in', 'pull_out', 'pan_left', 'pan_right', 'follow', 'crane_up', 'shake'];

// Interior rooms: the camera is clamped inside these boxes so pull-outs never leave the set.
const ROOMS = {
  barn_interior: { x0: -9.6, x1: 9.6, z0: -8.6, z1: 13.5, h: 6.0 },
  auction_hall: { x0: -12.6, x1: 12.6, z0: -11, z1: 15.5, h: 8.4 },
  butchery_shop: { x0: -8.6, x1: 8.6, z0: -7.6, z1: 11.5, h: 5.1 },
  lab: { x0: -9.6, x1: 9.6, z0: -8.6, z1: 11.5, h: 5.4 },
};

/** Vocabulary and scene metadata (the validator's source of truth). Also available as engine.describe(). */
export function describe() {
  const scenes = {};
  for (const name of SCENE_NAMES) {
    const S = SCENES[name];
    const anchors = {}, anchors3d = {};
    for (const [k, p] of Object.entries(S.anchors)) { anchors[k] = [p[0], p[2]]; anchors3d[k] = p.slice(); }
    scenes[name] = {
      description: S.desc, interior: Boolean(S.interior), bounds: { ...S.bounds }, anchors, anchors3d,
      defaultCamera: { target: S.camera.target.slice(), distance: S.camera.dist, elevationDeg: S.camera.elev, azimuthDeg: S.camera.az },
      panels: S.panels ? Object.keys(S.panels) : [],
      optional: S.optional ? S.optional.slice() : [],
      raisedFloor: name === 'auction_hall' ? 'stage x -8..8, z -10.7..-2.5 at y 0.7' : name === 'title_card' ? 'pedestal radius 3 at y 0.5' : null,
    };
  }
  const actorTypes = {};
  for (const [k, v] of Object.entries(ACTOR_TYPES)) actorTypes[k] = { actions: v.actions.slice(), props: JSON.parse(JSON.stringify(v.props)), height: actorHeight({ type: k }) };
  return {
    engine: 'wagyu-empire-softraster', version: VERSION,
    scenes, times: TIME_NAMES.slice(), actorTypes,
    cameraMoves: CAMERA_MOVES.slice(), fx: FX_KINDS.slice(), hudKinds: HUD_KINDS.slice(),
    conventions: {
      units: '1 unit = 1 metre; ground y = 0; default camera looks from +z toward -z',
      heading: 'degrees; 0 faces +z (toward the default camera), 90 faces +x (screen right). heading = atan2(dx, dz) in degrees',
      actionT: 'seconds since the current action started (cycles loop)',
      anchors: 'anchors are [x, z]; anchors3d are [x, y, z]',
      hud: 'x, y, w, h in 0..1 of width/height; r and ring thick in 0..1 of width',
    },
  };
}

export function createEngine({ width = 540, height = 960, ssaa = 2, seed = 1, reuseOutput = false } = {}) {
  const W = Math.max(8, width | 0), H = Math.max(8, height | 0), ss = clamp(Math.round(ssaa) || 1, 1, 4);
  const IW = W * ss, IH = H * ss;
  const R = new Raster(IW, IH, IW * IH > 1.2e6 ? 2048 : 1024);
  const staticList = new TriList(65536), dynList = new TriList(16384);
  const Bs = new Builder(staticList, null), Bd = new Builder(dynList, null);
  const tanH0 = Math.tan(22 * DEG), tanV0 = Math.tan(21.5 * DEG);
  const tanH = H >= W ? tanH0 : tanV0 * W / H, tanV = H >= W ? tanH0 * H / W : tanV0;
  let out = reuseOutput ? new Uint8Array(W * H * 4) : null;

  let sceneName = null, S = null, T = null, light = null, ctx = null, timeName = null;
  let cast = [], castById = new Map();
  const prev = new Map();
  let clouds = [], starDirs = [];
  let last = { actors: {}, panels: {} };
  const engine = { stats: { ms: 0, tris: 0, staticTris: 0, dynTris: 0 } };

  function setScene({ scene, time = 'day', omit = [] } = {}) {
    if (!SCENES[scene]) throw new Error(`unknown scene "${scene}" (have: ${SCENE_NAMES.join(', ')})`);
    if (!TIMES[time]) throw new Error(`unknown time "${time}" (have: ${TIME_NAMES.join(', ')})`);
    sceneName = scene; timeName = time; S = SCENES[scene]; T = TIMES[time];
    staticList.reset(); Bs.reset();
    Bs.cast = true; Bs.recv = true; Bs.ao = true; Bs.fog = true; Bs.emit = 0; Bs.aoBase = 0;
    ({ ctx, light } = buildScene(Bs, scene, T, (seed * 7 + 13) >>> 0, Array.isArray(omit) ? omit : []));
    const c = S.anchors.center ?? [0, 0, 0];
    R.setLight(light.sun, [c[0], 0, c[2] - 2], S.shadowHalf ?? 26);
    R.shadowClear(); R.shadowDraw(staticList); R.shadowSaveStatic();
    if (S.interior) R.setFog(T.night ? lin('#2A2018') : lin('#6A5A48'), 22, 90, 0.25);
    else R.setFog(T.fog, T.fogStart, T.fogEnd, T.fogMax);
    // clouds + stars (deterministic per seed and scene)
    const rc = rng(seed * 101 + SCENE_NAMES.indexOf(scene) * 7 + 1);
    clouds = [];
    if (!S.interior) for (let i = 0; i < 7; i++) {
      const dist = 95 + rc() * 85, az = (-75 + rc() * 150) * DEG;
      const puffs = []; const np = 4 + Math.floor(rc() * 4);
      for (let k = 0; k < np; k++) puffs.push([(k - np / 2) * (3 + rc() * 2), rc() * 2.5, (rc() - 0.5) * 4, 4 + rc() * 3.5]);
      clouds.push({ x: Math.sin(az) * dist, y: 26 + rc() * 34, z: -Math.cos(az) * dist, s: 1 + rc() * 0.9, puffs, speed: 0.8 + rc() * 0.8 });
    }
    starDirs = [];
    const rs = rng(seed * 3 + 77);
    for (let i = 0; i < 320; i++) { const y = 0.06 + rs() * 0.94, a = rs() * Math.PI * 2, r = Math.sqrt(1 - y * y); starDirs.push([Math.cos(a) * r, y, Math.sin(a) * r, 0.3 + rs() * rs() * 1.2]); }
    prev.clear();
    engine.stats.staticTris = staticList.n;
    return engine;
  }

  function setActors(actors = []) {
    cast = Array.isArray(actors) ? actors.filter((a) => a && typeof a === 'object') : [];
    castById = new Map(cast.map((a, i) => [String(a.id ?? `actor${i}`), a]));
    prev.clear();
    return engine;
  }

  function actorState(a, id, dyn, t, track = true) {
    const at = Array.isArray(a.at) ? a.at : null;
    const x = num(dyn.x, num(a.x, at ? at[0] : 0)), z = num(dyn.z, num(a.z, at ? at[at.length - 1] : 0));
    const st = {
      x, z, y: S.floor(x, z), heading: num(dyn.heading, num(a.heading, 0)), action: dyn.action ?? a.action ?? 'idle',
      actionT: num(dyn.actionT, t), scale: num(dyn.scale, num(a.scale, 1)), visible: dyn.visible ?? a.visible ?? true, speed: 0,
    };
    if (!track) return st;
    if (typeof dyn.speed === 'number') st.speed = dyn.speed;
    else {
      const p = prev.get(id);
      if (p && t > p.t && t - p.t < 0.5) st.speed = Math.hypot(x - p.x, z - p.z) / (t - p.t);
      else if (p && t === p.t) st.speed = p.speed;
    }
    prev.set(id, { t, x, z, speed: st.speed });
    return st;
  }

  function computeCamera(cam, t, states) {
    const def = S.camera;
    let target = def.target.slice(), dist = def.dist, az = def.az, el = def.elev;
    const tg = cam.target;
    let actorTarget = null;
    if (typeof tg === 'string' && states.has(tg)) {
      const st = states.get(tg), a = castById.get(tg), h = actorHeight(a) * (st.scale ?? 1);
      target = [st.x, st.y + h * 0.48, st.z];
      dist = a.type === 'crowd' ? 11 : a.type === 'truck' ? 8 : a.type === 'cow' ? 6.4 * Math.max(0.75, h / 1.85) : ['rancher', 'judge', 'chef'].includes(a.type) ? 3.7 : clamp(h * 2 + 3, 4, 10);
      el = Math.min(el, 14);
      actorTarget = { h, type: a.type };
    } else if (Array.isArray(tg) && tg.length >= 2) {
      target = tg.length === 2 ? [tg[0], 1.0, tg[1]] : [tg[0], tg[1], tg[2]];
      dist = def.dist * 0.6;
    }
    if (typeof cam.distance === 'number') dist = cam.distance;
    // PF: per-video angle variation (director passes small offsets derived from the video id) so two videos
    // that use the same set do not show the identical frame.
    az += num(cam.azOffset, 0); el += num(cam.elOffset, 0);
    const I = clamp(num(cam.intensity, 0.5), 0, 1.5), p = clamp(num(cam.progress, 0), 0, 1);
    let side = 0, roll = 0, shake = [0, 0, 0];
    switch (cam.move ?? 'static') {
      case 'orbit': az += (p - 0.5) * 110 * I; break;
      case 'push_in': dist *= 1 + 0.2 * I - p * 0.6 * I; break;
      case 'pull_out': dist *= 1 - 0.35 * I + p * 0.8 * I; el += p * 6 * I; break;
      // pan travel scales with the shot distance (integration fix): a fixed 9 m slid close-ups of a person
      // (3.7 m away, ~1.5 m half-width visible) completely out of frame. Wide shots keep the original 9 m.
      case 'pan_left': side = (0.5 - p) * Math.min(9, dist * 0.6) * I; break;
      case 'pan_right': side = (p - 0.5) * Math.min(9, dist * 0.6) * I; break;
      // PF: follow looks over fences and props (a low camera lost a running cow behind the fence) and keeps the
      // actor centred: the target IS the actor, so only the elevation and the gentle swing change.
      case 'follow': az += (p - 0.5) * 16 * I; dist *= 0.92; if (actorTarget && !S.interior) el = Math.max(el, 24); break;
      // PF: crane_up on an actor no longer raises the look-at point (the subject slid out of the bottom edge and
      // only the hat was left); it rises around the subject and keeps it framed.
      case 'crane_up': el = el - 9 * I + p * 34 * I; if (!actorTarget) target[1] += p * 1.2 * I; dist *= 1 + 0.15 * p * I; break;
      case 'shake': {
        const k = 0.06 * I * Math.max(1, dist / 8);
        shake = [Math.sin(t * 31) * 0.6 + Math.sin(t * 17.3) * 0.4, Math.sin(t * 27.1 + 1) * 0.6 + Math.sin(t * 13.7) * 0.4, Math.sin(t * 23.3 + 2) * 0.5].map((v) => v * k);
        roll = Math.sin(t * 19.7) * 0.012 * I; break;
      }
    }
    el = clamp(el, -4, 82); dist = Math.max(1.2, dist);
    if (actorTarget) {
      // PF: minimum on-screen subject size: the subject is at least `minFill` of the frame height (default 0.16)
      const minFill = clamp(num(cam.minFill, 0.16), 0.05, 0.6);
      dist = Math.min(dist, actorTarget.h / (2 * tanV * minFill));
      // PF: frameY puts the subject's middle at that screen height (0.5 = centre). The director lowers the subject
      // when text sits in the upper band so the two never overlap. Shifting the look-at point up by the visible
      // half-height times the offset moves the subject down on screen.
      const fy = clamp(num(cam.frameY, 0.5), 0.3, 0.72);
      target = [target[0], target[1] + (fy - 0.5) * 2 * tanV * dist * Math.cos(el * DEG), target[2]];
    }
    const ca = az * DEG, ce = el * DEG;
    let eye = [target[0] + Math.sin(ca) * Math.cos(ce) * dist, target[1] + Math.sin(ce) * dist, target[2] + Math.cos(ca) * Math.cos(ce) * dist];
    const rx = Math.cos(ca), rz = -Math.sin(ca); // horizontal right vector of the orbit
    eye[0] += rx * side; eye[2] += rz * side; target = [target[0] + rx * side, target[1], target[2] + rz * side];
    eye = [eye[0] + shake[0], eye[1] + shake[1], eye[2] + shake[2]];
    const room = ROOMS[sceneName];
    if (room) { eye[0] = clamp(eye[0], room.x0, room.x1); eye[2] = clamp(eye[2], room.z0, room.z1); eye[1] = clamp(eye[1], 0.4, room.h); }
    else eye[1] = Math.max(eye[1], S.floor(eye[0], eye[2]) + 0.35);
    const f = norm3([target[0] - eye[0], target[1] - eye[1], target[2] - eye[2]]);
    let r = norm3([-f[2], 0, f[0]]);
    if (Math.abs(f[1]) > 0.999) r = [1, 0, 0];
    let u = [r[1] * f[2] - r[2] * f[1], r[2] * f[0] - r[0] * f[2], r[0] * f[1] - r[1] * f[0]];
    if (roll) { const c = Math.cos(roll), s = Math.sin(roll); const r2 = [r[0] * c + u[0] * s, r[1] * c + u[1] * s, r[2] * c + u[2] * s]; u = [u[0] * c - r[0] * s, u[1] * c - r[1] * s, u[2] * c - r[2] * s]; r = r2; }
    return { eye, r, u, f, target };
  }

  function frame({ t = 0, camera = {}, actors = {}, fx = [], hud = [] } = {}) {
    if (!S) setScene({ scene: 'ranch_small', time: 'day' });
    const t0 = performance.now();
    const dynMap = actors && typeof actors === 'object' ? actors : {};
    // actor states
    const states = new Map();
    for (let i = 0; i < cast.length; i++) {
      const a = cast[i], id = String(a.id ?? `actor${i}`);
      states.set(id, actorState(a, id, dynMap[id] ?? {}, t));
    }
    const cam = computeCamera(camera ?? {}, t, states);
    R.setCamera(cam.eye, cam.r, cam.u, cam.f, tanH, tanV, 0.08);
    // dynamic geometry
    dynList.reset(); Bd.reset(); Bd.setLight(light);
    Bd.cast = true; Bd.recv = true; Bd.ao = true; Bd.fog = true; Bd.emit = 0;
    const sprites = [];
    // PF: the camera pose is handed to actors so a crowd can drop the members that stand between the lens and the
    // subject (giant faces filled the bottom half of auction shots on pull_out and shake).
    const tgtId = typeof camera?.target === 'string' ? camera.target : null;
    const tgtDepth = (cam.target[0] - cam.eye[0]) * cam.f[0] + (cam.target[1] - cam.eye[1]) * cam.f[1] + (cam.target[2] - cam.eye[2]) * cam.f[2];
    const fxCtx = { sprites, cam: { eye: cam.eye, f: cam.f, targetId: tgtId, targetDepth: tgtDepth } };
    // clouds
    if (clouds.length) {
      Bd.cast = false; Bd.recv = false; Bd.ao = false; Bd.fog = false; Bd.emit = 0.3;
      for (const c of clouds) {
        let x = c.x + t * c.speed; x = ((x + 220) % 440 + 440) % 440 - 220;
        for (const [px, py, pz, r] of c.puffs) Bd.ico(x + px * c.s, c.y + py * c.s, c.z + pz * c.s, r * c.s, r * c.s * 0.55, r * c.s * 0.8, T.cloud, 0);
      }
      Bd.cast = true; Bd.recv = true; Bd.ao = true; Bd.fog = true; Bd.emit = 0;
    }
    // falling sakura petals
    if (ctx.petals.length) {
      Bd.cast = false; Bd.ao = false;
      const pc = lin('#F7C3D2');
      for (let z = 0; z < ctx.petals.length; z++) {
        const P = ctx.petals[z];
        for (let i = 0; i < 12; i++) {
          const h1 = hash(i, z, 11), h2 = hash(i, z, 12), h3 = hash(i, z, 13);
          const k = (t * (0.07 + h3 * 0.05) + h1) % 1;
          const y = P.h * (1 - k) + 0.05, ang = h2 * 6.283;
          const x = P.x + Math.cos(ang) * P.r * (0.3 + h3) + k * 2.5 + Math.sin(t * 1.3 + i) * 0.3, zz = P.z + Math.sin(ang) * P.r * (0.3 + h1);
          Bd.push(); Bd.translate(x, y, zz); Bd.rotY(t * 2 + i); Bd.rotX(t * 3 + i * 2);
          Bd.quad([-0.07, 0, -0.05], [0.07, 0, -0.05], [0.07, 0, 0.05], [-0.07, 0, 0.05], pc);
          Bd.pop();
        }
      }
      Bd.cast = true; Bd.ao = true;
    }
    // actors
    const info = {};
    for (const [id, st] of states) {
      if (!st.visible || !(st.scale > 0)) continue;
      const a = castById.get(id);
      fxCtx.selfId = id;
      info[id] = buildActor(Bd, a, st, t, fxCtx, T.night && !S.interior);
    }
    // effects
    for (const f of Array.isArray(fx) ? fx : []) {
      if (!f || !FX_KINDS.includes(f.kind)) continue;
      let origin = [0, 0, 0], top = 0;
      if (typeof f.at === 'string' && states.has(f.at)) {
        const st = states.get(f.at); origin = [st.x, st.y, st.z]; top = actorHeight(castById.get(f.at)) * (st.scale ?? 1);
      } else if (Array.isArray(f.at)) origin = f.at.length === 2 ? [f.at[0], S.floor(f.at[0], f.at[1]), f.at[1]] : [f.at[0], f.at[1], f.at[2]];
      else origin = cam.target.slice();
      buildFx(Bd, f, origin, top, sprites);
    }
    // shadows: static map + dynamic casters
    R.shadowRestoreStatic(); R.shadowDraw(dynList);
    // main pass
    R.clear(); R.stats.tris = 0;
    R.draw(staticList); R.draw(dynList);
    R.sky(T);
    if (T.night && !S.interior) R.stars(starDirs, 1.4, t);
    // glows (lanterns, tubes, lamps)
    const night = T.night;
    for (let i = 0; i < ctx.glows.length; i++) {
      const g = ctx.glows[i];
      if (g.nightOnly && !night) continue;
      const fl = 1 + 0.07 * Math.sin(t * 7.3 + i * 1.7) + 0.04 * Math.sin(t * 13.1 + i);
      drawSprite({ shape: 3, p: g.p, r: g.r * (night ? 1.25 : 1), col: g.col, a: g.amt * fl * (night ? 1 : 0.7), add: true, front: g.r });
    }
    sprites.sort((A, B2) => depthOf(B2.p) - depthOf(A.p));
    for (const s of sprites) drawSprite(s);
    // resolve + hud
    const res = reuseOutput ? out : new Uint8Array(W * H * 4);
    R.resolve(ss, res);
    if (Array.isArray(hud) && hud.length) drawHud(res, W, H, hud);
    // screen info for the director
    last = { actors: {}, panels: {}, camera: { eye: cam.eye, target: cam.target } };
    for (const [id, st] of states) {
      const fp = proj([st.x, st.y, st.z]), tp = info[id] ? proj(info[id].top) : null;
      const e = { visible: Boolean(info[id]) && Boolean(fp), x: fp ? fp.x : null, y: fp ? fp.y : null, topX: tp ? tp.x : null, topY: tp ? tp.y : null };
      if (info[id] && info[id].panel) e.panel = panelRect(info[id].panel);
      last.actors[id] = e;
    }
    for (const [k, pnl] of Object.entries(S.panels ?? {})) {
      last.panels[k] = panelRect({ c: pnl.c, r: [pnl.c[0] + pnl.w / 2, pnl.c[1], pnl.c[2]], u: [pnl.c[0], pnl.c[1] + pnl.h / 2, pnl.c[2]] });
    }
    engine.stats.ms = performance.now() - t0; engine.stats.tris = R.stats.tris; engine.stats.dynTris = dynList.n;
    return res;
  }

  function depthOf(p) { const e = R.eye; return (p[0] - e[0]) * R.cf[0] + (p[1] - e[1]) * R.cf[1] + (p[2] - e[2]) * R.cf[2]; }
  function drawSprite(s) {
    const Z = depthOf(s.p);
    if (Z < 0.15) return;
    const q = R.project(s.p[0], s.p[1], s.p[2]);
    if (!q) return;
    const rad = s.r * R.kx / Z;
    let Zt = Z;
    if (s.front) Zt = Math.max(0.1, Z - s.front);
    if (s.behind) Zt = Z + s.behind;
    R.sprite(s.shape, q[0], q[1], 1 / Zt, rad, s.rot ?? 0, s.col, s.a ?? 1, Boolean(s.add));
  }
  function proj(p) {
    const q = R.project(p[0], p[1], p[2]);
    if (!q) return null;
    return { x: q[0] / IW, y: q[1] / IH, depth: 1 / q[2], visible: q[0] >= 0 && q[0] < IW && q[1] >= 0 && q[1] < IH };
  }
  function panelRect(p) {
    const c = proj(p.c), r = proj(p.r), u = proj(p.u);
    if (!c || !r || !u) return null;
    const hw = Math.hypot(r.x - c.x, (r.y - c.y) * IH / IW), hh = Math.hypot((u.x - c.x) * IW / IH, u.y - c.y);
    return { x: c.x - hw, y: c.y - hh, w: hw * 2, h: hh * 2, cx: c.x, cy: c.y };
  }

  Object.assign(engine, {
    describe, setScene, setActors, frame,
    /**
     * Project an actor id (feet) or [x,y,z] / [x,z] -> { x, y (0..1), depth, visible }.
     * project(at)                         uses the LAST frame's camera.
     * project(at, camera, t, actors)      (integrator addition) poses the camera for those frame arguments
     *                                     without drawing; for a signboard id it returns the centre of its
     *                                     washi text panel plus `panel: { x, y, w, h, cx, cy }` (0..1).
     * The director uses the second form to place signboard labels before any frame is rendered.
     */
    project(at, camera, t = 0, actors = {}) {
      if (camera && typeof camera === 'object') {
        if (!S) return null;
        const states = new Map();
        for (let i = 0; i < cast.length; i++) {
          const a = cast[i], id = String(a.id ?? `actor${i}`);
          states.set(id, actorState(a, id, (actors && actors[id]) ?? {}, t, false));
        }
        const cam = computeCamera(camera, t, states);
        R.setCamera(cam.eye, cam.r, cam.u, cam.f, tanH, tanV, 0.08);
        if (typeof at === 'string') {
          const st = states.get(at), a = castById.get(at);
          if (!st || !a) return null;
          if (a.type === 'signboard') {
            const s = st.scale ?? 1, hd = st.heading * DEG, cs = Math.cos(hd), sn = Math.sin(hd);
            const bw = clamp(a.w ?? 2.6, 1, 6), bh = clamp(a.h ?? 1.3, 0.6, 3);
            const loc = (lx, ly, lz) => [st.x + (lx * cs + lz * sn) * s, st.y + ly * s, st.z + (-lx * sn + lz * cs) * s];
            const cy = 1.0 + bh / 2;
            const c = loc(0, cy, 0.09), pr = panelRect({ c, r: loc((bw - 0.22) / 2, cy, 0.09), u: loc(0, cy + (bh - 0.22) / 2, 0.09) });
            const p = proj(c);
            return p ? { ...p, visible: p.visible && st.visible !== false, panel: pr } : null;
          }
          const p = proj([st.x, st.y, st.z]);
          if (!p) return null;
          // PF: screen box of the actor (feet to top, approximate width) so the director can keep text off it
          const s = st.scale ?? 1, h = actorHeight(a) * s;
          const n = a.type === 'crowd' ? clamp(Math.round(a.count ?? 12), 1, 200) : 1;
          const ww = ({ cow: 2.4 * clamp(a.size ?? 1, 0.5, 1.5), rancher: 0.9, judge: 0.9, chef: 0.9, crowd: Math.min(n, n > 40 ? 12 : 8) * 0.82, truck: 4.6, crate: 0.9, trophy: 0.8 }[a.type] ?? 1.2) * s;
          const top = proj([st.x, st.y + h, st.z]), mid = [st.x, st.y + h / 2, st.z];
          const pl = proj([mid[0] - cam.r[0] * ww / 2, mid[1], mid[2] - cam.r[2] * ww / 2]), pr = proj([mid[0] + cam.r[0] * ww / 2, mid[1], mid[2] + cam.r[2] * ww / 2]);
          let box = null;
          if (top && pl && pr) box = { x0: Math.min(pl.x, pr.x, p.x), x1: Math.max(pl.x, pr.x, p.x), y0: Math.min(top.y, p.y), y1: Math.max(top.y, p.y) };
          return { ...p, visible: p.visible && st.visible !== false, box };
        }
      }
      if (!R.eye) return null;
      if (typeof at === 'string') { const a = last.actors[at]; return a ? { x: a.x, y: a.y, visible: a.visible } : null; }
      if (Array.isArray(at)) return proj(at.length === 2 ? [at[0], S ? S.floor(at[0], at[1]) : 0, at[1]] : at);
      return null;
    },
    /** Screen-space info from the last frame: actor feet/top points, signboard panels, scene panels (0..1). */
    screenInfo() { return JSON.parse(JSON.stringify(last)); },
    get width() { return W; }, get height() { return H; }, get ssaa() { return ss; },
    get scene() { return sceneName; }, get time() { return timeName; },
  });
  return engine;
}

function num(v, d) { return typeof v === 'number' && Number.isFinite(v) ? v : d; }
