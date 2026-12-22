/**
 * Report step: pamline's HTML and Excel report of the run.
 * (PDF is not offered: pamline's PDF needs LaTeX, which the app does not bundle.)
 */
import { runJob, failureMessage } from './tauri';

export interface ReportFile {
  format: 'html' | 'excel';
  path: string;
  exists: boolean;
  updated: string | null;
  size_kb: number | null;
}

export interface ReportPreview {
  run_id: string;
  title: string;
  author: string;
  formats: string[] | string | null;
  reports_dir: string;
  pandoc: boolean;
  numbers: { effort_hours: number | null; sites: number | null; events: number; species: number };
  /** every section of pamline's report, in order: '' when it has data, otherwise what is missing */
  sections: Record<string, string>;
  /** the sections, species, rows and clips set in config.yml */
  chosen: string[];
  species: string[];
  top_n: number;
  clips: boolean;
  /** species the report can be limited to, most detected first */
  species_list: { scientific_name: string; common_name: string; events: number }[];
  top_species: { species: string; events: number; sites: number }[];
  /** the table of calibrated probabilities (Calibrate step), when it has been written */
  calibrated?: { exists: boolean; file: string; updated: string | null; size_kb: number | null };
  files: ReportFile[];
}

export interface ReportOptions { sections: string[]; species: string[]; top_n: number; clips: boolean }

export const report = $state({
  status: 'idle' as 'idle' | 'loading' | 'ready' | 'writing' | 'failed',
  preview: null as ReportPreview | null,
  message: '',
  made: [] as string[],
  missing: [] as string[],
  /** what was done with the calibrated probabilities: the formats that got them, and what could not */
  probabilities: null as { added: string[]; skipped: string[]; n_species?: number } | null,
  log: [] as string[]
});

const list = (x: unknown): string[] => (Array.isArray(x) ? x.map(String) : x ? [String(x)] : []);

export async function loadReportPreview(project: string) {
  if (!project) return;
  report.status = 'loading';
  try {
    const events = await runJob({ job: 'report_preview', project });
    const p = events.find((e) => e.type === 'report_preview');
    if (p) {
      report.preview = p as unknown as ReportPreview;
      report.status = 'ready';
    } else {
      report.status = 'failed';
      report.message = String(events.find((e) => e.type === 'finished')?.message ?? 'Could not read the project.');
    }
  } catch (e) {
    report.status = 'failed';
    report.message = String(e);
  }
}

export async function writeReport(project: string, formats: string[], probabilities: boolean, options: ReportOptions) {
  report.status = 'writing';
  report.message = '';
  report.made = [];
  report.missing = [];
  report.probabilities = null;
  try {
    const events = await runJob({ job: 'report', project, formats, probabilities, report: options });
    const done = events.find((e) => e.type === 'report_done');
    const finished = events.find((e) => e.type === 'finished');
    report.log = events.filter((e) => e.type === 'log' || e.type === 'text').map((e) => String(e.text ?? ''));
    if (done && report.preview) report.preview.files = done.files as ReportFile[];
    report.made = list(done?.made);
    report.missing = list(done?.missing);
    const pr = done?.probabilities as { added?: unknown; skipped?: unknown; n_species?: number } | null | undefined;
    report.probabilities = pr ? { added: list(pr.added), skipped: list(pr.skipped), n_species: pr.n_species } : null;
    report.status = 'ready';
    if (finished?.status !== 'ok') report.message = failureMessage(events, 'Writing the report failed.');
  } catch (e) {
    report.status = 'failed';
    report.message = String(e);
  }
}
