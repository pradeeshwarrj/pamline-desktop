// Tests for the table logic. Run from the project folder (Node 22.18 or newer runs TypeScript directly):
//   node scripts/test-table.ts
import assert from 'node:assert/strict';
import {
  OPS, applyFilters, compareValues, filterProblem, guessType, isEmpty, matchesFilter, needsValue, sortRows
} from '../src/lib/table.ts';

let n = 0;
const ok = (name: string, fn: () => void) => {
  fn();
  n += 1;
  console.log('ok  ', name);
};

ok('empty values', () => {
  for (const v of [null, undefined, '', '   ', NaN]) assert.equal(isEmpty(v), true);
  for (const v of [0, '0', 'a', false, -1]) assert.equal(isEmpty(v), false);
});

ok('the type is guessed from the values', () => {
  assert.equal(guessType([1, 2.5, null]), 'number');
  assert.equal(guessType([true, false, null]), 'boolean');
  assert.equal(guessType(['a', 1]), 'text');
  assert.equal(guessType([null, '']), 'text');
});

ok('numbers sort as numbers, not as text', () => {
  const rows = [{ v: 10 }, { v: 9 }, { v: 100 }, { v: 1 }];
  assert.deepEqual(sortRows(rows, (r) => r.v, 'number', 'asc').map((r) => r.v), [1, 9, 10, 100]);
  assert.deepEqual(sortRows(rows, (r) => r.v, 'number', 'desc').map((r) => r.v), [100, 10, 9, 1]);
});

ok('text sorts in natural order without caring about case', () => {
  const rows = ['G10', 'g2', 'G1', 'B', 'a'].map((v) => ({ v }));
  assert.deepEqual(sortRows(rows, (r) => r.v, 'text', 'asc').map((r) => r.v), ['a', 'B', 'G1', 'g2', 'G10']);
  assert.deepEqual(sortRows(rows, (r) => r.v, 'text', 'desc').map((r) => r.v), ['G10', 'g2', 'G1', 'B', 'a']);
});

ok('yes/no sorts false then true', () => {
  const rows = [{ v: true }, { v: false }, { v: true }];
  assert.deepEqual(sortRows(rows, (r) => r.v, 'boolean', 'asc').map((r) => r.v), [false, true, true]);
});

ok('empty values go last in both directions', () => {
  const rows = [{ v: 2 }, { v: null }, { v: 1 }, { v: NaN }, { v: 3 }];
  const asc = sortRows(rows, (r) => r.v, 'number', 'asc').map((r) => r.v);
  const desc = sortRows(rows, (r) => r.v, 'number', 'desc').map((r) => r.v);
  assert.deepEqual(asc.slice(0, 3), [1, 2, 3]);
  assert.deepEqual(desc.slice(0, 3), [3, 2, 1]);
  assert.equal(isEmpty(asc[3]) && isEmpty(asc[4]), true);
  assert.equal(isEmpty(desc[3]) && isEmpty(desc[4]), true);
});

ok('equal values keep their order (stable), and the input is not changed', () => {
  const rows = [{ k: 'a', v: 1 }, { k: 'b', v: 1 }, { k: 'c', v: 0 }, { k: 'd', v: 1 }];
  const copy = rows.map((r) => ({ ...r }));
  assert.deepEqual(sortRows(rows, (r) => r.v, 'number', 'asc').map((r) => r.k), ['c', 'a', 'b', 'd']);
  assert.deepEqual(sortRows(rows, (r) => r.v, 'number', 'desc').map((r) => r.k), ['a', 'b', 'd', 'c']);
  assert.deepEqual(rows, copy);
});

ok('every condition offered is handled, and the lists are what the menu shows', () => {
  assert.deepEqual(OPS.text, ['contains', 'ncontains', 'eq', 'neq', 'starts', 'ends', 'empty', 'nempty']);
  assert.deepEqual(OPS.number, ['eq', 'neq', 'gt', 'gte', 'lt', 'lte', 'empty', 'nempty']);
  assert.deepEqual(OPS.boolean, ['yes', 'no']);
  assert.equal(needsValue('contains') && needsValue('gt'), true);
  assert.equal(needsValue('empty') || needsValue('nempty') || needsValue('yes') || needsValue('no'), false);
});

ok('text conditions ignore case and trim the typed value', () => {
  const f = (op: any, value = '') => ({ op, value });
  assert.equal(matchesFilter('Psittacula columboides', 'text', f('contains', ' PSITT ')), true);
  assert.equal(matchesFilter('Psittacula columboides', 'text', f('ncontains', 'zzz')), true);
  assert.equal(matchesFilter('Psittacula columboides', 'text', f('ncontains', 'psitt')), false);
  assert.equal(matchesFilter('Common Myna', 'text', f('eq', 'common myna')), true);
  assert.equal(matchesFilter('Common Myna', 'text', f('eq', 'common')), false);
  assert.equal(matchesFilter('Common Myna', 'text', f('neq', 'common')), true);
  assert.equal(matchesFilter('Common Myna', 'text', f('starts', 'COMM')), true);
  assert.equal(matchesFilter('Common Myna', 'text', f('ends', 'myna')), true);
  assert.equal(matchesFilter('Common Myna', 'text', f('ends', 'comm')), false);
});

ok('empty conditions work for text and numbers', () => {
  const e = { op: 'empty' as const, value: '' };
  const ne = { op: 'nempty' as const, value: '' };
  assert.equal(matchesFilter('', 'text', e), true);
  assert.equal(matchesFilter(null, 'number', e), true);
  assert.equal(matchesFilter(0, 'number', e), false);
  assert.equal(matchesFilter(0, 'number', ne), true);
  assert.equal(matchesFilter('x', 'text', ne), true);
});

ok('number conditions compare numbers, accept a decimal comma, and skip empty cells', () => {
  const f = (op: any, value: string) => ({ op, value });
  assert.equal(matchesFilter(0.62, 'number', f('gt', '0.6')), true);
  assert.equal(matchesFilter(0.6, 'number', f('gt', '0.6')), false);
  assert.equal(matchesFilter(0.6, 'number', f('gte', '0,6')), true);
  assert.equal(matchesFilter(0.5, 'number', f('lt', '0.6')), true);
  assert.equal(matchesFilter(0.6, 'number', f('lte', '0.6')), true);
  assert.equal(matchesFilter(5, 'number', f('eq', '5')), true);
  assert.equal(matchesFilter(5, 'number', f('neq', '5')), false);
  assert.equal(matchesFilter(null, 'number', f('gt', '0')), false);
  assert.equal(matchesFilter(null, 'number', f('neq', '1')), false);
  assert.equal(matchesFilter(10, 'number', f('gt', '9')), true);
});

ok('yes and no', () => {
  assert.equal(matchesFilter(true, 'boolean', { op: 'yes', value: '' }), true);
  assert.equal(matchesFilter(false, 'boolean', { op: 'yes', value: '' }), false);
  assert.equal(matchesFilter(false, 'boolean', { op: 'no', value: '' }), true);
  assert.equal(matchesFilter(null, 'boolean', { op: 'no', value: '' }), false);
});

ok('a filter that cannot be applied says why', () => {
  assert.equal(filterProblem('text', { op: 'contains', value: '  ' }), 'value');
  assert.equal(filterProblem('number', { op: 'gt', value: '' }), 'value');
  assert.equal(filterProblem('number', { op: 'gt', value: 'abc' }), 'number');
  assert.equal(filterProblem('number', { op: 'gt', value: '1,5' }), null);
  assert.equal(filterProblem('number', { op: 'empty', value: '' }), null);
  assert.equal(filterProblem('boolean', { op: 'yes', value: '' }), null);
  assert.equal(filterProblem('text', { op: 'contains', value: 'a' }), null);
});

ok('filters on several columns combine, and one that cannot be applied is ignored', () => {
  const rows = [
    { name: 'Malabar Parakeet', th: 0.62 },
    { name: 'Common Myna', th: 0.3 },
    { name: 'Southern Hill Myna', th: 0.48 },
    { name: 'Indian Pitta', th: 0.5 }
  ];
  const cols = [
    { key: 'name', type: 'text' as const, filterValue: (r: (typeof rows)[number]) => r.name },
    { key: 'th', type: 'number' as const, filterValue: (r: (typeof rows)[number]) => r.th }
  ];
  const one = applyFilters(rows, { name: { op: 'contains', value: 'myna' } }, cols);
  assert.deepEqual(one.map((r) => r.name), ['Common Myna', 'Southern Hill Myna']);
  const both = applyFilters(rows, { name: { op: 'contains', value: 'myna' }, th: { op: 'gt', value: '0.4' } }, cols);
  assert.deepEqual(both.map((r) => r.name), ['Southern Hill Myna']);
  const none = applyFilters(rows, { name: { op: 'contains', value: 'zzz' } }, cols);
  assert.equal(none.length, 0);
  const bad = applyFilters(rows, { th: { op: 'gt', value: 'abc' } }, cols);
  assert.equal(bad.length, rows.length);
  assert.equal(applyFilters(rows, {}, cols), rows);
});

ok('compareValues on its own', () => {
  assert.equal(compareValues(1, 2, 'number') < 0, true);
  assert.equal(compareValues('b', 'A', 'text') > 0, true);
  assert.equal(compareValues(true, false, 'boolean') > 0, true);
});

console.log(`all ${n} table tests passed`);
