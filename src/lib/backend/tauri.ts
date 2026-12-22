/**
 * Talking to the Rust side. Every call to the analysis engine goes through
 * this file, so the screens never deal with Tauri directly.
 *
 * When the interface runs in a plain browser (`pnpm dev`), there is no Rust
 * side: `inApp` is false and screens show their demo data instead.
 */
import { invoke } from '@tauri-apps/api/core';
import { listen, type UnlistenFn } from '@tauri-apps/api/event';

export const inApp: boolean =
  typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window;

export interface RuntimeInfo {
  found: boolean;
  prefix?: string;
  message?: string;
}

/** A progress event from a job (see bridge/protocol.R for the full list). */
export type JobEvent = { type: string; [field: string]: unknown };

export interface JobSpec {
  job:
    | 'inspect' | 'detect' | 'process' | 'process_results'
    | 'validation_state' | 'validation_draw' | 'validation_metrics'
    | 'validation_preview' | 'validation_share' | 'validation_packs' | 'validation_import'
    | 'recall_state' | 'recall_draw' | 'recall_report'
    | 'occupancy_build' | 'occupancy_results' | 'occupancy_fp' | 'model_input'
    | 'soundscape' | 'soundscape_results' | 'soundscape_vis'
    | 'report_preview' | 'report' | 'config_save'
    | 'scan' | 'scan_results' | 'check_deployments' | 'calibration_results' | 'calibrate' | 'calibration_apply' | 'activity_state' | 'activity_run' | 'export_state' | 'export_run' | 'location_state' | 'location_download' | 'location_find' | 'location_apply' | 'filter_info' | 'filter'
    | 'std_state' | 'std_plan' | 'standardize'
    | 'project_create' | 'config_save_as' | 'model_info' | 'model_download'
    | 'diagnostics' | 'example_project'
    | 'label_state' | 'label_import' | 'label_export' | 'label_rename' | 'label_clips_plan' | 'label_clips_run'
    | 'train_state' | 'train_setup' | 'train_run' | 'train_results'
    | 'birdnet_workers' | 'benchmark' | 'calibration_probabilities' | 'calibration_manual';
  project: string;
  birdnet?: Record<string, unknown>;
  sample_n?: number | null;
  strategy?: 'stratified' | 'occasion' | 'random' | 'rare' | 'gaps';
  n?: number;
  /** a round: events per species and confidence level, and days per site and month */
  n_per_cell?: number;
  n_occasions?: number;
  species?: string[];
  /** a shared review: who is reviewing, or only the clips the reviewers disagree on */
  review_as?: string;
  settle?: boolean;
  /** validation_share: the reviewers and the share (0 to 1) of the clips everyone reviews; validation_packs: for whom */
  reviewers?: string[];
  overlap?: number;
  /** validation_import: the verdict files that came back */
  files?: string[];
  /** occupancy_build / occupancy_fp: the species ("all", "none" or names) and what counts as a detection (saved in config.yml) */
  occupancy?: { species: string | string[]; detection: string; p_min: number };
  /** report: the sections, the species (none = all), rows shown and whether to add clips */
  report?: { sections: string[]; species: string[]; top_n: number; clips: boolean };
  with_pool?: boolean;
  response?: 'detection' | 'counts';
  standardize?: boolean;
  formats?: string[];
  changes?: { section: string; key: string; value: unknown }[];
  filter?: Record<string, unknown>;
  std?: Record<string, unknown>;
  /** The settings file in use, wherever it is (added to every job automatically). */
  config?: string;
  /** project_create / config_save_as: the settings file to write. */
  target?: string;
  force?: boolean;
  /** model_download: which model (default BirdNET v2.4); for the official BirdNET 3.0 also its precision and label language. */
  model?: 'birdnet_v2.4' | 'birdnet_v3.0';
  precision?: string;
  lang?: string;
  /** calibrate: settings for this run (target_precision, min_judged, ...). */
  calibration?: Record<string, unknown>;
  /** activity_run: which tab (daily, heatmap, richness), the species and the options. */
  activity?: Record<string, unknown>;
  /** export_run: the format (pamdp or darwincore), the folder, the options and the people. */
  export?: Record<string, unknown>;
  /** location_find / location_apply: where and when (mode, latitude, longitude, months), the threshold and, to save, the ticked rows. */
  location?: Record<string, unknown>;
  /** label_* jobs (Workflow C): folders, the table to import or export, and the clip settings. */
  label?: Record<string, unknown>;
  /** train_* jobs (Workflow C): folders, model name, training options, overwrite, test clips, recreate. */
  train?: Record<string, unknown>;
  /** report: also add the calibrated probabilities (per species) to the report files. */
  probabilities?: boolean;
  /** model_input: a CSV of site covariates (a site_id column and one column per covariate) and how the occasions are grouped into seasons. */
  covariates_file?: string;
  /** model_input: a CSV of season covariates (a season column and one column per covariate); needs seasons_by year or month. */
  season_covariates_file?: string;
  seasons_by?: 'none' | 'year' | 'month';
  /** calibration_manual: the thresholds typed in by the user (an empty list removes them). */
  manual?: { scientific_name: string; threshold: number }[];
  /** birdnet_workers: stop the leftover workers (false only looks for them). */
  kill?: boolean;
  /** benchmark: the worker counts to test and the files per run. */
  bench?: { workers: number[]; n_files: number };
  /** check_deployments: also write a corrected copy of the sheet. */
  fix?: boolean;
}

export function runtimeInfo(): Promise<RuntimeInfo> {
  return invoke<RuntimeInfo>('runtime_info');
}

/**
 * The settings file the open project uses. Every job carries it, so a
 * settings file kept anywhere (not only <project>/config/config.yml) works.
 * Set by the project store.
 */
export const jobContext = { config: '' };

export function startJob(spec: JobSpec): Promise<string> {
  const withConfig = spec.config === undefined && jobContext.config ? { ...spec, config: jobContext.config } : spec;
  return invoke<string>('start_job', { spec: withConfig });
}

export function stopJob(id: string): Promise<void> {
  return invoke('stop_job', { id });
}

/** Receive every job's events; call the returned function to stop listening. */
export function onJobEvent(handler: (id: string, event: JobEvent) => void): Promise<UnlistenFn> {
  return listen<{ id: string; event: JobEvent }>('job-event', (msg) =>
    handler(msg.payload.id, msg.payload.event)
  );
}

/*
 * File dialogs run on the Rust side (src-tauri/src/scope.rs), so the app knows which
 * files and folders the user chose; its own commands accept only those and the open project.
 */

/** Ask the user for a folder. Returns null if they cancel. */
export function pickFolder(title: string): Promise<string | null> {
  return invoke<string | null>('pick_folder', { title });
}

/** Ask the user for a file. `extensions` like ['csv', 'xlsx']. Returns null if they cancel. */
export async function pickFile(title: string, name: string, extensions: string[]): Promise<string | null> {
  const picked = await invoke<string[]>('pick_files', { title, filterName: name, extensions, multiple: false });
  return picked[0] ?? null;
}

/** Ask the user for several files. Returns an empty list if they cancel. */
export function pickFiles(title: string, name: string, extensions: string[]): Promise<string[]> {
  return invoke<string[]>('pick_files', { title, filterName: name, extensions, multiple: true });
}

/** Ask where to save a file. `extensions` like ['yml']. Returns null if they cancel. */
export function pickSavePath(title: string, defaultPath: string, name: string, extensions: string[]): Promise<string | null> {
  return invoke<string | null>('pick_save_path', { title, defaultPath, filterName: name, extensions });
}

/** Free space (GB) on the drive holding `path` (or its nearest existing parent); null if unknown. */
export function freeSpace(path: string): Promise<number | null> {
  return invoke<number | null>('free_space_gb', { path });
}

/** Show a folder in Explorer / Finder. */
export async function showFolder(path: string): Promise<void> {
  const { revealItemInDir } = await import('@tauri-apps/plugin-opener');
  await revealItemInDir(path);
}

/** Open a report file (HTML, Excel, PDF) with the computer's default program. */
export async function openFile(path: string): Promise<void> {
  const { openPath } = await import('@tauri-apps/plugin-opener');
  await openPath(path);
}

/**
 * Why a job failed, for the screen. Uses the bridge's own message when there
 * is one; when R stopped before it could say anything (it did not start, or
 * crashed), the last lines R printed and the exit code are shown instead.
 */
export function failureMessage(events: JobEvent[], fallback: string): string {
  const finished = events.find((e) => e.type === 'finished');
  if (finished?.message) return String(finished.message);
  const printed = events
    .filter((e) => e.type === 'text' || (e.type === 'log' && e.level === 'ERROR'))
    .map((e) => String(e.text ?? ''))
    .filter((l) => l.trim())
    .slice(-12);
  const exit = events.find((e) => e.type === 'exit');
  const code = exit && exit.code !== null && exit.code !== undefined ? ` (exit code ${exit.code})` : '';
  return printed.length ? `${fallback}${code}\n${printed.join('\n')}` : `${fallback}${code}`;
}

/**
 * Run a job and collect its events until it ends. `onEvent` (optional)
 * sees each event as it arrives, e.g. to show which stage is running.
 */
export async function runJob(
  spec: JobSpec,
  onEvent?: (event: JobEvent) => void,
  onStart?: (id: string) => void
): Promise<JobEvent[]> {
  const events: JobEvent[] = [];
  let jobId: string | null = null;
  const early: { id: string; event: JobEvent }[] = [];
  return new Promise((resolve, reject) => {
    let unlisten: UnlistenFn | undefined;
    const take = (id: string, event: JobEvent) => {
      if (id !== jobId) return;
      events.push(event);
      onEvent?.(event);
      if (event.type === 'exit') {
        unlisten?.();
        resolve(events);
      }
    };
    onJobEvent((id, event) => (jobId === null ? early.push({ id, event }) : take(id, event)))
      .then((u) => {
        unlisten = u;
        return startJob(spec);
      })
      .then((id) => {
        jobId = id;
        onStart?.(id);
        early.splice(0).forEach((e) => take(e.id, e.event));
      })
      .catch((e) => {
        unlisten?.();
        reject(e);
      });
  });
}
