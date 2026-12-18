// Tests for the speed test's pure pieces. Run from the project folder:
//   node scripts/test-bench.ts
import assert from 'node:assert/strict';
import { estimateMinutes, stepOfLog, workerChoices } from '../src/lib/benchLogic.ts';

let n = 0;
const ok = (name: string, fn: () => void) => { fn(); n += 1; console.log('ok  ', name); };

ok('the start of a run is recognised from pamline\'s log line', () => {
  assert.equal(stepOfLog('benchmark: 4 worker(s), 8 files'), true);
  assert.equal(stepOfLog('  Benchmark: 12 worker(s), 16 files '), true);
  assert.equal(stepOfLog('fastest: 4 worker(s) at 120.0 files/h'), false);
  assert.equal(stepOfLog('batch 1/1: 5 ok'), false);
});
ok('12 workers: counts up to the default, with half of it', () => {
  assert.deepEqual(workerChoices(12, 24), [1, 2, 4, 6, 8, 12]);
});
ok('4 workers: 1, 2 and 4; one logical core: just 1; never above 12', () => {
  assert.deepEqual(workerChoices(4, 8), [1, 2, 4]);
  assert.deepEqual(workerChoices(4, 1), [1]);
  assert.ok(Math.max(...workerChoices(30, 64)) <= 12);
});
ok('the time estimate: a minute per file shared among the workers, plus 30 s per run', () => {
  assert.equal(estimateMinutes([1, 4], 8), 8 + 0.5 + 2 + 0.5);
  assert.equal(estimateMinutes([], 8), 0);
});
console.log(`all ${n} bench tests passed`);
