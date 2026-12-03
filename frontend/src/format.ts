// Display helpers. Prices are USDC per ETH for an 18/6-decimal pair: 1.0001^tick * 1e12.

export const tickToPrice = (tick: number): number => Math.pow(1.0001, tick) * 1e12;

export const usd = (p: number): string =>
  "$" + p.toLocaleString("en-US", { maximumFractionDigits: p < 100 ? 2 : 0 });

export const pct = (x: number, digits = 2): string => (x >= 0 ? "+" : "−") + Math.abs(x * 100).toFixed(digits) + "%";

export const weightPct = (w: number): string => (w * 100).toFixed(1) + "%";

// Dates are UTC and spelled out here: Intl's en-GB writes "Sept" beside eleven three-letter months.
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const utc = (ts: number) => new Date(ts * 1000);
/** The month of an ISO month or date, "2025-02" or longer: "Feb". */
export const monthName = (iso: string): string => MONTHS[Number(iso.slice(5, 7)) - 1];
/** "19 Feb" */
export const day = (ts: number): string => utc(ts).getUTCDate() + " " + MONTHS[utc(ts).getUTCMonth()];
/** "19 Feb, 08:23 UTC" */
export const when = (ts: number): string => day(ts) + ", " + utc(ts).toISOString().slice(11, 16) + " UTC";
/** "19 Feb to 21 Mar 2025" */
export const span = (from: number, to: number): string => `${day(from)} to ${day(to)} ${utc(to).getUTCFullYear()}`;

export const short = (hex: string, n = 6): string => hex.slice(0, 2 + n) + "…" + hex.slice(-4);

/** Index of the last element of a sorted array that is <= x (or -1). */
export function lastAtOrBefore(xs: number[], x: number): number {
  let lo = 0;
  let hi = xs.length - 1;
  let ans = -1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (xs[mid] <= x) {
      ans = mid;
      lo = mid + 1;
    } else hi = mid - 1;
  }
  return ans;
}
