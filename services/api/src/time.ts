// Calendar dates without a time ("2026-12-18") have to be pinned to a zone to
// become instants. Spindle lives in Israel, so that is the default.

export const HOME_ZONE = "Asia/Jerusalem";

/** Offset of `zone` from UTC at `instant`, in minutes (Israel: +120 or +180). */
export function zoneOffsetMinutes(instant: number, zone = HOME_ZONE): number {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: zone,
    hourCycle: "h23",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
  }).formatToParts(new Date(instant));
  const get = (type: string) => Number(parts.find((p) => p.type === type)!.value);
  const asUtc = Date.UTC(get("year"), get("month") - 1, get("day"), get("hour"), get("minute"), get("second"));
  return Math.round((asUtc - instant) / 60_000);
}

/** Midnight at the start of `date` (YYYY-MM-DD) in `zone`, as epoch ms. */
export function zonedMidnight(date: string, zone = HOME_ZONE): number {
  const [y, m, d] = date.split("-").map(Number) as [number, number, number];
  const naive = Date.UTC(y, m - 1, d);
  // Two passes settle the offset across a DST change.
  let instant = naive - zoneOffsetMinutes(naive, zone) * 60_000;
  instant = naive - zoneOffsetMinutes(instant, zone) * 60_000;
  return instant;
}

/** The calendar date of `instant` in `zone`, YYYY-MM-DD. */
export function zonedDate(instant: number, zone = HOME_ZONE): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone: zone, year: "numeric", month: "2-digit", day: "2-digit" }).format(
    new Date(instant),
  );
}
