/** Time left of a Detect run, from the hours of audio read so far (files differ a lot in length, so files done says little). */

/** Seconds as "h:mm" (rounded up to the minute, so a run that is nearly done does not read 0:00). */
export function hmm(seconds: number): string {
  const minutes = Math.max(0, Math.ceil(seconds / 60));
  return `${Math.floor(minutes / 60)}:${String(minutes % 60).padStart(2, '0')}`;
}

/** Hours with one decimal ("3.5"), for "x of y h audio". */
export const hours = (seconds: number): string => (Math.max(0, seconds) / 3600).toFixed(1);

export interface AudioEta {
  doneH: string;
  totalH: string;
  /** ETA as h:mm, or null until some audio is finished. */
  eta: string | null;
  /** Audio seconds read per second of work (the "x real time" figure), or null. */
  speed: number | null;
}

/**
 * @param totalS audio seconds the run has to read (null when the bridge could not say, or for a test run)
 * @param doneS audio seconds finished so far in this run
 * @param elapsedMs time since the main work started
 */
export function audioEta(totalS: number | null, doneS: number, elapsedMs: number): AudioEta | null {
  if (totalS === null || !(totalS > 0)) return null;
  const done = Math.min(Math.max(0, doneS), totalS);
  const speed = done > 0 && elapsedMs > 0 ? done / (elapsedMs / 1000) : null;
  return {
    doneH: hours(done),
    totalH: hours(totalS),
    eta: speed ? hmm((totalS - done) / speed) : null,
    speed: speed ? Math.round(speed * 10) / 10 : null
  };
}
