/**
 * Export step: results as a pamDP data package or as Darwin Core (pamline's pam_export_pamdp and
 * pam_export_darwincore). The people behind the dataset are kept in the project (metadata/contributors.csv).
 */
import { runJob, failureMessage, type JobEvent } from './tauri';
import { applyInspect } from './project.svelte';

export type ExportFormat = 'pamdp' | 'darwincore';

export interface Person {
  title: string;
  email: string;
  organization: string;
  path: string;
}

export interface ExportFile {
  file: string;
  size_kb: number;
  updated: string;
}

export interface ExportInfo {
  ready: boolean;
  has_master: boolean;
  has_clean: boolean;
  n_events: number | null;
  n_species: number | null;
  defaults: { license: string | null; file_public: boolean; media_url: string | null; title: string | null };
  people: Record<string, string | null>[];
  dirs: Record<ExportFormat, string>;
  existing: Record<ExportFormat, ExportFile[]>;
  /** the table of calibrated probabilities (Calibrate step), when it has been written */
  calibrated?: { exists: boolean; file: string; updated: string | null; size_kb: number | null };
}

export interface ExportResult {
  format: ExportFormat;
  archive?: boolean;
  out_dir: string;
  files: ExportFile[];
  rows: Record<string, number>;
  valid?: boolean | null;
  problems?: string[];
  zip?: string | null;
  zip_error?: string | null;
  /** the calibrated probabilities, copied next to the export when asked for */
  probabilities_file?: string | null;
  updated: string;
}

export const exportState = $state({
  status: 'idle' as 'idle' | 'loading' | 'running' | 'saving' | 'failed',
  running: '' as '' | ExportFormat,
  info: null as ExportInfo | null,
  results: { pamdp: null, darwincore: null } as Record<ExportFormat, ExportResult | null>,
  people: [] as Person[],
  message: '',
  saved: false,
  project: ''
});

const text = (v: unknown) => (v == null ? '' : String(v));
export const blankPerson = (): Person => ({ title: '', email: '', organization: '', path: '' });

/** What can be exported, the settings' defaults, the people list and what an earlier export left. */
export async function loadExport(project: string) {
  if (!project || exportState.status === 'running') return;
  const fresh = exportState.project !== project;
  if (fresh) {
    exportState.project = project;
    exportState.results = { pamdp: null, darwincore: null };
    exportState.people = [];
  }
  exportState.status = 'loading';
  try {
    const events = await runJob({ job: 'export_state', project });
    const info = events.find((e) => e.type === 'export') as unknown as ExportInfo | undefined;
    if (info) {
      exportState.info = info;
      if (fresh || !exportState.people.length) {
        exportState.people = (info.people ?? []).map((p) => ({
          title: text(p.title), email: text(p.email), organization: text(p.organization), path: text(p.path)
        }));
      }
    }
    const finished = events.find((e) => e.type === 'finished');
    exportState.status = finished?.status === 'ok' ? 'idle' : 'failed';
    exportState.message = finished?.status === 'ok' ? '' : failureMessage(events, 'Could not read the project.');
  } catch (e) {
    exportState.status = 'failed';
    exportState.message = String(e);
  }
}

/** Write one export. `options` are the screen's choices; the people list is added here. */
export async function runExport(project: string, format: ExportFormat, options: Record<string, unknown>) {
  exportState.status = 'running';
  exportState.running = format;
  exportState.message = '';
  try {
    const people = exportState.people.filter((p) => p.title.trim());
    const events: JobEvent[] = await runJob({ job: 'export_run', project, export: { format, ...options, contributors: people } });
    const result = events.find((e) => e.type === 'export_result') as unknown as ExportResult | undefined;
    const finished = events.find((e) => e.type === 'finished');
    if (finished?.status === 'ok' && result) {
      exportState.results[format] = result;
      exportState.status = 'idle';
    } else {
      exportState.status = 'failed';
      exportState.message = failureMessage(events, 'The export failed.');
    }
  } catch (e) {
    exportState.status = 'failed';
    exportState.message = String(e);
  } finally {
    exportState.running = '';
  }
}

/** Save the dataset defaults (license, public audio, audio address, title) in the project's settings file. */
export async function saveExportSettings(project: string, values: { license: string; file_public: boolean; media_url: string; title: string }) {
  exportState.status = 'saving';
  exportState.message = '';
  exportState.saved = false;
  const blank = (s: string) => (s.trim() ? s.trim() : null);
  const changes = [
    { section: 'export', key: 'license', value: blank(values.license) },
    { section: 'export', key: 'file_public', value: values.file_public },
    { section: 'export', key: 'media_url', value: blank(values.media_url) },
    { section: 'export', key: 'title', value: blank(values.title) }
  ];
  try {
    const events = await runJob({ job: 'config_save', project, changes });
    const finished = events.find((e) => e.type === 'finished');
    if (finished?.status === 'ok') {
      applyInspect(events);
      exportState.saved = true;
      exportState.status = 'idle';
    } else {
      exportState.status = 'failed';
      exportState.message = failureMessage(events, 'The settings could not be saved.');
    }
  } catch (e) {
    exportState.status = 'failed';
    exportState.message = String(e);
  }
}
