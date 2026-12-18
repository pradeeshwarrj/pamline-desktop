/**
 * Leftover BirdNET workers: an interrupted run or a crash can leave the Python workers of BirdNET running in the
 * background (each holds about 260 MB). pamline finds the ones whose parent process is gone, and only those, so
 * the workers of a run that is still going are never touched. First look, then stop.
 */
import { runJob } from './tauri';

export interface Orphan { pid: number; name: string; parent_pid: number | null; killed: boolean }

export const workers = $state({
  status: 'idle' as 'idle' | 'checking' | 'stopping',
  orphans: null as Orphan[] | null,   // null: not looked yet
  stoppedAny: false,
  message: ''
});

async function ask(project: string, kill: boolean) {
  workers.status = kill ? 'stopping' : 'checking';
  workers.message = '';
  try {
    const events = await runJob({ job: 'birdnet_workers', project, kill });
    const found = events.find((e) => e.type === 'orphans');
    const done = events.find((e) => e.type === 'finished');
    if (found) {
      workers.orphans = (Array.isArray(found.rows) ? found.rows : []) as Orphan[];
      workers.stoppedAny = kill && Number(found.n_killed ?? 0) > 0;
      // after stopping, the list shows what is still there (nothing, when all were stopped)
      if (kill) workers.orphans = workers.orphans.filter((o) => !o.killed);
    } else {
      workers.message = String(done?.message ?? 'Could not look for leftover workers.');
    }
  } catch (e) {
    workers.message = String(e);
  } finally {
    workers.status = 'idle';
  }
}

export const lookForWorkers = (project: string) => ask(project, false);
export const stopWorkers = (project: string) => ask(project, true);
