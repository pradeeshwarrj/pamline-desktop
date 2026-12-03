/**
 * Choosing one species to review in the Validate step. Plain functions with no Svelte in them, so they
 * can be tested on their own (scripts/test-validate-species.ts).
 *
 * `samples` is the list of drawn clips (all rounds together); `answers` has an entry for every clip that
 * has been answered (a "not sure" counts as checked). A position (`pos`) is an index into `samples`.
 * The chosen species is its scientific name, or '' for all species.
 */

export interface SampleLike {
  sample_id: number;
  scientific_name: string;
  common_name: string;
}

export type AnswersLike = Record<number, unknown>;

export interface SpeciesEntry {
  scientific_name: string;
  common_name: string;
  /** clips drawn for the species, over all rounds */
  total: number;
  checked: number;
  /** clips still to check */
  open: number;
}

const collator = new Intl.Collator(undefined, { numeric: true, sensitivity: 'base' });

/** One entry per species, by common name (then scientific name). */
export function speciesList(samples: SampleLike[], answers: AnswersLike): SpeciesEntry[] {
  const by = new Map<string, SpeciesEntry>();
  for (const s of samples) {
    let e = by.get(s.scientific_name);
    if (!e) {
      e = { scientific_name: s.scientific_name, common_name: s.common_name || s.scientific_name, total: 0, checked: 0, open: 0 };
      by.set(s.scientific_name, e);
    }
    e.total += 1;
    if (answers[s.sample_id]) e.checked += 1;
    else e.open += 1;
  }
  return [...by.values()].sort(
    (a, b) => collator.compare(a.common_name, b.common_name) || collator.compare(a.scientific_name, b.scientific_name)
  );
}

/** The positions of the clips of a species, in draw order (all clips for ''). */
export function visibleIndices(samples: SampleLike[], species: string): number[] {
  const out: number[] = [];
  samples.forEach((s, i) => {
    if (!species || s.scientific_name === species) out.push(i);
  });
  return out;
}

/** The first clip among `indices` without an answer, or -1 when all are answered. */
export function firstOpen(indices: number[], samples: SampleLike[], answers: AnswersLike): number {
  return indices.find((i) => !answers[samples[i].sample_id]) ?? -1;
}

/** The next clip without an answer after `pos` among `indices`, wrapping round; `pos` itself when there is none. */
export function nextOpenIndex(indices: number[], pos: number, samples: SampleLike[], answers: AnswersLike): number {
  const open = indices.filter((i) => !answers[samples[i].sample_id]);
  return open.find((i) => i > pos) ?? open[0] ?? pos;
}

/** Move `delta` clips along `indices` from `pos`, stopping at either end. From a clip outside the list: the nearest end. */
export function stepIndex(indices: number[], pos: number, delta: number): number {
  if (!indices.length) return pos;
  const at = indices.indexOf(pos);
  if (at < 0) return delta >= 0 ? indices[0] : indices[indices.length - 1];
  return indices[Math.min(indices.length - 1, Math.max(0, at + delta))];
}

/** 1-based place of `pos` in `indices` (0 when it is not there). */
export function positionIn(indices: number[], pos: number): number {
  return indices.indexOf(pos) + 1;
}

/**
 * The next species after `current` in the list, wrapping round. By default only species with clips still to
 * check count; with none (or only `current`) left it is '' . From all species ('') it is the first one.
 */
export function nextSpecies(list: SpeciesEntry[], current: string, onlyOpen = true): string {
  const n = list.length;
  if (!n) return '';
  const at = list.findIndex((e) => e.scientific_name === current);
  for (let k = 1; k <= n; k++) {
    const e = list[(at + k + n) % n];
    if (e.scientific_name === current) continue;
    if (!onlyOpen || e.open > 0) return e.scientific_name;
  }
  return '';
}

/** The species before `current` in the list, wrapping round; from all species ('') it is the last one. */
export function previousSpecies(list: SpeciesEntry[], current: string): string {
  const n = list.length;
  if (!n) return '';
  const at = list.findIndex((e) => e.scientific_name === current);
  return list[at < 0 ? n - 1 : (at - 1 + n) % n].scientific_name;
}

/** Whether a remembered species is still one of the species in the list. */
export const isKnownSpecies = (list: SpeciesEntry[], species: string): boolean =>
  !species || list.some((e) => e.scientific_name === species);
