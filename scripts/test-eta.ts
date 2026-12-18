// Tests for the audio-hours ETA of the Detect screen. Run from the project folder:
//   node scripts/test-eta.ts
import assert from 'node:assert/strict';
import { audioEta, hmm, hours } from '../src/lib/etaLogic.ts';

let n = 0;
const ok = (name: string, fn: () => void) => { fn(); n += 1; console.log('ok  ', name); };

ok('seconds read as h:mm, rounded up to the minute', () => {
  assert.equal(hmm(0), '0:00');
  assert.equal(hmm(1), '0:01');
  assert.equal(hmm(3600), '1:00');
  assert.equal(hmm(5400), '1:30');
  assert.equal(hmm(-5), '0:00');
});
ok('audio hours have one decimal', () => {
  assert.equal(hours(3600), '1.0');
  assert.equal(hours(5400), '1.5');
});
ok('no total (a test run, or no scan table) gives no audio ETA', () => {
  assert.equal(audioEta(null, 100, 1000), null);
  assert.equal(audioEta(0, 0, 1000), null);
});
ok('before any audio is finished there is no ETA yet', () => {
  const e = audioEta(36000, 0, 60000)!;
  assert.equal(e.eta, null);
  assert.equal(e.doneH, '0.0');
  assert.equal(e.totalH, '10.0');
});
ok('10 h of audio, 2 h done in 10 minutes: 40 minutes left', () => {
  const e = audioEta(36000, 7200, 600000)!;
  assert.equal(e.doneH, '2.0');
  assert.equal(e.speed, 12);
  assert.equal(e.eta, '0:40');
});
ok('files of different lengths: the audio, not the file count, sets the ETA', () => {
  // one 1 h file done in 5 minutes of a 5 h run: 20 minutes for the remaining 4 h
  assert.equal(audioEta(18000, 3600, 300000)!.eta, '0:20');
});
ok('done audio never passes the total', () => {
  const e = audioEta(3600, 4000, 60000)!;
  assert.equal(e.doneH, '1.0');
  assert.equal(e.eta, '0:00');
});
console.log(`all ${n} eta tests passed`);
