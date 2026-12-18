/** Pure pieces of the speed test (see backend/benchmark.svelte.ts). */

/** "benchmark: 4 worker(s), 8 files" is what pamline logs when a run starts. */
export const stepOfLog = (text: string): boolean => /^benchmark:\s+\d+\s+worker/i.test(text.trim());

/** A rough upper bound of the minutes the test takes: about a minute per 60-minute file on one worker, shared among the workers, plus 30 s to start each run. */
export const estimateMinutes = (workers: number[], nFiles: number, minutesPerFile = 1): number =>
  workers.reduce((sum, w) => sum + (nFiles * minutesPerFile) / Math.max(1, w) + 0.5, 0);

/** The worker counts offered: a few below the default (half the physical cores, at most 12), and the default; never more than the logical cores. */
export function workerChoices(defaultWorkers: number, logical: number): number[] {
  const d = Math.max(1, Math.floor(defaultWorkers));
  const cap = Math.min(d, 12, Math.max(1, Math.floor(logical) || d));
  return [...new Set([1, 2, 4, 8, Math.floor(d / 2), d])].filter((n) => n >= 1 && n <= cap).sort((a, b) => a - b);
}
