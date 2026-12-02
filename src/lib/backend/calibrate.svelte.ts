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
}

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
  method: 'logistic' | 'pooled' | 'default' | string;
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
  used: CalSettings | null;
  review: { n_judged: number; n_unsure: number; n_species: number; n_ready: number; species: CalReviewSpecies[] };
  thresholds: CalThreshold[];
  species_file: string;
  applied: boolean;
  default_confidence: number;
}

export const calibration = $state({
  status: 'idle' as 'idle' | 'loading' | 'running' | 'applying' | 'done' | 'failed',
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
  if (!project || calibration.status === 'running' || calibration.status === 'applying') return;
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

/** A calibration curve picture: address the window can show. */
export const plotUrl = (info: CalInfo, file: string) => convertFileSrc(`${info.plots_dir}/${file}`);
