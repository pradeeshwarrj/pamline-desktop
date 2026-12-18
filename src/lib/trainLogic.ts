/**
 * Train step logic without the app around it (tested by scripts/test-train.ts).
 */

export type ParamValue = number | string | boolean | null;

/** Only the options the user filled in; the Analyzer uses its own defaults for the rest. A switch that is off is left out. */
export function filledParams(params: Record<string, ParamValue>): Record<string, ParamValue> {
  const out: Record<string, ParamValue> = {};
  for (const [k, v] of Object.entries(params)) {
    if (v === null || v === undefined || v === '' || v === false) continue;
    if (typeof v === 'number' && !Number.isFinite(v)) continue;
    out[k] = v;
  }
  return out;
}

/** Problems with the filled-in numbers: names of options that are not a (whole) number or are negative. */
export function badParams(params: Record<string, ParamValue>, whole: Set<string>): string[] {
  const bad: string[] = [];
  for (const [k, v] of Object.entries(filledParams(params))) {
    if (typeof v !== 'number') continue;
    if (v < 0 || (whole.has(k) && !Number.isInteger(v))) bad.push(k);
  }
  return bad;
}

/** Same file, whatever the slashes or letter case (Windows). */
export const samePath = (a: string | null | undefined, b: string | null | undefined) =>
  !!a && !!b && a.replace(/\\/g, '/').replace(/\/+$/, '').toLowerCase() === b.replace(/\\/g, '/').replace(/\/+$/, '').toLowerCase();

/** A safe model name: letters, numbers, - _ and . (the bridge checks the same rule). */
export const validModelName = (name: string) => /^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$/.test(name.trim());

/** How many times the same classifier is trained ("Runs"): a whole number from 1 to 10. */
export const clampRepeat = (v: unknown): number => {
  const n = Math.floor(Number(v));
  return Number.isFinite(n) ? Math.min(10, Math.max(1, n)) : 1;
};

/** The names of the models of a repeated training: the name itself for one run, else <name>_run01, <name>_run02, ... (as pamline names them). */
export const repeatNames = (name: string, n: number): string[] =>
  n <= 1 ? [name] : Array.from({ length: n }, (_, i) => `${name}_run${String(i + 1).padStart(2, '0')}`);

/** A model name is short enough to add _run01 to it (the model name limit is 64 characters). */
export const repeatNameFits = (name: string, n: number): boolean => repeatNames(name.trim(), n).every((x) => x.length <= 64);

/** The best run of a repeated training: the finished run with the highest AUPRC (the first of equals), or null. */
export function bestRun<T extends { status: string; auprc: number | null }>(rows: T[]): T | null {
  let best: T | null = null;
  for (const r of rows) {
    if (r.status !== 'ok' || r.auprc === null || !Number.isFinite(r.auprc)) continue;
    if (best === null || (best.auprc as number) < r.auprc) best = r;
  }
  return best;
}

/** "0.912 ± 0.008", or "–" when there is no mean; the spread is left out for a single run. */
export function meanSd(mean: number | null, sd: number | null, digits = 3): string {
  if (mean === null || Number.isNaN(mean)) return '–';
  const m = mean.toFixed(digits);
  return sd === null || Number.isNaN(sd) ? m : `${m} ± ${sd.toFixed(digits)}`;
}

/** Folder and file name of a model's output prefix (…/models/M1/M1 -> dir …/models/M1, name M1). */
export function splitOutput(output: string): { dir: string; name: string } {
  const path = output.replace(/\\/g, '/');
  const cut = path.lastIndexOf('/');
  return { dir: path.slice(0, cut), name: path.slice(cut + 1) };
}

/**
 * SVG polyline points for one series of a chart `w` x `h`: epochs along x (1..n), values along y
 * from `lo` to `hi`. Missing values break nothing: they are skipped.
 */
export function linePoints(values: (number | null)[], w: number, h: number, lo: number, hi: number): string {
  const n = values.length;
  if (!n) return '';
  const span = hi - lo || 1;
  const pts: string[] = [];
  values.forEach((v, i) => {
    if (v === null || !Number.isFinite(v)) return;
    const x = n === 1 ? w / 2 : (i / (n - 1)) * w;
    const y = h - ((Math.min(hi, Math.max(lo, v)) - lo) / span) * h;
    pts.push(`${x.toFixed(1)},${y.toFixed(1)}`);
  });
  return pts.join(' ');
}

/** The y range of loss values (0 to the largest, at least 0.1), for the loss chart. */
export function lossRange(values: (number | null)[]): [number, number] {
  const ok = values.filter((v): v is number => v !== null && Number.isFinite(v));
  return [0, Math.max(0.1, ...ok)];
}

/** A score as text with three decimals, or a dash. */
export const score = (v: number | null | undefined) => (v === null || v === undefined || !Number.isFinite(v) ? '–' : v.toFixed(3));

/** One class row of a test evaluation, as the Analyzer writes it (see train.svelte.ts EvalRow). */
export interface EvalScores {
  precision_opt: number | null; recall_opt: number | null; f1_opt: number | null;
  precision_default: number | null; recall_default: number | null; f1_default: number | null;
  threshold: number | null;
}

/**
 * Precision, recall and F1 at the chosen threshold: 'opt' is each class's own threshold
 * that gives the best F1, 'default' is the Analyzer's 0.5 (as the R training app offers).
 */
export function atThreshold(row: EvalScores, which: 'opt' | 'default') {
  return which === 'opt'
    ? { precision: row.precision_opt, recall: row.recall_opt, f1: row.f1_opt, threshold: row.threshold }
    : { precision: row.precision_default, recall: row.recall_default, f1: row.f1_default, threshold: 0.5 };
}

/** A count (true positives and so on) as text, or a dash. */
export const count = (v: number | null | undefined) => (v === null || v === undefined || !Number.isFinite(v) ? '–' : String(Math.round(v)));

export interface RunScores { name: string; output: string; finished: string | null; best_auprc: number | null; best_auroc: number | null }

/** Runs for the comparison plot: those with a validation score, oldest first (as pamline's plot). */
export function runsForPlot<T extends RunScores>(rows: T[]): T[] {
  return rows
    .filter((r) => (r.best_auprc !== null && Number.isFinite(r.best_auprc)) || (r.best_auroc !== null && Number.isFinite(r.best_auroc)))
    .slice()
    .sort((a, b) => (a.finished ?? '').localeCompare(b.finished ?? ''));
}

/** A score (0 to 1) as a percentage of the plot width, kept inside the plot. */
export const scoreX = (v: number) => Math.min(100, Math.max(0, v * 100));
