/**
 * Activity step: activity patterns, the date-by-hour heatmap and richness (pamline's products of the
 * cleaned detections). The engine draws pamline's own plots as pictures and sends the tables.
 */
import { invoke, convertFileSrc } from '@tauri-apps/api/core';
import { runJob, failureMessage, type JobEvent } from './tauri';

export type ActivityTab = 'daily' | 'heatmap' | 'richness';

export interface ActivitySpecies {
  scientific_name: string;
  common_name: string;
  events: number;
}

export interface ActivityInfo {
  available: boolean;
  run_id: string;
  species: ActivitySpecies[];
  default_species: string[];
  date_min: string | null;
  date_max: string | null;
  sites: string[];
  outputs_dir: string;
}

export interface ActivityResult {
  tab: ActivityTab;
  by?: string;
  plots: string[];
  plots_dir: string;
  table: Record<string, unknown>[];
  estimates?: Record<string, unknown>[];
  updated: string;
  n_species?: number;
  csv: string;
  outputs_dir: string;
  site?: string | null;
  /** The "one picture per species" switch: how many pictures were saved, in which folder, and the species without one. */
  per_species?: { n: number; folder: string; skipped: string[] } | null;
}

export const activity = $state({
  status: 'idle' as 'idle' | 'loading' | 'running' | 'failed',
  running: '' as '' | ActivityTab,
  info: null as ActivityInfo | null,
  results: { daily: null, heatmap: null, richness: null } as Record<ActivityTab, ActivityResult | null>,
  selected: [] as string[],
  message: '',
  log: [] as string[],
  project: ''
});

async function allow(folder: string | null | undefined) {
  if (!folder) return;
  try { await invoke('allow_media_folder', { folder }); } catch (e) { activity.message = String(e); }
}

function logOf(events: JobEvent[]) {
  return events.filter((e) => e.type === 'log' || e.type === 'text').map((e) => String(e.text ?? ''));
}

/** What the step can offer for this project: the species of the cleaned detections, dates and sites. */
export async function loadActivity(project: string) {
  if (!project || activity.status === 'running') return;
  if (activity.project !== project) {
    // another project: forget the pictures and the selection of the last one
    activity.project = project;
    activity.results = { daily: null, heatmap: null, richness: null };
    activity.selected = [];
  }
  activity.status = 'loading';
  try {
    const events = await runJob({ job: 'activity_state', project });
    const info = events.find((e) => e.type === 'activity') as unknown as ActivityInfo | undefined;
    if (info) {
      activity.info = info;
      if (!activity.selected.length) activity.selected = [...(info.default_species ?? [])];
    }
    const finished = events.find((e) => e.type === 'finished');
    activity.status = finished?.status === 'ok' ? 'idle' : 'failed';
    activity.message = finished?.status === 'ok' ? '' : failureMessage(events, 'Could not read the detections.');
  } catch (e) {
    activity.status = 'failed';
    activity.message = String(e);
  }
}

/** Make the plots and tables of one tab, for the chosen species and options. */
export async function runActivity(project: string, tab: ActivityTab, options: Record<string, unknown>) {
  activity.status = 'running';
  activity.running = tab;
  activity.message = '';
  try {
    const events = await runJob({ job: 'activity_run', project, activity: { tab, species: activity.selected, ...options } });
    activity.log = logOf(events);
    const result = events.find((e) => e.type === 'activity_result') as unknown as ActivityResult | undefined;
    const finished = events.find((e) => e.type === 'finished');
    if (finished?.status === 'ok' && result) {
      await allow(result.plots_dir);
      activity.results[tab] = result;
      activity.status = 'idle';
    } else {
      activity.status = 'failed';
      activity.message = failureMessage(events, 'The plots could not be made.');
    }
  } catch (e) {
    activity.status = 'failed';
    activity.message = String(e);
  } finally {
    activity.running = '';
  }
}

/** A picture the window can show. */
export const plotUrl = (r: ActivityResult, file: string) => convertFileSrc(`${r.plots_dir}/${file}`);

/** pamline names a species "Genus species_Common name"; split it for display. */
export function speciesParts(label: unknown): { scientific: string; common: string } {
  const s = String(label ?? '');
  const i = s.indexOf('_');
  return i < 0 ? { scientific: '', common: s } : { scientific: s.slice(0, i), common: s.slice(i + 1) };
}
