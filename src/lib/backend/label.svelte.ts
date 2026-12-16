/**
 * Workflow C, Label step: the recordings being labelled and their boxes.
 *
 * The files are pamline's own, in <project>/training/label_project: annotations.csv (the
 * canonical columns of pam_label_columns(), extra columns kept) and session.yml (the recordings
 * list). pam_label_app() in R opens the same folder. Rust reads and writes them (label.rs); every
 * change is saved straight away. Recordings are decoded once with the bundled ffmpeg into a cache
 * in the app's data folder, and windows are read from there, so the original files are only read.
 */
import { invoke } from '@tauri-apps/api/core';
import { clips } from './clips.svelte';
import {
  LABEL_COLUMNS, History, addRecordings, boxesOf, fmtNum, newRow, stamp,
  type Box, type LabelField
} from '$lib/labelLogic';

export interface Recording { path: string; name: string; done: boolean }
export interface Probe { path: string; ok: boolean; duration: number; sample_rate: number; channels: number; message: string | null }
export interface CacheInfo { key: string; path: string; size: number; mtime: number; sample_rate: number; frames: number; duration: number }
interface Table { columns: string[]; rows: string[][] }
interface Session { recordings: Recording[]; current: string; settings: Record<string, string> }
interface LabelProject { label_dir: string; annotations: Table; session: Session; exists: boolean }

export const label = $state({
  /** the project the folder belongs to, and the folder */
  project: '',
  dir: '',
  status: 'idle' as 'idle' | 'loading' | 'ready' | 'failed',
  error: '',
  columns: [...LABEL_COLUMNS] as string[],
  rows: [] as string[][],
  recordings: [] as Recording[],
  /** name of the recording on screen */
  current: '',
  settings: {} as Record<string, string>,
  probes: {} as Record<string, Probe>,
  caches: {} as Record<string, CacheInfo>,
  /** decoding state per path: 'busy' or the error message */
  decoding: {} as Record<string, string>,
  selected: [] as string[],
  saveError: '',
  refused: [] as string[],
  cache: null as { dir: string; bytes: number; files: number } | null,
  /** bumps on undo/redo so the screen can redraw */
  canUndo: false,
  canRedo: false
});

const history = new History<string[][]>(200);

const sep = (folder: string) => (folder.includes('\\') && !folder.includes('/') ? '\\' : '/');
export const labelDirOf = (projectFolder: string) => {
  const s = sep(projectFolder);
  return projectFolder.replace(/[\\/]+$/, '') + s + 'training' + s + 'label_project';
};

export function currentRecording(): Recording | null {
  return label.recordings.find((r) => r.name === label.current) ?? null;
}

/** Boxes of the recording on screen. */
export function currentBoxes(): Box[] {
  return label.current ? boxesOf(label.columns, label.rows, label.current) : [];
}

export const col = (name: string) => label.columns.indexOf(name);
export function rowById(id: string): string[] | undefined {
  const i = col('id');
  return label.rows.find((r) => r[i] === id);
}

/** Open the project's label folder (once per project). */
export async function openLabel(projectFolder: string, force = false): Promise<void> {
  if (!projectFolder) return;
  if (!force && label.project === projectFolder && label.status === 'ready') return;
  label.status = 'loading';
  label.error = '';
  label.project = projectFolder;
  label.dir = labelDirOf(projectFolder);
  try {
    const p = await invoke<LabelProject>('label_load', { labelDir: label.dir });
    label.columns = p.annotations.columns;
    label.rows = p.annotations.rows;
    label.recordings = p.session.recordings;
    label.settings = p.session.settings ?? {};
    label.current = p.session.recordings.some((r) => r.name === p.session.current) ? p.session.current : (p.session.recordings[0]?.name ?? '');
    label.selected = [];
    label.probes = {};
    label.caches = {};
    label.decoding = {};
    history.clear();
    syncHistory();
    label.status = 'ready';
    void probeAll(label.recordings.map((r) => r.path));
    void refreshCacheSize();
  } catch (e) {
    label.status = 'failed';
    label.error = String(e);
  }
}

async function probeAll(paths: string[]): Promise<void> {
  if (!paths.length) return;
  try {
    const found = await invoke<Probe[]>('label_probe', { paths });
    const next = { ...label.probes };
    for (const p of found) next[p.path] = p;
    label.probes = next;
  } catch (e) {
    label.error = String(e);
  }
}

// ---------------------------------------------------------------- recordings

/** Add dropped or chosen files and folders (folders are searched for audio). */
export async function addPaths(paths: string[]): Promise<void> {
  if (!paths.length) return;
  const audio = await invoke<string[]>('label_list_audio', { paths });
  const r = addRecordings(label.recordings, audio);
  label.refused = r.refused;
  if (!r.added.length) return;
  label.recordings = r.list;
  if (!label.current) label.current = label.recordings[0].name;
  await saveSession();
  await probeAll(r.added);
}

export async function removeRecording(name: string): Promise<void> {
  label.recordings = label.recordings.filter((r) => r.name !== name);
  if (label.current === name) {
    label.current = label.recordings[0]?.name ?? '';
    label.selected = [];
  }
  await saveSession();
}

export async function setDone(name: string, done: boolean): Promise<void> {
  label.recordings = label.recordings.map((r) => (r.name === name ? { ...r, done } : r));
  clips.completeSeeded = false; // the Clips step reads the done list again
  await saveSession();
}

export async function selectRecording(name: string): Promise<void> {
  if (name === label.current) return;
  label.current = name;
  label.selected = [];
  await saveSession();
}

/** Remember a display setting (window_s, max_hz) in session.yml, where pam_label_app() also reads it. */
export async function setSetting(key: string, value: number): Promise<void> {
  label.settings = { ...label.settings, [key]: fmtNum(value) };
  await saveSession();
}

/** Remember a text setting (a path) in session.yml; an empty value removes it. */
export async function setTextSetting(key: string, value: string): Promise<void> {
  const { [key]: _, ...rest } = label.settings;
  label.settings = value ? { ...rest, [key]: value } : rest;
  await saveSession();
}

export function numSetting(key: string, fallback: number): number {
  const v = Number(label.settings[key]);
  return Number.isFinite(v) && v > 0 ? v : fallback;
}

async function saveSession(): Promise<void> {
  if (!label.dir) return;
  try {
    await invoke('label_save_session', {
      labelDir: label.dir,
      session: { recordings: label.recordings, current: label.current, settings: label.settings }
    });
  } catch (e) {
    label.saveError = String(e);
  }
}

// ---------------------------------------------------------------- decoding and samples

const waiting = new Map<string, Promise<CacheInfo | null>>();

/** Decode a recording into the cache if needed (once per file and change). */
export function prepare(path: string): Promise<CacheInfo | null> {
  if (label.caches[path]) return Promise.resolve(label.caches[path]);
  const running = waiting.get(path);
  if (running) return running;
  label.decoding = { ...label.decoding, [path]: 'busy' };
  const job = invoke<CacheInfo>('label_prepare', { path })
    .then((info) => {
      label.caches = { ...label.caches, [path]: info };
      const { [path]: _, ...rest } = label.decoding;
      label.decoding = rest;
      return info;
    })
    .catch((e) => {
      label.decoding = { ...label.decoding, [path]: String(e) };
      return null;
    })
    .finally(() => {
      waiting.delete(path);
      void refreshCacheSize();
    });
  waiting.set(path, job);
  return job;
}

/** Decode the recording after the current one in the background, so it opens at once. */
export function prepareNext(): void {
  const i = label.recordings.findIndex((r) => r.name === label.current);
  const next = label.recordings[i + 1];
  if (next && !label.caches[next.path] && !label.decoding[next.path]) void prepare(next.path);
}

/** Samples (-1 to 1) of one stretch of a decoded recording. */
export async function readSamples(info: CacheInfo, startS: number, endS: number): Promise<Float32Array<ArrayBuffer>> {
  const start = Math.max(0, Math.floor(startS * info.sample_rate));
  const n = Math.max(0, Math.ceil(endS * info.sample_rate) - start);
  const bytes = await invoke<ArrayBuffer>('label_read_window', { key: info.key, startFrame: start, nFrames: n });
  // the command answers with raw bytes (an ArrayBuffer); 16-bit little-endian, as ffmpeg wrote them
  const ints = new Int16Array(bytes, 0, Math.floor(bytes.byteLength / 2));
  const out = new Float32Array(ints.length);
  for (let i = 0; i < ints.length; i++) out[i] = ints[i] / 32768;
  return out;
}

export async function refreshCacheSize(): Promise<void> {
  try {
    label.cache = await invoke('label_cache_size');
  } catch {
    label.cache = null;
  }
}

export async function clearCache(): Promise<void> {
  await invoke('label_clear_cache');
  label.caches = {};
  await refreshCacheSize();
}

// ---------------------------------------------------------------- boxes (every change is saved)

function syncHistory() {
  label.canUndo = history.canUndo;
  label.canRedo = history.canRedo;
}

let saving: Promise<void> = Promise.resolve();
let pendingSave = false;

function scheduleSave() {
  if (pendingSave) return;
  pendingSave = true;
  saving = saving.then(async () => {
    pendingSave = false;
    try {
      await invoke('label_save_annotations', { labelDir: label.dir, table: { columns: label.columns, rows: $state.snapshot(label.rows) } });
      label.saveError = '';
    } catch (e) {
      label.saveError = String(e);
    }
  });
}

/** Wait for the last save (before leaving the screen). */
export const flushSaves = () => saving;

/** Change the rows; the old rows go on the undo stack and the file is saved. */
function change(next: string[][]) {
  history.push($state.snapshot(label.rows) as string[][]);
  label.rows = next;
  syncHistory();
  scheduleSave();
}

export function undo() {
  const prev = history.undo($state.snapshot(label.rows) as string[][]);
  if (!prev) return;
  label.rows = prev;
  keepSelection();
  syncHistory();
  scheduleSave();
}

export function redo() {
  const next = history.redo($state.snapshot(label.rows) as string[][]);
  if (!next) return;
  label.rows = next;
  keepSelection();
  syncHistory();
  scheduleSave();
}

function keepSelection() {
  const ids = new Set(label.rows.map((r) => r[col('id')]));
  label.selected = label.selected.filter((id) => ids.has(id));
}

function newId(): string {
  const a = new Uint8Array(8);
  crypto.getRandomValues(a);
  return Array.from(a, (b) => b.toString(16).padStart(2, '0')).join('');
}

/** A new box on the recording on screen, with the given fields (the label for new boxes). */
export function addBox(b: { start_s: number; end_s: number; low_hz: number; high_hz: number }, fields: Partial<Record<LabelField, string>>): string {
  const id = newId();
  const f = { ...fields };
  change([...label.rows, newRow(label.columns, label.current, b, f, id, stamp(new Date()))]);
  label.selected = [id];
  return id;
}

/** Put moved or resized boxes back into the table. */
export function updateBoxes(boxes: Box[]) {
  const byId = new Map(boxes.map((b) => [b.id, b]));
  const [iId, iS, iE, iL, iH] = ['id', 'start_s', 'end_s', 'low_hz', 'high_hz'].map(col);
  change(label.rows.map((r) => {
    const b = byId.get(r[iId]);
    if (!b) return r;
    const out = [...r];
    out[iS] = fmtNum(b.start_s);
    out[iE] = fmtNum(b.end_s);
    if (b.low_hz !== null && b.high_hz !== null) {
      out[iL] = fmtNum(b.low_hz);
      out[iH] = fmtNum(b.high_hz);
    }
    return out;
  }));
}

export function deleteSelected() {
  if (!label.selected.length) return;
  const gone = new Set(label.selected);
  const iId = col('id');
  change(label.rows.filter((r) => !gone.has(r[iId])));
  label.selected = [];
}

/** Set one field on every selected box (an empty value clears it). */
export function setField(field: LabelField, value: string) {
  setFields({ [field]: value });
}

/** Set several fields on every selected box at once (one undo step). */
export function setFields(values: Partial<Record<LabelField, string>>) {
  if (!label.selected.length) return;
  const sel = new Set(label.selected);
  const iId = col('id');
  const sets = Object.entries(values)
    .map(([k, v]) => [col(k), (v ?? '').trim()] as [number, string])
    .filter(([i]) => i >= 0);
  if (!sets.length) return;
  if (label.rows.every((r) => !sel.has(r[iId]) || sets.every(([i, v]) => r[i] === v))) return;
  change(label.rows.map((r) => {
    if (!sel.has(r[iId])) return r;
    const out = [...r];
    for (const [i, v] of sets) out[i] = v;
    return out;
  }));
}

/** The shared value of a field over the selected boxes ('' when they differ or nothing is selected). */
export function fieldValue(field: LabelField): { value: string; mixed: boolean } {
  const sel = new Set(label.selected);
  const [iId, iF] = [col('id'), col(field)];
  const vals = new Set(label.rows.filter((r) => sel.has(r[iId])).map((r) => r[iF] ?? ''));
  if (vals.size === 1) return { value: [...vals][0], mixed: false };
  return { value: '', mixed: vals.size > 1 };
}
