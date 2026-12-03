import { useEffect, useMemo, useRef, useState } from "react";
import type { Bundle } from "../types";
import { lastAtOrBefore, tickToPrice, usd, when, day, weightPct } from "../format";

/** Width of a container element, kept current. */
export function useWidth<T extends HTMLElement>(): [React.RefObject<T | null>, number] {
  const ref = useRef<T>(null);
  const [w, setW] = useState(720);
  useEffect(() => {
    if (!ref.current) return;
    const ro = new ResizeObserver((es) => setW(Math.max(280, Math.floor(es[0].contentRect.width))));
    ro.observe(ref.current);
    return () => ro.disconnect();
  }, []);
  return [ref, w];
}

export const seriesVar = (curatorId: number) => `var(--h${curatorId})`;

interface Band {
  sleeve: number;
  curatorId: number;
  from: number;
  to: number;
  lo: number;
  hi: number;
}

/** Each curator sleeve's range through time: settlement records plus every accepted move, until it leaves. */
export function rangeBands(b: Bundle, end: number): Band[] {
  const out: Band[] = [];
  for (const s of b.sleeves) {
    if (s.kind === "passive") continue;
    const steps: { ts: number; lo: number; hi: number; gone?: boolean }[] = [];
    s.epoch.forEach((_, i) => {
      const ts = b.epochs.ts[b.epochs.epoch.indexOf(s.epoch[i])];
      const gone = s.status[i] === "Demoted" || s.status[i] === "Exited";
      steps.push({ ts, lo: s.lower[i], hi: s.upper[i], gone });
    });
    for (const m of b.moves) if (m.sleeve === s.id && m.accepted) steps.push({ ts: m.ts, lo: m.lower, hi: m.upper });
    steps.sort((x, y) => x.ts - y.ts);
    for (let i = 0; i < steps.length; i++) {
      const st = steps[i];
      if (st.gone) break;
      const to = i + 1 < steps.length ? steps[i + 1].ts : end;
      if (to > st.ts) out.push({ sleeve: s.id, curatorId: s.curator_id, from: st.ts, to, lo: st.lo, hi: st.hi });
    }
  }
  return out;
}

const M = { l: 56, r: 16, t: 12, b: 28 };

interface TimeProps {
  bundle: Bundle;
  playhead: number;
  onScrub: (ts: number) => void;
}

export function RaceChart({ bundle, playhead, onScrub, mine }: TimeProps & { mine?: { lower: number; upper: number } }) {
  const [ref, width] = useWidth<HTMLDivElement>();
  // Beside the standings the two charts are as tall as they are, so neither column ends in a hole.
  const height = width > 760 ? Math.round(Math.min(480, width * 0.52)) : width > 560 ? 400 : 260;
  const { ts, tick } = bundle.price;
  const t0 = ts[0];
  const t1 = ts[ts.length - 1];
  const prices = useMemo(() => tick.map(tickToPrice), [tick]);
  const lo = Math.min(...prices) * 0.985;
  const hi = Math.max(...prices) * 1.015;
  const x = (t: number) => M.l + ((t - t0) / (t1 - t0)) * (width - M.l - M.r);
  const y = (p: number) => M.t + (1 - (p - lo) / (hi - lo)) * (height - M.t - M.b);
  const bands = useMemo(() => rangeBands(bundle, t1), [bundle, t1]);
  const iPlay = lastAtOrBefore(ts, playhead);
  const [hover, setHover] = useState<number | null>(null);

  const path = useMemo(() => {
    let d = "";
    for (let i = 0; i <= iPlay; i++) d += (i ? "L" : "M") + x(ts[i]).toFixed(1) + "," + y(prices[i]).toFixed(1);
    return d;
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [iPlay, width, height, prices]);
  const ghost = useMemo(() => {
    let d = "";
    for (let i = 0; i < ts.length; i++) d += (i ? "L" : "M") + x(ts[i]).toFixed(1) + "," + y(prices[i]).toFixed(1);
    return d;
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [width, height, prices]);

  const yTicks = niceTicks(lo, hi, 5);
  const days = dayTicks(t0, t1, width < 520 ? 7 : 4);
  const tAt = (px: number) => t0 + ((px - M.l) / (width - M.l - M.r)) * (t1 - t0);

  const hi_ = hover == null ? -1 : lastAtOrBefore(ts, hover);
  const hp = hi_ >= 0 ? prices[hi_] : 0;
  const inRange = hi_ >= 0 ? bands.filter((bd) => bd.from <= ts[hi_] && bd.to > ts[hi_]) : [];

  return (
    <div ref={ref} className="chart">
      <svg
        width={width}
        height={height}
        role="img"
        aria-label="Real ETH/USDC price with each curator's range over time"
        onPointerMove={(e) => {
          const r = (e.currentTarget as SVGSVGElement).getBoundingClientRect();
          const px = e.clientX - r.left;
          if (px >= M.l && px <= width - M.r) setHover(tAt(px));
        }}
        onPointerLeave={() => setHover(null)}
        onClick={(e) => {
          const r = (e.currentTarget as SVGSVGElement).getBoundingClientRect();
          onScrub(Math.min(t1, Math.max(t0, tAt(e.clientX - r.left))));
        }}
      >
        {yTicks.map((p) => (
          <g key={p}>
            <line className="grid" x1={M.l} x2={width - M.r} y1={y(p)} y2={y(p)} />
            <text className="axis" x={M.l - 8} y={y(p)} dy="0.32em" textAnchor="end">
              {usd(p)}
            </text>
          </g>
        ))}
        {days.map((t) => (
          <text key={t} className="axis" x={x(t)} y={height - 8} textAnchor="middle">
            {day(t)}
          </text>
        ))}
        <clipPath id="plot">
          <rect x={M.l} y={M.t} width={width - M.l - M.r} height={height - M.t - M.b} />
        </clipPath>
        <g clipPath="url(#plot)">
          {bands
            .filter((bd) => bd.from <= playhead)
            .map((bd, i) => {
              const top = y(tickToPrice(bd.hi));
              const bot = y(tickToPrice(bd.lo));
              const x0 = x(bd.from);
              const x1 = x(Math.min(bd.to, playhead));
              const w = Math.max(1, x1 - x0);
              return (
                <g key={i}>
                  <rect className="band" x={x0} width={w} y={top} height={Math.max(1.5, bot - top)} fill={seriesVar(bd.curatorId)} />
                  <line className="band-edge" x1={x0} x2={x0 + w} y1={top} y2={top} stroke={seriesVar(bd.curatorId)} />
                  <line className="band-edge" x1={x0} x2={x0 + w} y1={bot} y2={bot} stroke={seriesVar(bd.curatorId)} />
                </g>
              );
            })}
          {mine && (
            <rect className="mine" x={M.l} width={width - M.l - M.r} y={y(tickToPrice(mine.upper))} height={y(tickToPrice(mine.lower)) - y(tickToPrice(mine.upper))} />
          )}
          <path d={ghost} className="price-ghost" />
          <path d={path} className="price" />
        </g>
        <line className="playhead" x1={x(playhead)} x2={x(playhead)} y1={M.t} y2={height - M.b} />
        {hover != null && hi_ >= 0 && (
          <g pointerEvents="none">
            <line className="crosshair" x1={x(ts[hi_])} x2={x(ts[hi_])} y1={M.t} y2={height - M.b} />
            <circle cx={x(ts[hi_])} cy={y(hp)} r={4} className="dot" />
          </g>
        )}
      </svg>
      {hover != null && hi_ >= 0 && (
        <div className="tooltip" style={{ left: Math.min(x(ts[hi_]) + 12, width - 210), top: 8 }}>
          <div className="tt-when">{when(ts[hi_])}</div>
          <div className="tt-price">{usd(hp)} per ETH</div>
          {inRange.length > 0 ? (
            inRange.map((bd) => (
              <div key={bd.sleeve} className="tt-row">
                <span className="chip" style={{ background: seriesVar(bd.curatorId) }} />
                {usd(tickToPrice(bd.lo))}–{usd(tickToPrice(bd.hi))}
                {tickToPrice(bd.lo) <= hp && hp < tickToPrice(bd.hi) ? ", in range" : ", out of range"}
              </div>
            ))
          ) : (
            <div className="tt-row muted">No curator range yet</div>
          )}
        </div>
      )}
    </div>
  );
}

export function CapitalChart({ bundle, playhead, onScrub }: TimeProps) {
  const [ref, width] = useWidth<HTMLDivElement>();
  const height = width > 760 ? 270 : width > 560 ? 240 : 180;
  const t0 = bundle.price.ts[0];
  const t1 = bundle.price.ts[bundle.price.ts.length - 1];
  const x = (t: number) => M.l + ((t - t0) / (t1 - t0)) * (width - M.l - M.r);
  const y = (w: number) => M.t + (1 - w) * (height - M.t - M.b);
  const ets = bundle.epochs.ts;
  const sl = [...bundle.sleeves].sort((a, b) => a.curator_id - b.curator_id);
  const iPlay = lastAtOrBefore(ets, playhead);
  const [hover, setHover] = useState<number | null>(null);

  // weight of sleeve s at epoch index k (0 if the sleeve has no row there)
  const wAt = (s: (typeof sl)[number], k: number) => {
    const j = s.epoch.indexOf(bundle.epochs.epoch[k]);
    return j >= 0 ? s.weight[j] : 0;
  };
  const layers = sl.map((s, li) => {
    const top: string[] = [];
    const bot: string[] = [];
    for (let k = 0; k <= iPlay; k++) {
      let below = 0;
      for (let m = 0; m < li; m++) below += wAt(sl[m], k);
      const xx = x(ets[k]);
      const xn = k + 1 <= iPlay ? x(ets[k + 1]) : x(Math.min(playhead, t1));
      top.push(`${xx.toFixed(1)},${y(below + wAt(s, k)).toFixed(1)} ${xn.toFixed(1)},${y(below + wAt(s, k)).toFixed(1)}`);
      bot.unshift(`${xn.toFixed(1)},${y(below).toFixed(1)} ${xx.toFixed(1)},${y(below).toFixed(1)}`);
    }
    return { s, d: iPlay >= 0 ? "M" + top.join(" L") + " L" + bot.join(" L") + " Z" : "" };
  });
  const k = hover == null ? -1 : lastAtOrBefore(ets, hover);

  return (
    <div ref={ref} className="chart">
      <svg
        width={width}
        height={height}
        role="img"
        aria-label="Capital weight of each sleeve over time"
        onPointerMove={(e) => {
          const r = (e.currentTarget as SVGSVGElement).getBoundingClientRect();
          const px = e.clientX - r.left;
          if (px >= M.l && px <= width - M.r) setHover(t0 + ((px - M.l) / (width - M.l - M.r)) * (t1 - t0));
        }}
        onPointerLeave={() => setHover(null)}
        onClick={(e) => {
          const r = (e.currentTarget as SVGSVGElement).getBoundingClientRect();
          onScrub(Math.min(t1, Math.max(t0, t0 + ((e.clientX - r.left - M.l) / (width - M.l - M.r)) * (t1 - t0))));
        }}
      >
        {[0, 0.5, 1].map((w) => (
          <g key={w}>
            <line className="grid" x1={M.l} x2={width - M.r} y1={y(w)} y2={y(w)} />
            <text className="axis" x={M.l - 8} y={y(w)} dy="0.32em" textAnchor="end">
              {w * 100}%
            </text>
          </g>
        ))}
        {layers.map(({ s, d }) => d && <path key={s.id} d={d} className="area" fill={seriesVar(s.curator_id)} />)}
        <line className="playhead" x1={x(playhead)} x2={x(playhead)} y1={M.t} y2={height - M.b} />
        {k >= 0 && <line className="crosshair" x1={x(ets[k])} x2={x(ets[k])} y1={M.t} y2={height - M.b} />}
      </svg>
      {k >= 0 && (
        <div className="tooltip" style={{ left: Math.min(x(ets[k]) + 12, width - 210), top: 8 }}>
          <div className="tt-when">Settlement {bundle.epochs.epoch[k]}, {when(ets[k])}</div>
          {sl.map((s) => (
            <div key={s.id} className="tt-row">
              <span className="chip" style={{ background: seriesVar(s.curator_id) }} />
              {s.label}: {weightPct(wAt(s, k))}
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

function niceTicks(lo: number, hi: number, n: number): number[] {
  const raw = (hi - lo) / n;
  const mag = Math.pow(10, Math.floor(Math.log10(raw)));
  const step = [1, 2, 2.5, 5, 10].map((m) => m * mag).find((s) => s >= raw) ?? raw;
  const out: number[] = [];
  for (let v = Math.ceil(lo / step) * step; v <= hi; v += step) out.push(v);
  return out;
}

function dayTicks(t0: number, t1: number, everyDays: number): number[] {
  const out: number[] = [];
  const first = Math.ceil(t0 / 86400) * 86400;
  for (let t = first; t <= t1; t += everyDays * 86400) out.push(t);
  return out;
}
