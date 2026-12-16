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
  { class: 'Malabar Whistling-Thrush', set: 'train', n_clips: 212 },
  { class: 'Malabar Whistling-Thrush', set: 'test', n_clips: 37 },
  { class: 'noise', set: 'train', n_clips: 140 },
  { class: 'Nilgiri Flycatcher', set: 'train', n_clips: 12 },
  { class: 'Malabar Grey Hornbill', set: 'test', n_clips: 3 }
];

ok('train and test clips are put side by side per class, largest first', () => {
  const c = clipsByClass(rows);
  assert.deepEqual(c.map((x) => x.cls), ['Malabar Whistling-Thrush', 'noise', 'Nilgiri Flycatcher', 'Malabar Grey Hornbill']);
  assert.deepEqual(c[0], { cls: 'Malabar Whistling-Thrush', train: 212, test: 37, total: 249 });
  assert.deepEqual(c[3], { cls: 'Malabar Grey Hornbill', train: 0, test: 3, total: 3 });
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
  assert.ok(!isNoiseClass('Malabar Whistling-Thrush'));
});

ok('small classes are those under the minimum, noise left out', () => {
  assert.deepEqual(smallClasses(clipsByClass(rows)), ['Nilgiri Flycatcher', 'Malabar Grey Hornbill']);
  assert.deepEqual(smallClasses(clipsByClass(rows), 10), ['Malabar Grey Hornbill']);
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
