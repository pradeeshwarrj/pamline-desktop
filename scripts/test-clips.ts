// Tests for the Clips step logic. Run from the project folder:
//   node scripts/test-clips.ts
import assert from 'node:assert/strict';
import { clipsByClass, clipTotals, isNoiseClass, percentToFraction, smallClasses } from '../src/lib/clipsLogic.ts';

let n = 0;
const ok = (name: string, fn: () => void) => {
  fn();
  n += 1;
  console.log('ok  ', name);
};

const rows = [
  { class: 'Great Tit', set: 'train', n_clips: 212 },
  { class: 'Great Tit', set: 'test', n_clips: 37 },
  { class: 'noise', set: 'train', n_clips: 140 },
  { class: 'Song Thrush', set: 'train', n_clips: 12 },
  { class: 'Blackbird', set: 'test', n_clips: 3 }
];

ok('train and test clips are put side by side per class, largest first', () => {
  const c = clipsByClass(rows);
  assert.deepEqual(c.map((x) => x.cls), ['Great Tit', 'noise', 'Song Thrush', 'Blackbird']);
  assert.deepEqual(c[0], { cls: 'Great Tit', train: 212, test: 37, total: 249 });
  assert.deepEqual(c[3], { cls: 'Blackbird', train: 0, test: 3, total: 3 });
});

ok('no summary gives no classes', () => {
  assert.deepEqual(clipsByClass(null), []);
  assert.deepEqual(clipsByClass([]), []);
});

ok('ties are ordered by name', () => {
  const c = clipsByClass([{ class: 'b', set: 'train', n_clips: 1 }, { class: 'a', set: 'train', n_clips: 1 }]);
  assert.deepEqual(c.map((x) => x.cls), ['a', 'b']);
});

ok('noise classes are recognised by the names BirdNET uses, in any case', () => {
  for (const x of ['noise', 'Noise', ' other ', 'Background', 'silence']) assert.ok(isNoiseClass(x), x);
  assert.ok(!isNoiseClass('Great Tit'));
});

ok('small classes are those under the minimum, noise left out', () => {
  assert.deepEqual(smallClasses(clipsByClass(rows)), ['Song Thrush', 'Blackbird']);
  assert.deepEqual(smallClasses(clipsByClass(rows), 10), ['Blackbird']);
});

ok('totals count train and test clips and see a noise class', () => {
  assert.deepEqual(clipTotals(clipsByClass(rows)), { train: 364, test: 40, classes: 4, hasNoise: true });
  assert.deepEqual(clipTotals([]), { train: 0, test: 0, classes: 0, hasNoise: false });
});

ok('a percent is turned into the fraction pamline takes, from 0 to 90', () => {
  assert.equal(percentToFraction(15), 0.15);
  assert.equal(percentToFraction('12.5'), 0.125);
  assert.equal(percentToFraction(0), 0);
  assert.equal(percentToFraction(90), 0.9);
  assert.equal(percentToFraction(95), null);
  assert.equal(percentToFraction(-1), null);
  assert.equal(percentToFraction('abc'), null);
});

console.log(`all ${n} clips tests passed`);
