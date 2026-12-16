/**
 * Label step (Workflow C): the maths behind the box editor, with no imports so it can be
 * tested with plain Node (scripts/test-label.ts). Behaviour follows pamline's pam_label_app():
 * boxes stay inside the recording and below the top frequency, moves keep the shape of every
 * box, next/previous box goes in time order, and a click with shift toggles the selection.
 */

/** pamline's canonical annotation columns (pam_label_columns()), in order. */
export const LABEL_COLUMNS = [
  'file', 'start_s', 'end_s', 'low_hz', 'high_hz', 'common_name', 'scientific_name', 'sound_type',
  'sex', 'life_stage', 'confidence', 'notes', 'source', 'annotator', 'created', 'id'
] as const;

/** The text fields a person fills in for a box (the side panel). */
export const LABEL_FIELDS = ['common_name', 'scientific_name', 'sound_type', 'sex', 'life_stage', 'confidence', 'notes'] as const;
export type LabelField = (typeof LABEL_FIELDS)[number];

export const AUDIO_EXTENSIONS = ['wav', 'flac', 'mp3', 'ogg', 'm4a', 'aac', 'opus', 'wma', 'aif', 'aiff'];

/** One box as numbers; low_hz/high_hz are null for a box with no frequency range. */
export interface Box {
  id: string;
  start_s: number;
  end_s: number;
  low_hz: number | null;
  high_hz: number | null;
}

/** The part of a box under the pointer: its body, an edge or a corner. */
export type Part = 'body' | 'l' | 'r' | 't' | 'b' | 'tl' | 'tr' | 'bl' | 'br';

export const MIN_BOX_S = 0.02;
export const MIN_BOX_HZ = 10;

/** A number from the table ("" and "NA" are missing). */
export function num(v: string | undefined | null): number | null {
  if (v === undefined || v === null) return null;
  const s = v.trim();
  if (s === '' || s === 'NA') return null;
  const x = Number(s);
  return Number.isFinite(x) ? x : null;
}

/** A number for the table: at most 6 decimals, no trailing zeros. */
export function fmtNum(x: number | null): string {
  if (x === null || !Number.isFinite(x)) return '';
  return String(Math.round(x * 1e6) / 1e6);
}

/** "1:05.3" under an hour, "1:02:05.3" from an hour. */
export function fmtTime(s: number): string {
  const neg = s < 0;
  let t = Math.abs(s);
  const h = Math.floor(t / 3600);
  t -= h * 3600;
  const m = Math.floor(t / 60);
  const sec = t - m * 60;
  let ss = sec.toFixed(1);
  if (ss === '60.0') ss = '59.9';
  const secs = (Number(ss) < 10 ? '0' : '') + ss;
  return (neg ? '-' : '') + (h > 0 ? `${h}:${String(m).padStart(2, '0')}:${secs}` : `${m}:${secs}`);
}

/** The file name of a path, on Windows or elsewhere. */
export function baseName(path: string): string {
  const parts = path.split(/[\\/]/);
  return parts[parts.length - 1] ?? path;
}

export function isAudioFile(path: string): boolean {
  const m = /\.([^.\\/]+)$/.exec(path);
  return !!m && AUDIO_EXTENSIONS.includes(m[1].toLowerCase());
}

/** The boxes of one recording, read from table rows (rows of other recordings and rows without times are left out). */
export function boxesOf(columns: string[], rows: string[][], file: string): Box[] {
  const c = (name: string) => columns.indexOf(name);
  const [iFile, iS, iE, iL, iH, iId] = ['file', 'start_s', 'end_s', 'low_hz', 'high_hz', 'id'].map(c);
  const out: Box[] = [];
  for (const r of rows) {
    if (r[iFile] !== file) continue;
    const s = num(r[iS]);
    const e = num(r[iE]);
    if (s === null || e === null) continue;
    let lo = num(r[iL]);
    let hi = num(r[iH]);
    if (lo === null || hi === null) lo = hi = null;
    out.push({ id: r[iId], start_s: s, end_s: e, low_hz: lo, high_hz: hi });
  }
  return out;
}

/** Order the corners and keep the box inside the recording and below the top frequency. */
export function clampBox(start: number, end: number, low: number, high: number, duration: number, maxHz: number) {
  const [s, e] = start <= end ? [start, end] : [end, start];
  const [l, h] = low <= high ? [low, high] : [high, low];
  return { start_s: Math.max(0, s), end_s: Math.min(duration, e), low_hz: Math.max(0, l), high_hz: Math.min(maxHz, h) };
}

/** Big enough to keep (a click without a drag is not a box). */
export function bigEnough(b: { start_s: number; end_s: number; low_hz: number; high_hz: number }): boolean {
  return b.end_s - b.start_s >= MIN_BOX_S && b.high_hz - b.low_hz >= MIN_BOX_HZ;
}

/**
 * The box and part under a point. `tolS` and `tolHz` are how near an edge counts as the edge
 * (a few pixels, in seconds and Hz). Selected boxes win, then the smallest box, so a box inside
 * another can still be picked. Boxes without a frequency range cover the whole height.
 */
export function hitTest(
  boxes: Box[], t: number, f: number, tolS: number, tolHz: number, topHz: number, selected: string[] = []
): { id: string; part: Part } | null {
  let best: { id: string; part: Part; rank: number; area: number } | null = null;
  for (const b of boxes) {
    const lo = b.low_hz ?? 0;
    const hi = b.high_hz ?? topHz;
    if (t < b.start_s - tolS || t > b.end_s + tolS || f < lo - tolHz || f > hi + tolHz) continue;
    const nearL = Math.abs(t - b.start_s) <= tolS;
    const nearR = !nearL && Math.abs(t - b.end_s) <= tolS;
    const free = b.low_hz === null;
    const nearB = !free && Math.abs(f - lo) <= tolHz;
    const nearT = !free && !nearB && Math.abs(f - hi) <= tolHz;
    let part: Part = 'body';
    if (nearT && nearL) part = 'tl';
    else if (nearT && nearR) part = 'tr';
    else if (nearB && nearL) part = 'bl';
    else if (nearB && nearR) part = 'br';
    else if (nearL) part = 'l';
    else if (nearR) part = 'r';
    else if (nearT) part = 't';
    else if (nearB) part = 'b';
    const rank = selected.includes(b.id) ? 0 : 1;
    const area = (b.end_s - b.start_s) * (hi - lo);
    if (!best || rank < best.rank || (rank === best.rank && area < best.area)) best = { id: b.id, part, rank, area };
  }
  return best ? { id: best.id, part: best.part } : null;
}

/** A box after dragging one of its edges or corners by (dt, df); null if it would become too small. */
export function resizeBox(b: Box, part: Part, dt: number, df: number, duration: number, topHz: number): Box | null {
  let s = b.start_s, e = b.end_s;
  let lo = b.low_hz, hi = b.high_hz;
  if (part.includes('l')) s += dt;
  if (part.includes('r')) e += dt;
  if (lo !== null && hi !== null) {
    if (part.includes('b')) lo += df;
    if (part.includes('t')) hi += df;
  }
  const c = clampBox(s, e, lo ?? 0, hi ?? topHz, duration, topHz);
  if (c.end_s - c.start_s < MIN_BOX_S) return null;
  if (lo !== null && c.high_hz - c.low_hz < MIN_BOX_HZ) return null;
  return { id: b.id, start_s: c.start_s, end_s: c.end_s, low_hz: lo === null ? null : c.low_hz, high_hz: hi === null ? null : c.high_hz };
}

/**
 * Move boxes together by (dt, df). The shift is reduced, not the boxes squeezed, so every box
 * keeps its shape and stays inside the recording. Boxes without a frequency range move in time only.
 */
export function moveBoxes(boxes: Box[], dt: number, df: number, duration: number, topHz: number): Box[] {
  if (!boxes.length) return [];
  let lowT = -Infinity, highT = Infinity, lowF = -Infinity, highF = Infinity;
  for (const b of boxes) {
    lowT = Math.max(lowT, -b.start_s);
    highT = Math.min(highT, duration - b.end_s);
    if (b.low_hz !== null && b.high_hz !== null) {
      lowF = Math.max(lowF, -b.low_hz);
      highF = Math.min(highF, topHz - b.high_hz);
    }
  }
  const ddt = Math.min(Math.max(dt, Math.min(0, lowT)), Math.max(0, highT));
  const ddf = Number.isFinite(lowF) ? Math.min(Math.max(df, Math.min(0, lowF)), Math.max(0, highF)) : 0;
  return boxes.map((b) => ({
    id: b.id,
    start_s: b.start_s + ddt,
    end_s: b.end_s + ddt,
    low_hz: b.low_hz === null ? null : b.low_hz + ddf,
    high_hz: b.high_hz === null ? null : b.high_hz + ddf
  }));
}

/** Ids of the boxes that touch a rectangle (time × frequency). */
export function boxesInRect(boxes: Box[], t0: number, t1: number, f0: number, f1: number): string[] {
  const [a, b] = t0 <= t1 ? [t0, t1] : [t1, t0];
  const [lo, hi] = f0 <= f1 ? [f0, f1] : [f1, f0];
  return boxes
    .filter((x) => x.start_s <= b && x.end_s >= a && (x.low_hz === null || (x.low_hz <= hi && (x.high_hz ?? Infinity) >= lo)))
    .map((x) => x.id);
}

/** The next (dir 1) or previous (dir -1) box in time order; the first or last when nothing is selected. */
export function stepBox(boxes: Box[], current: string | null, dir: 1 | -1): string | null {
  if (!boxes.length) return null;
  const sorted = [...boxes].sort((x, y) => x.start_s - y.start_s || x.end_s - y.end_s);
  const pos = current === null ? -1 : sorted.findIndex((b) => b.id === current);
  if (pos < 0) return (dir > 0 ? sorted[0] : sorted[sorted.length - 1]).id;
  return sorted[Math.min(Math.max(pos + dir, 0), sorted.length - 1)].id;
}

/** The selection after a click on a box (or on nothing): shift toggles, a plain click replaces. */
export function clickSelection(sel: string[], id: string | null, add: boolean): string[] {
  if (id === null) return add ? sel : [];
  if (!add) return [id];
  return sel.includes(id) ? sel.filter((x) => x !== id) : [...sel, id];
}

// ---------------------------------------------------------------- view (what part of the recording is shown)

export const MIN_SPAN_S = 0.5;
export const MAX_SPAN_S = 300;

export interface View {
  start: number;
  span: number;
}

/** Keep the view inside the recording; a recording shorter than the span is shown whole. */
export function clampView(v: View, duration: number): View {
  const span = Math.min(Math.max(v.span, MIN_SPAN_S), MAX_SPAN_S);
  if (duration <= span) return { start: 0, span };
  return { start: Math.min(Math.max(0, v.start), duration - span), span };
}

export function panView(v: View, by: number, duration: number): View {
  return clampView({ start: v.start + by, span: v.span }, duration);
}

/** Zoom in time by `factor` (below 1 zooms in) keeping the time `anchor` where it is on screen. */
export function zoomView(v: View, factor: number, anchor: number, duration: number): View {
  const span = Math.min(Math.max(v.span * factor, MIN_SPAN_S), MAX_SPAN_S);
  const at = (anchor - v.start) / v.span;
  return clampView({ start: anchor - at * span, span }, duration);
}

/** A view that shows a box, moving as little as possible. */
export function viewToShow(v: View, b: Box, duration: number): View {
  if (b.start_s >= v.start && b.end_s <= v.start + v.span) return v;
  const len = b.end_s - b.start_s;
  if (len > v.span) return clampView({ start: b.start_s, span: v.span }, duration);
  return clampView({ start: b.start_s - (v.span - len) / 2, span: v.span }, duration);
}

/** Which page (window_s long) a time is on, and how many pages a recording has, as in pam_label_app(). */
export function nWindows(duration: number, windowS: number): number {
  return Math.max(1, Math.ceil(duration / windowS - 1e-9));
}

// ---------------------------------------------------------------- undo and redo

/** Undo and redo of whole snapshots of the table rows (at most `limit` steps back). */
export class History<T> {
  private past: T[] = [];
  private future: T[] = [];
  private limit: number;
  constructor(limit = 100) {
    this.limit = limit;
  }
  /** Remember the state before a change. */
  push(before: T): void {
    this.past.push(before);
    if (this.past.length > this.limit) this.past.shift();
    this.future = [];
  }
  undo(now: T): T | null {
    const prev = this.past.pop();
    if (prev === undefined) return null;
    this.future.push(now);
    return prev;
  }
  redo(now: T): T | null {
    const next = this.future.pop();
    if (next === undefined) return null;
    this.past.push(now);
    return next;
  }
  get canUndo(): boolean { return this.past.length > 0; }
  get canRedo(): boolean { return this.future.length > 0; }
  clear(): void { this.past = []; this.future = []; }
}

// ---------------------------------------------------------------- rows

/** A new table row for a box, in the table's columns (extra columns stay empty). */
export function newRow(
  columns: string[], file: string, b: { start_s: number; end_s: number; low_hz: number; high_hz: number },
  fields: Partial<Record<LabelField, string>>, id: string, created: string
): string[] {
  const values: Record<string, string> = {
    file, start_s: fmtNum(b.start_s), end_s: fmtNum(b.end_s), low_hz: fmtNum(b.low_hz), high_hz: fmtNum(b.high_hz),
    source: 'pamline label app', created, id
  };
  for (const [k, v] of Object.entries(fields)) if (v && v.trim()) values[k] = v.trim();
  return columns.map((c) => values[c] ?? '');
}

/** "2026-12-15T10:04:05" in local time, as pam_label_app() writes `created`. */
export function stamp(d: Date): string {
  const p = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`;
}

/** The scientific name used for a common name elsewhere in the table (empty if none or several). */
export function scientificFor(columns: string[], rows: string[][], common: string): string {
  const ic = columns.indexOf('common_name');
  const is = columns.indexOf('scientific_name');
  const found = new Set<string>();
  for (const r of rows) if (r[ic] === common && r[is]) found.add(r[is]);
  return found.size === 1 ? [...found][0] : '';
}

/** The labels used in the table, most used first. */
export function labelsInUse(columns: string[], rows: string[][]): string[] {
  const ic = columns.indexOf('common_name');
  const n = new Map<string, number>();
  for (const r of rows) if (r[ic]) n.set(r[ic], (n.get(r[ic]) ?? 0) + 1);
  return [...n.entries()].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])).map((e) => e[0]);
}

/**
 * Names to suggest for a box, as BirdNET labels ("Scientific name_Common name"): the names used in the
 * table first (with their scientific name when the table has one), then the model's labels. A name the
 * table has without a scientific name is suggested as it is (no underscore).
 */
export function labelChoices(modelLabels: string[], columns: string[], rows: string[][]): string[] {
  const ic = columns.indexOf('common_name');
  const is = columns.indexOf('scientific_name');
  const out: string[] = [];
  const seen = new Set<string>();
  const commons = new Set<string>();
  for (const l of modelLabels) {
    const i = l.indexOf('_');
    commons.add(i >= 0 ? l.slice(i + 1) : l);
  }
  for (const r of rows) {
    const c = (r[ic] ?? '').trim();
    if (!c) continue;
    const sci = (r[is] ?? '').trim();
    const key = sci ? `${sci}_${c}` : c;
    if (seen.has(key) || (!sci && commons.has(c))) continue;
    seen.add(key);
    out.push(key);
  }
  for (const l of modelLabels) if (!seen.has(l)) { seen.add(l); out.push(l); }
  return out;
}

/** The scientific name that goes with a common name in the suggestions ('' if none or several). */
export function scientificFromChoices(choices: string[], common: string): string {
  const c = common.trim();
  const found = new Set<string>();
  for (const l of choices) {
    const i = l.indexOf('_');
    if (i >= 0 && l.slice(i + 1) === c) found.add(l.slice(0, i));
  }
  return found.size === 1 ? [...found][0] : '';
}

/** Add recordings to the list. Boxes find their recording by file name, so (as in pam_label_app()) a second recording with a name already in the list is refused. */
export function addRecordings(
  list: { path: string; name: string; done: boolean }[], paths: string[]
): { list: { path: string; name: string; done: boolean }[]; added: string[]; refused: string[] } {
  const out = [...list];
  const added: string[] = [];
  const refused: string[] = [];
  for (const p of paths) {
    if (out.some((r) => r.path === p)) continue;
    const name = baseName(p);
    if (out.some((r) => r.name === name)) {
      refused.push(p);
      continue;
    }
    out.push({ path: p, name, done: false });
    added.push(p);
  }
  return { list: out, added, refused };
}
