/** Words for the table menu: kept apart from table.ts so that file has no dependency on the text files. */
import { t } from '$lib/i18n';
import type { ColumnType, Filter, FilterOp } from '$lib/table';

/** The wording of a condition: numbers use symbols for equals and does-not-equal. */
export function opLabel(type: ColumnType, op: FilterOp): string {
  return type === 'number' && (op === 'eq' || op === 'neq') ? t(`table.opsNumber.${op}`) : t(`table.ops.${op}`);
}

/** "contains Psitt", "> 0.6", "is empty": a filter in words, without the column name. */
export function filterText(type: ColumnType, f: Filter): string {
  const cond = opLabel(type, f.op);
  return ['empty', 'nempty', 'yes', 'no'].includes(f.op) ? cond : `${cond} ${f.value}`;
}

/** How a sort reads in the summary line. */
export function orderLabel(type: ColumnType, dir: 'asc' | 'desc'): string {
  if (type === 'number') return t(dir === 'asc' ? 'table.orderLow' : 'table.orderHigh');
  if (type === 'boolean') return t(dir === 'asc' ? 'table.orderNoFirst' : 'table.orderYesFirst');
  return t(dir === 'asc' ? 'table.orderAsc' : 'table.orderDesc');
}
