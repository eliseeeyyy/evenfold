// UK dates and times. Cloudflare's clock is in UTC, but the Daily Fold and the daily
// Claude cap follow UK days (which shift by an hour in summer).

const ukParts = new Intl.DateTimeFormat("en-GB", {
  timeZone: "Europe/London",
  year: "numeric",
  month: "2-digit",
  day: "2-digit",
  hour: "2-digit",
  hourCycle: "h23",
});

function parts(date: Date): Record<string, string> {
  return Object.fromEntries(ukParts.formatToParts(date).map((part) => [part.type, part.value]));
}

/** Today's date in the UK, e.g. "2026-12-06". */
export function ukDate(date = new Date()): string {
  const { year, month, day } = parts(date);
  return `${year}-${month}-${day}`;
}

/** The hour in the UK right now, 0–23. */
export function ukHour(date = new Date()): number {
  return Number(parts(date).hour);
}
