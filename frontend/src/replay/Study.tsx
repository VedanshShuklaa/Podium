import { useEffect, useState } from "react";
import { monthName, pct } from "../format";

// The 20-window study (docs/study.md). Every number comes from public/study.json, which `pipeline.study table` writes.

type Compare = { wins: number; n: number; mean: number; median: number };
type Window = { from: number; eth: number; vault: number; passive: number; average: number; worst: number; best: number };
type Study = {
  windows: Window[];
  swaps: number;
  volume_usdc: number;
  vs_average: Compare;
  vs_average_without_reckless: Compare;
  vs_passive: Compare;
  learning: Compare;
  firing_five: Compare;
  follow: Record<"three-stake3" | "three-entry5", Compare>;
  big_moves: { half: number; calm: number; wild: number };
  protection: Record<"one_of_three" | "without_reckless" | "vault", { n: number; over_10: number; worst: number }>;
  long: { from: number; to: number; vault: number; passive: number };
};

/** "Feb 25" */
const month = (ts: number) => {
  const iso = new Date(ts * 1000).toISOString();
  return monthName(iso) + " " + iso.slice(2, 4);
};
const pts = (x: number, d = 1) => Math.abs(x * 100).toFixed(d);
const W = 960;
const H = 400;
const BOX = { l: 56, r: 16, t: 20, b: 44 };

interface Pick {
  /** First settlement of the window that is playing above, and how to play another one. */
  at: number | undefined;
  play: (from: number) => void;
}

function Chart({ ws, at, play }: { ws: Window[] } & Pick) {
  const rel = ws.map((w) => ({
    v: (w.vault - w.passive) * 100,
    a: (w.average - w.passive) * 100,
    lo: (w.worst - w.passive) * 100,
    hi: (w.best - w.passive) * 100,
  }));
  const top = Math.ceil(Math.max(0, ...rel.map((r) => r.hi)) / 10) * 10;
  const bottom = Math.floor(Math.min(0, ...rel.map((r) => r.lo)) / 10) * 10;
  const x = (i: number) => BOX.l + ((W - BOX.l - BOX.r) * (i + 0.5)) / ws.length;
  const y = (p: number) => BOX.t + ((H - BOX.t - BOX.b) * (top - p)) / (top - bottom);
  const ticks = Array.from({ length: (top - bottom) / 10 + 1 }, (_, k) => top - 10 * k);
  return (
    <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label="Twenty 30-day windows against a plain passive LP. The vault stays close to it; the average curator is usually far below.">
      {ws.map((w, i) => (
        <rect
          key={w.from}
          className={"window" + (w.from === at ? " on" : "")}
          x={x(i) - 21}
          y={BOX.t - 8}
          width={42}
          height={H - BOX.t - BOX.b + 16}
          rx={14}
          onClick={() => play(w.from)}
        >
          <title>
            {month(w.from)}: vault {pct(w.vault)}, plain LP {pct(w.passive)}, average curator {pct(w.average)}. Play it above.
          </title>
        </rect>
      ))}
      {ticks.map((t) => (
        <g key={t}>
          <line x1={BOX.l} x2={W - BOX.r} y1={y(t)} y2={y(t)} className={t === 0 ? "zero" : "grid"} />
          <text x={BOX.l - 10} y={y(t) + 4} textAnchor="end">
            {t === 0 ? "0" : (t > 0 ? "+" : "−") + Math.abs(t)}
          </text>
        </g>
      ))}
      {ws.map((w, i) => (
        <g key={w.from}>
          <line x1={x(i)} x2={x(i)} y1={y(rel[i].hi)} y2={y(rel[i].lo)} className="spread" />
          <circle cx={x(i)} cy={y(rel[i].a)} r={4.5} className="avg" />
          <circle cx={x(i)} cy={y(rel[i].v)} r={5.5} className="vlt" />
          {i % 2 === 0 && (
            <text x={x(i)} y={H - BOX.b + 22} textAnchor="middle">
              {month(w.from)}
            </text>
          )}
        </g>
      ))}
    </svg>
  );
}

export function StudySection({ at, play }: Pick) {
  const [s, setS] = useState<Study | null>(null);
  useEffect(() => {
    fetch(import.meta.env.BASE_URL + "study.json")
      .then((r) => (r.ok ? r.json() : Promise.reject(r.status)))
      .then(setS)
      .catch(() => setS(null)); // the section is extra evidence: without its file the page simply goes on without it
  }, []);
  if (!s) return null;
  return (
    <section className="study" aria-label="Twenty more windows">
      <h2>The 20 windows before October 2026</h2>
      <p className="verdict">
        {(s.swaps / 1e6).toFixed(1)} million more real swaps through the same frozen hook, in {s.windows.length} separate 30-day windows. The
        vault stayed close to a plain passive LP while the curators, picked one at a time, often did not. It still did not beat doing nothing.
      </p>
      <ul className="study-key">
        <li><i className="k-vault" />Vault</li>
        <li><i className="k-avg" />Average of the three curators</li>
        <li><i className="k-spread" />Best to worst curator</li>
      </ul>
      <div className="study-chart">
        <Chart ws={s.windows} at={at} play={play} />
      </div>
      <p className="small muted">
        Percentage points against a standalone full-range LP (the dark line), by the month each window starts. Click a window to play it above.
      </p>
      <dl className="run-facts">
        <dt>Against picking a curator blind</dt>
        <dd>
          The vault won {s.vs_average.wins} of {s.vs_average.n} windows, by {pts(s.vs_average.mean)} points on average. Leave out the deliberately
          reckless curator and it won {s.vs_average_without_reckless.wins}.
        </dd>
        <dt>A bad month</dt>
        <dd>
          Held alone for a month, one of the three ended more than 10 points behind a plain passive LP in {s.protection.one_of_three.over_10} of{" "}
          {s.protection.one_of_three.n} cases ({s.protection.without_reckless.over_10} of {s.protection.without_reckless.n} without the reckless
          one). The vault never did: its worst month was {pts(s.protection.vault.worst)} points behind.
        </dd>
        <dt>Against a plain passive LP</dt>
        <dd>
          It won {s.vs_passive.wins} of {s.vs_passive.n}, and was {pts(s.vs_passive.mean)} points behind on average.
        </dd>
        <dt>When it trails</dt>
        <dd>
          Mostly when ETH moves a lot, up or down: {pts(s.big_moves.calm)} points behind in the {s.big_moves.half} calmest windows,{" "}
          {pts(s.big_moves.wild)} in the {s.big_moves.half} wildest. Found after the fact.
        </dd>
        <dt>Firing and learning</dt>
        <dd>
          With five curators, firing was worth {pts(s.firing_five.mean)} points a window against never firing. Moving money by results added{" "}
          {pts(s.learning.mean, 2)}: the frozen rate is too slow to matter.
        </dd>
        <dt>What would help</dt>
        <dd>
          On the same windows, a stake big enough to cover the damage leaves the vault {pts(s.follow["three-stake3"].mean, 2)} points behind
          passive, and a smaller start {pts(s.follow["three-entry5"].mean, 2)}. The live vault keeps its original settings, because they can't
          be changed.
        </dd>
        <dt>One vault for 21 months</dt>
        <dd>
          {pct(s.long.vault)} against {pct(s.long.passive)} for the plain LP. Every curator was fired in the first weeks, and nobody new applies in
          a replay.
        </dd>
      </dl>
      <p className="small">
        <a href="https://github.com/VedanshShuklaa/Podium/blob/main/docs/study.md" target="_blank" rel="noopener">
          Every window, curator by curator
        </a>
        , with the plan that was written down before the first run.
      </p>
    </section>
  );
}
