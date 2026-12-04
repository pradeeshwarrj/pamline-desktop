/**
 * "Species for my study area" (Process step): BirdNET's location model, through
 * pamline's pam_species_list(), gives the species expected at the study sites and
 * time of year. The ticked species are saved as the project's species list
 * (metadata/species_list.csv, processing: species_list_file), and Process keeps only
 * those species.
 */
import { runJob, stopJob, failureMessage, type JobEvent } from './tauri';
import { saveChanges } from './settings.svelte';

/** A location model the card offers: BirdNET Geomodel V4.0 (the default) or the v2.4 model. */
export type LocationModelId = 'v4.0' | 'v2.4';

export interface LocationModelInfo {
  id: LocationModelId;
  label: string;
  ready: boolean;
  mb: number;
  /** false when the engine cannot run it (v2.4 needs a pamline with pam_species_list) */
  available: boolean;
}

export interface LocationInfo {
  /** false only when no model can be run at all */
  available: boolean;
  models: LocationModelInfo[];
  model_ready: boolean;
  model_dir: string;
  model_mb: number;
  n_places: number;
  places_dropped: number;
  n_rows: number;
  center_lat: number | null;
  center_lon: number | null;
  /** months (1-12) of processing: date_range, if it is set */
  months: number[];
  list_file: string | null;
  list_exists: boolean;
  n_list: number | null;
  n_whitelist: number;
}

export interface LocationRow {
  scientific_name: string;
  common_name: string | null;
  probability: number;
  n_points: number;
  /** V4.0 only: the geomodel's id and its own scientific name (the row carries the detection model's) */
  birdnet_id?: string;
  v4_scientific_name?: string;
}

export interface LocationResult {
  model: LocationModelId;
  n_places: number;
  weeks: number[];
  threshold: number;
  mode: 'sites' | 'place';
  model_downloaded: boolean;
  labels_read: boolean;
  /** v2.4: how many of the listed species the detection model's labels contain */
  n_match: number | null;
  not_in_model: string[];
  /** V4.0: species the model found, how many of them the detection model cannot detect (left out of the rows),
   *  and the species of the detection model the geomodel does not know (so a list cannot hold them) */
  n_found?: number;
  n_not_in_model?: number | null;
  n_unmatched?: number;
  unmatched?: string[];
}

export interface LocationQuery {
  model: LocationModelId;
  mode: 'sites' | 'place';
  latitude?: number;
  longitude?: number;
  /** months 1-12; empty = the whole year */
  months: number[];
  threshold: number;
}

export const location = $state({
  status: 'idle' as 'idle' | 'loading' | 'finding' | 'saving',
  info: null as LocationInfo | null,
  rows: [] as LocationRow[],
  result: null as LocationResult | null,
  query: null as LocationQuery | null,
  message: '',
  saved: '',
  /** the location model's download (like BirdNET's own model on the Project step) */
  downloading: false,
  /** which model is being downloaded */
  downloadModel: 'v4.0' as LocationModelId,
  phase: '' as '' | 'download' | 'extract' | 'verify' | 'done',
  done: 0,
  total: 0,
  downloadMessage: '',
  downloadId: ''
});

const busy = () => location.status === 'finding' || location.status === 'saving' || location.downloading;

/** Download BirdNET's location model once (shared by all projects), with progress. */
export async function downloadLocationModel(project: string, model: LocationModelId) {
  if (!project || busy()) return;
  Object.assign(location, { downloading: true, downloadModel: model, phase: 'download', done: 0, total: 0, downloadMessage: '', downloadId: '' });
  try {
    const events = await runJob(
      { job: 'location_download', project, location: { model } },
      (e) => {
        if (e.type === 'download') {
          location.phase = e.phase as typeof location.phase;
          if (e.phase === 'download') {
            location.done = Number(e.done ?? 0);
            location.total = Number(e.total ?? 0);
          }
        }
      },
      (id) => (location.downloadId = id)
    );
    const state = events.find((e) => e.type === 'location_state');
    const finished = events.find((e) => e.type === 'finished');
    const exit = events.find((e) => e.type === 'exit');
    if (state) location.info = state as unknown as LocationInfo;
    const ready = location.info?.models.find((m) => m.id === model)?.ready;
    if (!(finished?.status === 'ok' && ready) && !exit?.stopped) {
      location.downloadMessage = failureMessage(events, 'The location model could not be downloaded.');
    }
  } catch (e) {
    location.downloadMessage = String(e);
  } finally {
    location.downloading = false;
    location.phase = '';
    location.downloadId = '';
  }
}

/** Cancel a running download; the part that was received is kept and the next try carries on from it. */
export async function stopLocationDownload() {
  if (location.downloadId) await stopJob(location.downloadId);
}

/** Whether the engine can make the list, the model and the places, and the list in use (fast). */
export async function loadLocation(project: string) {
  if (!project || busy()) return;
  location.status = 'loading';
  try {
    const events = await runJob({ job: 'location_state', project });
    const state = events.find((e) => e.type === 'location_state');
    if (state) location.info = state as unknown as LocationInfo;
    else location.message = failureMessage(events, 'Could not read the species list settings.');
  } catch (e) {
    location.message = String(e);
  } finally {
    location.status = 'idle';
  }
}

/** Ask the location model for the species of the study area. */
export async function findSpecies(project: string, query: LocationQuery) {
  if (busy()) return;
  location.status = 'finding';
  location.message = '';
  location.saved = '';
  try {
    const events: JobEvent[] = await runJob({ job: 'location_find', project, location: { ...query } });
    const found = events.find((e) => e.type === 'location_species');
    const finished = events.find((e) => e.type === 'finished');
    if (found && finished?.status === 'ok') {
      const { rows, ...result } = found as unknown as { rows: LocationRow[] } & LocationResult;
      location.rows = rows;
      location.result = result;
      location.query = query;
      if (result.model_downloaded && location.info) {
        location.info.model_ready = true;
        const m = location.info.models.find((x) => x.id === result.model);
        if (m) m.ready = true;
      }
    } else {
      location.message = failureMessage(events, 'The species could not be found.');
    }
  } catch (e) {
    location.message = String(e);
  } finally {
    location.status = 'idle';
  }
}

/** Write the ticked species (by scientific name) where Process reads them and save that in the project's settings. */
export async function useList(project: string, names: string[]) {
  const wanted = new Set(names);
  const rows = location.rows.filter((r) => wanted.has(r.scientific_name));
  if (busy() || !rows.length || !location.query) return;
  location.status = 'saving';
  location.message = '';
  location.saved = '';
  try {
    const events = await runJob({ job: 'location_apply', project, location: { ...location.query, rows } });
    const written = events.find((e) => e.type === 'location_applied');
    const finished = events.find((e) => e.type === 'finished');
    if (!written || finished?.status !== 'ok') {
      location.message = failureMessage(events, 'The species list could not be saved.');
      return;
    }
    const problem = await saveChanges([
      { section: 'processing', key: 'species_list_file', value: String(written.config_value) }
    ]);
    if (problem) location.message = problem;
    else location.saved = String(written.config_value);
  } catch (e) {
    location.message = String(e);
  } finally {
    location.status = 'idle';
  }
  await loadLocation(project);
}

/** Stop using the species list (the file stays where it is). */
export async function removeList(project: string) {
  if (busy()) return;
  location.status = 'saving';
  location.message = '';
  location.saved = '';
  try {
    const problem = await saveChanges([{ section: 'processing', key: 'species_list_file', value: null }]);
    if (problem) location.message = problem;
  } finally {
    location.status = 'idle';
  }
  await loadLocation(project);
}
