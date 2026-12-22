/**
 * Occupancy step: detection histories (pamline Stage 6) and model input
 * for unmarked / spOccupancy / ubms (Stage 7). pamline prepares the data;
 * models are fitted by the user in those packages.
 */
import { runJob, type JobEvent, failureMessage } from './tauri';

export interface OccupancySettings {
  run_id: string;
  config_run_id: string | null;
  occasion_length_days: number;
  min_effort_hours: number;
  min_detections: number;
  min_confidence: number;
  thresholds_file: string | null;
  /** "all", "none" or the chosen names (occupancy: species) */
  species?: string[];
  detection?: 'threshold' | 'p_correct';
  p_min?: number;
}

export interface SpeciesSummary {
  species: string;
  /** null when the calibrated probability decides */
  threshold_used: number | null;
  detection_rule?: string;
  n_sites: number;
  n_occasions: number;
  n_sites_detected: number;
  naive_occupancy: number;
}

/** One species' history: rows[i] has one character per occasion: "1", "0" or "." (not surveyed). */
export interface History {
  species: string;
  sites: string[];
  occasions: string[];
  rows: string[];
}

export interface OccupancyInfo {
  available: boolean;
  dir: string;
  updated?: string;
  settings: OccupancySettings;
  /** the species of the cleaned detections, most detected first */
  species?: { scientific_name: string; common_name: string; events: number }[];
  summary?: SpeciesSummary[];
  histories?: History[];
  site_covariates?: string[];
}

export interface ModelInput {
  dir: string;
  binary: boolean;
  standardize: boolean;
  dims: number[];
  layout: string[];
  n_sites: number;
  site_covariates: string[] | string;
  obs_covariates: string[] | string;
  covariates_file?: string | null;
  season_covariates_file?: string | null;
  season_covariates?: string[] | string;
  seasons_by?: 'none' | 'year' | 'month';
  /** the seasons that were made (one row each) */
  seasons?: { season: string; start: string; end: string }[];
  checks: { check: string; passed: boolean; detail: string }[];
  files: string[] | string;
}

/** The choices of the screen; they are saved in config.yml when something is built with them. */
export interface OccupancyChoices { species: string | string[]; detection: 'threshold' | 'p_correct'; p_min: number }

/** Tables for occupancy models with false positives (pam_export_occupancy_fp). */
export interface FalsePositiveTables {
  dir: string;
  summary: { scientific_name: string; n_sites: number; n_occasions: number; n_none: number; n_uncertain: number; n_confirmed: number; n_rejected: number }[];
  n_verdicts: number;
  fp_type: number[];
  files: string[] | string;
}

export const occupancy = $state({
  status: 'idle' as 'idle' | 'loading' | 'building' | 'ready' | 'failed',
  info: null as OccupancyInfo | null,
  message: '',
  log: [] as string[],
  selected: '' as string,
  modelStatus: 'idle' as 'idle' | 'running' | 'failed',
  model: null as ModelInput | null,
  modelMessage: '',
  fpStatus: 'idle' as 'idle' | 'running' | 'failed',
  fp: null as FalsePositiveTables | null,
  fpMessage: ''
});

const asList = (x: string[] | string | undefined) => (Array.isArray(x) ? x : x ? [x] : []);
export { asList };

function absorb(events: JobEvent[], building: boolean) {
  const info = events.find((e) => e.type === 'occupancy') as unknown as OccupancyInfo | undefined;
  const finished = events.find((e) => e.type === 'finished');
  occupancy.log = events.filter((e) => e.type === 'log' || e.type === 'text').map((e) => String(e.text ?? ''));
  if (info) {
    occupancy.info = info;
    const names = (info.histories ?? []).map((h) => h.species);
    if (!names.includes(occupancy.selected)) occupancy.selected = names[0] ?? '';
  }
  if (finished?.status === 'ok') {
    occupancy.status = 'ready';
    occupancy.message = '';
  } else {
    occupancy.status = info ? 'ready' : 'failed';
    occupancy.message = failureMessage(events, (building ? 'Building failed.' : 'Could not read the results.'));
  }
}

export async function loadOccupancy(project: string) {
  if (!project) return;
  occupancy.status = 'loading';
  try {
    absorb(await runJob({ job: 'occupancy_results', project }), false);
  } catch (e) {
    occupancy.status = 'failed';
    occupancy.message = String(e);
  }
}

export async function buildOccupancy(project: string, choices: OccupancyChoices) {
  occupancy.status = 'building';
  occupancy.message = '';
  occupancy.model = null;
  try {
    absorb(await runJob({ job: 'occupancy_build', project, occupancy: choices }), true);
  } catch (e) {
    occupancy.status = 'failed';
    occupancy.message = String(e);
  }
}

/** Write the tables for occupancy models that allow false positives. */
export async function exportFalsePositive(project: string, choices: OccupancyChoices) {
  occupancy.fpStatus = 'running';
  occupancy.fpMessage = '';
  occupancy.fp = null;
  try {
    const events = await runJob({ job: 'occupancy_fp', project, occupancy: choices });
    const found = events.find((e) => e.type === 'occupancy_fp');
    if (found && events.find((e) => e.type === 'finished')?.status === 'ok') {
      occupancy.fp = found as unknown as FalsePositiveTables;
      occupancy.fpStatus = 'idle';
    } else {
      occupancy.fpStatus = 'failed';
      occupancy.fpMessage = failureMessage(events, 'Writing the tables failed.');
    }
  } catch (e) {
    occupancy.fpStatus = 'failed';
    occupancy.fpMessage = String(e);
  }
}

export async function prepareModelInput(
  project: string, response: 'detection' | 'counts', standardize: boolean,
  extra: { covariatesFile?: string; seasonCovariatesFile?: string; seasonsBy?: 'none' | 'year' | 'month' } = {}
) {
  occupancy.modelStatus = 'running';
  occupancy.modelMessage = '';
  try {
    const events = await runJob({
      job: 'model_input', project, response, standardize,
      covariates_file: extra.covariatesFile || undefined, seasons_by: extra.seasonsBy ?? 'none',
      season_covariates_file: extra.seasonsBy && extra.seasonsBy !== 'none' ? extra.seasonCovariatesFile || undefined : undefined
    });
    const m = events.find((e) => e.type === 'model_input');
    const finished = events.find((e) => e.type === 'finished');
    if (m && finished?.status === 'ok') {
      occupancy.model = m as unknown as ModelInput;
      occupancy.modelStatus = 'idle';
    } else {
      occupancy.modelStatus = 'failed';
      occupancy.modelMessage = failureMessage(events, 'Preparing the model input failed.');
    }
  } catch (e) {
    occupancy.modelStatus = 'failed';
    occupancy.modelMessage = String(e);
  }
}
