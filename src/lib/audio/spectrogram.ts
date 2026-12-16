/**
 * Spectrogram maths for the Validate screen: turns decoded audio into a grid
 * of loudness values (time × frequency) that a canvas can paint.
 *
 * Short-time Fourier transform with a Hann window. Settings are chosen for
 * bird calls in 48 kHz recordings: ~47 Hz frequency resolution, and about one
 * column per screen pixel.
 */

export interface SpectrogramData {
  /** loudness in dB, column-major: values[col * rows + row], row 0 = lowest frequency */
  values: Float32Array;
  cols: number;
  rows: number;
  /** dB at the quiet and loud ends of the colour scale */
  lowDb: number;
  highDb: number;
  /** the loud end of the sounds (99.9th percentile, dB): the reference for a fixed contrast and gain */
  topDb: number;
  maxHz: number;
  duration: number;
}

const FFT_SIZE = 1024; // default window; the Label step lets the user choose 512, 1024 or 2048

/** Mix all channels to mono. */
function mono(buffer: AudioBuffer): Float32Array {
  if (buffer.numberOfChannels === 1) return buffer.getChannelData(0);
  const out = new Float32Array(buffer.length);
  for (let c = 0; c < buffer.numberOfChannels; c++) {
    const ch = buffer.getChannelData(c);
    for (let i = 0; i < ch.length; i++) out[i] += ch[i] / buffer.numberOfChannels;
  }
  return out;
}

/** In-place radix-2 FFT on (re, im). Length must be a power of two. */
function fft(re: Float64Array, im: Float64Array): void {
  const n = re.length;
  for (let i = 1, j = 0; i < n; i++) {
    let bit = n >> 1;
    for (; j & bit; bit >>= 1) j ^= bit;
    j ^= bit;
    if (i < j) {
      [re[i], re[j]] = [re[j], re[i]];
      [im[i], im[j]] = [im[j], im[i]];
    }
  }
  for (let len = 2; len <= n; len <<= 1) {
    const ang = (-2 * Math.PI) / len;
    const wr = Math.cos(ang), wi = Math.sin(ang);
    for (let i = 0; i < n; i += len) {
      let cr = 1, ci = 0;
      for (let k = 0; k < len / 2; k++) {
        const a = i + k, b = a + len / 2;
        const tr = re[b] * cr - im[b] * ci;
        const ti = re[b] * ci + im[b] * cr;
        re[b] = re[a] - tr; im[b] = im[a] - ti;
        re[a] += tr; im[a] += ti;
        const ncr = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = ncr;
      }
    }
  }
}

/**
 * Compute the spectrogram of an audio buffer.
 * @param targetCols about how many time columns to produce (canvas width)
 * @param maxHz highest frequency to keep (pamline's spec_max_hz, 12 kHz by default)
 * @param fftSize window length in samples (a power of two); longer = finer frequencies, coarser time
 */
export function computeSpectrogram(buffer: AudioBuffer, targetCols: number, maxHz: number, fftSize = FFT_SIZE): SpectrogramData {
  const N = [256, 512, 1024, 2048, 4096].includes(fftSize) ? fftSize : 1024;
  const samples = mono(buffer);
  const sr = buffer.sampleRate;
  const top = Math.min(maxHz, sr / 2);
  const rows = Math.max(1, Math.floor((top / sr) * N));
  const hop = Math.max(32, Math.floor((samples.length - N) / Math.max(1, targetCols)));
  const cols = Math.max(1, Math.floor((samples.length - N) / hop) + 1);

  const window = new Float64Array(N);
  for (let i = 0; i < N; i++) window[i] = 0.5 - 0.5 * Math.cos((2 * Math.PI * i) / (N - 1));

  const values = new Float32Array(cols * rows);
  const re = new Float64Array(N);
  const im = new Float64Array(N);
  for (let c = 0; c < cols; c++) {
    const start = c * hop;
    for (let i = 0; i < N; i++) {
      re[i] = (samples[start + i] ?? 0) * window[i];
      im[i] = 0;
    }
    fft(re, im);
    for (let r = 0; r < rows; r++) {
      const power = re[r] * re[r] + im[r] * im[r];
      values[c * rows + r] = 10 * Math.log10(power + 1e-12);
    }
  }

  // Colour scale: from the typical background level to just under the loudest
  // sounds, so calls stand out whatever the recording level.
  const sample: number[] = [];
  const step = Math.max(1, Math.floor(values.length / 20000));
  for (let i = 0; i < values.length; i += step) sample.push(values[i]);
  sample.sort((a, b) => a - b);
  const pick = (q: number) => sample[Math.min(sample.length - 1, Math.floor(q * sample.length))];
  const lowDb = pick(0.55);
  const topDb = pick(0.999);
  const highDb = Math.max(lowDb + 20, topDb);

  return { values, cols, rows, lowDb, highDb, topDb, maxHz: top, duration: buffer.duration };
}

/** "#rrggbb" or "rgb(r, g, b)" → [r, g, b] */
export function parseColour(css: string): [number, number, number] {
  const s = css.trim();
  if (s.startsWith('#')) {
    const hex = s.length === 4 ? s.slice(1).split('').map((c) => c + c).join('') : s.slice(1, 7);
    return [0, 2, 4].map((i) => parseInt(hex.slice(i, i + 2), 16)) as [number, number, number];
  }
  const m = s.match(/\d+(\.\d+)?/g);
  return m ? [Number(m[0]), Number(m[1]), Number(m[2])] : [0, 0, 0];
}

/** Colour schemes the user can pick. `stops` run from quiet to loud; null follows the app theme. */
export const SPECTROGRAM_SCHEMES = [
  { id: 'theme', stops: null },
  { id: 'viridis', stops: ['#440154', '#3b528b', '#21918c', '#5ec962', '#fde725'] },
  { id: 'magma', stops: ['#000004', '#3b0f70', '#8c2981', '#de4968', '#fe9f6d', '#fcfdbf'] },
  { id: 'inferno', stops: ['#000004', '#420a68', '#932667', '#dd513a', '#fca50a', '#fcffa4'] },
  { id: 'turbo', stops: ['#30123b', '#4662d7', '#36aaf9', '#1ae4b6', '#72fe5e', '#c7ef34', '#faba39', '#f66b19', '#ca2a04', '#7a0403'] },
  { id: 'ocean', stops: ['#03045e', '#0077b6', '#00b4d8', '#90e0ef', '#caf0f8'] },
  { id: 'greys', stops: ['#ffffff', '#bdbdbd', '#6e6e6e', '#262626', '#000000'] },
  { id: 'greysDark', stops: ['#000000', '#3a3a3a', '#8a8a8a', '#cfcfcf', '#ffffff'] }
] as const;
export type SpectrogramSchemeId = (typeof SPECTROGRAM_SCHEMES)[number]['id'];

/** 256-step colour table from a list of stops (linear blend between stops). */
function colourTable(stops: string[]): Uint8ClampedArray {
  const pts = stops.map(parseColour);
  const lut = new Uint8ClampedArray(256 * 3);
  for (let i = 0; i < 256; i++) {
    const x = (i / 255) * (pts.length - 1);
    const k = Math.min(pts.length - 2, Math.floor(x));
    const u = x - k;
    for (let c = 0; c < 3; c++) lut[i * 3 + c] = pts[k][c] + (pts[k + 1][c] - pts[k][c]) * u;
  }
  return lut;
}

/**
 * Paint the spectrogram onto a canvas. `stops` are the colours from quiet to
 * loud (two or more); the default app look is background → pastel tint → pastel ink.
 */
export function paintSpectrogram(
  canvas: HTMLCanvasElement,
  data: SpectrogramData,
  stops: string[],
  reverse = false
): void {
  canvas.width = data.cols;
  canvas.height = data.rows;
  const ctx = canvas.getContext('2d');
  if (!ctx) return;
  const img = ctx.createImageData(data.cols, data.rows);
  const lut = colourTable(reverse ? [...stops].reverse() : stops);
  const span = data.highDb - data.lowDb;
  for (let c = 0; c < data.cols; c++) {
    for (let r = 0; r < data.rows; r++) {
      let t = (data.values[c * data.rows + r] - data.lowDb) / span;
      t = t <= 0 ? 0 : t >= 1 ? 1 : Math.pow(t, 0.8);
      const i = Math.round(t * 255) * 3;
      const y = data.rows - 1 - r; // low frequencies at the bottom
      const o = (y * data.cols + c) * 4;
      img.data[o] = lut[i];
      img.data[o + 1] = lut[i + 1];
      img.data[o + 2] = lut[i + 2];
      img.data[o + 3] = 255;
    }
  }
  ctx.putImageData(img, 0, 0);
}
