// Display helpers. Prices are USDC per ETH for an 18/6-decimal pair: 1.0001^tick * 1e12.

export const tickToPrice = (tick: number): number => Math.pow(1.0001, tick) * 1e12;

export const usd = (p: number): string =>
  "$" + p.toLocaleString("en-US", { maximumFractionDigits: p < 100 ? 2 : 0 });

export const pct = (x: number, digits = 2): string => (x >= 0 ? "+" : "−") + Math.abs(x * 100).toFixed(digits) + "%";

export const weightPct = (w: number): string => (w * 100).toFixed(1) + "%";

const dateFmt = new Intl.DateTimeFormat("en-GB", {
  day: "numeric",
  month: "short",
  hour: "2-digit",
  minute: "2-digit",
  timeZone: "UTC",
});
export const when = (ts: number): string => dateFmt.format(new Date(ts * 1000)) + " UTC";

const dayFmt = new Intl.DateTimeFormat("en-GB", { day: "numeric", month: "short", timeZone: "UTC" });
export const day = (ts: number): string => dayFmt.format(new Date(ts * 1000));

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
