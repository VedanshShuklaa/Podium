// "Can you beat doing nothing?": one slice that keeps a range of your choice for a replayed month, in the browser. It uses the
// month's real prices every 15 minutes and how far they travelled in between, which is what LP fees depend on.

import type { Bundle } from "../types";
import { lastAtOrBefore } from "../format";

const FEE = 0.0005 / 0.9995;
const CLAMP = 0.05; // the most one settlement can add to a record
const FIRED = -0.1;
const sq = (tick: number) => Math.pow(1.0001, tick / 2);

export interface Played {
  /** Return until the end, or until the hook would have fired you. */
  ret: number;
  record: number;
  firedAt: number | null;
}

export function play(b: Bundle, lower: number, upper: number): Played {
  const { ts, tick, path } = b.price;
  const passive = b.sleeves[0];
  const [lo, hi] = [sq(lower), sq(upper)];
  const at = (p: number) => {
    const c = Math.min(Math.max(p, lo), hi);
    return [1 / c - 1 / hi, c - lo]; // token0 and token1 behind one unit of liquidity
  };
  let i = lastAtOrBefore(ts, b.epochs.ts[0]);
  const p0 = sq(tick[i]);
  let held = [0.5 / (p0 * p0), 0.5]; // a new curator gets the vault's mix: half and half by value
  const fit = (p: number) => {
    const [n0, n1] = at(p);
    const L = Math.min(n0 > 0 ? held[0] / n0 : Infinity, n1 > 0 ? held[1] / n1 : Infinity);
    return { L, idle: [held[0] - L * n0, held[1] - L * n1] };
  };
  let pos = fit(p0);
  let value = held[0] * Math.pow(1.0001, b.epochs.twap_tick[0]) + held[1];
  let [record, ret, e] = [0, 1, 1];
  for (; i + 1 < ts.length; i++) {
    const [a, p] = [sq(tick[i]), sq(tick[i + 1])];
    const inside = ((a > lo && a < hi ? 1 : 0) + (p > lo && p < hi ? 1 : 0)) / 2;
    const earned = (pos.L * FEE * inside * path![i + 1] * 1e-6) / 2;
    pos.idle = [pos.idle[0] + earned / p, pos.idle[1] + earned * p];
    const [n0, n1] = at(p);
    held = [pos.L * n0 + pos.idle[0], pos.L * n1 + pos.idle[1]];
    for (; e < b.epochs.ts.length && b.epochs.ts[e] <= ts[i + 1]; e++) {
      const was = value;
      value = held[0] * Math.pow(1.0001, b.epochs.twap_tick[e]) + held[1];
      ret *= value / was;
      record += Math.min(CLAMP, Math.log(value / was) - Math.log(passive.growth[e] || 1));
      if (record <= FIRED) return { ret: ret - 1, record, firedAt: b.epochs.ts[e] };
      pos = fit(p); // the settlement puts the fees back to work
    }
  }
  return { ret: ret - 1, record, firedAt: null };
}
