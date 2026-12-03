/**
 * Validate step: samples to review, answers, drawing new rounds and
 * precision. Files are pamline's own (detections/<run>/validation/), so
 * reviewing here or in pamline's Shiny app gives the same results.
 */
import { invoke, convertFileSrc } from '@tauri-apps/api/core';
import { runJob, failureMessage } from './tauri';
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
  pool: { n_events: number; species: { scientific_name: string; common_name: string; N: number }[] } | null;
}

export interface SpeciesPrecision {
  scientific_name: string;
  n_pool: number;
  n_reviewed: number;
  n_correct: number;
  n_incorrect: number;
  n_unsure: number;
  precision: number | null;
  ci_low: number | null;
  ci_high: number | null;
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
  metricsDir: ''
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
  if (!validation.reviewer && info.reviewer) validation.reviewer = info.reviewer;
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

export async function loadValidation(project: string) {
  if (!project) return;
  validation.status = 'loading';
  validation.message = '';
  validation.species = rememberedSpecies(project);
  try {
    const events = await runJob({ job: 'validation_state', project, with_pool: true });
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
export async function drawRound(project: string, strategy: 'stratified' | 'random' | 'rare', n: number) {
  validation.status = 'drawing';
  validation.drawLabel = '';
  validation.message = '';
  try {
    const events = await runJob({ job: 'validation_draw', project, strategy, n }, (e) => {
      if (e.type === 'stage') validation.drawLabel = String(e.label ?? '');
    });
    const info = events.find((e) => e.type === 'validation');
    const finished = events.find((e) => e.type === 'finished');
    if (info) {
      await absorbState(info as unknown as ValidationInfo);
      validation.metrics = null;
    }
    validation.status = info ? 'ready' : 'failed';
    if (finished?.status !== 'ok') validation.message = failureMessage(events, 'Drawing events failed.');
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
    validation.answers[sample.sample_id] = answer;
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
      validation.metricsStatus = 'idle';
    } else {
      validation.metricsStatus = 'failed';
    }
  } catch {
    validation.metricsStatus = 'failed';
  }
}
