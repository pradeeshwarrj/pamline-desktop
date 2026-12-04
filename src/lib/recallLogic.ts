/**
 * The Recall step: annotating random recording segments. Plain functions with no Svelte in them, so they
 * can be tested on their own (scripts/test-recall.ts).
 *
 * pamline stores the species a person heard as BirdNET labels ("Scientific name_Common name") joined by ";"
 * in the columns `present` and `possible` of recall_annotations.csv. A segment has an answer once it was saved.
 * A position (`pos`) is an index into the list of segments, which the engine delivers in its fixed shuffled order.
 */

export interface SegmentLike {
  segment_id: number;
}

export interface AnswerLike {
  present: string;
  possible: string;
  other: string;
  none_audible: boolean;
}

/** The labels of a ";"-joined column, trimmed, without empty entries or repeats. */
export function splitLabels(text: string | null | undefined): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const part of (text ?? '').split(';')) {
    const label = part.trim();
    const key = label.toLowerCase();
    if (label && !seen.has(key)) {
      seen.add(key);
      out.push(label);
    }
  }
  return out;
}

/** The ";"-joined text pamline expects. A ";" inside a label would split it, so it is replaced by a comma. */
export function joinLabels(labels: string[]): string {
  return splitLabels(labels.map((l) => l.replaceAll(';', ',')).join(';')).join(';');
}

/** The list with `label` added at the end (nothing happens for an empty label or one that is there already). */
export function addLabel(labels: string[], label: string): string[] {
  const clean = label.replaceAll(';', ',').trim();
  if (!clean || labels.some((l) => l.toLowerCase() === clean.toLowerCase())) return labels;
  return [...labels, clean];
}

/** The list without `label`. */
export function removeLabel(labels: string[], label: string): string[] {
  return labels.filter((l) => l.toLowerCase() !== label.toLowerCase());
}

/** The common name of a BirdNET label "Scientific name_Common name" (the whole label when there is none). */
export function commonName(label: string): string {
  const i = label.indexOf('_');
  return i >= 0 ? label.slice(i + 1) : label;
}

/** The scientific name of a BirdNET label. */
export function scientificName(label: string): string {
  const i = label.indexOf('_');
  return i >= 0 ? label.slice(0, i) : label;
}

// ---- finding a species while typing ----

/** A name for matching: lower case, no accents, and everything that is not a letter or digit (hyphens, apostrophes, dots) as one space. */
export function normalizeName(text: string): string {
  // accents are taken off Latin letters only; composing again keeps marks that belong to other scripts (Japanese ド)
  return text.normalize('NFD').replace(/[̀-ͯ]/g, '').normalize('NFC').toLowerCase()
    .replace(/[^\p{L}\p{N}\p{M}]+/gu, ' ').trim();
}

export interface LabelIndexEntry {
  label: string;
  common: string;
  /** normalised common name, scientific name, and both together */
  nc: string;
  ns: string;
  hay: string;
}

/** Prepare a list of BirdNET labels for searching (done once per list, so each keystroke only filters). */
export function buildLabelIndex(labels: string[]): LabelIndexEntry[] {
  return labels.map((label) => {
    const common = commonName(label);
    const nc = normalizeName(common);
    const ns = normalizeName(scientificName(label));
    return { label, common, nc, ns, hay: `${nc} ${ns}` };
  });
}

export interface SearchOptions {
  /** the most suggestions to return (default 10) */
  limit?: number;
  /** labels not to suggest (the ones already chosen) */
  exclude?: string[];
}

/**
 * The labels that match what was typed, best first. Every word typed has to be found in the common or the
 * scientific name. Order: the whole name, then common names that start with the text, then scientific names
 * that start with it, then names where each typed word starts a word of the common name, then of either name,
 * then the rest; equal matches go by common name.
 */
export function searchIndex(index: LabelIndexEntry[], query: string, opts: SearchOptions = {}): string[] {
  const q = normalizeName(query);
  if (!q) return [];
  const tokens = q.split(' ');
  const skip = new Set((opts.exclude ?? []).map((l) => l.toLowerCase()));
  const found: { label: string; rank: number; common: string }[] = [];
  for (const e of index) {
    if (skip.has(e.label.toLowerCase())) continue;
    if (!tokens.every((tk) => e.hay.includes(tk))) continue;
    let rank = 5;
    if (e.nc === q || e.ns === q) rank = 0;
    else if (e.nc.startsWith(q)) rank = 1;           // people mostly type common names
    else if (e.ns.startsWith(q)) rank = 2;
    else {
      const startsAWord = (words: string[]) => tokens.every((tk) => words.some((w) => w.startsWith(tk)));
      if (startsAWord(e.nc.split(' '))) rank = 3;    // every typed word starts a word of the common name
      else if (startsAWord(e.hay.split(' '))) rank = 4;
    }
    found.push({ label: e.label, rank, common: e.common });
  }
  found.sort((a, b) => a.rank - b.rank || a.common.localeCompare(b.common));
  return found.slice(0, opts.limit ?? 10).map((f) => f.label);
}

/** Search a list of labels (builds the index each time; use buildLabelIndex and searchIndex for a long list). */
export function searchLabels(labels: string[], query: string, opts: SearchOptions = {}): string[] {
  return searchIndex(buildLabelIndex(labels), query, opts);
}

export interface TextPart {
  text: string;
  hit: boolean;
}

/** `text` cut into parts, those where a typed word matches marked, to show why a suggestion was offered. */
export function highlightParts(text: string, query: string): TextPart[] {
  const tokens = normalizeName(query).split(' ').filter(Boolean);
  if (!tokens.length || !text) return [{ text, hit: false }];
  // one normalised character for each original character, so the positions line up
  const flat = Array.from(text).map((c) => {
    const n = c.normalize('NFD').replace(/[̀-ͯ]/g, '').normalize('NFC').toLowerCase();
    return /[\p{L}\p{N}\p{M}]/u.test(n[0] ?? '') ? n[0] : ' ';
  }).join('');
  const marked = new Array(flat.length).fill(false);
  for (const tk of tokens) {
    for (let at = flat.indexOf(tk); at >= 0; at = flat.indexOf(tk, at + 1)) {
      for (let i = at; i < at + tk.length; i++) marked[i] = true;
    }
  }
  const chars = Array.from(text);
  const parts: TextPart[] = [];
  for (let i = 0; i < chars.length; i++) {
    const last = parts[parts.length - 1];
    if (last && last.hit === marked[i]) last.text += chars[i];
    else parts.push({ text: chars[i], hit: marked[i] });
  }
  return parts;
}

export type SaveProblem = 'empty' | 'conflict' | null;

/**
 * Whether an answer can be saved, by pamline's own rules: it needs a species, an "other" sound or "nothing audible",
 * and "nothing audible" cannot go with a species ("possibly heard" species do not count against it).
 */
export function saveProblem(present: string[], other: string, none: boolean): SaveProblem {
  if (none && present.length) return 'conflict';
  if (!present.length && !none && !other.trim()) return 'empty';
  return null;
}

const answered = (answers: Record<number, unknown>, s: SegmentLike) => Boolean(answers[s.segment_id]);

/** The first segment without an answer, or -1 when all are answered. */
export function firstOpenSegment(segments: SegmentLike[], answers: Record<number, unknown>): number {
  return segments.findIndex((s) => !answered(answers, s));
}

/** The next segment without an answer after `pos` (wrapping round); `pos` itself when none is left. */
export function nextOpenSegment(segments: SegmentLike[], pos: number, answers: Record<number, unknown>): number {
  const n = segments.length;
  for (let k = 1; k <= n; k++) {
    const i = (pos + k) % n;
    if (!answered(answers, segments[i])) return i;
  }
  return pos;
}

/** The previous (-1) or next (+1) segment; it stops at either end. */
export function stepSegment(segments: SegmentLike[], pos: number, delta: number): number {
  if (!segments.length) return 0;
  return Math.max(0, Math.min(segments.length - 1, pos + delta));
}

export interface Tally {
  segments: number;
  annotated: number;
  withSpecies: number;
  nothing: number;
  otherOnly: number;
}

/** How many segments are annotated, and what they hold. */
export function tally(segments: SegmentLike[], answers: Record<number, AnswerLike | undefined>): Tally {
  const t: Tally = { segments: segments.length, annotated: 0, withSpecies: 0, nothing: 0, otherOnly: 0 };
  for (const s of segments) {
    const a = answers[s.segment_id];
    if (!a) continue;
    t.annotated += 1;
    if (splitLabels(a.present).length) t.withSpecies += 1;
    else if (a.none_audible) t.nothing += 1;
    else if (a.other.trim()) t.otherOnly += 1;
  }
  return t;
}
