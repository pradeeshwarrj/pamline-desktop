/**
 * Scan step: read every recording's header, check quality and match the
 * deployment sheet (pamline Stage 1).
 */
import { runJob, failureMessage } from './tauri';

export interface ScanSummary {
  available: boolean;
  updated?: string;
  /** the scan was made for another recordings folder (the project was moved) */
  stale?: boolean;
  audio_folder: string;
  metadata_folder?: string;
  n_files?: number;
  n_grids?: number;
  total_hours?: number;
  n_qc_pass?: number;
  issues?: Record<'invalid_name' | 'unreadable' | 'truncated' | 'short' | 'duplicate' | 'gaps' | 'outside_deployment', number>;
  per_grid?: Record<string, unknown>[];
  deployment_issues?: Record<string, unknown>[];
}

export const scan = $state({
  status: 'idle' as 'idle' | 'loading' | 'scanning' | 'ready' | 'failed',
  summary: null as ScanSummary | null,
  message: '',
  log: [] as string[]
});

async function run(project: string, job: 'scan' | 'scan_results', force = false) {
  const events = await runJob({ job, project, force });
  const summary = events.find((e) => e.type === 'scan');
  const finished = events.find((e) => e.type === 'finished');
  scan.log = events.filter((e) => e.type === 'log' || e.type === 'text').map((e) => String(e.text ?? ''));
  if (summary) scan.summary = summary as unknown as ScanSummary;
  scan.status = finished?.status === 'ok' ? 'ready' : 'failed';
  scan.message = finished?.status === 'ok' ? '' : failureMessage(events, 'Scanning failed.');
}

export async function loadScan(project: string) {
  if (!project) return;
  scan.status = 'loading';
  try { await run(project, 'scan_results'); } catch (e) { scan.status = 'failed'; scan.message = String(e); }
}

export async function runScan(project: string, force: boolean) {
  scan.status = 'scanning';
  scan.message = '';
  try { await run(project, 'scan', force); } catch (e) { scan.status = 'failed'; scan.message = String(e); }
}

export interface DeploymentIssue {
  severity: 'ERROR' | 'WARN' | 'INFO';
  check: string;
  column: string;
  rows: string;
  found: string;
  expected: string;
  fix: string;
}

export interface DeploymentCheck {
  ok: boolean;
  n_error: number;
  n_warn: number;
  n_info: number;
  issues: DeploymentIssue[];
  suggested_pattern?: string | null;
  suggested_columns?: string[] | null;
  fixed?: string[] | null;
}

export const depcheck = $state({
  status: 'idle' as 'idle' | 'checking' | 'ready' | 'failed',
  result: null as DeploymentCheck | null,
  message: ''
});

/** Check the deployment sheet (pamline 1.0.0). With fix, also writes <sheet>_fixed.csv. */
export async function checkDeployments(project: string, fix = false) {
  if (!project) return;
  depcheck.status = 'checking';
  depcheck.message = '';
  try {
    const events = await runJob({ job: 'check_deployments', project, fix });
    const rep = events.find((e) => e.type === 'deployment_check');
    const finished = events.find((e) => e.type === 'finished');
    if (rep) depcheck.result = rep as unknown as DeploymentCheck;
    const ok = finished?.status === 'ok';
    depcheck.status = ok ? 'ready' : 'failed';
    depcheck.message = ok ? '' : failureMessage(events, 'The deployment sheet could not be checked.');
  } catch (e) {
    depcheck.status = 'failed';
    depcheck.message = String(e);
  }
}
