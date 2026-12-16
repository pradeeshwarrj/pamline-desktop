/**
 * Workflow C, Clips step (and the annotation tables it starts from): the project's boxes in
 * <project>/training/label_project/annotations.csv, importing tables from Raven, Audacity or CSV,
 * exporting them, and cutting them into one folder of clips per label with pamline's
 * pam_label_clips(). The files are pamline's own, so pam_label_app() in R opens the same boxes.
 */
import { runJob, failureMessage, type JobEvent } from './tauri';
import type { ClipSummaryRow } from '$lib/clipsLogic';

export interface TrainingDirs {
  root: string;
  label_dir: string;
  annotations: string;
  clips: string;
  test: string;
}

export interface SpeciesCount { species: string; n: number; n_files: number; total_s: number }
export interface LabelIssue { row: number | null; severity: string; problem: string }

export interface LabelState {
  dirs: TrainingDirs;
  exists: boolean;
  n: number;
  n_files: number;
  by_species: SpeciesCount[];
  issues: LabelIssue[];
  n_issues: number;
  by_file: { file: string; n: number; n_species: number }[];
  audio_dir: string | null;
  /** recordings marked done (fully labelled) in pam_label_app()'s session */
  complete: string[];
  clips_manifest: boolean;
}

export interface ImportReport {
  path: string;
  format: string;
  rows_read: number;
  n_flagged: number;
  flags: { row?: number; problem?: string; [k: string]: unknown }[];
  unmatched_files: string[];
  saved: boolean;
  mode: 'merge' | 'replace';
}

export interface SkippedRow { row: number; reason: string }

export interface ClipsPlan {
  dry_run: boolean;
  out_dir: string;
  test_dir: string;
  summary: ClipSummaryRow[];
  skipped: SkippedRow[];
  n_skipped: number;
  n_clips: number;
  created: number;
  existing: number;
  failed: number;
  train_check: { ok: boolean; classes: { class: string; n_audio: number; is_noise: boolean }[]; issues: string[] } | null;
}

/** The settings of pam_label_clips() that the screen offers; the defaults are pamline's. */
export interface ClipSettings {
  mode: 'annotation' | 'tile';
  clip_s: number;
  merge_gap_s: number;
  min_overlap_s: number;
  overlap_s: number;
  keep_last: boolean;
  class_name: 'label' | 'scientific_common' | 'scientific' | 'common';
  multi_species: 'each' | 'skip';
  noise: 'none' | 'per_file';
  noise_per_file: number;
  noise_margin_s: number;
  test_fraction: number;
  seed: number;
  format: 'wav' | 'flac';
  mono: boolean;
  on_existing: 'skip' | 'overwrite' | 'replace';
}

export const defaultClipSettings = (): ClipSettings => ({
  mode: 'annotation', clip_s: 3, merge_gap_s: 1, min_overlap_s: 1, overlap_s: 0, keep_last: false,
  class_name: 'label', multi_species: 'each', noise: 'none', noise_per_file: 1, noise_margin_s: 1,
  test_fraction: 0, seed: 1, format: 'wav', mono: true, on_existing: 'skip'
});

export const clips = $state({
  status: 'idle' as 'idle' | 'loading' | 'importing' | 'exporting' | 'renaming' | 'planning' | 'cutting' | 'failed',
  state: null as LabelState | null,
  imported: null as ImportReport | null,
  exported: [] as string[],
  plan: null as ClipsPlan | null,
  settings: defaultClipSettings(),
  /** folders the user chose; empty means the project's default */
  audioDir: '',
  clipsDir: '',
  testDir: '',
  /** fully labelled recordings: background clips are taken only from these */
  complete: [] as string[],
  completeSeeded: false,
  message: '',
  /** names the project's model knows (BirdNET labels "Scientific_Common"), for the Label step's suggestions */
  speciesLabels: [] as string[],
  /** a species list chosen on the Label step (kept in its session.yml), added to the suggestions */
  speciesFile: '',
  /** where those names came from */
  speciesInfo: null as { n: number; n_user: number; user_file: string; user_ok: boolean; n_model: number; n_stock: number; n_geo: number } | null,
  project: ''
});

export const clipsBusy = () => clips.status !== 'idle' && clips.status !== 'failed';

/** The folders sent with every job: only those the user changed. */
function folders(): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  if (clips.clipsDir) out.clips_dir = clips.clipsDir;
  if (clips.testDir) out.test_dir = clips.testDir;
  if (clips.audioDir) out.audio_dir = clips.audioDir;
  if (clips.speciesFile) out.species_file = clips.speciesFile;
  return out;
}

function take(events: JobEvent[]) {
  const sp = events.find((e) => e.type === 'label_species');
  if (sp && Array.isArray(sp.labels)) {
    clips.speciesLabels = sp.labels as string[];
    clips.speciesInfo = sp as unknown as typeof clips.speciesInfo;
  }
  const st = events.find((e) => e.type === 'label_state') as unknown as LabelState | undefined;
  if (st) {
    clips.state = st;
    if (!clips.completeSeeded) {
      clips.complete = [...(st.complete ?? [])];
      clips.completeSeeded = true;
    }
  }
}

/** Run one job; returns its events (also when it failed, so a partial result can be shown) and whether it succeeded. */
async function run(status: typeof clips.status, spec: Parameters<typeof runJob>[0], fallback: string): Promise<{ events: JobEvent[]; ok: boolean }> {
  clips.status = status;
  clips.message = '';
  try {
    const events = await runJob(spec);
    take(events);
    const fin = events.find((e) => e.type === 'finished');
    if (fin?.status !== 'ok') {
      clips.status = 'failed';
      clips.message = failureMessage(events, fallback);
      return { events, ok: false };
    }
    clips.status = 'idle';
    return { events, ok: true };
  } catch (e) {
    clips.status = 'failed';
    clips.message = String(e);
    return { events: [], ok: false };
  }
}

/** The project's boxes: how many, per label, and problems pamline's check finds. */
export async function loadLabelState(project: string, extra: Record<string, unknown> = {}) {
  if (!project || clipsBusy()) return;
  if (clips.project !== project) {
    clips.project = project;
    clips.plan = null;
    clips.imported = null;
    clips.exported = [];
    clips.audioDir = clips.clipsDir = clips.testDir = '';
    clips.complete = [];
    clips.completeSeeded = false;
  }
  await run('loading', { job: 'label_state', project, label: { ...folders(), ...extra } }, 'Could not read the annotations.');
}

/** Add a table from Raven, Audacity or CSV to the project's boxes (format found from the file). */
export async function importTable(project: string, path: string, mode: 'merge' | 'replace') {
  const { events } = await run('importing', { job: 'label_import', project, label: { ...folders(), path, mode } }, 'The table could not be read.');
  const rep = events.find((e) => e.type === 'label_imported') as unknown as ImportReport | undefined;
  if (rep) {
    clips.imported = rep;
    clips.plan = null; // the boxes changed
  }
}

/** Write the boxes as Raven, Audacity or CSV into the label folder's exports. */
export async function exportTable(project: string, format: 'raven' | 'audacity' | 'csv', byFile: boolean) {
  const { events, ok } = await run('exporting', { job: 'label_export', project, label: { ...folders(), format, by_file: byFile } }, 'The export failed.');
  const done = ok ? events.find((e) => e.type === 'label_exported') : undefined;
  clips.exported = done ? ((done.files as string[]) ?? []) : [];
}

/** Dry run (nothing written) or the real cut. */
export async function planClips(project: string, cut: boolean) {
  const { events, ok } = await run(cut ? 'cutting' : 'planning', {
    job: cut ? 'label_clips_run' : 'label_clips_plan',
    project,
    label: { ...folders(), ...clips.settings, complete_files: clips.settings.noise === 'per_file' ? clips.complete : [] }
  }, cut ? 'Cutting the clips failed.' : 'The plan could not be made.');
  // a failed cut still reports what was made; show it
  const plan = events.find((e) => e.type === 'clips_plan') as unknown as ClipsPlan | undefined;
  if (plan) clips.plan = plan;
  if (cut && ok) await run('loading', { job: 'label_state', project, label: folders() }, 'Could not read the annotations.');
}

/** Rename labels, or merge several into one; the old annotations file is kept in label_project/backups/. */
export async function renameLabels(project: string, from: string[], to: string): Promise<number | null> {
  const { events, ok } = await run('renaming', { job: 'label_rename', project, label: { ...folders(), from, to } }, 'The labels could not be renamed.');
  const done = ok ? events.find((e) => e.type === 'label_renamed') : undefined;
  if (done) clips.plan = null; // the classes changed
  return done ? Number(done.n ?? 0) : null;
}
