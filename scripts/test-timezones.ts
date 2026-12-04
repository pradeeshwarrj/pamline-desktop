// Tests for the time zone suggestions on the Project step. Run from the project folder:
//   node scripts/test-timezones.ts
import assert from 'node:assert/strict';
import { checkZone, describeZone, formatOffset, makeZones, offsetMinutes, searchZones } from '../src/lib/timeZones.ts';
import { TIME_ZONES } from '../src/lib/timeZoneList.ts';

const Z = makeZones(TIME_ZONES);

let n = 0;
const ok = (name: string, fn: () => void) => {
  fn();
  n += 1;
  console.log('ok  ', name);
};
const names = (q: string, limit = 10) => searchZones(Z, q, limit).map((z) => z.name);

ok('the list holds the IANA zones, UTC and the fixed offsets, each name once', () => {
  assert.ok(Z.list.length > 440, `only ${Z.list.length} zones`);
  assert.equal(new Set(Z.list.map((z) => z.name)).size, Z.list.length);
  for (const must of ['Asia/Kolkata', 'Asia/Kathmandu', 'America/New_York', 'Europe/Berlin', 'Pacific/Auckland', 'Australia/Adelaide', 'UTC', 'Etc/GMT-5', 'Etc/GMT+5']) {
    assert.ok(Z.list.some((z) => z.name === must), must);
  }
});

ok('a city, a country or part of the zone name finds the zone', () => {
  assert.equal(names('kolkata')[0], 'Asia/Kolkata');
  assert.equal(names('Kol')[0], 'Asia/Kolkata');
  assert.equal(names('india')[0], 'Asia/Kolkata');
  assert.equal(names('new york')[0], 'America/New_York');
  assert.equal(names('Asia/Kol')[0], 'Asia/Kolkata');
  assert.equal(names('asia kol')[0], 'Asia/Kolkata');
});

ok('other names and abbreviations people type are found, but only the zone name is offered', () => {
  assert.equal(names('calcutta')[0], 'Asia/Kolkata');
  assert.equal(names('IST')[0], 'Asia/Kolkata');
  assert.equal(names('kiev')[0], 'Europe/Kyiv');
  assert.equal(names('katmandu')[0], 'Asia/Kathmandu');
  assert.equal(names('est')[0], 'America/New_York');
});

ok('a country with several zones lists them all, by name', () => {
  const r = names('australia', 30);
  assert.ok(r.includes('Australia/Sydney') && r.includes('Australia/Perth') && r.includes('Australia/Adelaide'));
  assert.ok(names('germany').includes('Europe/Berlin'));
});

ok('a city that starts with the text comes before one that only contains it', () => {
  const r = names('new');
  assert.ok(r.indexOf('America/New_York') >= 0 && r.indexOf('America/New_York') < 5);
});

ok('fixed offsets: UTC+5 means five hours ahead (the Etc zone has the opposite sign)', () => {
  assert.equal(names('utc+5')[0], 'Etc/GMT-5');
  assert.equal(names('UTC-5')[0], 'Etc/GMT+5');
  assert.equal(names('gmt+5')[0], 'Etc/GMT-5');
  assert.equal(names('UTC+05:00')[0], 'Etc/GMT-5');
  assert.equal(names('Etc/GMT-5')[0], 'Etc/GMT-5');                             // the full name still finds its own zone
  assert.equal(names('etc/gmt+5')[0], 'Etc/GMT+5');
  assert.equal(names('utc')[0], 'UTC');
  assert.equal(names('+8')[0], 'Etc/GMT-8');
  assert.equal(offsetMinutes('Etc/GMT-5'), 300);
  assert.equal(offsetMinutes('Etc/GMT+5'), -300);
});

ok('empty text, and text that matches nothing, give no suggestions', () => {
  assert.deepEqual(names(''), []);
  assert.deepEqual(names('   '), []);
  assert.deepEqual(names('zzzzqq'), []);
});

ok('the limit is kept', () => {
  assert.equal(searchZones(Z, 'a', 5).length, 5);
  assert.ok(searchZones(Z, 'a').length <= 10);
});

ok('offsets: half-hour and 45-minute zones, UTC, and daylight saving', () => {
  const winter = new Date(Date.UTC(2026, 0, 15, 12));
  const summer = new Date(Date.UTC(2026, 6, 15, 12));
  assert.equal(offsetMinutes('Asia/Kolkata', winter), 330);
  assert.equal(offsetMinutes('Asia/Kathmandu', winter), 345);
  assert.equal(offsetMinutes('Australia/Adelaide', winter), 630);
  assert.equal(offsetMinutes('Europe/Berlin', winter), 60);
  assert.equal(offsetMinutes('Europe/Berlin', summer), 120);
  assert.equal(offsetMinutes('UTC', winter), 0);
  assert.equal(offsetMinutes('America/New_York', summer), -240);
  assert.equal(offsetMinutes('Foo/Bar'), null);
});

ok('offsets are written as UTC+hh:mm', () => {
  assert.equal(formatOffset(330), 'UTC+05:30');
  assert.equal(formatOffset(345), 'UTC+05:45');
  assert.equal(formatOffset(-180), 'UTC-03:00');
  assert.equal(formatOffset(0), 'UTC');
  assert.equal(formatOffset(-570), 'UTC-09:30');
});

ok('a zone is described with its offset and whether daylight saving changes it', () => {
  const winter = new Date(Date.UTC(2026, 0, 15, 12));
  assert.deepEqual(describeZone('Asia/Kolkata', winter), { offset: 'UTC+05:30', daylight: false });
  assert.deepEqual(describeZone('Europe/Berlin', winter), { offset: 'UTC+01:00', daylight: true });
  assert.deepEqual(describeZone('Australia/Adelaide', winter), { offset: 'UTC+10:30', daylight: true });
  assert.equal(describeZone('Foo/Bar'), null);
});

ok('the name is checked: known, wrong capitals, unknown, empty', () => {
  assert.deepEqual(checkZone(Z, 'Asia/Kolkata'), { state: 'ok' });
  assert.deepEqual(checkZone(Z, ' Asia/Kolkata '), { state: 'ok' });
  assert.deepEqual(checkZone(Z, 'UTC'), { state: 'ok' });
  assert.deepEqual(checkZone(Z, 'Etc/GMT-5'), { state: 'ok' });
  assert.deepEqual(checkZone(Z, 'Asia/Calcutta'), { state: 'ok' });                 // an older name R still knows
  assert.deepEqual(checkZone(Z, 'asia/kolkata'), { state: 'case', suggestion: 'Asia/Kolkata' });
  assert.deepEqual(checkZone(Z, 'Foo/Bar'), { state: 'unknown' });
  assert.deepEqual(checkZone(Z, 'IST'), { state: 'unknown' });                       // an abbreviation, not a zone name (R reads it as UTC)
  assert.deepEqual(checkZone(Z, 'PST'), { state: 'unknown' });
  assert.deepEqual(checkZone(Z, 'EST'), { state: 'ok' });                            // but EST is a zone name R knows
  assert.deepEqual(checkZone(Z, 'US/Eastern'), { state: 'ok' });
  assert.deepEqual(checkZone(Z, 'Mars/Olympus'), { state: 'unknown' });
  assert.deepEqual(checkZone(Z, ''), { state: 'empty' });
  assert.deepEqual(checkZone(Z, '   '), { state: 'empty' });
});

console.log(`all ${n} time zone tests passed`);
