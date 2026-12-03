import { useMemo, useState } from "react";
import type { Bundle } from "../types";
import { day, pct, tickToPrice, usd } from "../format";
import { play } from "./play";

/** Hold one range for the whole month and see whether it beats the slice that nobody manages. */
export function Play({ bundle, onRange }: { bundle: Bundle; onRange: (r: { lower: number; upper: number }) => void }) {
  const [down, setDown] = useState(800);
  const [up, setUp] = useState(800);
  const start = bundle.epochs.twap_tick[0];
  const lower = Math.round((start - down) / 10) * 10;
  const upper = Math.round((start + up) / 10) * 10;
  const farthest = Number(bundle.config.maxCentreDistanceTicks);
  const refused = Math.abs(lower + upper - 2 * start) / 2 > farthest;
  const you = play(bundle, lower, upper);
  const beaten = bundle.summary.curators.filter((c) => c.sleeve !== 0 && you.record > c.final_record).length;
  // A coarse grid of the ranges the hook accepts: in some months nearly all of them win, in others none does.
  const tried = useMemo(() => {
    const won: boolean[] = [];
    for (let d = 60; d <= 9000; d += 340)
      for (let u = 60; u <= 9000; u += 340)
        if (Math.abs(u - d) / 2 <= farthest) won.push(play(bundle, start - d, start + u).record > 0);
    return won;
  }, [bundle, start, farthest]);
  const move = (set: (v: number) => void, l: number, u: number) => (e: React.ChangeEvent<HTMLInputElement>) => {
    const v = Number(e.target.value);
    set(v);
    onRange({ lower: l === 1 ? start - v : lower, upper: u === 1 ? start + v : upper });
  };
  return (
    <section className="play" aria-label="Can you beat doing nothing?">
      <div>
        <h2>Can you beat doing nothing?</h2>
        <p className="muted">Pick a range and hold it all month. You can see how the month went. The managers couldn't.</p>
        <label>
          <span>
            From <b>{usd(tickToPrice(lower))}</b>
          </span>
          <input type="range" min={60} max={9000} step={20} value={down} onChange={move(setDown, 1, 0)} />
        </label>
        <label>
          <span>
            To <b>{usd(tickToPrice(upper))}</b>
          </span>
          <input type="range" min={60} max={9000} step={20} value={up} onChange={move(setUp, 0, 1)} />
        </label>
      </div>
      <div aria-live="polite">
        {refused ? (
          <p className="play-verdict neg">The hook refuses that range.</p>
        ) : (
          <p className="play-verdict">{you.firedAt ? `Fired on ${day(you.firedAt)}.` : you.record > 0 ? "You beat doing nothing." : "Doing nothing won."}</p>
        )}
        {refused ? (
          <p>It is centred too far from the market price (rule 3). Bring the two ends closer to equal distances from {usd(tickToPrice(start))}.</p>
        ) : (
          <>
            <p>
              You made {pct(you.ret)}
              {you.firedAt ? " before that" : ""}. The slice nobody manages made {pct(bundle.summary.passive_return.value)} over the month. Your record
              against it: <b>{pct(you.record)}</b>. You did better than {beaten} of our 3 scripts.
            </p>
            <p>
              In this month {tried.filter(Boolean).length} of the {tried.length} ranges we tried beat doing nothing.
            </p>
            <p className="muted small">
              A sketch from 15-minute prices, with your slice on its own. For our Set and forget bot it came within 0.7 points of the real runs on
              average (5.2 at worst), and agreed on fired or not in all 22 months.
            </p>
          </>
        )}
      </div>
    </section>
  );
}
