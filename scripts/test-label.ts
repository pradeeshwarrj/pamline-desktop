// Tests for the Label step logic. Run from the project folder:
//   node scripts/test-label.ts
import assert from 'node:assert/strict';
import {
  LABEL_COLUMNS, num, fmtNum, fmtTime, baseName, isAudioFile, boxesOf, clampBox, bigEnough, hitTest, resizeBox,
  moveBoxes, boxesInRect, stepBox, clickSelection, clampView, panView, zoomView, viewToShow, nWindows, History,
  newRow, stamp, scientificFor, labelsInUse, addRecordings, labelChoices, scientificFromChoices, type Box
} from '../src/lib/labelLogic.ts';

let n = 0;
const ok = (name: string, fn: () => void) => {
  fn();
  n += 1;
  console.log('ok  ', name);
};

const cols = [...LABEL_COLUMNS, 'my_col'];
const row = (file: string, s: string, e: string, lo: string, hi: string, id: string, common = '') =>
  cols.map((c) => ({ file, start_s: s, end_s: e, low_hz: lo, high_hz: hi, id, common_name: common } as Record<string, string>)[c] ?? '');

ok('numbers are read from the table and written back short', () => {
  assert.equal(num('1.5'), 1.5);
  assert.equal(num(''), null);
  assert.equal(num('NA'), null);
  assert.equal(num('abc'), null);
  assert.equal(fmtNum(1.23456789), '1.234568');
  assert.equal(fmtNum(2), '2');
  assert.equal(fmtNum(null), '');
});

ok('times read as minutes or hours', () => {
  assert.equal(fmtTime(5.04), '0:05.0');
  assert.equal(fmtTime(65.3), '1:05.3');
  assert.equal(fmtTime(3725.5), '1:02:05.5');
  assert.equal(fmtTime(59.99), '0:59.9');
});

ok('file names and audio extensions', () => {
  assert.equal(baseName('E:\\GNI\\a b\\A1.wav'), 'A1.wav');
  assert.equal(baseName('/home/u/x.flac'), 'x.flac');
  assert.ok(isAudioFile('x.FLAC'));
  assert.ok(isAudioFile('a.m4a'));
  assert.ok(!isAudioFile('notes.txt'));
  assert.ok(!isAudioFile('wav'));
});

ok('boxes of one recording; a box without frequencies covers the full height', () => {
  const rows = [row('A.wav', '1', '2', '1000', '4000', 'a'), row('B.wav', '1', '2', '1', '2', 'b'), row('A.wav', '3', '4', '', '', 'c'), row('A.wav', 'NA', '4', '', '', 'd')];
  const b = boxesOf(cols, rows, 'A.wav');
  assert.deepEqual(b.map((x) => x.id), ['a', 'c']);
  assert.deepEqual(b[1], { id: 'c', start_s: 3, end_s: 4, low_hz: null, high_hz: null });
});

ok('a drawn box is ordered, kept inside the recording and must be big enough', () => {
  const c = clampBox(5, -1, 13000, 2000, 4, 12000);
  assert.deepEqual(c, { start_s: 0, end_s: 4, low_hz: 2000, high_hz: 12000 });
  assert.ok(bigEnough(c));
  assert.ok(!bigEnough({ start_s: 1, end_s: 1.01, low_hz: 0, high_hz: 1000 }));
  assert.ok(!bigEnough({ start_s: 1, end_s: 2, low_hz: 1000, high_hz: 1005 }));
});

const A: Box = { id: 'a', start_s: 1, end_s: 3, low_hz: 1000, high_hz: 5000 };
const B: Box = { id: 'b', start_s: 1.5, end_s: 2, low_hz: 2000, high_hz: 3000 };
const C: Box = { id: 'c', start_s: 4, end_s: 5, low_hz: null, high_hz: null };

ok('hit-testing finds edges, corners and the smaller box inside a larger one', () => {
  assert.deepEqual(hitTest([A, B], 1.8, 2500, 0.02, 50, 12000), { id: 'b', part: 'body' });
  assert.deepEqual(hitTest([A, B], 2.5, 4000, 0.02, 50, 12000), { id: 'a', part: 'body' });
  assert.deepEqual(hitTest([A], 1.01, 3000, 0.02, 50, 12000), { id: 'a', part: 'l' });
  assert.deepEqual(hitTest([A], 2.99, 4990, 0.02, 50, 12000), { id: 'a', part: 'tr' });
  assert.deepEqual(hitTest([A], 1, 1000, 0.02, 50, 12000), { id: 'a', part: 'bl' });
  assert.equal(hitTest([A], 3.5, 3000, 0.02, 50, 12000), null);
  assert.deepEqual(hitTest([C], 4.5, 11000, 0.02, 50, 12000), { id: 'c', part: 'body' }, 'full-height box');
  assert.deepEqual(hitTest([A, B], 1.8, 2500, 0.02, 50, 12000, ['a']), { id: 'a', part: 'body' }, 'selected box wins');
});

ok('resizing moves only the dragged edges and refuses a box that is too small', () => {
  assert.deepEqual(resizeBox(A, 'r', 0.5, 0, 10, 12000), { ...A, end_s: 3.5 });
  assert.deepEqual(resizeBox(A, 'tl', -2, 1000, 10, 12000), { ...A, start_s: 0, high_hz: 6000 });
  assert.equal(resizeBox(A, 'l', 2, 0, 10, 12000), null);
  assert.deepEqual(resizeBox(C, 't', 0, 500, 10, 12000), C, 'no frequency range to change');
});

ok('moving several boxes keeps their shapes inside the recording', () => {
  const m = moveBoxes([A, B], -5, 9000, 10, 12000);
  assert.deepEqual(m[0], { id: 'a', start_s: 0, end_s: 2, low_hz: 8000, high_hz: 12000 });
  assert.deepEqual(m[1], { id: 'b', start_s: 0.5, end_s: 1, low_hz: 9000, high_hz: 10000 });
  const c = moveBoxes([C], 10, 100, 6, 12000);
  assert.deepEqual(c[0], { id: 'c', start_s: 5, end_s: 6, low_hz: null, high_hz: null });
  assert.deepEqual(moveBoxes([], 1, 1, 10, 12000), []);
});

ok('rubber-band selection and next/previous box', () => {
  assert.deepEqual(boxesInRect([A, B, C], 1.9, 4.2, 2500, 2600), ['a', 'b', 'c']);
  assert.deepEqual(boxesInRect([A, B, C], 1.9, 4.2, 6000, 7000), ['c']);
  assert.equal(stepBox([C, A, B], null, 1), 'a');
  assert.equal(stepBox([C, A, B], null, -1), 'c');
  assert.equal(stepBox([C, A, B], 'a', 1), 'b');
  assert.equal(stepBox([C, A, B], 'c', 1), 'c');
  assert.equal(stepBox([], 'c', 1), null);
});

ok('a click replaces the selection, shift toggles', () => {
  assert.deepEqual(clickSelection(['a'], 'b', false), ['b']);
  assert.deepEqual(clickSelection(['a'], 'b', true), ['a', 'b']);
  assert.deepEqual(clickSelection(['a', 'b'], 'a', true), ['b']);
  assert.deepEqual(clickSelection(['a'], null, false), []);
  assert.deepEqual(clickSelection(['a'], null, true), ['a']);
});

ok('the view stays inside the recording when panning and zooming', () => {
  assert.deepEqual(clampView({ start: 50, span: 30 }, 60), { start: 30, span: 30 });
  assert.deepEqual(clampView({ start: 5, span: 30 }, 20), { start: 0, span: 30 });
  assert.deepEqual(panView({ start: 0, span: 30 }, -3, 100), { start: 0, span: 30 });
  assert.deepEqual(zoomView({ start: 10, span: 20 }, 0.5, 20, 100), { start: 15, span: 10 });
  assert.deepEqual(zoomView({ start: 0, span: 200 }, 4, 0, 1000), { start: 0, span: 300 });
  assert.deepEqual(viewToShow({ start: 0, span: 10 }, { id: 'x', start_s: 30, end_s: 32, low_hz: null, high_hz: null }, 100), { start: 26, span: 10 });
  assert.equal(nWindows(60, 30), 2);
  assert.equal(nWindows(61, 30), 3);
  assert.equal(nWindows(0, 30), 1);
});

ok('undo and redo step through snapshots, a new change clears redo', () => {
  const h = new History<number>(2);
  assert.equal(h.undo(0), null);
  h.push(1); h.push(2); h.push(3);
  assert.equal(h.undo(4), 3);
  assert.equal(h.undo(3), 2);
  assert.equal(h.undo(2), null, 'only the last two are kept');
  assert.equal(h.redo(2), 3);
  h.push(9);
  assert.ok(!h.canRedo);
});

ok('a new row follows the R app (source, created, trimmed fields, extra columns empty)', () => {
  const r = newRow(cols, 'A.wav', { start_s: 1.25, end_s: 2, low_hz: 1000.4, high_hz: 4000 }, { common_name: ' Malabar Whistling-Thrush ', notes: '' }, 'id1', '2026-12-15T10:00:00');
  const get = (c: string) => r[cols.indexOf(c)];
  assert.equal(r.length, cols.length);
  assert.equal(get('file'), 'A.wav');
  assert.equal(get('start_s'), '1.25');
  assert.equal(get('low_hz'), '1000.4');
  assert.equal(get('common_name'), 'Malabar Whistling-Thrush');
  assert.equal(get('notes'), '');
  assert.equal(get('source'), 'pamline label app');
  assert.equal(get('created'), '2026-12-15T10:00:00');
  assert.equal(get('my_col'), '');
  assert.equal(stamp(new Date(2026, 0, 2, 3, 4, 5)), '2026-01-02T03:04:05');
});

ok('scientific names and labels in use come from the table', () => {
  const rows = [row('A', '1', '2', '', '', 'a', 'Malabar Whistling-Thrush'), row('A', '1', '2', '', '', 'b', 'Malabar Whistling-Thrush'), row('A', '1', '2', '', '', 'c', 'Nilgiri Flycatcher')];
  rows[0][cols.indexOf('scientific_name')] = 'Myophonus horsfieldii';
  assert.equal(scientificFor(cols, rows, 'Malabar Whistling-Thrush'), 'Myophonus horsfieldii');
  assert.equal(scientificFor(cols, rows, 'Nilgiri Flycatcher'), '');
  assert.deepEqual(labelsInUse(cols, rows), ['Malabar Whistling-Thrush', 'Nilgiri Flycatcher']);
});

ok('recordings are added once, and a second file with a used name is refused', () => {
  const r = addRecordings([{ path: 'E:/a/A1.wav', name: 'A1.wav', done: true }], ['E:/a/A1.wav', 'E:/b/A1.wav', 'E:/b/A2.wav']);
  assert.deepEqual(r.added, ['E:/b/A2.wav']);
  assert.deepEqual(r.refused, ['E:/b/A1.wav']);
  assert.deepEqual(r.list.map((x) => x.name), ['A1.wav', 'A2.wav']);
});

ok('suggested names: names in the table first, then the model labels, each once', () => {
  const rows = [row('A', '1', '2', '', '', 'a', 'Malabar Whistling-Thrush'), row('A', '1', '2', '', '', 'b', 'Nilgiri Flycatcher'), row('A', '1', '2', '', '', 'c', 'Frog sp.')];
  rows[0][cols.indexOf('scientific_name')] = 'Myophonus horsfieldii';
  const model = ['Eumyias albicaudatus_Nilgiri Flycatcher', 'Myophonus horsfieldii_Malabar Whistling-Thrush', 'Ocyceros griseus_Malabar Gray Hornbill'];
  const c = labelChoices(model, cols, rows);
  assert.deepEqual(c, ['Myophonus horsfieldii_Malabar Whistling-Thrush', 'Frog sp.', 'Eumyias albicaudatus_Nilgiri Flycatcher', 'Ocyceros griseus_Malabar Gray Hornbill']);
  assert.equal(scientificFromChoices(c, 'Nilgiri Flycatcher'), 'Eumyias albicaudatus');
  assert.equal(scientificFromChoices(c, 'Frog sp.'), '');
  assert.equal(scientificFromChoices(['A a_X', 'B b_X'], 'X'), '', 'two scientific names: none chosen');
});

console.log(`\n${n} tests passed`);
