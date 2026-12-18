/**
 * The speed test (pamline's pam_birdnet_benchmark): the same few recordings are detected with several worker
 * counts and the files per hour of each are compared. Built on the shared long-job runner, so it can be stopped.
 * The test works on a copy of the detection run that is deleted afterwards; the project's own runs are not touched.
 */
import { createLongJob, isActive } from './longjob.svelte';
import type { JobEvent } from './tauri';
import { stepOfLog, estimateMinutes, workerChoices } from '../benchLogic';

export interface BenchRow {
  workers: number;
  n_done: number;
  n_failed: number;
  elapsed_s: number | null;
  files_per_hour: number | null;
  speedup: number | null;
  efficiency: number | null;
  est_hours_full: number | null;
}

export const bench = $state({
  /** the run the test is on now (1 based) and how many there will be */
  step: 0,
  steps: 0,
  rows: [] as BenchRow[],
  best: null as number | null,
  nFiles: 0
});

export { stepOfLog, estimateMinutes, workerChoices };

function onEvent(e: JobEvent) {
  if (e.type === 'log' && stepOfLog(String(e.text ?? ''))) bench.step += 1;
  else if (e.type === 'benchmark') {
    bench.rows = (Array.isArray(e.rows) ? e.rows : []) as BenchRow[];
    bench.best = typeof e.best === 'number' ? e.best : null;
    bench.nFiles = Number(e.n_files ?? 0);
  }
}

const job = createLongJob(onEvent);
export const benchJob = job.state;
export const stopBench = job.stop;
export const benchActive = () => isActive(job.state.status);

export function startBench(project: string, workers: number[], nFiles: number) {
  bench.step = 0;
  bench.steps = workers.length;
  bench.rows = [];
  bench.best = null;
  bench.nFiles = nFiles;
  return job.start({ job: 'benchmark', project, bench: { workers, n_files: nFiles } });
}
