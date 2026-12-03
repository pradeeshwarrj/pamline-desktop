/**
 * Sorting and filtering for the app's tables (see DataTable.svelte). Plain functions with no
 * Svelte in them, so they can be tested on their own (scripts/test-table.ts).
 *
 * Rules: an empty value (null, undefined, "", NaN) always goes last when sorting, in both
 * directions. Text sorts in natural order without caring about case ("G2" before "G10").
 * Equal values keep their original order. One filter per column; columns combine (all must match).
 */

export type ColumnType = 'text' | 'number' | 'boolean';

export type FilterOp =
  | 'contains' | 'ncontains' | 'eq' | 'neq' | 'starts' | 'ends'
  | 'gt' | 'gte' | 'lt' | 'lte'
  | 'empty' | 'nempty'
  | 'yes' | 'no';

export interface Filter {
  op: FilterOp;
  /** what the user typed (not used by the conditions that need no value) */
  value: string;
}

export interface Sort {
  key: string;
  dir: 'asc' | 'desc';
}

/** One column of a DataTable. Only `key` and `label` are needed; the rest tune how it behaves. */
export interface Column<T> {
  key: string;
  label: string;
  /** text, number or boolean; guessed from the values when left out */
  type?: ColumnType;
  /** what sorting and number filters use (default: row[key]); e.g. the threshold of a cell that also shows an interval */
  value?: (row: T) => unknown;
  /** what text filters search (default: the value as text); e.g. common and scientific name together */
  searchText?: (row: T) => string;
  /** "end" right-aligns the column (the look of numbers) */
  align?: 'end';
  /** shrink the column to its content */
  fit?: boolean;
  /** keep each cell on one line */
  nowrap?: boolean;
  /** a CSS width for the column, such as "40%" */
  width?: string;
  /** hide the column when the table is narrower than this many pixels */
  hideBelow?: number;
  /** false: no menu in this column's header (and no sorting or filtering) */
  menu?: boolean;
}

/** Columns for a table whose columns come from the data: one per key. */
export function columnsFromKeys<T>(
  keys: string[],
  label: (key: string) => string,
  isNumber: (key: string) => boolean = () => false
): Column<T>[] {
  return keys.map((key) => (isNumber(key)
    ? { key, label: label(key), type: 'number' as const, align: 'end' as const }
    : { key, label: label(key) }));
}

/** The conditions a column of each type offers, in menu order. */
export const OPS: Record<ColumnType, FilterOp[]> = {
  text: ['contains', 'ncontains', 'eq', 'neq', 'starts', 'ends', 'empty', 'nempty'],
  number: ['eq', 'neq', 'gt', 'gte', 'lt', 'lte', 'empty', 'nempty'],
  boolean: ['yes', 'no']
};

/** Whether a condition needs the user to type a value. */
export const needsValue = (op: FilterOp): boolean => !['empty', 'nempty', 'yes', 'no'].includes(op);

/** null, undefined, "", whitespace only and NaN count as empty. */
export function isEmpty(v: unknown): boolean {
  if (v === null || v === undefined) return true;
  if (typeof v === 'number') return Number.isNaN(v);
  if (typeof v === 'string') return v.trim() === '';
  return false;
}

/** Guess a column's type from its values: all numbers (or none but numbers), all booleans, else text. */
export function guessType(values: unknown[]): ColumnType {
  const seen = values.filter((v) => !isEmpty(v));
  if (seen.length && seen.every((v) => typeof v === 'boolean')) return 'boolean';
  if (seen.length && seen.every((v) => typeof v === 'number')) return 'number';
  return 'text';
}

const collator = new Intl.Collator(undefined, { numeric: true, sensitivity: 'base' });

/** Compare two non-empty values of a type, for ascending order. */
export function compareValues(a: unknown, b: unknown, type: ColumnType): number {
  if (type === 'number') return Number(a) - Number(b);
  if (type === 'boolean') return Number(Boolean(a)) - Number(Boolean(b));
  return collator.compare(String(a), String(b));
}

/** A sorted copy of `rows` (stable; empty values last whichever the direction). */
export function sortRows<T>(rows: T[], get: (row: T) => unknown, type: ColumnType, dir: 'asc' | 'desc'): T[] {
  const sign = dir === 'asc' ? 1 : -1;
  return rows
    .map((row, index) => ({ row, index, value: get(row) }))
    .sort((x, y) => {
      const ex = isEmpty(x.value);
      const ey = isEmpty(y.value);
      if (ex || ey) return ex && ey ? x.index - y.index : ex ? 1 : -1;
      const c = compareValues(x.value, y.value, type) * sign;
      return c || x.index - y.index;
    })
    .map((p) => p.row);
}

/**
 * What is wrong with a filter, or null when it can be applied:
 * "value" (a condition that needs a value has none) or "number" (the value is not a number).
 */
export function filterProblem(type: ColumnType, f: Filter): 'value' | 'number' | null {
  if (!needsValue(f.op)) return null;
  if (f.value.trim() === '') return 'value';
  if (type === 'number' && !Number.isFinite(Number(f.value.trim().replace(',', '.')))) return 'number';
  return null;
}

/**
 * Whether a cell passes a filter. `value` is what the column sorts by (numbers for number
 * columns); for text columns pass the text to search (the caller may pass more than the visible
 * label, such as common and scientific name together). Text conditions ignore case.
 */
export function matchesFilter(value: unknown, type: ColumnType, f: Filter): boolean {
  switch (f.op) {
    case 'empty': return isEmpty(value);
    case 'nempty': return !isEmpty(value);
    case 'yes': return value === true;
    case 'no': return value === false;
  }
  if (type === 'number') {
    if (isEmpty(value)) return false;
    const x = Number(value);
    const y = Number(f.value.trim().replace(',', '.'));
    switch (f.op) {
      case 'eq': return x === y;
      case 'neq': return x !== y;
      case 'gt': return x > y;
      case 'gte': return x >= y;
      case 'lt': return x < y;
      case 'lte': return x <= y;
      default: return true;
    }
  }
  const text = isEmpty(value) ? '' : String(value).toLowerCase();
  const q = f.value.trim().toLowerCase();
  switch (f.op) {
    case 'contains': return text.includes(q);
    case 'ncontains': return !text.includes(q);
    case 'eq': return text === q;
    case 'neq': return text !== q;
    case 'starts': return text.startsWith(q);
    case 'ends': return text.endsWith(q);
    default: return true;
  }
}

/** Rows that pass every filter (a filter that cannot be applied is ignored). */
export function applyFilters<T>(
  rows: T[],
  filters: Record<string, Filter>,
  columns: { key: string; type: ColumnType; filterValue: (row: T) => unknown }[]
): T[] {
  const active = columns.filter((c) => filters[c.key] && !filterProblem(c.type, filters[c.key]));
  if (!active.length) return rows;
  return rows.filter((row) => active.every((c) => matchesFilter(c.filterValue(row), c.type, filters[c.key])));
}
