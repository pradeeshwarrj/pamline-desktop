/**
 * Time zones for the Project step: suggestions while typing, a check of the name, and the offset from UTC.
 * Plain functions with no Svelte and no imports, so they can be tested on their own (scripts/test-timezones.ts);
 * the list of zones is given to `makeZones` (the app does that in timeZoneSet.ts).
 *
 * The zones are the IANA names pamline and R use ("Asia/Kolkata"). pamline reads the date and time in each file
 * name as local time in this zone; a name R does not know is read as UTC without an error, which is why the
 * name is checked here.
 */

export interface ZoneOption {
  /** what is written in the settings */
  name: string;
  /** '' for UTC and the fixed offsets */
  country: string;
  note: string;
  /** a fixed offset from UTC (no daylight saving) */
  fixed: boolean;
  /** position in the list, for equal matches */
  order: number;
  // for searching
  nName: string;
  nCity: string;
  nCountry: string;
  hay: string;
  extra: string[];
  exact: string[];
}

export interface ZoneSet {
  list: readonly ZoneOption[];
  byName: Map<string, ZoneOption>;
  byLower: Map<string, ZoneOption>;
}

/** Lower case, no accents, and everything that is not a letter or digit as one space (the same as recallLogic's normalizeName). */
export function normalizeText(text: string): string {
  return text.normalize('NFD').replace(/[̀-ͯ]/g, '').normalize('NFC').toLowerCase()
    .replace(/[^\p{L}\p{N}\p{M}]+/gu, ' ').trim();
}

/** Other names people type for a zone (searched, never written to the settings). */
const ALSO_CALLED: Record<string, string[]> = {
  'Asia/Kolkata': ['calcutta', 'bombay', 'mumbai', 'delhi', 'india standard time', 'ist'],
  'Asia/Kathmandu': ['katmandu'],
  'Asia/Yangon': ['rangoon', 'myanmar'],
  'Asia/Ho_Chi_Minh': ['saigon'],
  'Asia/Dhaka': ['dacca'],
  'Europe/Kyiv': ['kiev'],
  'America/New_York': ['eastern', 'est', 'edt', 'new york city'],
  'America/Chicago': ['central', 'cst', 'cdt'],
  'America/Denver': ['mountain', 'mst', 'mdt'],
  'America/Los_Angeles': ['pacific', 'pst', 'pdt'],
  'Europe/London': ['gmt', 'bst', 'britain', 'uk'],
  'Europe/Berlin': ['cet', 'cest', 'central european'],
  'Asia/Tokyo': ['jst'],
  'Australia/Sydney': ['aest', 'aedt'],
  'Asia/Shanghai': ['china', 'beijing', 'cst'],
  'Asia/Singapore': ['sgt']
};

const FIXED_FIRST = -12;
const FIXED_LAST = 14;

function option(name: string, country: string, note: string, fixed: boolean, order: number, extra: string[], exact: string[], words = ''): ZoneOption {
  const city = name.split('/').pop() ?? name;
  const nName = normalizeText(name);
  const nCountry = normalizeText(country);
  const nExtra = extra.map(normalizeText);
  return {
    name, country, note, fixed, order,
    nName, nCity: normalizeText(city), nCountry,
    hay: [nName, nCountry, normalizeText(note), normalizeText(words), ...nExtra].filter(Boolean).join(' '),
    extra: nExtra, exact
  };
}

const sign = (k: number) => (k > 0 ? '+' : '-');
const fixedName = (k: number) => `Etc/GMT${k > 0 ? '-' : '+'}${Math.abs(k)}`;   // note the reversed sign of the Etc zones

/** The zones to suggest: `list` ([name, country, note]), plus UTC and the fixed offsets from UTC-12 to UTC+14. */
export function makeZones(list: readonly (readonly [string, string, string])[]): ZoneSet {
  const out: ZoneOption[] = list.map(([name, country, note], i) =>
    option(name, country, note, false, i, ALSO_CALLED[name] ?? [], []));
  out.push(option('UTC', '', 'Universal time, no daylight saving', true, 9999, ['gmt', 'zulu', 'greenwich'],
    ['utc', 'gmt', 'z', 'zulu', 'utc+0', 'utc-0', 'gmt+0', '+0', '0'], 'universal coordinated time'));
  for (let k = FIXED_FIRST; k <= FIXED_LAST; k++) {
    if (k === 0) continue;
    const a = Math.abs(k);
    const label = `UTC${sign(k)}${a}`;
    const z = option(fixedName(k), '', `${label}, fixed offset, no daylight saving`, true, 10000 + k - FIXED_FIRST, [],
      [label.toLowerCase(), `gmt${sign(k)}${a}`, `${sign(k)}${a}`, `utc${sign(k)}${String(a).padStart(2, '0')}`, `utc${sign(k)}${a}:00`,
       `utc${sign(k)}${String(a).padStart(2, '0')}:00`], `utc gmt ${a} fixed offset`);
    // "Etc/GMT+5" is five hours BEHIND UTC, but "GMT+5" in everyday writing means ahead: the name itself is not
    // matched by its city part (typing "gmt+5" finds UTC+5), only by its whole text
    z.nName = '';
    z.nCity = '';
    z.exact.push(z.name.toLowerCase());
    out.push(z);
  }
  return {
    list: out,
    byName: new Map(out.map((z) => [z.name, z])),
    byLower: new Map(out.map((z) => [z.name.toLowerCase(), z]))
  };
}

/** The suggestions for what was typed, best first (nothing for an empty text). */
export function searchZones(zones: ZoneSet, query: string, limit = 10): ZoneOption[] {
  const q = normalizeText(query);
  const compact = query.trim().toLowerCase().replace(/\s+/g, '');
  if (!q && !compact) return [];
  const tokens = q ? q.split(' ') : [];
  const found: { z: ZoneOption; rank: number }[] = [];
  for (const z of zones.list) {
    let rank = -1;
    if (z.exact.includes(compact) || z.nName === q || z.nCity === q || z.nCountry === q || z.extra.includes(q)) rank = 0;
    else if (tokens.length && tokens.every((tk) => z.hay.includes(tk))) {
      if (z.nCity.startsWith(q) || z.nName.startsWith(q)) rank = 1;
      else if (z.nCountry.startsWith(q)) rank = 2;
      else if (z.extra.some((e) => e.startsWith(q))) rank = 2;
      else if (tokens.every((tk) => z.hay.split(' ').some((w) => w.startsWith(tk)))) rank = 3;
      else rank = 4;
    }
    if (rank >= 0) found.push({ z, rank });
  }
  found.sort((a, b) => a.rank - b.rank || a.z.order - b.z.order);
  return found.slice(0, limit).map((f) => f.z);
}

/** Minutes ahead of UTC at a moment, or null when the browser does not know the name. */
export function offsetMinutes(name: string, at: Date = new Date()): number | null {
  try {
    const f = new Intl.DateTimeFormat('en-US', {
      timeZone: name, hourCycle: 'h23', year: 'numeric', month: 'numeric', day: 'numeric',
      hour: 'numeric', minute: 'numeric', second: 'numeric'
    });
    const p: Record<string, string> = {};
    for (const part of f.formatToParts(at)) p[part.type] = part.value;
    const local = Date.UTC(Number(p.year), Number(p.month) - 1, Number(p.day), Number(p.hour) % 24, Number(p.minute), Number(p.second));
    return Math.round((local - Math.floor(at.getTime() / 1000) * 1000) / 60000);
  } catch {
    return null;
  }
}

/** "UTC+05:30", "UTC-03:00", "UTC". */
export function formatOffset(minutes: number): string {
  if (minutes === 0) return 'UTC';
  const a = Math.abs(minutes);
  return `UTC${minutes < 0 ? '-' : '+'}${String(Math.floor(a / 60)).padStart(2, '0')}:${String(a % 60).padStart(2, '0')}`;
}

export interface ZoneInfo {
  /** the offset now, for example "UTC+01:00" */
  offset: string;
  /** the offset changes during the year (daylight saving) */
  daylight: boolean;
}

/** The offset of a zone now, and whether it changes with daylight saving; null for an unknown name. */
export function describeZone(name: string, now: Date = new Date()): ZoneInfo | null {
  const here = offsetMinutes(name, now);
  if (here === null) return null;
  const year = now.getUTCFullYear();
  const winter = offsetMinutes(name, new Date(Date.UTC(year, 0, 15, 12)));
  const summer = offsetMinutes(name, new Date(Date.UTC(year, 6, 15, 12)));
  return { offset: formatOffset(here), daylight: winter !== null && summer !== null && winter !== summer };
}

export type ZoneCheck =
  | { state: 'empty' }
  | { state: 'ok' }
  /** known, but written with other capital letters (R is case-sensitive on most systems) */
  | { state: 'case'; suggestion: string }
  | { state: 'unknown' };

/** Plain names without an area that R knows. Browsers also accept old three-letter abbreviations (IST, PST, ...) that R does not. */
const PLAIN_NAMES = new Set(['UTC', 'GMT', 'EST', 'MST', 'HST', 'CET', 'EET', 'WET', 'MET', 'EST5EDT', 'CST6CDT', 'MST7MDT', 'PST8PDT']);

/** Whether what was typed is a time zone name. */
export function checkZone(zones: ZoneSet, text: string): ZoneCheck {
  const name = text.trim();
  if (!name) return { state: 'empty' };
  if (zones.byName.has(name)) return { state: 'ok' };
  const same = zones.byLower.get(name.toLowerCase());
  if (same) return { state: 'case', suggestion: same.name };
  // older names (Asia/Calcutta, US/Eastern) have the form Area/City; the browser is asked about those only
  if (!name.includes('/')) return PLAIN_NAMES.has(name) ? { state: 'ok' } : { state: 'unknown' };
  return offsetMinutes(name) === null ? { state: 'unknown' } : { state: 'ok' };
}
