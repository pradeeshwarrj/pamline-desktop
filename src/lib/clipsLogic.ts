/**
 * Pure logic for the Clips step (no imports, so Node can test it: scripts/test-clips.ts).
 */

/** One row of pam_label_clips()'s summary: clips per class and set ("train" or "test"). */
export interface ClipSummaryRow { class: string; set: string; n_clips: number }

export interface ClassClips { cls: string; train: number; test: number; total: number }

/** Clips per class with train and test side by side, the largest class first (ties by name). */
export function clipsByClass(rows: ClipSummaryRow[] | null | undefined): ClassClips[] {
  const by = new Map<string, ClassClips>();
  for (const r of rows ?? []) {
    if (!r || typeof r.class !== 'string') continue;
    const c = by.get(r.class) ?? { cls: r.class, train: 0, test: 0, total: 0 };
    const n = Number(r.n_clips) || 0;
    if (r.set === 'test') c.test += n; else c.train += n;
    c.total += n;
    by.set(r.class, c);
  }
  return [...by.values()].sort((a, b) => b.total - a.total || a.cls.localeCompare(b.cls));
}

/** Background classes as BirdNET-Analyzer names them (pamline's pam_birdnet_train_prepare() uses the same list). */
export const NOISE_CLASSES = ['noise', 'other', 'background', 'silence'];
export const isNoiseClass = (cls: string) => NOISE_CLASSES.includes(cls.trim().toLowerCase());

/** Classes (other than noise) with fewer training clips than `min` (pamline's check uses 20). */
export function smallClasses(classes: ClassClips[], min = 20): string[] {
  return classes.filter((c) => !isNoiseClass(c.cls) && c.train < min).map((c) => c.cls);
}

/** Totals for the plan's pills. */
export function clipTotals(classes: ClassClips[]): { train: number; test: number; classes: number; hasNoise: boolean } {
  return {
    train: classes.reduce((s, c) => s + c.train, 0),
    test: classes.reduce((s, c) => s + c.test, 0),
    classes: classes.length,
    hasNoise: classes.some((c) => isNoiseClass(c.cls))
  };
}

/** A share typed as a percent (0 to 90) as the fraction pamline takes; out of range or not a number gives null. */
export function percentToFraction(v: unknown): number | null {
  const n = typeof v === 'number' ? v : Number(String(v ?? '').trim());
  if (!Number.isFinite(n) || n < 0 || n > 90) return null;
  return Math.round(n * 100) / 10000;
}
