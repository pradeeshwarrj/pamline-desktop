// Tests for the Train step logic. Run from the project folder:
//   node scripts/test-train.ts
import assert from 'node:assert/strict';
import { atThreshold, badParams, count, filledParams, linePoints, lossRange, runsForPlot, samePath, score, scoreX, splitOutput, validModelName } from '../src/lib/trainLogic.ts';

let n = 0;
const ok = (name: string, fn: () => void) => {
  fn();
  n += 1;
  console.log('ok  ', name);
};

ok('only filled-in options are sent', () => {
  assert.deepEqual(filledParams({ epochs: 60, learning_rate: null, dropout: Number.NaN, crop_mode: '', mixup: false, focal_loss: true, model_formats: 'raven' }),
    { epochs: 60, focal_loss: true, model_formats: 'raven' });
});
ok('negative or broken whole numbers are found', () => {
  assert.deepEqual(badParams({ epochs: 2.5, batch_size: 32, dropout: -0.1, learning_rate: 0.001 }, new Set(['epochs', 'batch_size'])), ['epochs', 'dropout']);
});
ok('paths compare across slashes and case', () => {
  assert.ok(samePath('C:\\P\\training\\models\\M1\\M1', 'c:/p/training/models/M1/m1'));
  assert.ok(!samePath('C:/a/M1', 'C:/a/M2'));
  assert.ok(!samePath(null, 'x'));
});
ok('model names', () => {
  assert.ok(validModelName('My_Model-2.1'));
  assert.ok(!validModelName('../x'));
  assert.ok(!validModelName('a b'));
  assert.ok(!validModelName(''));
});
ok('output prefix splits into folder and name', () => {
  assert.deepEqual(splitOutput('C:\\p\\models\\M1\\M1'), { dir: 'C:/p/models/M1', name: 'M1' });
});
ok('chart points', () => {
  assert.equal(linePoints([0, 0.5, 1], 100, 50, 0, 1), '0.0,50.0 50.0,25.0 100.0,0.0');
  assert.equal(linePoints([null, 1], 100, 50, 0, 1), '100.0,0.0');
  assert.equal(linePoints([0.5], 100, 50, 0, 1), '50.0,25.0');
  assert.equal(linePoints([], 100, 50, 0, 1), '');
  assert.equal(linePoints([2], 100, 50, 0, 1), '50.0,0.0');
});
ok('loss range', () => {
  assert.deepEqual(lossRange([0.4, null, 0.9]), [0, 0.9]);
  assert.deepEqual(lossRange([]), [0, 0.1]);
});
ok('scores as text', () => {
  assert.equal(score(0.81234), '0.812');
  assert.equal(score(null), '–');
});

const row = { precision_opt: 0.9, recall_opt: 0.7, f1_opt: 0.79, precision_default: 0.95, recall_default: 0.5, f1_default: 0.66, threshold: 0.31 };
ok('scores at the optimised or the default threshold', () => {
  assert.deepEqual(atThreshold(row, 'opt'), { precision: 0.9, recall: 0.7, f1: 0.79, threshold: 0.31 });
  assert.deepEqual(atThreshold(row, 'default'), { precision: 0.95, recall: 0.5, f1: 0.66, threshold: 0.5 });
});
ok('counts as text', () => {
  assert.equal(count(12), '12');
  assert.equal(count(null), '–');
  assert.equal(count(Number.NaN), '–');
});
ok('runs for the comparison plot: scored ones, oldest first', () => {
  const r = (name: string, finished: string | null, a: number | null, b: number | null) => ({ name, output: name, finished, best_auprc: a, best_auroc: b });
  const got = runsForPlot([r('M3', '2026-12-03 10:00:00', 0.8, 0.9), r('M1', '2026-12-01 10:00:00', 0.6, null), r('M2', '2026-12-02 10:00:00', null, null)]);
  assert.deepEqual(got.map((x) => x.name), ['M1', 'M3']);
});
ok('scores along the plot stay inside it', () => {
  assert.equal(scoreX(0.25), 25);
  assert.equal(scoreX(1.2), 100);
  assert.equal(scoreX(-1), 0);
});

console.log(`all ${n} train logic tests passed`);
