// Tests for annotating segments in the Recall step. Run from the project folder:
//   node scripts/test-recall.ts
import assert from 'node:assert/strict';
import {
  addLabel, buildLabelIndex, commonName, firstOpenSegment, highlightParts, joinLabels, nextOpenSegment, normalizeName,
  removeLabel, saveProblem, scientificName, searchIndex, searchLabels, splitLabels, stepSegment, tally, type AnswerLike
} from '../src/lib/recallLogic.ts';

let n = 0;
const ok = (name: string, fn: () => void) => {
  fn();
  n += 1;
  console.log('ok  ', name);
};

const PAR = 'Psittacula columboides_Malabar Parakeet', MYNA = 'Gracula indica_Southern Hill Myna';

ok('a ";"-joined column is split, trimmed, without empty entries or repeats', () => {
  assert.deepEqual(splitLabels(`${PAR}; ${MYNA} ;;`), [PAR, MYNA]);
  assert.deepEqual(splitLabels(`${PAR};${PAR.toUpperCase()}`), [PAR]);
  assert.deepEqual(splitLabels(''), []);
  assert.deepEqual(splitLabels(null), []);
  assert.deepEqual(splitLabels(undefined), []);
});

ok('labels are joined the way pamline reads them, and a ";" inside a label cannot split it', () => {
  assert.equal(joinLabels([PAR, MYNA]), `${PAR};${MYNA}`);
  assert.equal(joinLabels([]), '');
  assert.deepEqual(splitLabels(joinLabels(['Aus bus_One; two'])), ['Aus bus_One, two']);
});

ok('adding a label keeps order, ignores empty and repeated ones, and does not change the list it was given', () => {
  const start = [PAR];
  assert.deepEqual(addLabel(start, MYNA), [PAR, MYNA]);
  assert.deepEqual(addLabel(start, '  '), [PAR]);
  assert.deepEqual(addLabel(start, PAR.toLowerCase()), [PAR]);
  assert.deepEqual(addLabel(start, ` ${MYNA} `), [PAR, MYNA]);
  assert.deepEqual(start, [PAR]);
});

ok('removing a label ignores case and leaves the others', () => {
  assert.deepEqual(removeLabel([PAR, MYNA], PAR.toUpperCase()), [MYNA]);
  assert.deepEqual(removeLabel([PAR], 'nothing'), [PAR]);
});

ok('names are taken from a BirdNET label, whole when it has no "_"', () => {
  assert.equal(commonName(PAR), 'Malabar Parakeet');
  assert.equal(scientificName(PAR), 'Psittacula columboides');
  assert.equal(commonName('Engine'), 'Engine');
  assert.equal(scientificName('Engine'), 'Engine');
});

ok('an answer needs a species, an other sound or "nothing audible"', () => {
  assert.equal(saveProblem([], '', false), 'empty');
  assert.equal(saveProblem([], '   ', false), 'empty');
  assert.equal(saveProblem([PAR], '', false), null);
  assert.equal(saveProblem([], 'a dog', false), null);
  assert.equal(saveProblem([], '', true), null);
});

ok('"nothing audible" cannot go with a species, but may go with an other sound', () => {
  assert.equal(saveProblem([PAR], '', true), 'conflict');
  assert.equal(saveProblem([], 'wind', true), null);
});

const segs = [{ segment_id: 7 }, { segment_id: 3 }, { segment_id: 9 }, { segment_id: 4 }];
const mkA = (over: Partial<AnswerLike> = {}): AnswerLike => ({ present: '', possible: '', other: '', none_audible: false, ...over });

ok('the first open segment is the first without an answer (ids are not positions)', () => {
  assert.equal(firstOpenSegment(segs, {}), 0);
  assert.equal(firstOpenSegment(segs, { 7: mkA(), 3: mkA() }), 2);
  assert.equal(firstOpenSegment(segs, { 7: mkA(), 3: mkA(), 9: mkA(), 4: mkA() }), -1);
  assert.equal(firstOpenSegment([], {}), -1);
});

ok('the next open segment wraps round and stays put when none is left', () => {
  assert.equal(nextOpenSegment(segs, 0, { 3: mkA() }), 2);
  assert.equal(nextOpenSegment(segs, 3, { 3: mkA() }), 0);              // wraps to the start
  assert.equal(nextOpenSegment(segs, 1, { 9: mkA(), 4: mkA() }), 0);   // 7 is still open
  assert.equal(nextOpenSegment(segs, 2, { 7: mkA(), 3: mkA(), 9: mkA(), 4: mkA() }), 2);
});

ok('stepping stops at either end', () => {
  assert.equal(stepSegment(segs, 0, -1), 0);
  assert.equal(stepSegment(segs, 3, 1), 3);
  assert.equal(stepSegment(segs, 1, 1), 2);
  assert.equal(stepSegment([], 0, 1), 0);
});

ok('the tally counts segments with species, with nothing audible and with only another sound', () => {
  const t = tally(segs, {
    7: mkA({ present: `${PAR};${MYNA}` }),
    3: mkA({ none_audible: true }),
    9: mkA({ other: 'a dog' }),
    4: undefined
  });
  assert.deepEqual(t, { segments: 4, annotated: 3, withSpecies: 1, nothing: 1, otherOnly: 1 });
  assert.deepEqual(tally([], {}), { segments: 0, annotated: 0, withSpecies: 0, nothing: 0, otherOnly: 0 });
});

// ---- finding a species while typing ----
const LABELS = [
  'Psittacula columboides_Malabar Parakeet',
  'Ocyceros griseus_Malabar Gray Hornbill',
  'Gracula indica_Southern Hill Myna',
  'Gracula religiosa_Common Hill Myna',
  'Acridotheres tristis_Common Myna',
  'Halcyon smyrnensis_White-throated Kingfisher',
  'Erithacus rubecula_European Robin',
  'Cyanistes caeruleus_Eurasian Blue Tit',
  "Cooper's Hawk placeholder_Cooper's Hawk",
  'Turdus merula_Common Blackbird',
  'Troglodytes troglodytes_Eurasian Wren',
  'Cuculus canorus_Common Cuckoo',
  'Human vocal_Human vocal'
];
const top = (q: string, o = {}) => searchLabels(LABELS, q, o);

ok('names are normalised: case, accents, hyphens and apostrophes do not matter', () => {
  assert.equal(normalizeName("White-throated  Kingfisher"), 'white throated kingfisher');
  assert.equal(normalizeName("Cooper's Hawk"), 'cooper s hawk');
  assert.equal(normalizeName('Grünspecht'), 'grunspecht');
  assert.equal(normalizeName('  '), '');
  assert.equal(normalizeName('ヒヨドリ'), 'ヒヨドリ');          // other scripts are kept
});

ok('typing part of a common or a scientific name finds the species', () => {
  assert.deepEqual(top('malabar'), ['Ocyceros griseus_Malabar Gray Hornbill', 'Psittacula columboides_Malabar Parakeet']);
  assert.deepEqual(top('psittac'), ['Psittacula columboides_Malabar Parakeet']);
  assert.deepEqual(top('KINGFISHER'), ['Halcyon smyrnensis_White-throated Kingfisher']);
});

ok('several words narrow the list, in any order, and a word may start a word of the name', () => {
  assert.deepEqual(top('mal par'), ['Psittacula columboides_Malabar Parakeet']);
  assert.deepEqual(top('parakeet mal'), ['Psittacula columboides_Malabar Parakeet']);
  assert.deepEqual(top('hill myna').sort(), ['Gracula indica_Southern Hill Myna', 'Gracula religiosa_Common Hill Myna']);
});

ok('hyphens and apostrophes in the name or in the typing match the same', () => {
  assert.deepEqual(top('white throated'), ['Halcyon smyrnensis_White-throated Kingfisher']);
  assert.deepEqual(top('white-throated'), ['Halcyon smyrnensis_White-throated Kingfisher']);
  assert.deepEqual(top('coopers').length, 0);
  assert.deepEqual(top("cooper's"), ["Cooper's Hawk placeholder_Cooper's Hawk"]);
});

ok('names starting with the text come before names that only contain it', () => {
  // equal matches go by common name
  assert.deepEqual(top('common'), [
    'Turdus merula_Common Blackbird', 'Cuculus canorus_Common Cuckoo', 'Gracula religiosa_Common Hill Myna', 'Acridotheres tristis_Common Myna'
  ]);
  assert.equal(searchLabels(['Aus bus_Blue Tit', 'Cus dus_Tit', 'Eus fus_Great Tit'], 'tit')[0], 'Cus dus_Tit');           // the whole name first
  assert.equal(searchLabels(['Aus bus_Hornbill', 'Cus dus_Bill Hornbill', 'Eus fus_Mallard'], 'bill')[0], 'Cus dus_Bill Hornbill'); // starts with the text
  assert.equal(searchLabels(['Aus bus_Hornbill', 'Cus dus_Great Bill'], 'bill')[0], 'Cus dus_Great Bill');                    // a word starts with it, before "inside a word"
  // words that start words of the common name come before words found only through the scientific name
  assert.deepEqual(searchLabels(['Triclaria malachitacea_Blue-bellied Parrot', 'Psittacula columboides_Malabar Parakeet'], 'mal par'),
    ['Psittacula columboides_Malabar Parakeet', 'Triclaria malachitacea_Blue-bellied Parrot']);
  // a common name that starts with the text comes before a scientific name that starts with it
  assert.deepEqual(searchLabels(["Malacocincla abbotti_Abbott's Babbler", 'Psilopogon malabaricus_Malabar Barbet', 'Zosterops mala_Aaa Bird'], 'mala'),
    ['Psilopogon malabaricus_Malabar Barbet', "Malacocincla abbotti_Abbott's Babbler", 'Zosterops mala_Aaa Bird']);
});

ok('the whole scientific name counts as an exact match', () => {
  assert.equal(top('gracula religiosa')[0], 'Gracula religiosa_Common Hill Myna');
  assert.equal(top('human vocal')[0], 'Human vocal_Human vocal');
});

ok('species already chosen are left out, and the limit is kept', () => {
  assert.deepEqual(top('malabar', { exclude: ['psittacula columboides_malabar parakeet'] }), ['Ocyceros griseus_Malabar Gray Hornbill']);
  assert.equal(top('a', { limit: 3 }).length, 3);
  assert.ok(top('a').length <= 10);
});

ok('an empty or blank query, or one with no match, gives nothing', () => {
  assert.deepEqual(top(''), []);
  assert.deepEqual(top('   '), []);
  assert.deepEqual(top('zzzzqq'), []);
  assert.deepEqual(top('malabar zzzz'), []);                        // every word has to be found
});

ok('a long list is searched quickly with a prebuilt index', () => {
  const many = Array.from({ length: 12000 }, (_, i) => `Genus${i} species${i % 97}_Bird ${i % 311} Warbler`);
  const index = buildLabelIndex(many);
  const t0 = performance.now();
  for (const q of ['bird 12 war', 'genus11', 'species5', 'warbler', 'x']) searchIndex(index, q);
  assert.ok(performance.now() - t0 < 1500, 'five searches took ' + Math.round(performance.now() - t0) + ' ms');
});

ok('the typed words are marked in the name, accents and hyphens included', () => {
  const joined = (parts: { text: string; hit: boolean }[]) => parts.map((p) => (p.hit ? `[${p.text}]` : p.text)).join('');
  assert.equal(joined(highlightParts('Malabar Parakeet', 'mal par')), '[Mal]abar [Par]akeet');
  assert.equal(joined(highlightParts('White-throated Kingfisher', 'throated')), 'White-[throated] Kingfisher');
  assert.equal(joined(highlightParts('Grünspecht', 'grun')), '[Grün]specht');
  assert.equal(joined(highlightParts('Malabar Parakeet', '')), 'Malabar Parakeet');
  assert.equal(joined(highlightParts('Malabar Parakeet', 'zzz')), 'Malabar Parakeet');
  assert.equal(joined(highlightParts('', 'a')), '');
});

console.log(`all ${n} recall tests passed`);
