// Original music and sound effects, synthesized as PCM in pure JS (48 kHz). No samples, no third-party audio.
//
//   music(preset, seconds, seed) -> { L, R }            five presets, all original patterns
//   sfx(name, seed)              -> Float32Array (mono) nine effects
//
// Design notes: every preset is a short generative pattern over a fixed chord loop, rendered note by note into
// a stereo buffer, then a light Schroeder reverb and a soft limiter. Melodies come from a seeded RNG so the same
// storyboard always gets the same music. Calm_koto uses Karplus-Strong plucks on the Japanese "yo" pentatonic.
import { rng as makeRng } from './util.mjs';

export const SR = 48000;
export const SYNTH_VERSION = 3; // bump to invalidate the audio cache
export const MUSIC_PRESETS = ['calm_koto', 'upbeat_festival', 'tension_build', 'triumphant', 'lofi_farm'];
export const SFX_NAMES = ['moo', 'coin', 'stamp', 'whoosh', 'pop', 'sparkle', 'cheer', 'click', 'drum'];

const TAU = Math.PI * 2;
const mtof = (m) => 440 * 2 ** ((m - 69) / 12);

// ------------------------------------------------------------------------------------------ DSP blocks
function biquad(type, freq, q = 0.707) {
  const w = (TAU * Math.min(freq, SR * 0.45)) / SR;
  const cs = Math.cos(w);
  const al = Math.sin(w) / (2 * q);
  let b0, b1, b2, a0, a1, a2;
  if (type === 'lp') { b0 = (1 - cs) / 2; b1 = 1 - cs; b2 = b0; a0 = 1 + al; a1 = -2 * cs; a2 = 1 - al; }
  else if (type === 'hp') { b0 = (1 + cs) / 2; b1 = -(1 + cs); b2 = b0; a0 = 1 + al; a1 = -2 * cs; a2 = 1 - al; }
  else { b0 = al; b1 = 0; b2 = -al; a0 = 1 + al; a1 = -2 * cs; a2 = 1 - al; } // band-pass (0 dB peak)
  const c = [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0];
  let x1 = 0, x2 = 0, y1 = 0, y2 = 0;
  return (x) => {
    const y = c[0] * x + c[1] * x1 + c[2] * x2 - c[3] * y1 - c[4] * y2;
    x2 = x1; x1 = x; y2 = y1; y1 = y;
    return y;
  };
}

function filterBuf(buf, type, freq, q) { const f = biquad(type, freq, q); for (let i = 0; i < buf.length; i++) buf[i] = f(buf[i]); return buf; }

/** Karplus-Strong plucked string. `bright` 0..1 sets the excitation brightness, `decay` the sustain. */
function pluck(freq, dur, rand, { bright = 0.6, decay = 0.996 } = {}) {
  const n = Math.round(dur * SR);
  const out = new Float32Array(n);
  const period = Math.max(2, Math.round(SR / freq));
  const line = new Float32Array(period);
  let lp = 0;
  for (let i = 0; i < period; i++) { const r = rand() * 2 - 1; lp += bright * (r - lp); line[i] = lp; }
  let idx = 0;
  let prev = 0;
  for (let i = 0; i < n; i++) {
    const cur = line[idx];
    const nxt = (cur + prev) * 0.5 * decay;
    prev = cur;
    line[idx] = nxt;
    out[i] = cur;
    idx = (idx + 1) % period;
  }
  // gentle fade at the end so notes never click
  const f = Math.min(n, Math.round(0.03 * SR));
  for (let i = 0; i < f; i++) out[n - 1 - i] *= i / f;
  return out;
}

function osc(shape, phase) {
  const p = phase - Math.floor(phase);
  switch (shape) {
    case 'saw': return 2 * p - 1;
    case 'square': return p < 0.5 ? 1 : -1;
    case 'tri': return 4 * Math.abs(p - 0.5) - 1;
    default: return Math.sin(TAU * p);
  }
}

/** Simple enveloped oscillator voice: { shape, freq, dur, a, d, s, r, detune, vib, glideTo, cutoff } */
function tone({ shape = 'sine', freq, dur, a = 0.01, d = 0.1, s = 0.7, r = 0.1, detune = 0, vib = 0, vibRate = 5, glideTo = null, cutoff = 0, fm = 0, fmRatio = 2 }) {
  const n = Math.round((dur + r) * SR);
  const out = new Float32Array(n);
  const voices = detune ? [-detune, 0, detune] : [0];
  const phases = voices.map((_, k) => k * 0.37); // deterministic spread so detuned voices do not start in phase
  let fmPhase = 0;
  const lpf = cutoff ? biquad('lp', cutoff, 0.8) : null;
  for (let i = 0; i < n; i++) {
    const t = i / SR;
    let env;
    if (t < a) env = t / a;
    else if (t < a + d) env = 1 - (1 - s) * ((t - a) / d);
    else if (t < dur) env = s;
    else env = s * Math.max(0, 1 - (t - dur) / r);
    let f = glideTo ? freq * (glideTo / freq) ** Math.min(1, t / dur) : freq;
    if (vib) f *= 1 + vib * Math.sin(TAU * vibRate * t);
    let v = 0;
    if (fm) { fmPhase += (f * fmRatio) / SR; }
    const mod = fm ? fm * env * Math.sin(TAU * fmPhase) : 0;
    for (let k = 0; k < voices.length; k++) {
      phases[k] += (f * (1 + voices[k])) / SR;
      v += osc(shape, phases[k] + mod);
    }
    v /= voices.length;
    out[i] = (lpf ? lpf(v) : v) * env;
  }
  return out;
}

function noise(n, rand) { const out = new Float32Array(n); for (let i = 0; i < n; i++) out[i] = rand() * 2 - 1; return out; }

function expEnv(buf, tau, attack = 0.002) {
  for (let i = 0; i < buf.length; i++) {
    const t = i / SR;
    buf[i] *= (t < attack ? t / attack : 1) * Math.exp(-(t - attack) / tau);
  }
  return buf;
}

// ------------------------------------------------------------------------------------------ drums
function kick(rand, { f0 = 140, f1 = 48, dur = 0.4 } = {}) {
  const n = Math.round(dur * SR);
  const out = new Float32Array(n);
  let ph = 0;
  for (let i = 0; i < n; i++) {
    const t = i / SR;
    const f = f1 + (f0 - f1) * Math.exp(-t / 0.04);
    ph += f / SR;
    out[i] = Math.sin(TAU * ph) * Math.exp(-t / (dur * 0.35)) + (i < 200 ? (rand() * 2 - 1) * 0.3 * (1 - i / 200) : 0);
  }
  return out;
}
function snare(rand, { tone: tf = 190, dur = 0.22, bright = 5000 } = {}) {
  const n = Math.round(dur * SR);
  const nz = filterBuf(noise(n, rand), 'lp', bright, 0.7);
  const out = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    const t = i / SR;
    out[i] = nz[i] * Math.exp(-t / 0.06) * 0.8 + Math.sin(TAU * tf * t) * Math.exp(-t / 0.03) * 0.5;
  }
  return out;
}
function hat(rand, { dur = 0.05, open = false } = {}) {
  const n = Math.round((open ? 0.25 : dur) * SR);
  return expEnv(filterBuf(noise(n, rand), 'hp', 7000, 0.7), open ? 0.08 : 0.015);
}
function taiko(rand, { f = 72, dur = 0.7 } = {}) {
  const n = Math.round(dur * SR);
  const skin = filterBuf(noise(n, rand), 'lp', 900, 0.7);
  const out = new Float32Array(n);
  let ph = 0;
  for (let i = 0; i < n; i++) {
    const t = i / SR;
    ph += (f * (1 + 0.5 * Math.exp(-t / 0.03))) / SR;
    out[i] = Math.sin(TAU * ph) * Math.exp(-t / 0.22) + skin[i] * Math.exp(-t / 0.02) * 0.6;
  }
  return out;
}

// ------------------------------------------------------------------------------------------ mix helpers
function place(L, R, src, time, gain = 1, pan = 0) {
  const o = Math.round(time * SR);
  const gl = gain * Math.cos(((pan + 1) * Math.PI) / 4) * Math.SQRT2;
  const gr = gain * Math.sin(((pan + 1) * Math.PI) / 4) * Math.SQRT2;
  for (let i = 0; i < src.length; i++) {
    const j = o + i;
    if (j >= L.length) break;
    if (j < 0) continue;
    L[j] += src[i] * gl;
    R[j] += src[i] * gr;
  }
}

/** Small Schroeder reverb (4 combs + 2 all-passes per channel), mixed in at `wet`. */
function reverb(L, R, wet = 0.18, size = 1) {
  const combs = [1557, 1617, 1491, 1422].map((d) => Math.round(d * size * (SR / 44100)));
  const aps = [225, 556].map((d) => Math.round(d * (SR / 44100)));
  for (const [ch, spread] of [[L, 0], [R, 23]]) {
    const dry = Float32Array.from(ch);
    const acc = new Float32Array(ch.length);
    for (const d0 of combs) {
      const d = d0 + spread;
      const buf = new Float32Array(d);
      let idx = 0;
      let lp = 0;
      for (let i = 0; i < ch.length; i++) {
        const y = buf[idx];
        lp = y * 0.8 + lp * 0.2;
        buf[idx] = dry[i] + lp * 0.78;
        acc[i] += y;
        idx = (idx + 1) % d;
      }
    }
    for (const d0 of aps) {
      const d = d0 + spread;
      const buf = new Float32Array(d);
      let idx = 0;
      for (let i = 0; i < acc.length; i++) {
        const b = buf[idx];
        const y = -acc[i] + b;
        buf[idx] = acc[i] + b * 0.5;
        acc[i] = y;
        idx = (idx + 1) % d;
      }
    }
    for (let i = 0; i < ch.length; i++) ch[i] = dry[i] + acc[i] * wet * 0.25;
  }
}

function finishBus(L, R, { peak = 0.8, fadeIn = 0.05, fadeOut = 1.2 } = {}) {
  let m = 0;
  for (let i = 0; i < L.length; i++) m = Math.max(m, Math.abs(L[i]), Math.abs(R[i]));
  const g = m > 0 ? peak / m : 1;
  const fi = Math.round(fadeIn * SR);
  const fo = Math.round(fadeOut * SR);
  for (let i = 0; i < L.length; i++) {
    let e = g;
    if (i < fi) e *= i / fi;
    if (i > L.length - fo) e *= Math.max(0, (L.length - i) / fo);
    L[i] = Math.tanh(L[i] * e * 1.2) / 1.2;
    R[i] = Math.tanh(R[i] * e * 1.2) / 1.2;
  }
  return { L, R };
}

// ------------------------------------------------------------------------------------------ music presets
const PRESETS = {
  // Gentle koto-like plucks on D "yo" pentatonic over a soft drone; sparse, breathing phrases.
  calm_koto(L, R, secs, rand) {
    const bpm = 76; const beat = 60 / bpm; const eighth = beat / 2;
    const scale = [62, 64, 67, 69, 71, 74, 76, 79]; // D E G A B D E G
    const roots = [50, 47, 43, 45]; // D B G A (bass)
    let deg = 3;
    for (let bar = 0; bar * 4 * beat < secs; bar++) {
      const t0 = bar * 4 * beat;
      const root = roots[bar % 4];
      place(L, R, pluck(mtof(root), 3.2, rand, { bright: 0.35, decay: 0.998 }), t0, 0.5, -0.2);
      place(L, R, tone({ shape: 'sine', freq: mtof(root - 12), dur: 4 * beat, a: 1.0, d: 0.5, s: 0.6, r: 1.2 }), t0, 0.16, 0);
      for (let k = 0; k < 8; k++) {
        const play = k === 0 || rand() < (k % 2 === 0 ? 0.6 : 0.3);
        if (!play) continue;
        deg = Math.max(0, Math.min(scale.length - 1, deg + Math.round((rand() - 0.5) * 3.2)));
        const tt = t0 + k * eighth + (rand() - 0.5) * 0.015;
        place(L, R, pluck(mtof(scale[deg]), 1.8, rand, { bright: 0.75, decay: 0.997 }), tt, 0.42, (rand() - 0.5) * 0.8);
        if (rand() < 0.18) place(L, R, pluck(mtof(scale[deg] + 12), 1.2, rand, { bright: 0.8, decay: 0.995 }), tt + 0.06, 0.18, 0.5);
      }
    }
    reverb(L, R, 0.35, 1.1);
  },

  // Bouncy festival groove: taiko + hand claps + shaker, a pentatonic call-and-response hook, walking bass.
  upbeat_festival(L, R, secs, rand) {
    const bpm = 124; const beat = 60 / bpm; const s16 = beat / 4;
    const chords = [60, 57, 53, 55]; // C Am F G (roots)
    const penta = [72, 74, 76, 79, 81, 84];
    const motif = Array.from({ length: 16 }, (_, i) => (i % 4 === 3 ? -1 : Math.floor(rand() * penta.length)));
    const answer = motif.map((d, i) => (d < 0 ? -1 : (d + (i % 3 === 0 ? 1 : -1) + penta.length) % penta.length));
    for (let bar = 0; bar * 4 * beat < secs; bar++) {
      const t0 = bar * 4 * beat;
      const root = chords[bar % 4];
      for (let b = 0; b < 4; b++) {
        const tb = t0 + b * beat;
        if (b === 0 || b === 2) place(L, R, taiko(rand, { f: 70 }), tb, 0.9, 0);
        if (b === 2 && bar % 2 === 1) place(L, R, taiko(rand, { f: 95, dur: 0.4 }), tb + beat / 2, 0.5, 0.2);
        if (b === 1 || b === 3) place(L, R, snare(rand, { tone: 330, bright: 6000, dur: 0.15 }), tb, 0.45, -0.1);
        for (let s = 0; s < 4; s++) place(L, R, hat(rand), tb + s * s16, s % 2 ? 0.12 : 0.2, 0.4);
        // bass: root on the beat, fifth on the off-beat
        place(L, R, tone({ shape: 'tri', freq: mtof(root - 24), dur: beat * 0.45, a: 0.005, d: 0.1, s: 0.6, r: 0.05 }), tb, 0.55, 0);
        place(L, R, tone({ shape: 'tri', freq: mtof(root - 17), dur: beat * 0.3, a: 0.005, d: 0.08, s: 0.5, r: 0.04 }), tb + beat / 2, 0.4, 0);
      }
      const line = bar % 2 === 0 ? motif : answer;
      for (let k = 0; k < 16; k += 2) {
        const d = line[k];
        if (d < 0 || (bar % 4 === 3 && k > 8)) continue;
        place(L, R, pluck(mtof(penta[d]), 0.6, rand, { bright: 0.9, decay: 0.992 }), t0 + k * s16, 0.38, -0.3);
        place(L, R, tone({ shape: 'square', freq: mtof(penta[d]), dur: s16 * 1.5, a: 0.005, d: 0.05, s: 0.3, r: 0.05, cutoff: 3000 }), t0 + k * s16, 0.07, 0.3);
      }
    }
    reverb(L, R, 0.15, 0.8);
  },

  // Rising tension bed: pulsing bass, a detuned pad whose filter opens, ticking hats that thicken, a riser.
  tension_build(L, R, secs, rand) {
    const bpm = 100; const beat = 60 / bpm; const s8 = beat / 2;
    const bars = Math.ceil(secs / (4 * beat));
    for (let bar = 0; bar < bars; bar++) {
      const t0 = bar * 4 * beat;
      const prog = bar / Math.max(1, bars - 1);
      const root = 40 + Math.floor(bar / 4); // climbs a semitone every 4 bars
      for (let k = 0; k < 8; k++) {
        place(L, R, tone({ shape: 'saw', freq: mtof(root), dur: s8 * 0.6, a: 0.005, d: 0.1, s: 0.4, r: 0.05, cutoff: 400 + 900 * prog }), t0 + k * s8, 0.35 + 0.25 * prog, 0);
        const dens = prog > 0.5 ? 2 : 1;
        for (let h = 0; h < dens; h++) place(L, R, hat(rand), t0 + k * s8 + (h * s8) / 2, 0.08 + 0.12 * prog, 0.3);
      }
      place(L, R, tone({ shape: 'saw', freq: mtof(root + 12), dur: 4 * beat, a: 1.2, d: 0.5, s: 0.8, r: 0.6, detune: 0.006, cutoff: 600 + 3000 * prog }), t0, 0.16, -0.2);
      place(L, R, tone({ shape: 'saw', freq: mtof(root + 19), dur: 4 * beat, a: 1.2, d: 0.5, s: 0.8, r: 0.6, detune: 0.007, cutoff: 600 + 3000 * prog }), t0, 0.12, 0.2);
      if (bar % 2 === 0) place(L, R, kick(rand, { f0: 120, f1: 42, dur: 0.6 }), t0, 0.7, 0);
    }
    // noise riser over the final third
    const rs = secs * 0.66;
    const n = Math.round((secs - rs) * SR);
    if (n > 0) {
      const nz = noise(n, rand);
      const bp = [];
      for (let i = 0; i < n; i++) {
        if (i % 256 === 0) bp[0] = biquad('bp', 400 + 6000 * (i / n) ** 2, 1.5);
        nz[i] = bp[0](nz[i]) * (i / n) * 0.9;
      }
      place(L, R, nz, rs, 0.5, 0);
    }
    reverb(L, R, 0.25, 1.0);
  },

  // Triumphant fanfare: brass-like saw stacks on I-IV-V-I, timpani, a bright trumpet melody.
  triumphant(L, R, secs, rand) {
    const bpm = 96; const beat = 60 / bpm;
    const prog = [[60, 64, 67], [65, 69, 72], [67, 71, 74], [60, 64, 67, 72]];
    const melody = [[67, 0, 1], [72, 1, 1], [76, 2, 1], [79, 3, 2], [77, 5, 0.5], [76, 5.5, 0.5], [74, 6, 1], [72, 7, 1],
      [74, 8, 1], [76, 9, 1], [77, 10, 1], [79, 11, 1], [81, 12, 1.5], [79, 13.5, 0.5], [76, 14, 1], [72, 15, 1]];
    for (let bar = 0; bar * 4 * beat < secs; bar++) {
      const t0 = bar * 4 * beat;
      const ch = prog[bar % 4];
      for (const [b, len] of [[0, 1.5], [1.5, 0.5], [2, 2]]) {
        for (const m of ch) place(L, R, tone({ shape: 'saw', freq: mtof(m - 12), dur: len * beat * 0.9, a: 0.04, d: 0.15, s: 0.7, r: 0.15, detune: 0.004, cutoff: 2200 }), t0 + b * beat, 0.13, (m % 3 - 1) * 0.3);
      }
      place(L, R, tone({ shape: 'saw', freq: mtof(ch[0] - 24), dur: 4 * beat * 0.95, a: 0.02, d: 0.2, s: 0.7, r: 0.2, cutoff: 500 }), t0, 0.35, 0);
      place(L, R, taiko(rand, { f: 90, dur: 0.9 }), t0, 0.8, 0);
      if (bar % 2 === 1) { place(L, R, taiko(rand, { f: 90, dur: 0.6 }), t0 + 3 * beat, 0.5, 0); place(L, R, taiko(rand, { f: 90, dur: 0.6 }), t0 + 3.5 * beat, 0.6, 0); }
      place(L, R, snare(rand, { tone: 220, bright: 4000 }), t0 + beat, 0.25, 0); place(L, R, snare(rand, { tone: 220, bright: 4000 }), t0 + 3 * beat, 0.25, 0);
    }
    const loop = 16 * beat;
    for (let rep = 0; rep * loop < secs; rep++) {
      for (const [m, b, len] of melody) {
        const t = rep * loop + b * beat;
        if (t >= secs) break;
        place(L, R, tone({ shape: 'saw', freq: mtof(m), dur: len * beat * 0.85, a: 0.03, d: 0.1, s: 0.8, r: 0.1, vib: 0.004, vibRate: 5.5, cutoff: 3500 }), t, 0.22, 0.1);
        place(L, R, tone({ shape: 'tri', freq: mtof(m), dur: len * beat * 0.85, a: 0.02, d: 0.1, s: 0.8, r: 0.1 }), t, 0.15, -0.1);
      }
    }
    reverb(L, R, 0.28, 1.2);
  },

  // Lo-fi farm loop: swung dusty drums, warm FM electric piano 7th chords, soft vinyl crackle, low-passed.
  lofi_farm(L, R, secs, rand) {
    const bpm = 80; const beat = 60 / bpm; const swing = 0.62;
    const chords = [[53, 57, 60, 64], [52, 55, 59, 62], [50, 53, 57, 60], [48, 52, 55, 59]]; // Fmaj7 Em7 Dm7 Cmaj7
    for (let bar = 0; bar * 4 * beat < secs; bar++) {
      const t0 = bar * 4 * beat;
      const ch = chords[bar % 4];
      ch.forEach((m, i) => place(L, R, tone({ shape: 'sine', freq: mtof(m), dur: 3.6 * beat, a: 0.01, d: 1.2, s: 0.35, r: 0.6, fm: 0.25, fmRatio: 1, vib: 0.002, vibRate: 4 }), t0 + i * 0.018, 0.16, (i - 1.5) * 0.25));
      place(L, R, tone({ shape: 'sine', freq: mtof(ch[0] - 12), dur: 1.6 * beat, a: 0.01, d: 0.4, s: 0.6, r: 0.2 }), t0, 0.45, 0);
      place(L, R, tone({ shape: 'sine', freq: mtof(ch[0] - 12), dur: 1.0 * beat, a: 0.01, d: 0.3, s: 0.6, r: 0.2 }), t0 + 2.5 * beat, 0.35, 0);
      for (let b = 0; b < 4; b++) {
        const tb = t0 + b * beat;
        if (b === 0 || (b === 2 && bar % 2 === 0) || (b === 2 && rand() < 0.5)) place(L, R, kick(rand, { f0: 110, f1: 50, dur: 0.35 }), tb + (b === 2 ? beat * (swing - 0.5) : 0), 0.7, 0);
        if (b === 1 || b === 3) place(L, R, snare(rand, { tone: 180, bright: 2500, dur: 0.25 }), tb, 0.35, 0);
        place(L, R, hat(rand), tb, 0.1, 0.3);
        place(L, R, hat(rand), tb + beat * swing, 0.07, 0.3);
      }
      // a little pentatonic noodle every other bar
      if (bar % 2 === 1) for (let k = 0; k < 3; k++) {
        const m = [72, 74, 77, 79, 81][Math.floor(rand() * 5)];
        place(L, R, tone({ shape: 'sine', freq: mtof(m), dur: 0.3, a: 0.005, d: 0.25, s: 0.2, r: 0.3, fm: 0.4, fmRatio: 3 }), t0 + (k + 1) * beat * 0.75, 0.12, 0.4);
      }
    }
    // vinyl crackle + hiss
    const n = L.length;
    for (let i = 0; i < n; i++) {
      const hiss = (rand() * 2 - 1) * 0.004;
      const crack = rand() < 0.00025 ? (rand() * 2 - 1) * 0.12 : 0;
      L[i] += hiss + crack; R[i] += hiss + crack * 0.7;
    }
    const fl = biquad('lp', 4200, 0.7); const fr = biquad('lp', 4200, 0.7);
    for (let i = 0; i < n; i++) { L[i] = fl(L[i]); R[i] = fr(R[i]); }
    reverb(L, R, 0.2, 0.9);
  },
};

/** Render a music preset to stereo PCM of exactly `seconds` (with a gentle fade-out). */
export function music(preset, seconds, seed = 1) {
  if (!PRESETS[preset]) throw new Error(`unknown music preset "${preset}"`);
  const n = Math.max(1, Math.round(seconds * SR));
  const L = new Float32Array(n);
  const R = new Float32Array(n);
  PRESETS[preset](L, R, seconds, makeRng(seed * 7919 + preset.length));
  return finishBus(L, R, { peak: 0.8, fadeOut: Math.min(1.5, seconds / 4) });
}

// ------------------------------------------------------------------------------------------ effects
const SFX = {
  // Cartoon cow: a saw voice with a pitch rise-and-fall, vowel formants (mm-OO), vibrato.
  moo(rand) {
    const dur = 1.15;
    const n = Math.round(dur * SR);
    const out = new Float32Array(n);
    const f1 = biquad('bp', 450, 2.5); const f2 = biquad('bp', 850, 3); const f3 = biquad('lp', 1500, 0.7);
    let ph = 0;
    for (let i = 0; i < n; i++) {
      const t = i / SR;
      const f = (t < 0.18 ? 118 + 30 * (t / 0.18) : 148 - 40 * ((t - 0.18) / (dur - 0.18))) * (1 + 0.012 * Math.sin(TAU * 5.5 * t));
      ph += f / SR;
      const src = osc('saw', ph) + (rand() * 2 - 1) * 0.03;
      const open = Math.min(1, t / 0.25);
      const v = f1(src) * (0.6 + 0.6 * open) + f2(src) * 0.5 * open + f3(src) * 0.25 * (1 - open);
      const env = Math.min(1, t / 0.08) * (t > dur - 0.3 ? (dur - t) / 0.3 : 1);
      out[i] = v * env;
    }
    return out;
  },
  coin() {
    const a = tone({ shape: 'square', freq: 988, dur: 0.07, a: 0.002, d: 0.02, s: 0.8, r: 0.01, cutoff: 6000 });
    const b = tone({ shape: 'square', freq: 1319, dur: 0.3, a: 0.002, d: 0.3, s: 0.0, r: 0.05, cutoff: 6000 });
    const out = new Float32Array(a.length + b.length);
    out.set(a, 0);
    for (let i = 0; i < b.length; i++) out[Math.round(0.07 * SR) + i] += b[i];
    return out;
  },
  stamp(rand) {
    const thump = kick(rand, { f0: 160, f1: 45, dur: 0.35 });
    const slap = expEnv(filterBuf(noise(Math.round(0.12 * SR), rand), 'lp', 2500, 0.8), 0.025);
    const out = new Float32Array(thump.length);
    for (let i = 0; i < out.length; i++) out[i] = thump[i] + (slap[i] ?? 0) * 0.9;
    return out;
  },
  whoosh(rand) {
    const dur = 0.55; const n = Math.round(dur * SR);
    const nz = noise(n, rand);
    let f = biquad('bp', 400, 1.2);
    for (let i = 0; i < n; i++) {
      const x = i / n;
      if (i % 128 === 0) f = biquad('bp', 300 + 3500 * Math.sin(Math.PI * x) ** 2, 1.2);
      nz[i] = f(nz[i]) * Math.sin(Math.PI * x) ** 1.5;
    }
    return nz;
  },
  pop(rand) {
    const out = tone({ shape: 'sine', freq: 700, glideTo: 180, dur: 0.09, a: 0.001, d: 0.08, s: 0, r: 0.02 });
    for (let i = 0; i < 120; i++) out[i] += (rand() * 2 - 1) * 0.5 * (1 - i / 120);
    return out;
  },
  sparkle(rand) {
    const n = Math.round(0.9 * SR);
    const out = new Float32Array(n);
    for (let k = 0; k < 9; k++) {
      const t = 0.05 + k * 0.07 + rand() * 0.03;
      const p = tone({ shape: 'sine', freq: 2000 + rand() * 3000, dur: 0.02, a: 0.001, d: 0.15, s: 0, r: 0.12 });
      const o = Math.round(t * SR);
      for (let i = 0; i < p.length && o + i < n; i++) out[o + i] += p[i] * (1 - k / 12);
    }
    return out;
  },
  cheer(rand) {
    const dur = 1.9; const n = Math.round(dur * SR);
    const out = new Float32Array(n);
    // applause: dense tiny filtered clicks
    const clap = filterBuf(noise(n, rand), 'bp', 2200, 0.6);
    for (let i = 0; i < n; i++) {
      const t = i / SR;
      const dens = rand() < 0.5 ? 1 : 0.3;
      out[i] += clap[i] * 0.35 * dens * Math.min(1, t / 0.15) * Math.min(1, (dur - t) / 0.6);
    }
    // voices: "yaaay" saws through moving formants
    for (let v = 0; v < 10; v++) {
      const f0 = 190 + rand() * 180; const start = rand() * 0.25; const len = 0.8 + rand() * 0.8;
      const vn = Math.round(len * SR);
      const fA = biquad('bp', 700 + rand() * 200, 4); const fB = biquad('bp', 1600 + rand() * 500, 5);
      let ph = 0;
      for (let i = 0; i < vn; i++) {
        const t = i / SR;
        ph += (f0 * (1 + 0.15 * Math.min(1, t / 0.2) - 0.1 * (t / len)) * (1 + 0.02 * Math.sin(TAU * 6 * t))) / SR;
        const s = osc('saw', ph);
        const env = Math.min(1, t / 0.06) * Math.max(0, 1 - t / len) ** 0.7;
        const j = Math.round(start * SR) + i;
        if (j < n) out[j] += (fA(s) + fB(s) * 0.6) * env * 0.14;
      }
    }
    return out;
  },
  click(rand) {
    const n = Math.round(0.03 * SR);
    const out = new Float32Array(n);
    for (let i = 0; i < n; i++) { const t = i / SR; out[i] = (i < 90 ? (rand() * 2 - 1) * (1 - i / 90) : 0) + Math.sin(TAU * 2200 * t) * Math.exp(-t / 0.006) * 0.6; }
    return out;
  },
  drum(rand) { return taiko(rand, { f: 68, dur: 0.85 }); },
};

/** Render a sound effect to mono PCM, peak-normalized to ~0.85. */
export function sfx(name, seed = 1) {
  if (!SFX[name]) throw new Error(`unknown sound effect "${name}"`);
  const buf = SFX[name](makeRng(seed * 131 + name.length * 977));
  let m = 0;
  for (let i = 0; i < buf.length; i++) m = Math.max(m, Math.abs(buf[i]));
  if (m > 0) for (let i = 0; i < buf.length; i++) buf[i] *= 0.85 / m;
  return buf;
}
