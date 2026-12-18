/**
 * BirdNET's own (global) model: is it downloaded, and downloading it.
 *
 * BirdNET v2.4 is fetched once from Zenodo (bridge/download_model.py, run by the
 * analysis engine). The official BirdNET 3.0 is a stock model that the Python
 * `birdnet` package downloads (the bridge runs pamline's own script for it), each into
 * the app's models folder, shared by all projects. A project then uses v2.4 by pointing
 * model_dir / classifier_name / labels_file of its settings at it, and 3.0 with
 * model: birdnet_v3.0, model_dir, precision and lang (done on the Project screen).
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
  /** The official BirdNET 3.0: its folder, the label languages, the classes of the model and one entry per precision */
  v3_dir: string;
  v3_languages: string[];
  v3_n_classes: number;
  v3_models: V3Model[];
}

export interface V3Model {
  precision: string;        // "fp32" or "fp16" (there is no int8 file)
  size_mb: number;          // about
  languages: string[];      // the label languages downloaded for this precision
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
  /** What was downloaded last: 'birdnet_v2.4', or 'birdnet_v3.0:<precision>:<language>' */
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
    v3_languages: Array.isArray(e.v3_languages) ? (e.v3_languages as string[]) : [],
    v3_models: Array.isArray(e.v3_models)
      ? (e.v3_models as V3Model[]).map((v) => ({ ...v, languages: Array.isArray(v.languages) ? v.languages : [] }))
      : []
  };
}

export async function downloadModel(project: string, which: 'birdnet_v2.4' | 'birdnet_v3.0' = 'birdnet_v2.4', precision?: string, lang?: string) {
  if (model.downloading) return;
  Object.assign(model, { downloading: true, phase: 'download', done: 0, total: 0, message: '', id: '' });
  try {
    const events = await runJob(
      { job: 'model_download', project, model: which, precision, lang },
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
    const got = which === 'birdnet_v3.0'
      ? model.info?.v3_models.find((v) => v.precision === precision)?.languages.includes(lang ?? 'en_us')
      : model.info?.downloaded;
    if (finished?.status === 'ok' && got) {
      model.finishedWhat = which === 'birdnet_v3.0' ? `birdnet_v3.0:${precision}:${lang ?? 'en_us'}` : 'birdnet_v2.4';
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
