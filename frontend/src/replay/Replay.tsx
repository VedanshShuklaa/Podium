import { Fragment, useEffect, useMemo, useRef, useState, type CSSProperties } from "react";
import type { Bundle, RunIndex, RunInfo, SleeveSeries } from "../types";
import { CapitalChart, RaceChart, seriesVar } from "./charts";
import { Play } from "./Play";
import { day, lastAtOrBefore, monthName, pct, short, span, tickToPrice, usd, weightPct, when } from "../format";
import { StudySection } from "./Study";
import "./replay.css";

const DATA = import.meta.env.BASE_URL + "data/";
const SPEEDS = [1, 4, 16];
const RULES: Record<number, string> = { 1: "rule 1", 2: "rule 2", 3: "rule 3", 4: "rule 4", 5: "rule 5" };

type Load = { state: "loading" } | { state: "empty"; why: string } | { state: "ready"; run: string; bundle: Bundle };

export function ReplayPage() {
  const [index, setIndex] = useState<RunIndex | null>(null);
  const [run, setRun] = useState<string>("");
  const [load, setLoad] = useState<Load>({ state: "loading" });

  useEffect(() => {
    fetch(DATA + "index.json")
      .then((r) => (r.ok ? r.json() : Promise.reject(r.status)))
      .then((ix: RunIndex) => {
        setIndex(ix);
        if (ix.runs.length === 0) setLoad({ state: "empty", why: "The run list is empty." });
        else setRun(ix.runs[0].id);
      })
      .catch(() => setLoad({ state: "empty", why: "No run list was found at data/index.json." }));
  }, []);

  useEffect(() => {
    if (!run) return;
    let stale = false;
    // The window on screen stays until the next one is here, so switching months never collapses the page.
    setLoad((l) => (l.state === "ready" ? l : { state: "loading" }));
    fetch(DATA + run + ".json")
      .then((r) => (r.ok ? r.json() : Promise.reject(r.status)))
      .then((bundle: Bundle) => stale || setLoad({ state: "ready", run, bundle }))
      .catch(() => stale || setLoad({ state: "empty", why: `The bundle for run "${run}" could not be loaded.` }));
    return () => {
      stale = true;
    };
  }, [run]);

  const at = index?.runs.find((r) => r.id === run);
  // A window picked in the study chart, far down the page: go up to the race once the new one is drawn.
  const goUp = useRef(false);
  useEffect(() => {
    if (!goUp.current || load.state !== "ready" || load.run !== run) return;
    goUp.current = false;
    const calm = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    document.querySelector(".race")?.scrollIntoView({ behavior: calm ? "auto" : "smooth" });
  }, [load, run]);
  const playWindow = (from: number) => {
    const r = index?.runs.find((x) => x.from === from);
    if (!r) return;
    goUp.current = true;
    setRun(r.id);
    if (r.id === run) setLoad((l) => ({ ...l })); // already on screen: only the scroll is wanted
  };

  return (
    <div className="replay"><div className="page">
      <header className="masthead">
        <div>
          <h1 className="replay-title">Replay</h1>
          <p className="lede">
            {index && `${(index.swaps / 1e6).toFixed(1)} million real mainnet swaps through the same hook, in ${index.windows} separate 30-day windows and the days since. Pick the month a window starts in. `}
            Every four hours the hook scores each curator against passive and moves capital toward the ones that earned more.
          </p>
        </div>
        {index && at && <Picker runs={index.runs} at={at} pick={setRun} />}
      </header>
      <Authenticity bundle={load.state === "ready" ? load.bundle : null} />
      {load.state === "loading" && <p className="status-line">Loading the replay…</p>}
      {load.state === "empty" && (
        <section className="empty">
          <h2>No replay data in this build</h2>
          <p>{load.why}</p>
          <p>
            Generate it from the committed tape with <code>make replay RUN=full</code>, then{" "}
            <code>make reference RUN=full</code> and <code>make report RUN=full</code>, and rebuild the site.
          </p>
        </section>
      )}
      {load.state === "ready" && <Replay key={load.run} bundle={load.bundle} />}
      <StudySection at={at?.from} play={playWindow} />
      <HowItWorks />
    </div></div>
  );
}

/** Every 30-day window by the month it starts in, and the other runs of that month where there are any. */
function Picker({ runs, at, pick }: { runs: RunInfo[]; at: RunInfo; pick: (id: string) => void }) {
  const months = [...new Set(runs.map((r) => r.month))].sort().map((m) => runs.find((r) => r.month === m)!);
  const years = [...new Set(months.map((r) => r.month.slice(0, 4)))];
  const same = runs.filter((r) => r.month === at.month);
  return (
    <div className="picker">
      {years.map((y) => (
        <Fragment key={y}>
          <span>{y}</span>
          <div className="tabs" role="group" aria-label={"Windows that start in " + y}>
            {months
              .filter((r) => r.month.startsWith(y))
              .map((r) => (
                <button
                  key={r.month}
                  type="button"
                  className={r.month === at.month ? "on" : ""}
                  aria-pressed={r.month === at.month}
                  aria-label={span(r.from, r.to)}
                  title={span(r.from, r.to)}
                  onClick={() => pick(r.id)}
                >
                  {monthName(r.month)}
                </button>
              ))}
          </div>
        </Fragment>
      ))}
      <label className="run-picker" style={{ visibility: same.length < 2 ? "hidden" : undefined }}>
        <span>Run</span>
        <select value={at.id} onChange={(e) => pick(e.target.value)}>
          {same.map((r) => (
            <option key={r.id} value={r.id}>
              {r.label}
            </option>
          ))}
        </select>
      </label>
    </div>
  );
}

function Authenticity({ bundle }: { bundle: Bundle | null }) {
  return (
    <section className="authenticity" aria-label="What is real and what is modelled">
      <p>
        <strong className="tag real">Real</strong> The price path and timing of {bundle ? bundle.provenance.rows["swaps.csv"].toLocaleString() : "47,256"}{" "}
        swaps in the Ethereum mainnet v4 ETH/USDC 0.05% pool, the pool's fee and tick spacing, and the hook's own
        bytecode, which processes every swap.
      </p>
      <p>
        <strong className="tag modelled">Modelled</strong> Three scripted curators that read only on-chain state, a
        hypothetical 2,000 USDC vault, and mock tokens. The vault is kept small next to the real pool.
      </p>
      {bundle && (
        <details className="provenance">
          <summary>Where the data comes from</summary>
          <dl>
            <dt>Dataset</dt>
            <dd>
              {bundle.dataset.label}, blocks {bundle.dataset.blocks[0].toLocaleString()}–
              {bundle.dataset.blocks[1].toLocaleString()}
            </dd>
            <dt>Pool</dt>
            <dd>
              <code>{short(bundle.dataset.pool_id, 10)}</code>
            </dd>
            <dt>Swaps file checksum</dt>
            <dd>
              <code>sha256 {bundle.provenance.swaps_sha256}</code>
            </dd>
            <dt>Fetched from</dt>
            <dd>{bundle.provenance.sources.join(", ")}</dd>
            {bundle.provenance.cross_check && (
              <>
                <dt>Cross-check</dt>
                <dd>
                  Every swap fetched again from {bundle.provenance.cross_check.host}: {bundle.provenance.cross_check.missing}{" "}
                  missing, {bundle.provenance.cross_check.extra} extra, {bundle.provenance.cross_check.mismatched} different.
                </dd>
              </>
            )}
            <dt>First and last swap</dt>
            <dd>
              <a href={`https://etherscan.io/tx/${bundle.dataset.first_tx}`}>{short(bundle.dataset.first_tx)}</a>,{" "}
              <a href={`https://etherscan.io/tx/${bundle.dataset.last_tx}`}>{short(bundle.dataset.last_tx)}</a>
            </dd>
          </dl>
        </details>
      )}
    </section>
  );
}

function Replay({ bundle }: { bundle: Bundle }) {
  const [from, to] = bundle.summary.window.value;
  const twap = bundle.epochs.twap_tick;
  const t0 = bundle.price.ts[0];
  const t1 = bundle.price.ts[bundle.price.ts.length - 1];
  const [playhead, setPlayhead] = useState(t1);
  const [playing, setPlaying] = useState(false);
  const [speed, setSpeed] = useState(4);
  const [mine, setMine] = useState<{ lower: number; upper: number } | undefined>();
  const reduced = useMemo(() => window.matchMedia?.("(prefers-reduced-motion: reduce)").matches ?? false, []);

  useEffect(() => {
    if (!playing) return;
    let raf = 0;
    let last = performance.now();
    // 1x plays the whole tape in 60 s
    const rate = (t1 - t0) / 60_000;
    const tick = (now: number) => {
      const dt = now - last;
      last = now;
      setPlayhead((p) => {
        const n = p + dt * rate * speed;
        if (n >= t1) {
          setPlaying(false);
          return t1;
        }
        return n;
      });
      raf = requestAnimationFrame(tick);
    };
    raf = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(raf);
  }, [playing, speed, t0, t1]);

  const togglePlay = () => {
    if (!playing && playhead >= t1) setPlayhead(t0);
    if (reduced && !playing) {
      setPlayhead(t1);
      return;
    }
    setPlaying(!playing);
  };

  return (
    <>
      <section className="race" aria-label="The race">
        <div className="race-head">
          <div className="head">
            <h2>The race, {span(from, to)}</h2>
            <span>ETH {pct(tickToPrice(twap[twap.length - 1]) / tickToPrice(twap[0]) - 1, 1)}</span>
          </div>
          <div className="controls">
            <button type="button" className="btn btn-pink" onClick={togglePlay}>
              {playing ? "Pause" : playhead >= t1 ? "Replay from the start" : "Play"}
            </button>
            <div className="tabs speeds" role="group" aria-label="Playback speed">
              {SPEEDS.map((s) => (
                <button key={s} type="button" className={speed === s ? "on" : ""} aria-pressed={speed === s} onClick={() => setSpeed(s)}>
                  {s}×
                </button>
              ))}
            </div>
            <input
              type="range"
              aria-label="Position in the replay"
              min={t0}
              max={t1}
              step={900}
              value={Math.round(playhead)}
              onChange={(e) => {
                setPlaying(false);
                setPlayhead(Number(e.target.value));
              }}
            />
            <output className="clock">{when(playhead)}</output>
          </div>
        </div>
        <div className="race-body">
          <div className="race-charts">
            <RaceChart bundle={bundle} playhead={playhead} onScrub={setPlayhead} mine={mine} />
            <Legend bundle={bundle} />
            <h3 className="sub">Capital weights after each settlement</h3>
            <CapitalChart bundle={bundle} playhead={playhead} onScrub={setPlayhead} />
          </div>
          <Tower bundle={bundle} playhead={playhead} />
        </div>
      </section>
      {bundle.price.path && <Play bundle={bundle} onRange={setMine} />}
      <div className="lower">
        <Feed bundle={bundle} playhead={playhead} />
        <Results bundle={bundle} />
      </div>
      <DataTable bundle={bundle} />
    </>
  );
}

function Legend({ bundle }: { bundle: Bundle }) {
  return (
    <ul className="legend" aria-label="Sleeves">
      {[...bundle.sleeves]
        .sort((a, b) => a.curator_id - b.curator_id)
        .map((s) => (
          <li key={s.id}>
            <span className="chip" style={{ background: seriesVar(s.curator_id) }} />
            <span>
              {s.label}
              {s.kind === "passive" && <span className="muted"> (not drawn on the price chart)</span>}
            </span>
          </li>
        ))}
    </ul>
  );
}

interface Standing {
  s: SleeveSeries;
  growth: number;
  record: number;
  drawdown: number;
  weight: number;
  status: string;
  lower: number;
  upper: number;
  inRange: boolean;
  accepted: number;
  refused: number;
}

function standings(bundle: Bundle, playhead: number): Standing[] {
  const k = lastAtOrBefore(bundle.epochs.ts, playhead);
  const epochNo = k >= 0 ? bundle.epochs.epoch[k] : -1;
  return bundle.sleeves.map((s) => {
    let g = 1;
    let peak = 0;
    let dd = 0;
    let j = -1;
    for (let i = 0; i < s.epoch.length && s.epoch[i] <= epochNo; i++) {
      if (s.growth[i] > 0) g *= s.growth[i];
      peak = Math.max(peak, s.record[i]);
      dd = Math.max(dd, peak - s.record[i]);
      j = i;
    }
    let lower = j >= 0 ? s.lower[j] : 0;
    let upper = j >= 0 ? s.upper[j] : 0;
    let accepted = 0;
    let refused = 0;
    for (const m of bundle.moves) {
      if (m.sleeve !== s.id || m.ts > playhead) continue;
      if (m.accepted) {
        accepted++;
        if (j < 0 || m.ts >= bundle.epochs.ts[k]) [lower, upper] = [m.lower, m.upper];
      } else refused++;
    }
    const pi = lastAtOrBefore(bundle.price.ts, playhead);
    const tick = pi >= 0 ? bundle.price.tick[pi] : 0;
    const status = j >= 0 ? s.status[j] : "Waiting for capital";
    return {
      s,
      growth: g - 1,
      record: j >= 0 ? s.record[j] : 0,
      drawdown: dd,
      weight: j >= 0 ? s.weight[j] : 0,
      status,
      lower,
      upper,
      inRange: status === "Active" && tick >= lower && tick < upper,
      accepted,
      refused,
    };
  });
}

function Tower({ bundle, playhead }: { bundle: Bundle; playhead: number }) {
  const rows = standings(bundle, playhead).sort((a, b) => b.growth - a.growth);
  return (
    <aside className="tower" aria-label="Standings at the playhead">
      <h3>Standings at {day(playhead)}</h3>
      <p className="muted small">Ranked by what each sleeve earned on its own since it was first funded.</p>
      <ol>
        {rows.map((r) => {
          const gone = r.status === "Demoted" || r.status === "Exited";
          return (
            <li key={r.s.id} className={gone ? "gone" : ""}>
              <div className="tower-name">
                <span className="chip" style={{ background: seriesVar(r.s.curator_id) }} />
                <span>{r.s.label}</span>
              </div>
              <div className="tower-growth">{pct(r.growth)}</div>
              <dl className="tower-facts">
                <dt>Weight</dt>
                <dd>{weightPct(r.weight)}</dd>
                {r.s.kind === "curator" && (
                  <>
                    <dt>vs passive</dt>
                    <dd>{pct(r.record)}</dd>
                    <dt>Worst drawdown</dt>
                    <dd>{pct(-r.drawdown)}</dd>
                    <dt>Range</dt>
                    <dd>
                      {gone ? "none" : `${usd(tickToPrice(r.lower))}–${usd(tickToPrice(r.upper))}`}
                    </dd>
                    {!gone && (
                      <>
                        <dt>Price</dt>
                        <dd>{r.inRange ? "in range" : "out of range"}</dd>
                      </>
                    )}
                    <dt>Moves accepted</dt>
                    <dd>{r.accepted}</dd>
                    <dt>Moves refused</dt>
                    <dd>{r.refused}</dd>
                  </>
                )}
              </dl>
              {r.status === "Demoted" && (
                <p className="badge critical">
                  <svg aria-hidden="true" viewBox="0 0 12 12" width="12" height="12">
                    <path d="M2 2l8 8M10 2l-8 8" stroke="currentColor" strokeWidth="2" strokeLinecap="round" />
                  </svg>
                  Demoted: half its stake was burned
                </p>
              )}
            </li>
          );
        })}
      </ol>
    </aside>
  );
}

function Feed({ bundle, playhead }: { bundle: Bundle; playhead: number }) {
  const label = (id: number) => bundle.sleeves.find((s) => s.id === id)?.label ?? `Sleeve ${id}`;
  const past = bundle.events.filter((e) => e.ts <= playhead);
  const items = past.slice(-6).reverse();
  return (
    <section className="hook-log" aria-label="What the hook did">
      <h2>What the hook did</h2>
      {items.length === 0 ? (
        <p className="muted">Nothing yet. Press Play, or drag the slider forward.</p>
      ) : (
        <ul>
          {items.map((e, i) => (
            <li key={i} className={`ev ${e.kind}`}>
              <time>{when(e.ts)}</time>
              {e.kind === "refusal" && (
                <p>
                  <strong className="neg">Refused</strong> a move by <b>{label(e.sleeve)}</b> to {usd(tickToPrice(e.lower))}–{usd(tickToPrice(e.upper))}: the
                  range was {e.text} ({RULES[e.code] ?? "mandate"}).{e.deliberate && " A deliberate test of the mandate."}
                </p>
              )}
              {e.kind === "fee" && (
                <p>
                  <strong className="pos">Paid</strong> <b>{label(e.sleeve)}</b> a performance fee in new shares for beating passive above its previous
                  best. It vests over the next epochs.
                </p>
              )}
              {e.kind === "demotion" && (
                <p>
                  <strong className="neg">Demoted</strong> <b>{label(e.sleeve)}</b>: its record against passive reached {pct(e.record)}. Half its stake
                  and all unvested fees were burned, and its capital went back to the others.
                </p>
              )}
            </li>
          ))}
        </ul>
      )}
      {past.length > items.length && (
        <p className="muted small">
          The latest {items.length} of {past.length}. Drag the slider back for earlier ones.
        </p>
      )}
    </section>
  );
}

function Results({ bundle }: { bundle: Bundle }) {
  const s = bundle.summary;
  const curators = s.curators.filter((c) => c.sleeve !== 0);
  const n = curators.length;
  const ahead = curators.filter((c) => c.final_record > 0).length;
  const better = `${ahead === n ? "Every scripted curator" : `${ahead} of the ${n} scripted curators`} did better than the passive range.`;
  const fired = curators.filter((c) => c.demoted_at_epoch !== null).map((c) => c.label.split(":")[0]);
  // A fired curator's return stops on the day it was fired, so its bar has to say so.
  const held = (epoch: number | null) =>
    epoch === null ? "on its own" : `until it was fired on ${day(bundle.epochs.ts[bundle.epochs.epoch.indexOf(epoch)])}`;
  const bars = [
    { label: "The vault (what a depositor got)", v: s.vault_return.value, id: -1 },
    { label: "Passive full-range LP, on its own", v: s.standalone_passive_lp_return.value ?? 0, id: 0 },
    ...curators.map((c) => ({ label: `${c.label}, ${held(c.demoted_at_epoch)}`, v: c.return, id: c.curator_id })),
  ];
  // Zero sits where this run needs it: at the right end when every return is negative, so the bars meet their figures.
  const lo = Math.min(0, ...bars.map((b) => b.v));
  const span = Math.max(0, ...bars.map((b) => b.v)) - lo || 1;
  const zero = { "--zero": `${(-lo / span) * 100}%` } as CSSProperties;
  const gap = s.vault_return.value - (s.standalone_passive_lp_return.value ?? 0);
  return (
    <section className="results" aria-label="Results on real flow">
      <h2>Results for this run</h2>
      <p className="verdict">
        The vault {gap >= 0 ? "beat" : "trailed"} passive liquidity provision by {Math.abs(gap * 100).toFixed(2)} percentage points.{" "}
        {ahead === 0 ? "Every scripted curator did worse than the passive range." : better}{" "}
        {fired.length ? `The hook fired ${new Intl.ListFormat("en-US").format(fired)}.` : "The hook fired nobody."}
      </p>
      <ul className="bars">
        {bars.map((b) => (
          <li key={b.label}>
            <span className="bar-label">{b.label}</span>
            <span className="bar-track" style={zero} aria-hidden="true">
              <span
                className={"bar" + (b.v < 0 ? " down" : "")}
                style={{
                  left: `${((Math.min(0, b.v) - lo) / span) * 100}%`,
                  width: `${(Math.abs(b.v) / span) * 100}%`,
                  background: b.id === -1 ? "var(--ink)" : seriesVar(b.id),
                }}
              />
            </span>
            <span className="bar-value">{pct(b.v)}</span>
          </li>
        ))}
      </ul>
      <dl className="run-facts">
        <dt>Measured regret against the best sleeve in hindsight</dt>
        <dd>
          {s.measured_regret.value.toFixed(4)} in log units; the worst case the rule guarantees is{" "}
          {s.regret_bound.value.toFixed(3)}
        </dd>
        <dt>Moves</dt>
        <dd>
          {s.moves.value.accepted} accepted, {Object.values(s.moves.value.refused_by_reason).reduce((a, b) => a + b, 0)}{" "}
          refused ({s.moves.value.deliberate_refusals} deliberate tests)
        </dd>
        <dt>Demotions</dt>
        <dd>{s.demotions.value}</dd>
        <dt>Vault size next to the real pool</dt>
        <dd>
          {(s.liquidity_share.value.mean * 100).toFixed(2)}% of its active liquidity on average, at most{" "}
          {(s.liquidity_share.value.max * 100).toFixed(2)}%
        </dd>
        <dt>Cost of a settlement</dt>
        <dd>
          {s.gas.value.settle_median.toLocaleString()} gas, about ${s.gas.value.settle_usd_at_median_base_fee.toFixed(2)} at
          the window's median base fee
        </dd>
        <dt>Scale</dt>
        <dd>
          {s.scale.value.swaps_replayed.toLocaleString()} real swaps replayed through the hook, {s.scale.value.settlements}{" "}
          settlements
        </dd>
      </dl>
    </section>
  );
}

function DataTable({ bundle }: { bundle: Bundle }) {
  const sl = [...bundle.sleeves].sort((a, b) => a.curator_id - b.curator_id);
  return (
    <details className="table-view">
      <summary>Show the weights as a table</summary>
      <div className="table-scroll">
        <table>
          <thead>
            <tr>
              <th scope="col">Settlement</th>
              <th scope="col">Time</th>
              {sl.map((s) => (
                <th key={s.id} scope="col">
                  {s.label}
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {bundle.epochs.epoch.map((e, k) => (
              <tr key={e}>
                <td>{e}</td>
                <td>{when(bundle.epochs.ts[k])}</td>
                {sl.map((s) => {
                  const j = s.epoch.indexOf(e);
                  return <td key={s.id}>{j >= 0 ? weightPct(s.weight[j]) : ""}</td>;
                })}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </details>
  );
}

function HowItWorks() {
  return (
    <section className="how" aria-label="How it works">
      <h2>How it works</h2>
      <ol>
        <li>
          <h3>Deposit once</h3>
          <p>You put both tokens into one vault and hold one share. You never pick or fire a manager.</p>
        </li>
        <li>
          <h3>Curators move inside a mandate</h3>
          <p>
            Each curator stakes shares and moves only its own slice's price range. The hook refuses ranges that are too
            narrow, too far from the market, moved too far or too often.
          </p>
        </li>
        <li>
          <h3>Every four hours, the hook keeps score</h3>
          <p>
            It values each slice against the passive one, updates capital weights with an exponential-weights rule, and
            moves tokens between slices without swapping. Beating passive earns a vesting fee; trailing it by 10% gets a
            curator demoted and half its stake burned.
          </p>
        </li>
        <li>
          <h3>Leave whenever you like</h3>
          <p>A withdrawal pays your share of every slice in both tokens. No curator can block it.</p>
        </li>
      </ol>
    </section>
  );
}
