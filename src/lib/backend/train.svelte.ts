/**
 * Workflow C, Train step: the BirdNET-Analyzer training environment (made once, when the user asks),
 * the dataset check, a training run with live progress (epochs and scores) and the trained models.
 * Everything runs through pamline's own training functions; the models go to <project>/training/models/.
 */
import { runJob, failureMessage, type JobEvent } from './tauri';
import { createLongJob } from './longjob.svelte';
import { saveChanges } from './settings.svelte';
import { clampRepeat, filledParams, splitOutput, type ParamValue } from '$lib/trainLogic';

export interface TrainEnv {
  dir: string;
  exists: boolean;
  ready: boolean;
  version: string | null;
  /** BirdNET v2.4, which the Analyzer trains on top of, is in the environment */
  model_ready: boolean;
  model_mb: number;
  /** uv (which builds the environment) was found */
  uv: boolean;
}

export interface DatasetClass { class: string; n_audio: number; n_other: number; n_subdirs: number; is_noise: boolean }

export interface ModelRow {
  name: string;
  output: string;
  dir: string;
  finished: string | null;
  ok: boolean;
  has_model: boolean;
  elapsed_min: number | null;
  best_auprc: number | null;
  best_auroc: number | null;
  best_epoch: number | null;
  n_epochs: number | null;
  test_auprc: number | null;
  test_f1: number | null;
  n_labels: number | null;
  best_loss: number | null;
  n_train: number | null;
  n_val: number | null;
  /** the settings that were set; null = the Analyzer's own default */
  hidden_units: number | null;
  dropout: number | null;
  learning_rate: number | null;
  batch_size: number | null;
  epochs: number | null;
  cache_mode: 'save' | 'load' | null;
  /** <output>_cache.npz, when the run kept one */
  cache_file: string | null;
}

/** A training data cache (.npz) in the models folder. */
export interface CacheFile { path: string; model: string; mb: number; written: string }

/** What the trainer said about the cache after a run. */
export interface CacheNote { mode: 'save' | 'load'; file: string; used: boolean; mismatch: boolean; missing: boolean; saved: boolean; notes: string[] }

export interface TrainState {
  env: TrainEnv;
  data_dir: string;
  test_dir: string;
  has_test: boolean;
  data_exists: boolean;
  dataset: { ok: boolean; error: string | null; classes: DatasetClass[]; issues: string[] } | null;
  models_dir: string;
  models: ModelRow[];
  caches: CacheFile[];
  /** the model Workflow A uses now (output prefix), if any */
  in_use: string | null;
}

export interface EpochRow {
  epoch: number;
  auprc: number | null;
  auroc: number | null;
  loss: number | null;
  val_auprc: number | null;
  val_auroc: number | null;
  val_loss: number | null;
}

export interface EvalRow {
  class: string;
  precision_opt: number | null;
  recall_opt: number | null;
  f1_opt: number | null;
  precision_default: number | null;
  recall_default: number | null;
  f1_default: number | null;
  auprc: number | null;
  auroc: number | null;
  threshold: number | null;
  /** counts at the optimised threshold */
  tp: number | null;
  fp: number | null;
  tn: number | null;
  fn: number | null;
  n_test: number | null;
}

export interface TrainModel {
  output: string;
  name: string;
  dir: string;
  files: Record<string, string | null>;
  history: EpochRow[];
  best: { auprc: number | null; auroc: number | null; loss: number | null; epoch: number | null; n_epochs: number | null } | null;
  n_train: number | null;
  n_val: number | null;
  n_labels: number | null;
  evaluated_on: 'validation' | 'test' | null;
  overall: EvalRow | null;
  classes: EvalRow[];
  finished: string | null;
  elapsed_min: number | null;
  exit_status: number | null;
  params: Record<string, unknown> | null;
  cache_mode: 'save' | 'load' | null;
}

export interface TrainProgress {
  phase: 'starting' | 'downloading' | 'loading' | 'cache' | 'building' | 'training' | 'saving' | 'done';
  epoch: number | null;
  n_epochs: number | null;
  classes_done: number;
  n_classes: number | null;
  download_pct: number | null;
  fraction: number;
  stopped_early: boolean;
  history: EpochRow[];
}

/** The training options the screen offers (pamline's pam_train_param_spec()); empty = the Analyzer's own default. */
export const MAIN_PARAMS = ['epochs', 'learning_rate', 'batch_size', 'hidden_units', 'dropout', 'val_split', 'overlap', 'fmin', 'fmax'] as const;
export const MORE_NUMBERS = ['threads', 'audio_speed', 'focal_loss_gamma', 'focal_loss_alpha', 'upsampling_ratio', 'autotune_trials', 'autotune_n_splits', 'autotune_n_repeats'] as const;
export const SWITCHES = ['focal_loss', 'label_smoothing', 'mixup', 'autotune'] as const;
export const CHOICES = {
  crop_mode: ['center', 'first', 'segments', 'smart'],
  upsampling_mode: ['repeat', 'linear', 'mean', 'smote'],
  model_formats: ['tflite', 'raven', 'detached'],
  autotune_metric: ['val_AUPRC', 'val_AUROC']
} as const;
/** whole numbers (the rest may have decimals) */
export const WHOLE = new Set(['epochs', 'batch_size', 'hidden_units', 'fmin', 'fmax', 'threads', 'autotune_trials', 'autotune_n_splits', 'autotune_n_repeats']);
/** BirdNET-Analyzer 3.0's own defaults for the BirdNET 2.4 base model pamline trains on, shown as placeholders (pamline's pam_train_defaults()). */
export const ANALYZER_DEFAULTS: Record<string, number | string> = {
  epochs: 50, learning_rate: 0.01, batch_size: 32, hidden_units: 0, dropout: 0, val_split: 0.2, overlap: 0,
  fmin: 0, fmax: 15000, audio_speed: 1, focal_loss_gamma: 2, focal_loss_alpha: 0.25, upsampling_ratio: 0,
  autotune_trials: 50, autotune_n_splits: 1, autotune_n_repeats: 1, crop_mode: 'center', upsampling_mode: 'repeat',
  model_formats: 'tflite', autotune_metric: 'val_AUPRC'
};

/** One run of a repeated training (the bridge's tr_repeat_row()). */
export interface RepeatRow {
  run: number;
  status: 'ok' | 'error';
  name: string;
  output: string;
  auprc: number | null;
  auroc: number | null;
  loss: number | null;
  best_epoch: number | null;
  elapsed_min: number | null;
}
export interface RepeatSummary { metric: 'auprc' | 'auroc' | 'loss'; n: number; mean: number | null; sd: number | null; min: number | null; max: number | null }

export const train = $state({
  status: 'idle' as 'idle' | 'loading' | 'failed',
  state: null as TrainState | null,
  model: null as TrainModel | null,
  progress: null as TrainProgress | null,
  message: '',
  project: '',
  /** folders the user chose; empty = the Clips step's folders */
  dataDir: '',
  testDir: '',
  useTest: true,
  name: 'CustomClassifier',
  overwrite: false,
  params: {} as Record<string, ParamValue>,
  /** training data cache: off, keep the processed clips (save), or train on a kept cache (load) */
  cacheMode: 'off' as 'off' | 'save' | 'load',
  cacheFile: '',
  cacheNote: null as CacheNote | null,
  /** the evaluation table: each class's best-F1 threshold, or the Analyzer's 0.5 */
  evalThreshold: 'opt' as 'opt' | 'default',
  /** "Use in Workflow A" */
  usedMessage: '',
  /** how many times to train the same classifier (1 to 10), and what a repeat has done so far */
  repeatN: 1,
  repeat: { k: 0, n: 0, rows: [] as RepeatRow[], summary: null as RepeatSummary[] | null },
  /** setting up the environment: the step, and the download in bytes */
  setup: { phase: '' as SetupPhase | '', done: 0, total: 0, n: 0, of: 0 }
});

export type SetupPhase = 'python' | 'resolve' | 'download' | 'install' | 'check' | 'model' | 'unpack';

function folders(): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  if (train.dataDir) out.data_dir = train.dataDir;
  if (train.testDir) out.test_dir = train.testDir;
  return out;
}

function take(events: JobEvent[]) {
  const st = events.find((e) => e.type === 'train_state') as unknown as TrainState | undefined;
  if (st) train.state = st;
  const m = events.find((e) => e.type === 'train_model') as unknown as TrainModel | undefined;
  if (m) train.model = m;
}

async function quick(spec: Parameters<typeof runJob>[0], fallback: string): Promise<boolean> {
  train.status = 'loading';
  train.message = '';
  try {
    const events = await runJob(spec);
    take(events);
    if (events.find((e) => e.type === 'finished')?.status !== 'ok') {
      train.status = 'failed';
      train.message = failureMessage(events, fallback);
      return false;
    }
    train.status = 'idle';
    return true;
  } catch (e) {
    train.status = 'failed';
    train.message = String(e);
    return false;
  }
}

export async function loadTrainState(project: string) {
  if (!project) return;
  if (train.project !== project) {
    train.project = project;
    train.model = null;
    train.progress = null;
    train.dataDir = train.testDir = '';
    train.usedMessage = '';
    train.cacheMode = 'off';
    train.repeat = { k: 0, n: 0, rows: [], summary: null };
    train.cacheFile = '';
    train.cacheNote = null;
  }
  await quick({ job: 'train_state', project, train: folders() }, 'Could not read the training folders.');
}

export const showModel = (project: string, output: string) =>
  quick({ job: 'train_results', project, train: { output } }, 'Could not read the model.');

// ---- long jobs: setting up the environment, and training ----
const setup = createLongJob((e) => {
  if (e.type === 'train_state') train.state = e as unknown as TrainState;
  if (e.type === 'setup_phase') {
    train.setup.phase = String(e.phase) as SetupPhase;
    train.setup.done = train.setup.total = train.setup.n = train.setup.of = 0; // each download has its own bar
  }
  if (e.type === 'download' && e.total !== undefined) {
    train.setup.done = Number(e.done ?? 0);
    train.setup.total = Number(e.total ?? 0);
    train.setup.n = Number(e.n ?? 0);
    train.setup.of = Number(e.of ?? 0);
  }
});
export const setupJob = setup.state;
export const stopSetup = setup.stop;
export function setupEnv(project: string, recreate: boolean, modelOnly = false) {
  train.setup = { phase: '', done: 0, total: 0, n: 0, of: 0 };
  return setup.start({ job: 'train_setup', project, train: { ...folders(), recreate, model_only: modelOnly } });
}

const run = createLongJob((e) => {
  if (e.type === 'train_progress') train.progress = e as unknown as TrainProgress;
  if (e.type === 'train_model') train.model = e as unknown as TrainModel;
  if (e.type === 'train_cache') train.cacheNote = e as unknown as CacheNote;
  if (e.type === 'train_repeat') { train.repeat.k = Number(e.k); train.repeat.n = Number(e.n); train.progress = null; }
  if (e.type === 'train_repeat_run') train.repeat.rows.push(e.row as unknown as RepeatRow);
  if (e.type === 'train_repeat_done') train.repeat.summary = (e.summary ?? []) as unknown as RepeatSummary[];
  if (e.type === 'finished' && train.project) void loadTrainState(train.project); // the list of models changed
});
export const trainJob = run.state;
export const stopTraining = run.stop;
export const trainMinutesElapsed = run.minutesElapsed;

export function startTraining(project: string) {
  train.progress = null;
  train.model = null;
  train.usedMessage = '';
  train.cacheNote = null;
  train.repeat = { k: 0, n: 0, rows: [], summary: null };
  const cache = train.cacheMode === 'off' ? {} : train.cacheMode === 'save' ? { cache_mode: 'save' } : { cache_mode: 'load', cache_file: train.cacheFile };
  return run.start({
    job: 'train_run', project,
    train: { ...folders(), name: train.name.trim(), overwrite: train.overwrite, use_test: train.useTest, params: filledParams(train.params), repeat_n: clampRepeat(train.repeatN), ...cache }
  });
}

/** Point Workflow A's BirdNET model at a trained model (birdnet: model_dir and classifier_name). */
export async function useInWorkflowA(output: string): Promise<string> {
  const { dir, name } = splitOutput(output);
  const err = await saveChanges([
    { section: 'birdnet', key: 'model_dir', value: dir },
    { section: 'birdnet', key: 'classifier_name', value: name },
    { section: 'birdnet', key: 'labels_file', value: null }
  ]);
  if (!err && train.project) await loadTrainState(train.project);
  return err;
}
