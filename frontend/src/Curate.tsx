// The curate page: register a sleeve (stake POD, pick a range the mandate accepts) and run your own sleeve.

import { useEffect, useMemo, useState } from "react";
import type { Address } from "viem";
import { DEC1 } from "./chain/config";
import { Status, dryRun, mulDiv, priceToTick, send, tickToPrice, type SleeveView, type Snapshot } from "./chain/vault";
import { Check, Mark, Spinner, cleanNumber, clock, pc, usd, useTx } from "./ui";
import { sharesUsd, walletGate, type Live } from "./Vault";

const tickPct = (t: number) => (Math.pow(1.0001, t) - 1) * 100;
const fmtPrice = (p: number) => p.toFixed(2);
const priceOf = (s: string) => {
  const v = parseFloat(s);
  return isFinite(v) && v > 0 ? v : null;
};

export function CuratePage({ live }: { live: Live }) {
  const me = live.wallet.address?.toLowerCase();
  const mine = live.snap.sleeves.filter((s) => s.kind === "curator" && s.curator.toLowerCase() === me);
  return (
    <>
      {mine.map((s) => (
        <div className="row" key={s.id} style={{ marginBottom: 24 }}>
          <YourSleeve live={live} s={s} />
        </div>
      ))}
      <div className="row">
        <Register live={live} />
        <Mandate snap={live.snap} />
      </div>
    </>
  );
}

// ------------------------------------------------------------------ range editor

interface Extra {
  epochStartCentre: number;
  lastMoveAt: number;
}

function useRange(snap: Snapshot, init: [number, number] | null) {
  const market = snap.twapTick ?? snap.spotTick;
  const sp = snap.config.tickSpacing;
  const preset = (pct: number): [string, string] => [
    fmtPrice(tickToPrice(market) * (1 - pct / 100)),
    fmtPrice(tickToPrice(market) * (1 + pct / 100)),
  ];
  const [lo, setLo] = useState(() => (init ? fmtPrice(tickToPrice(init[0])) : preset(5)[0]));
  const [hi, setHi] = useState(() => (init ? fmtPrice(tickToPrice(init[1])) : preset(5)[1]));
  const pl = priceOf(lo);
  const ph = priceOf(hi);
  const tl = pl ? priceToTick(pl, sp) : null;
  const th = ph ? priceToTick(ph, sp) : null;
  return {
    lo,
    hi,
    setLo,
    setHi,
    tl,
    th,
    market,
    apply: (pct: number) => {
      const [a, b] = preset(pct);
      setLo(a);
      setHi(b);
    },
  };
}

type RangeState = ReturnType<typeof useRange>;

function rangeChecks(r: RangeState, snap: Snapshot, extra: Extra | null, now: number) {
  const c = snap.config;
  const ok = r.tl !== null && r.th !== null && r.tl < r.th;
  const centre = ok ? Math.trunc((r.tl! + r.th!) / 2) : 0;
  const list = [
    { ok, text: "Lower price below upper price" },
    { ok: ok && r.th! - r.tl! >= c.minWidth, text: `At least ${tickPct(c.minWidth).toFixed(1)}% wide` },
    { ok: ok && Math.abs(centre - r.market) <= c.maxCentreDistance, text: `Centred within ${tickPct(c.maxCentreDistance).toFixed(1)}% of the market` },
  ];
  if (extra) {
    list.push({ ok: ok && Math.abs(centre - extra.epochStartCentre) <= c.maxShift, text: `Moved at most ${tickPct(c.maxShift).toFixed(1)}% this epoch` });
    const wait = extra.lastMoveAt + c.cooldown - now;
    list.push({ ok: wait <= 0, text: wait <= 0 ? `${c.cooldown} s since your last move` : `Next move allowed in ${clock(wait)}` });
  }
  return { list, pass: list.every((x) => x.ok) };
}

function RangeFields({ r, snap }: { r: RangeState; snap: Snapshot }) {
  const c = snap.config;
  const span = Math.max(c.maxCentreDistance * 1.6, Math.abs((r.tl ?? r.market) - r.market) + 200, Math.abs((r.th ?? r.market) - r.market) + 200);
  const x = (t: number) => Math.min(100, Math.max(0, ((t - (r.market - span)) / (2 * span)) * 100));
  const showBar = r.tl !== null && r.th !== null && r.tl < r.th;
  return (
    <>
      <div className="presets" role="group" aria-label="Range presets">
        {[2, 5, 9].map((p) => (
          <button key={p} type="button" className="btn btn-grey btn-sm" onClick={() => r.apply(p)}>
            ±{p}%
          </button>
        ))}
      </div>
      <div className="rangeviz" aria-hidden="true">
        <div className="rail" />
        <div className="allowed" style={{ left: x(r.market - c.maxCentreDistance) + "%", width: x(r.market + c.maxCentreDistance) - x(r.market - c.maxCentreDistance) + "%" }} />
        {showBar && <div className="mine" style={{ clipPath: `inset(0 ${100 - Math.max(x(r.tl!) + 0.6, x(r.th!))}% 0 ${x(r.tl!)}% round 999px)` }} />}
        <div className="mark" style={{ left: `calc(${x(r.market)}% - 1px)` }}>
          <span>Market {usd(tickToPrice(r.market), 0)}</span>
        </div>
      </div>
      <div className="range-pair">
        <label className="box">
          <span className="box-label">Min price</span>
          <span className="box-line">
            <input className="amt" inputMode="decimal" autoComplete="off" value={r.lo} onChange={(e) => r.setLo(cleanNumber(e.target.value))} />
          </span>
          <span className="box-foot">mUSDC per mWETH</span>
        </label>
        <label className="box">
          <span className="box-label">Max price</span>
          <span className="box-line">
            <input className="amt" inputMode="decimal" autoComplete="off" value={r.hi} onChange={(e) => r.setHi(cleanNumber(e.target.value))} />
          </span>
          <span className="box-foot">mUSDC per mWETH</span>
        </label>
      </div>
    </>
  );
}

function Checks({ list }: { list: { ok: boolean; text: string }[] }) {
  return (
    <ul className="checks">
      {list.map((c) => (
        <li key={c.text}>
          <Check ok={c.ok} />
          <span className={c.ok ? "" : "neg"}>{c.text}</span>
        </li>
      ))}
    </ul>
  );
}

/** When the page's own checks fail, offer to put the same call to the hook as a free simulation, so the refusal is
 *  seen to come from the contract and not only from this page. Nothing is signed or sent. */
function AskHook({ account, call, show }: { account: Address; call: () => { functionName: string; args: readonly unknown[] } | null; show: boolean }) {
  const [answer, setAnswer] = useState<{ text: string; ok: boolean } | null>(null);
  const [busy, setBusy] = useState(false);
  const c = show ? call() : null;
  const key = c ? JSON.stringify(c, (_, v) => (typeof v === "bigint" ? v.toString() : v)) : "";
  useEffect(() => setAnswer(null), [key]);
  if (!c) return null;
  const ask = async () => {
    setBusy(true);
    const why = await dryRun(account, { target: "hook", ...c });
    setAnswer(why ? { text: "The hook refuses it: " + why, ok: false } : { text: "The hook would accept this.", ok: true });
    setBusy(false);
  };
  return (
    <p className="ask" style={{ margin: 0 }}>
      <button type="button" className="linkish" onClick={ask} disabled={busy}>
        {busy ? "Asking the hook…" : "Ask the hook anyway (a free simulation, nothing is sent)"}
      </button>
      {answer && (
        <span className={answer.ok ? "ok" : "err"} role="status" style={{ display: "block", marginTop: 6 }}>
          {answer.text}
        </span>
      )}
    </p>
  );
}

// ------------------------------------------------------------------ register

function Register({ live }: { live: Live }) {
  const { snap, wallet, now } = live;
  const r = useRange(snap, null);
  const minUsd = sharesUsd(snap, snap.config.minStake);
  const [stake, setStake] = useState(() => (Math.ceil(minUsd * 100) / 100).toFixed(2));
  const tx = useTx(live.refresh);
  const gate = walletGate(wallet);
  const u = snap.user;

  const stakeShares = useMemo(() => {
    const v = priceOf(stake);
    if (!v || snap.totalNav === 0n) return 0n;
    const raw = mulDiv(BigInt(Math.round(v * 10 ** DEC1)), snap.supply, snap.totalNav);
    // A dollar figure rounded to the cent can land a hair under the minimum; treat that as the minimum.
    const min = snap.config.minStake;
    return raw < min && raw * 100n >= min * 99n ? min : raw;
  }, [stake, snap.supply, snap.totalNav, snap.config.minStake]);

  const checks = rangeChecks(r, snap, null, now);
  const stakeOk = stakeShares >= snap.config.minStake;
  const podOk = !!u && u.pod >= stakeShares;
  const slotOk = snap.openSlots > 0;

  let label = "Register";
  let disabled = false;
  let go: () => void = () =>
    tx.run(
      [{ label: "Registering", go: () => send(u!.address, { target: "hook", functionName: "register", args: [r.tl!, r.th!, stakeShares] }) }],
      "Registered. Your sleeve is on the leaderboard and starts scoring at the next settlement.",
    );
  if (tx.busy) {
    label = tx.busy;
    disabled = true;
  } else if (gate) {
    label = gate.label;
    go = gate.go;
  } else if (!slotOk) {
    label = "Every slot is taken";
    disabled = true;
  } else if (!checks.pass || !stakeOk) {
    label = "Fix the range or stake";
    disabled = true;
  } else if (!podOk) {
    label = `Deposit ${usd(sharesUsd(snap, stakeShares))} first`;
    go = () => (window.location.hash = "#vault");
  }

  return (
    <section className="card wide curate" aria-labelledby="c-h">
      <h1 id="c-h">Become a curator</h1>
      <p>Stake POD and run one price range. Every epoch the hook scores it against passive and moves capital toward whoever earned more.</p>
      <div style={{ display: "grid", gap: 12, marginTop: 20 }}>
        <RangeFields r={r} snap={snap} />
        <label className="box">
          <span className="box-label">
            <span>Stake</span>
            <span>Minimum {usd(minUsd)}</span>
          </span>
          <span className="box-line">
            <span style={{ fontSize: 36, fontWeight: 600, color: "var(--ink2)" }}>$</span>
            <input className="amt" inputMode="decimal" autoComplete="off" value={stake} onChange={(e) => setStake(cleanNumber(e.target.value))} />
            <span className="tok">
              <Mark size={28} />
              POD
            </span>
          </span>
          <span className="box-foot">
            <span>Held by the hook while you curate</span>
            {u && <span>You hold {usd(sharesUsd(snap, u.pod))}</span>}
          </span>
        </label>
        <Checks
          list={[
            ...checks.list,
            { ok: stakeOk, text: `Stake at least ${usd(minUsd)}` },
            { ok: slotOk, text: slotOk ? `${snap.openSlots} slot${snap.openSlots === 1 ? "" : "s"} open` : "No slot open" },
          ]}
        />
        <button className="btn btn-pink btn-lg" type="button" onClick={go} disabled={disabled}>
          {tx.busy && <Spinner />}
          {label}
        </button>
        {u && (
          <AskHook
            account={u.address}
            show={!tx.busy && slotOk && stakeOk && !checks.pass && checks.list[0].ok}
            call={() => ({ functionName: "register", args: [r.tl!, r.th!, stakeShares] })}
          />
        )}
        {tx.done && (
          <p className="ok" role="status" style={{ margin: 0 }}>
            {tx.done}
          </p>
        )}
        {tx.error && (
          <p className="err" role="alert" style={{ margin: 0 }}>
            {tx.error}
          </p>
        )}
      </div>
    </section>
  );
}

// ------------------------------------------------------------------ your sleeve

const STATUS = ["Empty", "Active", "Retiring", "Exited", "Demoted"];

function YourSleeve({ live, s }: { live: Live; s: SleeveView }) {
  const { snap, wallet, now } = live;
  const r = useRange(snap, s.status === Status.Active ? [s.lower, s.upper] : null);
  const tx = useTx(live.refresh);
  const a = wallet.address!;
  const checks = rangeChecks(r, snap, { epochStartCentre: s.epochStartCentre, lastMoveAt: s.lastMoveAt }, now);
  const unlocked = snap.epoch >= s.unlockEpoch;
  const closed = s.status === Status.Exited || s.status === Status.Demoted;
  const call = (label: string, functionName: string, args: readonly unknown[], ok: string) =>
    tx.run([{ label, go: () => send(a, { target: "hook", functionName, args }) }], ok);

  return (
    <section className="card wide mine-card" aria-labelledby={`ys-${s.id}`}>
      <div className="head">
        <h2 id={`ys-${s.id}`}>Your sleeve</h2>
        <span>Sleeve {s.id}</span>
      </div>
      <dl className="facts">
        <div>
          <dt>Status</dt>
          <dd className={s.status === Status.Demoted ? "neg" : ""}>{STATUS[s.status]}</dd>
        </div>
        <div>
          <dt>vs passive</dt>
          <dd className={s.record > 0 ? "pos" : ""}>{pc(s.record)}</dd>
        </div>
        <div>
          <dt>Weight</dt>
          <dd>{(s.weight * 100).toFixed(1)}%</dd>
        </div>
        <div>
          <dt>Stake</dt>
          <dd>{usd(sharesUsd(snap, s.stake))}</dd>
        </div>
        <div>
          <dt>Fees to claim</dt>
          <dd>{usd(sharesUsd(snap, s.claimable))}</dd>
        </div>
        <div>
          <dt>Vesting</dt>
          <dd>{usd(sharesUsd(snap, s.unvested))}</dd>
        </div>
      </dl>

      {s.status === Status.Active && (
        <div style={{ display: "grid", gap: 12, marginTop: 18 }}>
          <RangeFields r={r} snap={snap} />
          <Checks list={checks.list} />
        </div>
      )}

      {s.status === Status.Active && (
        <div style={{ marginTop: 12 }}>
          <AskHook
            account={a}
            show={!tx.busy && !checks.pass && checks.list[0].ok}
            call={() => ({ functionName: "setRange", args: [s.id, r.tl!, r.th!] })}
          />
        </div>
      )}

      <div className="actions">
        {s.status === Status.Active && (
          <button
            className="btn btn-pink"
            type="button"
            disabled={!!tx.busy || !checks.pass}
            onClick={() => call("Moving", "setRange", [s.id, r.tl!, r.th!], "Range moved.")}
          >
            Move range
          </button>
        )}
        {s.claimable > 0n && (
          <button className="btn btn-soft" type="button" disabled={!!tx.busy} onClick={() => call("Claiming", "claimFees", [s.id], "Fees claimed.")}>
            Claim fees
          </button>
        )}
        {s.status === Status.Active && (
          <button className="btn btn-grey" type="button" disabled={!!tx.busy} onClick={() => call("Retiring", "retire", [s.id], "Retiring. The sleeve leaves at the next settlement.")}>
            Retire
          </button>
        )}
        {closed && (
          <button
            className="btn btn-pink"
            type="button"
            disabled={!!tx.busy || !unlocked}
            onClick={() => call("Withdrawing", "withdrawStake", [s.id], "Stake returned to your wallet.")}
          >
            {unlocked ? "Withdraw stake" : `Stake unlocks at epoch ${s.unlockEpoch}`}
          </button>
        )}
        {tx.busy && (
          <span className="pill">
            <Spinner />
            {tx.busy}
          </span>
        )}
      </div>
      {tx.done && <p className="ok" role="status">{tx.done}</p>}
      {tx.error && <p className="err" role="alert">{tx.error}</p>}
    </section>
  );
}

// ------------------------------------------------------------------ the rules

function Mandate({ snap }: { snap: Snapshot }) {
  const c = snap.config;
  const every = c.epochLength % 3600 === 0 ? `${c.epochLength / 3600} h` : c.epochLength % 60 === 0 ? `${c.epochLength / 60} min` : `${c.epochLength} s`;
  const rules = [
    ["Width", `at least ${tickPct(c.minWidth).toFixed(1)}%`],
    ["Centre", `within ${tickPct(c.maxCentreDistance).toFixed(1)}% of the TWAP`],
    ["Moves", `${tickPct(c.maxShift).toFixed(1)}% per epoch, ${c.cooldown} s apart`],
    ["Scored", `against passive every ${every}`],
    ["Fee", `${c.perfFeeBps / 100}% of gains above the high-water mark`],
    ["Demotion", `at ${pc(-c.demoteThreshold, 0)}, ${c.slashBps / 100}% of the stake burned`],
    ["Capital", `passive keeps ${Math.round(c.passiveFloor * 100)}% or more, one curator ${Math.round(c.curatorCap * 100)}% at most`],
  ];
  return (
    <aside className="card side mine-card hug" aria-labelledby="m-h">
      <div className="head">
        <h2 id="m-h">The mandate</h2>
        <span>Enforced by the hook</span>
      </div>
      <dl className="rules">
        {rules.map(([k, v]) => (
          <div key={k}>
            <dt>{k}</dt>
            <dd>{v}</dd>
          </div>
        ))}
      </dl>
      <p className="note" style={{ margin: "16px 0 0" }}>
        Rather write a bot?{" "}
        <a href="https://github.com/VedanshShuklaa/Podium/blob/main/docs/curate.md" target="_blank" rel="noopener">
          Template, real-month test and launch script
        </a>
      </p>
    </aside>
  );
}
