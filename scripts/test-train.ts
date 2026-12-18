// Tests for the Train step logic. Run from the project folder:
//   node scripts/test-train.ts
import assert from 'node:assert/strict';
import { atThreshold, badParams, bestRun, clampRepeat, count, meanSd, repeatNameFits, repeatNames, filledParams, linePoints, lossRange, runsForPlot, samePath, score, scoreX, splitOutput, validModelName } from '../src/lib/trainLogic.ts';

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

ok('the number of runs is a whole number from 1 to 10', () => {
  assert.equal(clampRepeat(1), 1);
  assert.equal(clampRepeat('5'), 5);
  assert.equal(clampRepeat(0), 1);
  assert.equal(clampRepeat(25), 10);
  assert.equal(clampRepeat(2.9), 2);
  assert.equal(clampRepeat(''), 1);
  assert.equal(clampRepeat('many'), 1);
});
ok('one run keeps the name, several are <name>_run01 ... like pamline\'s', () => {
  assert.deepEqual(repeatNames('Check', 1), ['Check']);
  assert.deepEqual(repeatNames('Check', 3), ['Check_run01', 'Check_run02', 'Check_run03']);
  assert.equal(repeatNames('Check', 10)[9], 'Check_run10');
});
ok('a name must leave room for _run01 when it is trained more than once', () => {
  assert.equal(repeatNameFits('a'.repeat(64), 1), true);
  assert.equal(repeatNameFits('a'.repeat(62), 2), false);
  assert.equal(repeatNameFits('a'.repeat(58), 2), true);
});
ok('mean and spread are shown as mean ± spread; no mean is a dash; one run has no spread', () => {
  assert.equal(meanSd(0.9123, 0.0081), '0.912 ± 0.008');
  assert.equal(meanSd(0.9, null), '0.900');
  assert.equal(meanSd(null, null), '–');
  assert.equal(meanSd(Number.NaN, 0.1), '–');
});

ok('the best run is the finished one with the highest AUPRC', () => {
  const rows = [
    { run: 1, status: 'ok', auprc: 0.81 }, { run: 2, status: 'ok', auprc: 0.93 }, { run: 3, status: 'error', auprc: null },
    { run: 4, status: 'ok', auprc: 0.93 }, { run: 5, status: 'ok', auprc: null }
  ];
  assert.equal(bestRun(rows)?.run, 2);              // the first of equals
  assert.equal(bestRun(rows.slice(2, 3)), null);    // a failed run is never the best
  assert.equal(bestRun([]), null);
  assert.equal(bestRun([{ run: 9, status: 'error', auprc: 0.99 }]), null);
});

console.log(`all ${n} train logic tests passed`);
