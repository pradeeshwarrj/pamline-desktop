// Tests for choosing a species in the Validate step. Run from the project folder:
//   node scripts/test-validate-species.ts
import assert from 'node:assert/strict';
import {
  firstOpen, isKnownSpecies, nextOpenIndex, nextSpecies, positionIn, previousSpecies, speciesList, stepIndex, visibleIndices,
  type SampleLike
} from '../src/lib/validateSpecies.ts';

let n = 0;
const ok = (name: string, fn: () => void) => {
  fn();
  n += 1;
  console.log('ok  ', name);
};

// draw order mixes species and rounds: M P M H P M C H (ids are not positions)
const mk = (id: number, sci: string, common: string): SampleLike => ({ sample_id: id, scientific_name: sci, common_name: common });
const samples: SampleLike[] = [
  mk(11, 'Psittacula columboides', 'Malabar Parakeet'),
  mk(12, 'Gracula indica', 'Southern Hill Myna'),
  mk(13, 'Psittacula columboides', 'Malabar Parakeet'),
  mk(14, 'Ocyceros griseus', 'Malabar Gray Hornbill'),
  mk(15, 'Gracula indica', 'Southern Hill Myna'),
  mk(16, 'Psittacula columboides', 'Malabar Parakeet'),
  mk(17, 'Acridotheres tristis', 'Common Myna'),
  mk(18, 'Ocyceros griseus', 'Malabar Gray Hornbill')
];
const PAR = 'Psittacula columboides', MYNA = 'Gracula indica', HORN = 'Ocyceros griseus', COM = 'Acridotheres tristis';

ok('species are listed once, by common name, with their counts (rounds together)', () => {
  const list = speciesList(samples, { 11: { verdict: 'correct' }, 12: { verdict: 'unsure' } });
  assert.deepEqual(list.map((e) => e.common_name), ['Common Myna', 'Malabar Gray Hornbill', 'Malabar Parakeet', 'Southern Hill Myna']);
  const by = Object.fromEntries(list.map((e) => [e.scientific_name, e]));
  assert.deepEqual([by[PAR].total, by[PAR].checked, by[PAR].open], [3, 1, 2]);
  assert.deepEqual([by[MYNA].total, by[MYNA].checked, by[MYNA].open], [2, 1, 1]);   // "unsure" counts as checked
  assert.deepEqual([by[COM].total, by[COM].checked, by[COM].open], [1, 0, 1]);
});

ok('a missing common name falls back to the scientific name; an empty list is empty', () => {
  const list = speciesList([mk(1, 'Aus bus', '')], {});
  assert.equal(list[0].common_name, 'Aus bus');
  assert.deepEqual(speciesList([], {}), []);
});

ok('the visible clips of a species keep the draw order; no species means all', () => {
  assert.deepEqual(visibleIndices(samples, PAR), [0, 2, 5]);
  assert.deepEqual(visibleIndices(samples, HORN), [3, 7]);
  assert.deepEqual(visibleIndices(samples, ''), [0, 1, 2, 3, 4, 5, 6, 7]);
  assert.deepEqual(visibleIndices(samples, 'Nothing here'), []);
});

ok('the first clip to check is found by position, not by id', () => {
  const idx = visibleIndices(samples, PAR);
  assert.equal(firstOpen(idx, samples, {}), 0);
  assert.equal(firstOpen(idx, samples, { 11: 1 }), 2);
  assert.equal(firstOpen(idx, samples, { 11: 1, 13: 1 }), 5);
  assert.equal(firstOpen(idx, samples, { 11: 1, 13: 1, 16: 1 }), -1);
  assert.equal(firstOpen([], samples, {}), -1);
});

ok('the next clip to check stays in the species, wraps round, and stays put when nothing is left', () => {
  const idx = visibleIndices(samples, PAR);                                  // positions 0, 2, 5
  assert.equal(nextOpenIndex(idx, 0, samples, { 11: 1 }), 2);
  assert.equal(nextOpenIndex(idx, 2, samples, { 11: 1, 13: 1 }), 5);
  assert.equal(nextOpenIndex(idx, 5, samples, { 13: 1, 16: 1 }), 0);        // wraps to the first open
  assert.equal(nextOpenIndex(idx, 2, samples, { 11: 1, 13: 1, 16: 1 }), 2); // nothing left: stay
  assert.equal(nextOpenIndex(idx, 0, samples, { 11: 1 }), 2);
  assert.equal(nextOpenIndex(visibleIndices(samples, ''), 5, samples, {}), 6);
});

ok('stepping moves inside the species and stops at the ends', () => {
  const idx = visibleIndices(samples, MYNA);                                 // positions 1, 4
  assert.equal(stepIndex(idx, 1, 1), 4);
  assert.equal(stepIndex(idx, 4, 1), 4);
  assert.equal(stepIndex(idx, 1, -1), 1);
  assert.equal(stepIndex(idx, 4, -1), 1);
  assert.equal(stepIndex(idx, 3, 1), 1);                                     // outside the list: the nearest end
  assert.equal(stepIndex(idx, 3, -1), 4);
  assert.equal(stepIndex([], 3, 1), 3);
});

ok('the place in the species list counts from one', () => {
  const idx = visibleIndices(samples, PAR);
  assert.equal(positionIn(idx, 0), 1);
  assert.equal(positionIn(idx, 5), 3);
  assert.equal(positionIn(idx, 1), 0);
});

ok('the next species skips finished ones and wraps round', () => {
  const answers = { 17: 1 };                                                 // Common Myna is finished
  const list = speciesList(samples, answers);
  assert.equal(nextSpecies(list, HORN), PAR);                                // Hornbill -> Parakeet
  assert.equal(nextSpecies(list, MYNA), HORN);                               // Southern Hill Myna is last: wraps, skips the finished Common Myna
  assert.equal(nextSpecies(list, ''), HORN);                                 // from all species: the first with clips to check
  const finished = speciesList(samples, Object.fromEntries(samples.map((s) => [s.sample_id, 1])));
  assert.equal(nextSpecies(finished, PAR), '');                              // everything finished
  assert.equal(nextSpecies(finished, PAR, false), MYNA);                     // but the list order still moves on (Common, Hornbill, Parakeet, Myna)
  assert.equal(nextSpecies([], PAR), '');
});

ok('the only species with clips left has no next species', () => {
  const answers = Object.fromEntries(samples.filter((s) => s.scientific_name !== HORN).map((s) => [s.sample_id, 1]));
  const list = speciesList(samples, answers);
  assert.equal(nextSpecies(list, HORN), '');
  assert.equal(nextSpecies(list, PAR), HORN);
});

ok('the previous species wraps round, and from all species it is the last', () => {
  const list = speciesList(samples, {});
  assert.deepEqual(list.map((e) => e.scientific_name), [COM, HORN, PAR, MYNA]);
  assert.equal(previousSpecies(list, PAR), HORN);
  assert.equal(previousSpecies(list, COM), MYNA);
  assert.equal(previousSpecies(list, ''), MYNA);
  assert.equal(previousSpecies([], PAR), '');
});

ok('a remembered species is only used while it is still in the list', () => {
  const list = speciesList(samples, {});
  assert.equal(isKnownSpecies(list, PAR), true);
  assert.equal(isKnownSpecies(list, ''), true);
  assert.equal(isKnownSpecies(list, 'Gone species'), false);
});

console.log(`all ${n} validate species tests passed`);
