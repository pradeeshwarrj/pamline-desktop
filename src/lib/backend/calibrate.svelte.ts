/**
 * Calibrate step (pamline Stage 5c): turns the reviewed detections of the Validate step into one
 * score threshold per species, and lets the project use those thresholds in Process.
 */
import { invoke } from '@tauri-apps/api/core';
import { convertFileSrc } from '@tauri-apps/api/core';
import { runJob, failureMessage, type JobEvent } from './tauri';

export interface CalSettings {
  target_precision: number;
  min_judged: number;
  min_per_class: number;
  own_max_p: number;
  score_scale: 'logit' | 'raw';
  pooled_fallback: boolean;
  /** per_species: a model per species; hierarchical: one model shared by all species (pamline's shared calibration) */
  engine: 'per_species' | 'hierarchical';
  /** shared model: judged clips a species needs */
  min_judged_shared: number;
  /** logistic: a target precision for each species; plateau: no target (pamline's pam_species_thresholds) */
  method: 'logistic' | 'plateau';
  /** plateau: how far below its own best precision a species may fall, and the share of its events that must lie in reviewed bands */
  tolerance: number;
  min_coverage: number;
}

/** One candidate of a shared calibration (calibration_selection.csv). */
export type CalSelection = Record<string, unknown> & { model: string; chosen?: boolean };
/** How well the shared model did on clips it had not seen, per species, site or month. */
export type CalQuality = Record<string, unknown>;

export interface CalReviewSpecies {
  scientific_name: string;
  n_correct: number;
  n_incorrect: number;
  n_unsure: number;
  n_judged: number;
  ready: boolean;
}

export interface CalThreshold {
  scientific_name: string;
  threshold: number;
  ci_low: number | null;
  ci_high: number | null;
  method: 'logistic' | 'shared' | 'pooled' | 'plateau' | 'manual' | 'default' | string;
  coverage?: number | null;
  p_at_threshold: number | null;
  precision_est: number | null;
  n_events_kept: number | null;
  n_judged: number | null;
  n_correct: number | null;
  n_incorrect: number | null;
  model_status: string | null;
  auc: number | null;
  reason: string | null;
}

export interface CalInfo {
  available: boolean;
  dir: string;
  plots_dir: string | null;
  plots: string[];
  updated: string | null;
  settings: CalSettings;
  used: (CalSettings & { engine_used?: 'per_species' | 'hierarchical'; why?: string }) | null;
  selection?: CalSelection[];
  quality?: CalQuality[];
  quality_site?: CalQuality[];
  quality_month?: CalQuality[];
  review: { n_judged: number; n_unsure: number; n_species: number; n_ready: number; species: CalReviewSpecies[] };
  thresholds: CalThreshold[];
  species_file: string;
  /** thresholds typed in by the user; they replace a species' estimate in the table and in the file Process reads */
  manual: { scientific_name: string; threshold: number }[];
  applied: boolean;
  default_confidence: number;
}

/** The calibrated probability added to each detection (pam_calibrated_probability). */
export interface ProbabilityInfo { file: string; n: number; n_with: number; n_own: number; n_pooled: number; n_none: number; mean_p: number | null }

export const calibration = $state({
  status: 'idle' as 'idle' | 'loading' | 'running' | 'applying' | 'probabilities' | 'done' | 'failed',
  probabilities: null as ProbabilityInfo | null,
  info: null as CalInfo | null,
  message: '',
  log: [] as string[]
});

async function absorb(events: JobEvent[], fallback: string) {
  const found = events.find((e) => e.type === 'calibration');
  const finished = events.find((e) => e.type === 'finished');
  calibration.log = events.filter((e) => e.type === 'log' || e.type === 'text').map((e) => String(e.text ?? ''));
  if (found) {
    const info = found as unknown as CalInfo;
    calibration.info = info;
    if (info.plots_dir) {
      try { await invoke('allow_media_folder', { folder: info.plots_dir }); } catch (e) { calibration.message = String(e); }
    }
  }
  if (finished?.status === 'ok') {
    calibration.status = 'done';
    calibration.message = '';
  } else {
    calibration.status = 'failed';
    calibration.message = failureMessage(events, fallback);
  }
}

/** Show what has been reviewed and the result of an earlier calibration (fast). */
export async function loadCalibration(project: string, settings?: Partial<CalSettings>) {
  if (!project || calibration.status === 'running' || calibration.status === 'applying' || calibration.status === 'probabilities') return;
  calibration.status = 'loading';
  try {
    await absorb(await runJob({ job: 'calibration_results', project, calibration: settings }), 'Could not read the calibration.');
  } catch (e) {
    calibration.status = 'failed';
    calibration.message = String(e);
  }
}

/** Fit the calibration with these settings (they are for this run; the project's settings are not changed). */
export async function runCalibration(project: string, settings: Partial<CalSettings>) {
  calibration.status = 'running';
  calibration.message = '';
  try {
    await absorb(await runJob({ job: 'calibrate', project, calibration: settings }), 'The calibration failed.');
  } catch (e) {
    calibration.status = 'failed';
    calibration.message = String(e);
  }
}

/** Write the thresholds where Process reads them and save that in the project's settings. */
export async function applyCalibration(project: string) {
  calibration.status = 'applying';
  calibration.message = '';
  try {
    await absorb(await runJob({ job: 'calibration_apply', project }), 'The thresholds could not be applied.');
  } catch (e) {
    calibration.status = 'failed';
    calibration.message = String(e);
  }
}

/** Save the thresholds typed in by the user (an empty list removes them). Returns an error message, or ''. */
export async function saveManualThresholds(project: string, rows: { scientific_name: string; threshold: number }[]): Promise<string> {
  try {
    const events = await runJob({ job: 'calibration_manual', project, manual: rows });
    const found = events.find((e) => e.type === 'calibration');
    const finished = events.find((e) => e.type === 'finished');
    if (found) calibration.info = found as unknown as CalInfo;
    return finished?.status === 'ok' ? '' : failureMessage(events, 'The thresholds could not be saved.');
  } catch (e) {
    return String(e);
  }
}

/** Add a calibrated probability to every cleaned detection and write the table next to the reviews. */
export async function addProbabilities(project: string) {
  calibration.status = 'probabilities';
  calibration.message = '';
  calibration.probabilities = null;
  try {
    const events = await runJob({ job: 'calibration_probabilities', project });
    const found = events.find((e) => e.type === 'calibration_probabilities');
    const finished = events.find((e) => e.type === 'finished');
    calibration.log = events.filter((e) => e.type === 'log' || e.type === 'text').map((e) => String(e.text ?? ''));
    if (found && finished?.status === 'ok') {
      calibration.probabilities = found as unknown as ProbabilityInfo;
      calibration.status = 'done';
    } else {
      calibration.status = 'failed';
      calibration.message = failureMessage(events, 'The probabilities could not be added.');
    }
  } catch (e) {
    calibration.status = 'failed';
    calibration.message = String(e);
  }
}

/** A calibration curve picture: address the window can show. */
export const plotUrl = (info: CalInfo, file: string) => convertFileSrc(`${info.plots_dir}/${file}`);
