/** The zones the app suggests: the generated list (timeZoneList.ts) made ready for searching, with short names for the screens. */
import { TIME_ZONES } from './timeZoneList';
import { checkZone, makeZones, searchZones } from './timeZones';

const zones = makeZones(TIME_ZONES);

/** Suggestions for what was typed in the time zone box. */
export const suggestZones = (query: string, limit = 8) => searchZones(zones, query, limit);

/** Whether what was typed is a time zone name (see checkZone). */
export const checkZoneName = (text: string) => checkZone(zones, text);
