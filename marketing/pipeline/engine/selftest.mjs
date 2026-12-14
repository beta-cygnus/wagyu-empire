// Engine self-test: renders every scene / time / actor action / fx / hud kind at draft resolution, writes raw
// RGBA + PNG (via ffmpeg, -threads 2, one process at a time) and contact sheets to marketing/out/engine_selftest/,
// and measures milliseconds per frame.
//   node marketing/pipeline/engine/selftest.mjs [--only <group>] [--no-png] [--perf] [--full]
// groups: scenes, times, cows, people, props, fx, hud, cameras
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { createEngine, describe } from './index.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const OUT = path.resolve(HERE, '..', '..', 'out', 'engine_selftest');
fs.mkdirSync(OUT, { recursive: true });
const args = process.argv.slice(2);
const only = args.includes('--only') ? args[args.indexOf('--only') + 1] : null;
const noPng = args.includes('--no-png');
const W = 540, H = 960;
const timings = {};

function savePng(name, buf, w = W, h = H) {
  const raw = path.join(OUT, name + '.rgba');
  fs.writeFileSync(raw, buf);
  if (noPng) return;
  execFileSync('ffmpeg', ['-y', '-loglevel', 'error', '-threads', '2', '-f', 'rawvideo', '-pix_fmt', 'rgba', '-s', `${w}x${h}`, '-i', raw, path.join(OUT, name + '.png')]);
  fs.unlinkSync(raw);
}
/** Tile frames (each W x H) into a sheet, downscaled by `down`. */
function sheet(name, frames, cols, down = 2) {
  const tw = W / down, th = H / down, rows = Math.ceil(frames.length / cols);
  const sw = tw * cols, sh = th * rows, buf = new Uint8Array(sw * sh * 4);
  frames.forEach((f, i) => {
    const ox = (i % cols) * tw, oy = Math.floor(i / cols) * th;
    for (let y = 0; y < th; y++) for (let x = 0; x < tw; x++) {
      const o = ((oy + y) * sw + ox + x) * 4;
      for (let c = 0; c < 4; c++) {
        let s = 0;
        for (let dy = 0; dy < down; dy++) for (let dx = 0; dx < down; dx++) s += f[((y * down + dy) * W + x * down + dx) * 4 + c];
        buf[o + c] = s / (down * down);
      }
    }
  });
  savePng(name, buf, sw, sh);
}
const want = (g) => !only || only === g;

const CASTS = {
  ranch_small: [
    { id: 'cow1', type: 'cow', coat: 'black', size: 1, stars: 3, accessory: 'none', action: 'graze', at: [-2.5, 0], heading: 90 },
    { id: 'cow2', type: 'cow', coat: 'brown', size: 0.75, stars: 2, accessory: 'bell', action: 'idle', at: [3.5, -1.5], heading: -60 },
    { id: 'me', type: 'rancher', outfit: 'red', hat: 'straw', action: 'wave', at: [1.5, 3], heading: 10 },
  ],
  ranch_big: [
    { id: 'c1', type: 'cow', coat: 'black', stars: 4, action: 'walk', at: [-7, -1], heading: 90 },
    { id: 'c2', type: 'cow', coat: 'gold', stars: 5, accessory: 'crown', action: 'happy', at: [0, -1], heading: 30 },
    { id: 'c3', type: 'cow', coat: 'red', stars: 3, action: 'eat', at: [7, -3.5], heading: 180 },
    { id: 'me', type: 'rancher', outfit: 'indigo', hat: 'cap', action: 'cheer', at: [-2.5, 5], heading: 0 },
    { id: 'truck', type: 'truck', action: 'idle', at: [8, 8], heading: -90 },
  ],
  barn_interior: [
    { id: 'cow1', type: 'cow', coat: 'black', stars: 3, action: 'idle', at: [0, -3], heading: 90 },
    { id: 'cow2', type: 'cow', coat: 'white', size: 0.7, stars: 2, action: 'sleep', at: [-5.2, -4.8], heading: 70 },
    { id: 'me', type: 'rancher', outfit: 'green', hat: 'straw', action: 'brush', at: [0.2, -1.4], heading: 180 },
  ],
  auction_hall: [
    { id: 'star', type: 'cow', coat: 'black', stars: 5, accessory: 'ribbon', action: 'moo', at: [0, -6], heading: 90 },
    { id: 'judge', type: 'judge', action: 'point', at: [5.2, -5.6], heading: -90 },
    { id: 'crowd', type: 'crowd', count: 24, action: 'cheer', at: [0, 6], heading: 180 },
  ],
  town: [
    { id: 'me', type: 'rancher', outfit: 'orange', hat: 'straw', action: 'walk', at: [-2, 1], heading: 90 },
    { id: 'chef', type: 'chef', action: 'idle', at: [3, 0.5], heading: -40 },
    { id: 'truck', type: 'truck', action: 'drive', at: [-7, 3], heading: 90 },
    { id: 'sign', type: 'signboard', label: 'MARKET', at: [6.5, -3], heading: -15 },
  ],
  butchery_shop: [
    { id: 'chef', type: 'chef', action: 'point', at: [-1.5, -4.2], heading: 0 },
    { id: 'me', type: 'rancher', outfit: 'blue', hat: 'cap', action: 'carry', at: [2.5, 0.6], heading: -30 },
    { id: 'crate1', type: 'crate', stack: 2, at: [-4.5, 0.8], heading: 20 },
  ],
  lab: [
    { id: 'calf', type: 'cow', coat: 'silver', size: 0.6, stars: 4, action: 'idle', at: [0.5, -1], heading: 70 },
    { id: 'me', type: 'rancher', outfit: 'white', hat: 'none', action: 'shocked', at: [-2.5, 1.5], heading: 30 },
  ],
  title_card: [
    { id: 'hero', type: 'cow', coat: 'gold', stars: 5, accessory: 'crown', action: 'idle', at: [0, 0], heading: 60 },
    { id: 'trophy', type: 'trophy', at: [2.4, 1.4], heading: 0 },
  ],
};

const d = describe();
console.log(`engine ${d.version}: ${Object.keys(d.scenes).length} scenes, ${d.times.length} times, ${Object.keys(d.actorTypes).length} actor types`);

// 1) every scene with its cast (draft, ssaa 2), time chosen per scene
if (want('scenes')) {
  const eng = createEngine({ width: W, height: H, ssaa: 2, seed: 1 });
  const times = { ranch_small: 'dawn', ranch_big: 'day', barn_interior: 'day', auction_hall: 'day', town: 'sunset', butchery_shop: 'day', lab: 'night', title_card: 'sunset' };
  const frames = [];
  for (const scene of Object.keys(d.scenes)) {
    const t0 = performance.now();
    eng.setScene({ scene, time: times[scene] }); eng.setActors(CASTS[scene]);
    const setMs = performance.now() - t0;
    let buf;
    const ms = [];
    for (let i = 0; i < 3; i++) { buf = eng.frame({ t: 1.0 + i / 15, camera: { move: 'static' } }); ms.push(eng.stats.ms); }
    timings[`scene_${scene}`] = { setSceneMs: +setMs.toFixed(1), frameMs: ms.map((v) => +v.toFixed(1)), staticTris: eng.stats.staticTris, dynTris: eng.stats.dynTris };
    console.log(scene, times[scene], `setScene ${setMs.toFixed(0)} ms, frames ${ms.map((v) => v.toFixed(0)).join('/')} ms, ${eng.stats.staticTris}+${eng.stats.dynTris} tris`);
    savePng(`scene_${scene}`, buf); frames.push(buf);
  }
  sheet('sheet_scenes', frames, 4);
}

// 2) one outdoor scene in all four times
if (want('times')) {
  const eng = createEngine({ width: W, height: H, ssaa: 2, seed: 2 });
  const frames = [];
  for (const time of d.times) {
    eng.setScene({ scene: 'ranch_small', time }); eng.setActors(CASTS.ranch_small);
    frames.push(eng.frame({ t: 2, camera: { move: 'static' } }));
  }
  for (const time of d.times) {
    eng.setScene({ scene: 'town', time }); eng.setActors(CASTS.town);
    frames.push(eng.frame({ t: 2, camera: { move: 'static' } }));
  }
  sheet('sheet_times', frames, 4);
}

// 3) cow action + coat sheet: one close-up per action
if (want('cows')) {
  const eng = createEngine({ width: W, height: H, ssaa: 2, seed: 3 });
  const coats = ['black', 'brown', 'red', 'white', 'silver', 'gold', 'black', 'gold'];
  const accs = ['none', 'ribbon', 'crown', 'bell', 'none', 'none', 'bell', 'crown'];
  const frames = [];
  d.actorTypes.cow.actions.forEach((action, i) => {
    eng.setScene({ scene: 'ranch_small', time: 'day' });
    eng.setActors([{ id: 'c', type: 'cow', coat: coats[i], stars: i === 5 || i === 7 ? 5 : 3, accessory: accs[i], action, at: [0, 0], heading: 90 }]);
    frames.push(eng.frame({ t: 3, camera: { move: 'static', target: 'c' }, actors: { c: { actionT: 0.35 + i * 0.13 } } }));
  });
  sheet('sheet_cows', frames, 4);
  savePng('cow_closeup_graze', frames[1]);
}

// 4) people: rancher actions + judge + chef
if (want('people')) {
  const eng = createEngine({ width: W, height: H, ssaa: 2, seed: 4 });
  const frames = [];
  d.actorTypes.rancher.actions.forEach((action, i) => {
    eng.setScene({ scene: 'ranch_small', time: 'day' });
    eng.setActors([{ id: 'r', type: 'rancher', outfit: ['red', 'indigo', 'green', 'orange', 'blue', 'purple', 'teal', 'pink'][i], hat: ['straw', 'cap', 'none', 'straw', 'cap', 'straw', 'none', 'straw'][i], action, at: [0, 0], heading: 25 },
      ...(action === 'brush' ? [{ id: 'c', type: 'cow', coat: 'black', action: 'idle', at: [-0.4, -1.6], heading: 90 }] : [])]);
    frames.push(eng.frame({ t: 2, camera: { move: 'static', target: 'r' }, actors: { r: { actionT: 0.25 + i * 0.11 } } }));
  });
  sheet('sheet_rancher', frames, 4);
  savePng('rancher_wave', frames[2]);
  const f2 = [];
  for (const [type, action] of [['judge', 'idle'], ['judge', 'cheer'], ['chef', 'point'], ['chef', 'walk']]) {
    eng.setScene({ scene: 'auction_hall', time: 'day' });
    eng.setActors([{ id: 'p', type, action, at: [0, -5.5], heading: 20 }]);
    f2.push(eng.frame({ t: 1.5, camera: { move: 'static', target: 'p' }, actors: { p: { actionT: 0.4 } } }));
  }
  sheet('sheet_staff', f2, 4);
}

// 5) props: crowd, truck, crate, trophy, signboard
if (want('props')) {
  const eng = createEngine({ width: W, height: H, ssaa: 2, seed: 5 });
  const frames = [];
  const tests = [
    ['auction_hall', 'day', [{ id: 'x', type: 'crowd', count: 30, action: 'cheer', at: [0, 6], heading: 0 }]],
    ['ranch_big', 'night', [{ id: 'x', type: 'truck', action: 'drive', at: [0, 4], heading: 60 }]],
    ['butchery_shop', 'day', [{ id: 'x', type: 'crate', stack: 3, at: [0, 0.5], heading: 20 }]],
    ['title_card', 'day', [{ id: 'x', type: 'trophy', at: [0, 0], heading: 0 }]],
    ['town', 'day', [{ id: 'x', type: 'signboard', label: 'A5', at: [0, 2], heading: 0 }]],
    ['auction_hall', 'night', [{ id: 'x', type: 'crowd', count: 120, action: 'idle', at: [0, 9], heading: 0 }]],
  ];
  for (const [scene, time, cast] of tests) {
    eng.setScene({ scene, time }); eng.setActors(cast);
    frames.push(eng.frame({ t: 1.2, camera: { move: 'static', target: 'x' }, actors: { x: { actionT: 0.5 } } }));
    const si = eng.screenInfo();
    if (cast[0].type === 'signboard') console.log('signboard panel', JSON.stringify(si.actors.x.panel));
    if (scene === 'auction_hall') console.log('banner panel', JSON.stringify(si.panels.banner));
  }
  sheet('sheet_props', frames, 3);
}

// 6) fx: each kind at mid-life, plus a combined celebration
if (want('fx')) {
  const eng = createEngine({ width: W, height: H, ssaa: 2, seed: 6 });
  const frames = [];
  const kinds = [...d.fx, 'all'];
  for (const kind of kinds) {
    eng.setScene({ scene: kind === 'all' ? 'auction_hall' : 'ranch_small', time: 'day' });
    eng.setActors([{ id: 'c', type: 'cow', coat: 'black', stars: 4, action: kind === 'dust' ? 'run' : 'happy', at: [0, 0], heading: 90 }]);
    const fx = kind === 'all' ? ['confetti', 'coins', 'sparkles'].map((k, i) => ({ kind: k, at: 'c', age: 0.7, dur: 2, seed: 3 + i }))
      : [{ kind, at: 'c', age: kind === 'confetti' ? 0.9 : kind === 'coins' ? 0.5 : 0.7, dur: 2, seed: 9 }];
    frames.push(eng.frame({ t: 1, camera: { move: 'static', target: 'c' }, actors: { c: { actionT: 0.3 } }, fx }));
  }
  sheet('sheet_fx', frames, 3);
  savePng('fx_confetti', frames[0]);
}

// 7) hud kinds over a scene
if (want('hud')) {
  const eng = createEngine({ width: W, height: H, ssaa: 1, seed: 7 });
  eng.setScene({ scene: 'title_card', time: 'day' }); eng.setActors(CASTS.title_card);
  const buf = eng.frame({ t: 0.5, hud: [
    { kind: 'rect', x: 0, y: 0, w: 1, h: 0.08, color: 'sumi', alpha: 0.6 },
    { kind: 'roundRect', x: 0.1, y: 0.12, w: 0.8, h: 0.12, r: 0.04, color: 'washi', alpha: 0.92 },
    { kind: 'circle', x: 0.2, y: 0.33, r: 0.07, color: 'vermilion' },
    { kind: 'ring', x: 0.5, y: 0.33, r: 0.07, thick: 0.015, color: 'gold' },
    { kind: 'ring', x: 0.8, y: 0.33, r: 0.07, thick: 0.02, color: 'grade2', value: 0.66 },
    { kind: 'bar', x: 0.1, y: 0.85, w: 0.8, h: 0.04, value: 0.62, color: 'gold' },
  ] });
  savePng('hud_kinds', buf);
}

// 8) camera moves (progress 0 / 1) on one shot
if (want('cameras')) {
  const eng = createEngine({ width: W, height: H, ssaa: 1, seed: 8 });
  eng.setScene({ scene: 'ranch_small', time: 'day' }); eng.setActors(CASTS.ranch_small);
  const frames = [];
  for (const move of d.cameraMoves) for (const p of [0, 1]) frames.push(eng.frame({ t: 1 + p, camera: { move, target: move === 'follow' ? 'me' : null, intensity: 0.8, progress: p } }));
  sheet('sheet_cameras', frames, 6, 3);
}

// 9) performance
if (args.includes('--perf') || !only) {
  const run = (w, h, ss, n, label) => {
    const eng = createEngine({ width: w, height: h, ssaa: ss, seed: 1 });
    eng.setScene({ scene: 'ranch_big', time: 'day' }); eng.setActors(CASTS.ranch_big);
    eng.frame({ t: 0, camera: { move: 'orbit', progress: 0 } }); // warm-up
    const ms = [];
    for (let i = 0; i < n; i++) { const t0 = performance.now(); eng.frame({ t: i / 15, camera: { move: 'orbit', progress: i / n, intensity: 0.6 }, fx: [{ kind: 'confetti', at: 'c2', age: 0.5 + i / 15, dur: 2, seed: 1 }] }); ms.push(performance.now() - t0); }
    const avg = ms.reduce((a, b) => a + b, 0) / n;
    timings[label] = { avgMs: +avg.toFixed(1), maxMs: +Math.max(...ms).toFixed(1), frames: n };
    console.log(`${label}: avg ${avg.toFixed(1)} ms, max ${Math.max(...ms).toFixed(1)} ms over ${n} frames`);
  };
  run(540, 960, 1, 12, 'perf_540x960_ssaa1');
  run(540, 960, 2, 8, 'perf_540x960_ssaa2');
  if (args.includes('--full')) run(1080, 1920, 2, 4, 'perf_1080x1920_ssaa2');
}

fs.writeFileSync(path.join(OUT, 'timings.json'), JSON.stringify({ node: process.version, measuredAt: new Date().toISOString(), timings }, null, 2));
console.log('wrote', OUT);
