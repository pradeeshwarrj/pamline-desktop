/** Which workflow the sidebar shows: A (detection), B (soundscape indices) or C (training). Remembered between launches. */
import type { Workflow } from '$lib/config/stages';

const STORAGE_KEY = 'pamline-workflow';

function initial(): Workflow {
  try {
    const v = localStorage.getItem(STORAGE_KEY);
    return v === 'B' || v === 'C' ? v : 'A';
  } catch {
    return 'A'; // storage unavailable
  }
}

export const workflow = $state<{ current: Workflow }>({ current: initial() });

export function setWorkflow(w: Workflow): void {
  workflow.current = w;
  try {
    localStorage.setItem(STORAGE_KEY, w);
  } catch {
    /* not saved; still switches for this session */
  }
}
