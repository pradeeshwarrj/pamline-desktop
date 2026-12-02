/**
 * BirdNET's own (global) model: is it downloaded, and downloading it.
 *
 * BirdNET v2.4 is fetched once from Zenodo (bridge/download_model.py, run by the
 * analysis engine) and BirdNET+ V3.0 (developer preview) by pamline itself, each into
 * the app's models folder, shared by all projects. A
 * project then uses it by pointing model_dir / classifier_name / labels_file
 * of its settings at it (done on the Project screen).
 */
import { runJob, stopJob, failureMessage } from './tauri';

export interface ModelInfo {
  dir: string;
  downloaded: boolean;
  name: string;            // file name without .tflite: what classifier_name is set to
  model_file: string;
  labels_dir: string;
  languages: string[];     // species-list languages, e.g. "en_us", "de"
  n_species: number | null;
  version: string;
  size_mb: number | null;
  license: string;
  /** BirdNET+ V3.0 (developer preview): folder and one entry per precision */
  v3_dir: string;
  v3_models: V3Model[];
}

export interface V3Model {
  precision: string;        // "fp16_pruned", "fp16" or "fp32"
  size_mb: number;
  classifier_name: string;  // what classifier_name is set to
  downloaded: boolean;
  n_species: number | null;
}

export const model = $state({
  info: null as ModelInfo | null,
  loading: false,
  downloading: false,
  phase: '' as '' | 'download' | 'extract' | 'verify' | 'done',
  done: 0,
  total: 0,
  message: '',
  id: '',
  /** Set when a download has just finished; the Project screen then selects the model. */
  finished: 0,
  /** What was downloaded last: 'birdnet_v2.4', or 'birdnet_v3.0:<precision>' */
  finishedWhat: ''
});

export async function loadModelInfo(project: string) {
  if (!project || model.loading) return;
  model.loading = true;
  try {
    const events = await runJob({ job: 'model_info', project });
    const info = events.find((e) => e.type === 'model_info');
    if (info) model.info = normalise(info);
  } finally {
    model.loading = false;
  }
}

function normalise(e: Record<string, unknown>): ModelInfo {
  return {
    ...(e as unknown as ModelInfo),
    languages: Array.isArray(e.languages) ? (e.languages as string[]) : [],
    v3_models: Array.isArray(e.v3_models) ? (e.v3_models as V3Model[]) : []
  };
}

export async function downloadModel(project: string, which: 'birdnet_v2.4' | 'birdnet_v3.0' = 'birdnet_v2.4', precision?: string) {
  if (model.downloading) return;
  Object.assign(model, { downloading: true, phase: 'download', done: 0, total: 0, message: '', id: '' });
  try {
    const events = await runJob(
      { job: 'model_download', project, model: which, precision },
      (e) => {
        if (e.type === 'download') {
          model.phase = e.phase as typeof model.phase;
          if (e.phase === 'download') {
            model.done = Number(e.done ?? 0);
            model.total = Number(e.total ?? 0);
          }
        }
      },
      (id) => (model.id = id)
    );
    const info = events.find((e) => e.type === 'model_info');
    const finished = events.find((e) => e.type === 'finished');
    const exit = events.find((e) => e.type === 'exit');
    if (info) model.info = normalise(info);
    const got = which === 'birdnet_v3.0' ? model.info?.v3_models.find((v) => v.precision === precision)?.downloaded : model.info?.downloaded;
    if (finished?.status === 'ok' && got) {
      model.finishedWhat = which === 'birdnet_v3.0' ? `birdnet_v3.0:${precision}` : 'birdnet_v2.4';
      model.finished++;
    }
    else if (!exit?.stopped) model.message = failureMessage(events, 'The model could not be downloaded.');
  } catch (e) {
    model.message = String(e);
  } finally {
    model.downloading = false;
    model.phase = '';
    model.id = '';
  }
}

/** Cancel a running download; nothing is kept from it. */
export async function stopModelDownload() {
  if (model.id) await stopJob(model.id);
}
