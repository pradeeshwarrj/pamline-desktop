/**
 * Validate step: samples to review, answers, drawing new rounds and
 * precision. Files are pamline's own (detections/<run>/validation/), so
 * reviewing here or in pamline's Shiny app gives the same results.
 */
import { invoke, convertFileSrc } from '@tauri-apps/api/core';
import { runJob, stopJob, failureMessage, type JobEvent } from './tauri';
import {
  firstOpen, isKnownSpecies, nextOpenIndex, nextSpecies, previousSpecies, speciesList, stepIndex, visibleIndices
} from '$lib/validateSpecies';

export type Verdict = 'correct' | 'incorrect' | 'unsure';

export interface Sample {
  sample_id: number;
  round: number;
  strategy: string;
  species: string;
  scientific_name: string;
  common_name: string;
  confidence: number;
  band: string;
  grid: string;
  recorder?: string;
  detection_datetime: string;
  filename?: string;
  clip_file: string;
  spec_file: string;
  clip_dur_s: number;
  event_offset_s: number;
  event_end_offset_s: number;
}

export interface Answer {
  sample_id: number;
  verdict: Verdict;
  true_species: string;
  note: string;
  reviewer: string;
  reviewed_at: string;
}

export type Strategy = 'stratified' | 'occasion' | 'random' | 'rare' | 'gaps';

/** The choices of the "Choose events" card. */
export interface RoundOptions {
  strategy: Strategy;
  n?: number;
  n_per_cell?: number;
  n_occasions?: number;
  /** scientific names; undefined = every species */
  species?: string[];
}

/** What a round would draw (nothing is drawn yet). */
export interface RoundPreview {
  n_new: number;
  n_species: number;
  n_drawn: number;
  /** clips drawn earlier that still have no answer */
  n_waiting: number;
  n_total: number;
  n_left: number;
  source: string;
  species: { scientific_name: string; common_name: string; n_pool: number; n_drawn: number; n_new: number }[];
  /** by-day rounds: the days of each site and month */
  occasions: { stratum: string; n_eligible: number; n_drawn: number; n_new: number }[];
}

export interface Opinion { sample_id: number; reviewer: string; verdict: Verdict; true_species: string; note: string }

/** A review shared by several people (null when one person reviews everything). */
export interface Team {
  reviewers: { reviewer: string; assigned: number; done: number }[];
  overlap: number;
  n_shared: number;
  n_disagreed: number;
  /** disagreements not settled yet */
  n_open: number;
  /** whose clips are on screen ('' = nobody chosen yet) */
  current: string;
  /** the clips on screen are the ones the reviewers disagree on */
  settle: boolean;
  opinions: Opinion[];
  packs_dir?: string | null;
}

export interface ValidationInfo {
  available: boolean;
  n_samples: number;
  n_ready: number;
  rounds?: number;
  samples: Sample[];
  results: Answer[];
  labels: string[];
  val_dir: string;
  clips_dir: string;
  specs_dir: string;
  results_path: string;
  show_confidence: boolean;
  reviewer: string;
  spec_max_hz?: number;
  n_per_cell?: number;
  n_occasions_per_stratum?: number;
  occasion_threshold?: number;
  rare_max_events?: number;
  team?: Team | null;
  pool: { n_events: number; species: { scientific_name: string; common_name: string; N: number }[] } | null;
}

export interface SpeciesPrecision {
  scientific_name: string;
  n_pool: number;
  n_reviewed: number;
  n_correct: number;
  n_incorrect: number;
  n_unsure: number;
  /** pamline's weighted estimate: every clip counts by its chance of being drawn */
  precision: number | null;
  ci_low: number | null;
  ci_high: number | null;
}

/** A species that still needs clips or answers (pamline's still_to_review.csv). */
export interface SupportRow {
  scientific_name: string;
  common_name?: string;
  status: 'draw more' | 'review the waiting clips' | 'all events reviewed' | string;
  n_judged: number;
  n_waiting: number;
  n_extra: number;
  ci_width: number | null;
}

export interface Agreement {
  overall: { method: string; n_reviewers: number; n: number; agreement: number; kappa: number | null }[] | null;
  pairs: { reviewer_1: string; reviewer_2: string; n: number; agreement: number; kappa: number | null }[] | null;
}

const REVIEWER_KEY = 'pamline-reviewer';
const SPECIES_KEY = 'pamline-validate-species';

/** The species a project was last reviewing ('' = all species), remembered between visits. */
function rememberedSpecies(project: string): string {
  try {
    const map = JSON.parse(localStorage.getItem(SPECIES_KEY) ?? '{}') as Record<string, string>;
    return typeof map[project] === 'string' ? map[project] : '';
  } catch {
    return '';
  }
}

function rememberSpecies(project: string, species: string) {
  try {
    const map = JSON.parse(localStorage.getItem(SPECIES_KEY) ?? '{}') as Record<string, string>;
    if (species) map[project] = species;
    else delete map[project];
    localStorage.setItem(SPECIES_KEY, JSON.stringify(map));
  } catch { /* not remembered */ }
}

export const validation = $state({
  status: 'idle' as 'idle' | 'loading' | 'ready' | 'drawing' | 'failed',
  info: null as ValidationInfo | null,
  answers: {} as Record<number, Answer>,
  /** the clip on screen: an index into info.samples (all species together, whatever species is chosen) */
  pos: 0,
  /** the species being reviewed, by scientific name; '' = all species */
  species: '',
  message: '',
  drawLabel: '',
  saveError: '',
  reviewer: (() => { try { return localStorage.getItem(REVIEWER_KEY) ?? ''; } catch { return ''; } })(),
  metrics: null as SpeciesPrecision[] | null,
  metricsStatus: 'idle' as 'idle' | 'loading' | 'failed',
  metricsDir: '',
  support: [] as SupportRow[],
  nEnough: 0,
  agreement: null as Agreement | null,
  preview: { status: 'idle', info: null, message: '' } as { status: 'idle' | 'counting' | 'ready' | 'failed'; info: RoundPreview | null; message: string },
  teamStatus: 'idle' as 'idle' | 'sharing' | 'packing' | 'importing',
  teamNote: '',
  teamProblem: ''
});

export const clipUrl = (s: Sample) => convertFileSrc(`${validation.info?.clips_dir}/${s.clip_file}`);
export const specUrl = (s: Sample) => convertFileSrc(`${validation.info?.specs_dir}/${s.spec_file}`);

/** The species part of a BirdNET label "Scientific name_Common name". */
export function commonOf(label: string): string {
  const i = label.indexOf('_');
  return i >= 0 ? label.slice(i + 1) : label;
}

async function absorbState(info: ValidationInfo) {
  validation.info = info;
  validation.answers = Object.fromEntries((info.results ?? []).map((a) => [a.sample_id, {
    ...a, true_species: a.true_species ?? '', note: a.note ?? '', reviewer: a.reviewer ?? ''
  }]));
  // in a shared review the name comes with the clips
  if (info.team?.current) setReviewer(info.team.current);
  else if (!validation.reviewer && info.reviewer) validation.reviewer = info.reviewer;
  if (info.available) {
    try {
      await invoke('allow_media_folder', { folder: info.val_dir });
    } catch (e) {
      validation.message = String(e);
    }
  }
  // A remembered species is only kept while some clip still belongs to it.
  if (!isKnownSpecies(speciesList(info.samples, validation.answers), validation.species)) validation.species = '';
  // Start at the first clip without an answer (in the chosen species), like pamline's app.
  const indices = visibleIndices(info.samples, validation.species);
  const first = firstOpen(indices, info.samples, validation.answers);
  validation.pos = first >= 0 ? first : (indices[0] ?? 0);
}

/** Who is reviewing, for the jobs that send the clips (only a shared review looks at it). */
const who = (settle = false) => ({ review_as: validation.reviewer, settle });

export async function loadValidation(project: string) {
  if (!project) return;
  validation.status = 'loading';
  validation.message = '';
  validation.species = rememberedSpecies(project);
  try {
    const events = await runJob({ job: 'validation_state', project, with_pool: true, ...who() });
    const info = events.find((e) => e.type === 'validation');
    const finished = events.find((e) => e.type === 'finished');
    if (info) {
      await absorbState(info as unknown as ValidationInfo);
      validation.status = 'ready';
    } else {
      validation.status = 'failed';
      validation.message = failureMessage(events, 'Could not read the validation files.');
    }
  } catch (e) {
    validation.status = 'failed';
    validation.message = String(e);
  }
}

/** Draw a new round of events and make their clips and spectrograms. */
export async function drawRound(project: string, options: RoundOptions) {
  cancelPreview();
  validation.status = 'drawing';
  validation.drawLabel = '';
  validation.message = '';
  try {
    const events = await runJob({ job: 'validation_draw', project, ...options, ...who() }, (e) => {
      if (e.type === 'stage') validation.drawLabel = String(e.label ?? '');
    });
    const info = events.find((e) => e.type === 'validation');
    const finished = events.find((e) => e.type === 'finished');
    if (info) {
      await absorbState({ ...(info as unknown as ValidationInfo), pool: validation.info?.pool ?? null });
      validation.metrics = null;
    }
    validation.status = info ? 'ready' : 'failed';
    if (finished?.status !== 'ok') validation.message = failureMessage(events, 'Drawing events failed.');
  } catch (e) {
    validation.status = 'failed';
    validation.message = String(e);
  }
}

// ---- how many events a round would draw ----
let previewRun = 0;
let previewJob = '';

/** Forget the count (and stop counting), for example because the choices are not complete. */
export function cancelPreview() {
  previewRun += 1;
  if (previewJob) stopJob(previewJob).catch(() => { /* it had ended */ });
  previewJob = '';
  validation.preview = { status: 'idle', info: null, message: '' };
}

/** Count the events a round would draw. A newer count replaces one that is still running. */
export async function previewRound(project: string, options: RoundOptions) {
  previewRun += 1;
  const run = previewRun;
  if (previewJob) stopJob(previewJob).catch(() => { /* it had ended */ });
  previewJob = '';
  validation.preview = { ...validation.preview, status: 'counting', message: '' };
  try {
    const events = await runJob({ job: 'validation_preview', project, ...options }, undefined, (id) => {
      if (run === previewRun) previewJob = id;
      else stopJob(id).catch(() => { /* it had ended */ });
    });
    if (run !== previewRun) return;
    previewJob = '';
    const found = events.find((e) => e.type === 'validation_preview');
    validation.preview = found
      ? { status: 'ready', info: found as unknown as RoundPreview, message: '' }
      : { status: 'failed', info: null, message: failureMessage(events, 'The events could not be counted.') };
  } catch (e) {
    if (run === previewRun) validation.preview = { status: 'failed', info: null, message: String(e) };
  }
}

// ---- several reviewers ----
async function teamJob(status: 'sharing' | 'packing' | 'importing', run: () => Promise<JobEvent[]>, fallback: string): Promise<JobEvent[] | null> {
  validation.teamStatus = status;
  validation.teamNote = '';
  validation.teamProblem = '';
  try {
    const events = await run();
    const info = events.find((e) => e.type === 'validation');
    if (info) {
      const pool = validation.info?.pool ?? null;   // only the first read of the screen counts the pool
      await absorbState({ ...(info as unknown as ValidationInfo), pool });
      validation.metrics = null;
    }
    if (events.find((e) => e.type === 'finished')?.status === 'ok') return events;
    validation.teamProblem = failureMessage(events, fallback);
  } catch (e) {
    validation.teamProblem = String(e);
  } finally {
    validation.teamStatus = 'idle';
  }
  return null;
}

/** Share the clips among several people (kept in config.yml). Answers given already stay. */
export async function shareReview(project: string, reviewers: string[], overlap: number): Promise<boolean> {
  return !!(await teamJob('sharing', () => runJob({ job: 'validation_share', project, reviewers, overlap, ...who() }), 'The clips could not be shared.'));
}

/** A zip per reviewer, to review on another computer. */
export async function makePacks(project: string) {
  const events = await teamJob('packing', () => runJob({ job: 'validation_packs', project }), 'The review packs could not be made.');
  const made = events?.find((e) => e.type === 'validation_packs') as { dir: string; packs: { reviewer: string; n_clips: number; size_mb: number }[] } | undefined;
  if (!made) return;
  validation.teamNote = made.packs.map((p) => `${p.reviewer}: ${p.n_clips} clips, ${Number(p.size_mb).toFixed(1)} MB`).join(' · ');
  if (validation.info?.team) validation.info.team.packs_dir = made.dir;
}

/** Bring verdict files back from other computers. */
export async function importVerdicts(project: string, files: string[]) {
  const events = await teamJob('importing', () => runJob({ job: 'validation_import', project, files, ...who() }), 'The verdicts could not be read.');
  const got = events?.find((e) => e.type === 'validation_imported') as { reviewers: { reviewer: string; n_new: number; n_changed: number }[] } | undefined;
  if (got) validation.teamNote = got.reviewers.map((r) => `${r.reviewer}: ${r.n_new} new, ${r.n_changed} changed`).join(' · ');
}

/** Show the clips of this reviewer. */
export async function reviewAs(project: string, name: string) {
  setReviewer(name);
  await reload(project, false);
}

/** Show the clips the reviewers disagree on, with what each of them said. */
export const settleDisagreements = (project: string) => reload(project, true);

async function reload(project: string, settle: boolean) {
  validation.status = 'loading';
  validation.message = '';
  try {
    const events = await runJob({ job: 'validation_state', project, ...who(settle) });
    const info = events.find((e) => e.type === 'validation');
    if (info) await absorbState({ ...(info as unknown as ValidationInfo), pool: validation.info?.pool ?? null });
    else validation.message = failureMessage(events, 'Could not read the validation files.');
    validation.status = 'ready';
  } catch (e) {
    validation.status = 'failed';
    validation.message = String(e);
  }
}

function timestamp(): string {
  const d = new Date();
  const p = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`;
}

export function setReviewer(name: string) {
  validation.reviewer = name;
  try { localStorage.setItem(REVIEWER_KEY, name); } catch { /* not remembered */ }
}

/** Save an answer for the current sample (saved to disk at once). */
export async function saveAnswer(sample: Sample, verdict: Verdict, trueSpecies = '', note?: string) {
  const answer: Answer = {
    sample_id: sample.sample_id,
    verdict,
    true_species: verdict === 'incorrect' ? trueSpecies : '',
    note: note ?? validation.answers[sample.sample_id]?.note ?? '',
    reviewer: validation.reviewer,
    reviewed_at: timestamp()
  };
  validation.saveError = '';
  try {
    await invoke('save_validation_answer', { resultsPath: validation.info!.results_path, answer });
    const isNew = !validation.answers[sample.sample_id];
    validation.answers[sample.sample_id] = answer;
    const team = validation.info?.team;
    if (team && isNew) {   // the numbers on the reviewers' card follow along
      const me = team.reviewers.find((r) => r.reviewer === team.current);
      if (team.settle) team.n_open = Math.max(0, team.n_open - 1);
      else if (me) me.done += 1;
    }
    validation.metrics = null; // precision is out of date now
  } catch (e) {
    validation.saveError = String(e);
    throw e;
  }
}

/** Move to the next clip without an answer in the chosen species (wrapping around), or stay. */
export function nextOpen() {
  const samples = validation.info?.samples ?? [];
  validation.pos = nextOpenIndex(visibleIndices(samples, validation.species), validation.pos, samples, validation.answers);
}

/** Previous (-1) or next (+1) clip in the chosen species; it stops at either end. */
export function step(delta: number) {
  const samples = validation.info?.samples ?? [];
  validation.pos = stepIndex(visibleIndices(samples, validation.species), validation.pos, delta);
}

/** Review this species ('' = all species): go to its first clip still to check, and remember the choice for the project. */
export function setSpecies(project: string, species: string) {
  const samples = validation.info?.samples ?? [];
  validation.species = species;
  rememberSpecies(project, species);
  const indices = visibleIndices(samples, species);
  const first = firstOpen(indices, samples, validation.answers);
  validation.pos = first >= 0 ? first : (indices[0] ?? validation.pos);
}

/** The next species with clips still to check (when none is left, simply the next in the list). */
export function goNextSpecies(project: string) {
  const list = speciesList(validation.info?.samples ?? [], validation.answers);
  const next = nextSpecies(list, validation.species) || nextSpecies(list, validation.species, false);
  if (next) setSpecies(project, next);
}

/** The species before this one in the list. */
export function goPreviousSpecies(project: string) {
  const list = speciesList(validation.info?.samples ?? [], validation.answers);
  const prev = previousSpecies(list, validation.species);
  if (prev) setSpecies(project, prev);
}

export async function loadMetrics(project: string) {
  validation.metricsStatus = 'loading';
  try {
    const events = await runJob({ job: 'validation_metrics', project });
    const m = events.find((e) => e.type === 'metrics');
    if (m) {
      validation.metrics = m.species as SpeciesPrecision[];
      validation.metricsDir = String(m.out_dir ?? '');
      validation.support = (m.support ?? []) as SupportRow[];
      validation.nEnough = Number(m.n_enough ?? 0);
      validation.agreement = (m.agreement ?? null) as Agreement | null;
      validation.metricsStatus = 'idle';
    } else {
      validation.metricsStatus = 'failed';
    }
  } catch {
    validation.metricsStatus = 'failed';
  }
}
