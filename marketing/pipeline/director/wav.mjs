// WAV read / write (PCM 8/16/24/32-bit int and 32-bit float in, 16-bit PCM out) plus small PCM helpers.
import fs from 'node:fs';
import { DirectorError } from './util.mjs';

/**
 * @param {string} file
 * @param {Float32Array[]} channels  one Float32Array per channel, same length, values in -1..1
 * @param {number} sampleRate
 */
export function writeWav(file, channels, sampleRate) {
  const nch = channels.length;
  const n = channels[0].length;
  const dataBytes = n * nch * 2;
  const buf = Buffer.alloc(44 + dataBytes);
  buf.write('RIFF', 0, 'ascii');
  buf.writeUInt32LE(36 + dataBytes, 4);
  buf.write('WAVE', 8, 'ascii');
  buf.write('fmt ', 12, 'ascii');
  buf.writeUInt32LE(16, 16);
  buf.writeUInt16LE(1, 20);
  buf.writeUInt16LE(nch, 22);
  buf.writeUInt32LE(sampleRate, 24);
  buf.writeUInt32LE(sampleRate * nch * 2, 28);
  buf.writeUInt16LE(nch * 2, 32);
  buf.writeUInt16LE(16, 34);
  buf.write('data', 36, 'ascii');
  buf.writeUInt32LE(dataBytes, 40);
  let o = 44;
  for (let i = 0; i < n; i++) {
    for (let c = 0; c < nch; c++) {
      let v = channels[c][i];
      v = v > 1 ? 1 : v < -1 ? -1 : v || 0;
      buf.writeInt16LE(Math.round(v * 32767), o);
      o += 2;
    }
  }
  fs.writeFileSync(file, buf);
}

/** @returns {{ sampleRate:number, channels: Float32Array[], duration:number }} */
export function readWav(file) {
  const buf = fs.readFileSync(file);
  if (buf.length < 12 || buf.toString('ascii', 0, 4) !== 'RIFF' || buf.toString('ascii', 8, 12) !== 'WAVE') {
    throw new DirectorError(`not a WAV file: ${file}`);
  }
  let off = 12;
  let fmt = null;
  let data = null;
  while (off + 8 <= buf.length) {
    const id = buf.toString('ascii', off, off + 4);
    let size = buf.readUInt32LE(off + 4);
    const body = off + 8;
    if (id === 'data' && (size === 0 || size === 0xffffffff || body + size > buf.length)) size = buf.length - body; // streamed header
    if (id === 'fmt ') {
      fmt = {
        format: buf.readUInt16LE(body), channels: buf.readUInt16LE(body + 2), sampleRate: buf.readUInt32LE(body + 4),
        bits: buf.readUInt16LE(body + 14),
      };
      if (fmt.format === 0xfffe && size >= 26) fmt.format = buf.readUInt16LE(body + 24); // WAVE_FORMAT_EXTENSIBLE
    } else if (id === 'data') {
      data = { start: body, size };
    }
    off = body + size + (size & 1);
  }
  if (!fmt || !data) throw new DirectorError(`WAV file has no fmt/data chunk: ${file}`);
  const bps = fmt.bits / 8;
  const frames = Math.floor(data.size / (bps * fmt.channels));
  const channels = Array.from({ length: fmt.channels }, () => new Float32Array(frames));
  let p = data.start;
  for (let i = 0; i < frames; i++) {
    for (let c = 0; c < fmt.channels; c++) {
      let v;
      if (fmt.format === 3 && fmt.bits === 32) v = buf.readFloatLE(p);
      else if (fmt.bits === 16) v = buf.readInt16LE(p) / 32768;
      else if (fmt.bits === 8) v = (buf[p] - 128) / 128;
      else if (fmt.bits === 24) v = buf.readIntLE(p, 3) / 8388608;
      else if (fmt.bits === 32) v = buf.readInt32LE(p) / 2147483648;
      else throw new DirectorError(`unsupported WAV bit depth ${fmt.bits}: ${file}`);
      channels[c][i] = v;
      p += bps;
    }
  }
  return { sampleRate: fmt.sampleRate, channels, duration: frames / fmt.sampleRate };
}

/** Index range [start, end) of the non-silent part of a mono signal (keeps `padMs` of air on each side). */
export function speechBounds(samples, sampleRate, { threshold = 0.012, padMs = 30 } = {}) {
  const win = Math.max(1, Math.round(sampleRate * 0.01));
  let start = 0;
  let end = samples.length;
  const loud = (i) => {
    let s = 0;
    const e = Math.min(samples.length, i + win);
    for (let k = i; k < e; k++) s += samples[k] * samples[k];
    return Math.sqrt(s / Math.max(1, e - i)) > threshold;
  };
  for (start = 0; start < samples.length && !loud(start); start += win);
  for (end = samples.length; end > start && !loud(Math.max(0, end - win)); end -= win);
  if (start >= end) return { start: 0, end: 0 };
  const pad = Math.round((sampleRate * padMs) / 1000);
  return { start: Math.max(0, start - pad), end: Math.min(samples.length, end + pad) };
}

/** Linear-interpolation resampler (good enough for speech and effects). */
export function resample(samples, from, to) {
  if (from === to) return samples;
  const n = Math.max(1, Math.round((samples.length * to) / from));
  const out = new Float32Array(n);
  const step = from / to;
  for (let i = 0; i < n; i++) {
    const x = i * step;
    const k = Math.floor(x);
    const f = x - k;
    const a = samples[k] ?? 0;
    const b = samples[k + 1] ?? a;
    out[i] = a + (b - a) * f;
  }
  return out;
}

/** Mix `src` (mono) into `dst` at sample offset with gain. */
export function mixInto(dst, src, offset, gain = 1) {
  const o = Math.round(offset);
  for (let i = 0; i < src.length; i++) {
    const j = o + i;
    if (j < 0) continue;
    if (j >= dst.length) break;
    dst[j] += src[i] * gain;
  }
}

export function peakNormalize(samples, peak = 0.89) {
  let m = 0;
  for (let i = 0; i < samples.length; i++) { const a = Math.abs(samples[i]); if (a > m) m = a; }
  if (m > 0) { const g = peak / m; for (let i = 0; i < samples.length; i++) samples[i] *= g; }
  return samples;
}
