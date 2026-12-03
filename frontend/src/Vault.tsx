// The vault page: podium hero with live capital split, the deposit and withdraw card, the leaderboard and activity.

import { useEffect, useMemo, useRef, useState, type CSSProperties } from "react";
import type { Address } from "viem";
import { DEC0, DEC1, addresses, explorer, faucet } from "./chain/config";
import {
  Status,
  mulDiv,
  mulDivUp,
  send,
  tickToPrice,
  type FeedItem,
  type SleeveView,
  type Snapshot,
  type useWallet,
} from "./chain/vault";
import {
  Avatar,
  EthIcon,
  HUE,
  Mark,
  Spinner,
  UsdcIcon,
  ago,
  cents,
  cleanNumber,
  clock,
  num,
  parseAmount,
  pc,
  share,
  shortAddr,
  units,
  usd,
  useTx,
} from "./ui";

export interface Live {
  snap: Snapshot;
  feed: FeedItem[] | null;
  launch: number | null;
  now: number;
  refresh: () => void;
  wallet: ReturnType<typeof useWallet>;
}

/** What the primary button must do before the wallet is ready, or null when it is. */
export function walletGate(w: Live["wallet"]): { label: string; go: () => void } | null {
  if (!w.address) return { label: w.hasWallet ? "Connect wallet" : "Get a wallet", go: () => void w.connect().catch(() => {}) };
  if (!w.onChain) return { label: "Switch to Unichain Sepolia", go: () => void w.switchChain().catch(() => {}) };
  return null;
}

export const navUsd = (s: Snapshot) => units(s.totalNav, DEC1);
/** Dollar value of `shares` vault shares at the current NAV. */
export const sharesUsd = (s: Snapshot, shares: bigint) => units(mulDiv(shares, s.totalNav, s.supply), DEC1);

/** Ids whose signature changed since the last render, held for `ms` so a CSS animation can play once. */
function useBlink(sig: Map<number, string>, ms: number): Set<number> {
  const prev = useRef<Map<number, string> | null>(null);
  const [on, setOn] = useState<Set<number>>(new Set());
  const key = [...sig].map(([k, v]) => k + ":" + v).join("|");
  useEffect(() => {
    const p = prev.current;
    prev.current = sig;
    if (!p) return;
    const changed = new Set<number>();
    sig.forEach((v, k) => {
      if (p.has(k) && p.get(k) !== v) changed.add(k);
    });
    if (changed.size === 0) return;
    setOn(changed);
    const t = setTimeout(() => setOn(new Set()), ms);
    return () => clearTimeout(t);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key]);
  return on;
}

const isOut = (s: SleeveView) => s.status === Status.Demoted || s.status === Status.Exited;

// ------------------------------------------------------------------ page

export function VaultPage({ live }: { live: Live }) {
  return (
    <>
      <section className="row" aria-labelledby="v-h">
        <Hero live={live} />
        <Trade live={live} />
      </section>
      <div className="row">
        <Board live={live} />
        <Activity live={live} />
      </div>
    </>
  );
}

// ------------------------------------------------------------------ hero

const COL: Record<number, number> = { 1: 1, 2: 0, 3: 2, 4: 3 };
const TALLEST = 192;
const STUB = 28;
/** The podium's floor is the demotion line and passive always stands 120px above it, so a curator's block shows how far it is
 *  from being fired and whether it stands above or below the benchmark. */
const blockHeight = (s: SleeveView | undefined, demoteAt: number) =>
  !s || isOut(s) ? STUB : Math.min(TALLEST, Math.max(STUB, 120 * (1 + s.record / demoteAt)));
/** Every block is TALLEST high and cut down to its height from the top, so a change of height can animate without layout. */
export const block = (col: number, height: number) =>
  ({ left: `calc(${col * 25}% + 6px)`, "--cut": `${TALLEST - height}px` }) as CSSProperties;
/** The four blocks, left to right. A sleeve that is out of the race stands on a grey one. */
const STEPS = [
  { rank: 2, bg: "#F9CFE3", fg: "#A80F5B" },
  { rank: 1, bg: "#E0157A", fg: "#FFFFFF" },
  { rank: 3, bg: "#FDE6F1", fg: "#A80F5B" },
  { rank: 4, bg: "#FDEBF4", fg: "#A80F5B" },
];

function finding(s: Snapshot): string {
  const top = s.sleeves[0];
  const active = s.sleeves.filter((x) => x.kind === "curator" && x.status === Status.Active);
  // The connected wallet's own sleeve is named "You", which takes the plural verb.
  const verb = (name: string, one: string, you: string) => (name === "You" ? you : one);
  const lead =
    top && top.kind === "curator" && top.record > 0
      ? `${top.name} ${verb(top.name, "leads", "lead")} passive by ${pc(top.record)}.`
      : "Passive leads: no curator is beating it right now.";
  const watch = active.slice().sort((a, b) => a.record - b.record)[0];
  if (watch && watch.record < 0) {
    const gap = (watch.record + s.config.demoteThreshold) * 100;
    return `${lead} ${watch.name} ${verb(watch.name, "is", "are")} ${gap.toFixed(1)} pts from demotion.`;
  }
  if (active.length === 0) return `${lead} No curator is active.`;
  return lead;
}

function Hero({ live }: { live: Live }) {
  const { snap, launch, now, wallet } = live;
  const sp = Number(snap.sharePrice) / 1e18;
  const ret = launch ? sp / launch - 1 : null;
  const passive = snap.sleeves.find((x) => x.id === 0);
  const top4 = snap.sleeves.slice(0, 4);
  const rankSig = useMemo(() => new Map(snap.sleeves.map((x, i) => [x.id, String(i)])), [snap.sleeves]);
  const hop = useBlink(rankSig, 800);
  const recSig = useMemo(() => new Map(snap.sleeves.map((x) => [x.id, pc(x.record)])), [snap.sleeves]);
  const scored = useBlink(recSig, 1800);
  const demoteAt = snap.config.demoteThreshold;

  const due = snap.epochStart + snap.config.epochLength;
  const left = due - now;
  const p = Math.min(1, Math.max(0, 1 - left / snap.config.epochLength));
  const tx = useTx(live.refresh);
  const gate = walletGate(wallet);
  const settle = () => {
    if (gate) return gate.go();
    tx.run([{ label: "Settling", go: () => send(wallet.address!, { target: "hook", functionName: "settle", args: [] }) }], "Settled.");
  };

  let acc = 0;
  const segs = snap.sleeves.map((s) => {
    const g = { s, x: acc * 100 };
    acc += s.weight;
    return g;
  });

  return (
    <div className="card wide hero">
      <div className="hero-top">
        <div className="hero-title">
          <h1 id="v-h">ETH / USDC vault</h1>
          <p>{finding(snap)}</p>
        </div>
        <div className="hero-value">
          <div className="nav-usd">{usd(navUsd(snap))}</div>
          <div>
            {ret !== null && (
              <>
                <b className={ret > 0 ? "pos" : ""}>{pc(ret)}</b> since launch ·{" "}
              </>
            )}
            passive {passive ? pc(passive.growth - 1) : "–"}
          </div>
        </div>
      </div>

      <div className="pod" role="img" aria-label={"Standings: " + top4.map((s, i) => `${i + 1} ${s.name}`).join(", ")}>
        {STEPS.map((st, col) => {
          const s = top4[st.rank - 1];
          const out = !s || isOut(s);
          const h = blockHeight(s, demoteAt);
          const tall = h >= 60; // room for the number
          return (
            <div
              key={st.rank}
              className={"step" + (tall ? "" : " step-low")}
              style={{ ...block(col, h), background: out ? "#EFEFF3" : st.bg, color: out ? "#5D5D6B" : st.fg }}
            >
              {tall ? (
                <span>{st.rank}</span>
              ) : (
                s && (
                  <span>
                    <span className="wide-only">{out ? "Out of the race" : "Demotion watch"}</span>
                    <span className="small-only">{st.rank}</span>
                  </span>
                )
              )}
            </div>
          );
        })}
        {top4.map((s, i) => {
          const col = COL[i + 1];
          const out = isOut(s);
          return (
            <div
              key={s.id}
              className={"who" + (hop.has(s.id) ? " hop" : "")}
              style={{ transform: `translate(${col * 100}%, -${blockHeight(s, demoteAt)}px)` }}
            >
              <Avatar id={s.id} name={s.name} />
              <div className="who-name">{s.name}</div>
              <div
                className={
                  "who-rec " +
                  (s.status === Status.Demoted ? "neg" : out || s.kind === "passive" ? "muted" : s.record > 0 ? "pos" : "") +
                  (scored.has(s.id) ? " flash" : "")
                }
              >
                {s.kind === "passive" ? "Benchmark" : s.status === Status.Demoted ? "Demoted" : s.status === Status.Exited ? "Exited" : pc(s.record)}
              </div>
            </div>
          );
        })}
      </div>
      <p className="floor">The floor is demotion: {pc(-demoteAt, 0)} against passive.</p>

      <div className="cap-head">
        <span className="cap-text">
          <b>Capital</b>
          <span>
            Epoch {snap.epoch} · {left > 0 ? `next settlement in ${clock(left)}` : "settlement due, anyone can call it"}
          </span>
        </span>
        <span>
          {left > 0 ? (
            <span className="track" aria-hidden="true">
              <span style={{ transform: `scaleX(${p})` }} />
            </span>
          ) : (
            <button className="btn btn-grey btn-sm" type="button" onClick={settle} disabled={!!tx.busy}>
              {tx.busy ? <Spinner /> : null}
              {tx.busy ?? `Settle epoch ${snap.epoch}`}
            </button>
          )}
        </span>
      </div>
      {tx.error && (
        <p className="err" role="alert" style={{ margin: "8px 0 0" }}>
          {tx.error}
        </p>
      )}
      <div className="capbar" aria-hidden="true">
        {segs.map(({ s, x }) => (
          <div key={s.id} className="seg" style={{ background: HUE[s.id], transform: `translateX(${x}%) scaleX(${s.weight})` }} />
        ))}
      </div>
      <ul className="legend">
        {segs.map(({ s }) => (
          <li key={s.id}>
            <i style={{ background: HUE[s.id] }} />
            {s.name} <b>{(s.weight * 100).toFixed(1)}%</b>
          </li>
        ))}
      </ul>
    </div>
  );
}

// ------------------------------------------------------------------ deposit and withdraw

const FRACS = [
  { label: "25%", n: 1n, d: 4n },
  { label: "50%", n: 1n, d: 2n },
  { label: "Max", n: 1n, d: 1n },
];

function Trade({ live }: { live: Live }) {
  const { snap, wallet } = live;
  const [tab, setTab] = useState<"deposit" | "withdraw">("deposit");
  const [amt, setAmt] = useState("");
  const [frac, setFrac] = useState(1);
  const tx = useTx(live.refresh);
  const gate = walletGate(wallet);
  const u = snap.user;
  const S = snap.supply;
  const deadline = BigInt(snap.ts + 600);

  // Deposit: the shares the typed mWETH buys, less 0.01% so rounding never asks for more than was typed.
  const a0 = parseAmount(amt, DEC0);
  const shares = a0 && snap.h0 > 0n ? (mulDiv(a0, S, snap.h0) * 9999n) / 10000n : 0n;
  const need0 = mulDivUp(shares, snap.h0, S);
  const need1 = mulDivUp(shares, snap.h1, S);
  const max0 = need0 + need0 / 100n + 1n;
  const max1 = need1 + need1 / 100n + 1n;
  const after = shares > 0n ? Number(shares) / Number(S + shares) : 0;

  // Withdraw
  const f = FRACS[frac];
  const pod = u?.pod ?? 0n;
  const wShares = (pod * f.n) / f.d;
  const out0 = mulDiv(snap.h0, wShares, S);
  const out1 = mulDiv(snap.h1, wShares, S);

  const deposit = () => {
    if (gate) return gate.go();
    if (!u) return;
    const steps = [];
    if (u.allow0 < max0)
      steps.push({ label: "Approving mWETH", go: () => send(u.address, { target: "token0", functionName: "approve", args: [addresses.hook, max0] }) });
    if (u.allow1 < max1)
      steps.push({ label: "Approving mUSDC", go: () => send(u.address, { target: "token1", functionName: "approve", args: [addresses.hook, max1] }) });
    steps.push({
      label: "Depositing",
      go: () => send(u.address, { target: "hook", functionName: "deposit", args: [shares, max0, max1, u.address, deadline] }),
    });
    tx.run(steps, "Deposited. Your POD is in your wallet.").then(() => setAmt(""));
  };

  const withdraw = () => {
    if (gate) return gate.go();
    if (!u || wShares === 0n) return;
    const min0 = (out0 * 99n) / 100n;
    const min1 = (out1 * 99n) / 100n;
    tx.run(
      [{ label: "Withdrawing", go: () => send(u.address, { target: "hook", functionName: "withdraw", args: [wShares, min0, min1, u.address, deadline] }) }],
      "Withdrawn. Both tokens are in your wallet.",
    );
  };

  const mint = () => {
    if (gate) return gate.go();
    if (!u) return;
    tx.run(
      [
        { label: "Minting mWETH", go: () => send(u.address, { target: "token0", functionName: "mint", args: [u.address, faucet.token0] }) },
        { label: "Minting mUSDC", go: () => send(u.address, { target: "token1", functionName: "mint", args: [u.address, faucet.token1] }) },
      ],
      "Test tokens minted.",
    );
  };

  let label = "Deposit";
  let disabled = false;
  if (tx.busy) {
    label = tx.busy;
    disabled = true;
  } else if (gate) label = gate.label;
  else if (!a0) {
    label = "Enter an amount";
    disabled = true;
  } else if (u && need0 > u.bal0) {
    label = "Not enough mWETH";
    disabled = true;
  } else if (u && need1 > u.bal1) {
    label = "Not enough mUSDC";
    disabled = true;
  } else if (u && (u.allow0 < max0 || u.allow1 < max1)) label = "Approve and deposit";

  const lowTokens = !!u && (u.bal0 === 0n || u.bal1 === 0n);
  const noGas = !!u && u.eth === 0n;
  const price = tickToPrice(snap.twapTick ?? snap.spotTick);

  return (
    <aside className="card side trade" aria-labelledby="dp-h">
      <h2 id="dp-h" className="sr">
        Deposit or withdraw
      </h2>
      <div className="tabs">
        <button type="button" className={tab === "deposit" ? "on" : ""} aria-pressed={tab === "deposit"} onClick={() => (setTab("deposit"), tx.reset())}>
          Deposit
        </button>
        <button type="button" className={tab === "withdraw" ? "on" : ""} aria-pressed={tab === "withdraw"} onClick={() => (setTab("withdraw"), tx.reset())}>
          Withdraw
        </button>
      </div>

      {tab === "deposit" ? (
        <>
          <label className="box" htmlFor="dep-a">
            <span className="box-label">
              <span>You add</span>
              {u && (
                <span>
                  {num(units(u.bal0, DEC0))} mWETH{" "}
                  {u.bal0 > 0n && (
                    <button type="button" className="linkish" onClick={(e) => (e.preventDefault(), setAmt(maxDeposit(snap, u.bal0, u.bal1)))}>
                      Max
                    </button>
                  )}
                </span>
              )}
            </span>
            <span className="box-line">
              <input
                id="dep-a"
                className="amt"
                type="text"
                inputMode="decimal"
                autoComplete="off"
                placeholder="0"
                value={amt}
                onChange={(e) => (setAmt(cleanNumber(e.target.value)), tx.reset())}
              />
              <span className="tok">
                <EthIcon />
                mWETH
              </span>
            </span>
            <span className="box-foot">
              <span>{a0 ? usd(units(need0, DEC0) * price) : "Enter an amount"}</span>
            </span>
          </label>
          <div className="plus" aria-hidden="true">
            <svg width="18" height="18" viewBox="0 0 18 18">
              <path d="M9 3V15M3 9H15" stroke="#131318" strokeWidth="2.2" strokeLinecap="round" />
            </svg>
          </div>
          <div className="box">
            <span className="box-label">
              <span>And, in the vault's mix</span>
              {u && <span>{cents(units(u.bal1, DEC1))} mUSDC</span>}
            </span>
            <span className="box-line">
              <output className="amt" htmlFor="dep-a" style={{ display: "block" }}>
                {cents(units(need1, DEC1))}
              </output>
              <span className="tok">
                <UsdcIcon />
                mUSDC
              </span>
            </span>
          </div>
          <div className="box receive">
            <span className="box-label">You receive</span>
            <span className="box-line">
              <strong>
                {share(after)} <span>of the vault</span>
              </strong>
              <span className="tok" style={{ background: "#FFFFFF" }}>
                <Mark size={28} />
                POD
              </span>
            </span>
          </div>
          <button className="btn btn-pink btn-lg" type="button" onClick={deposit} disabled={disabled}>
            {tx.busy && <Spinner />}
            {label}
          </button>
        </>
      ) : u && pod > 0n ? (
        <>
          <div className="box">
            <span className="box-label">Your position</span>
            <span style={{ display: "block", fontSize: 34, fontWeight: 700, letterSpacing: "-0.02em" }}>{usd(sharesUsd(snap, pod))}</span>
            <span className="box-foot">{share(Number(pod) / Number(S))} of the vault</span>
          </div>
          <div className="fracs">
            {FRACS.map((x, i) => (
              <button key={x.label} type="button" className={"btn " + (frac === i ? "btn-soft" : "btn-grey")} aria-pressed={frac === i} onClick={() => setFrac(i)}>
                {x.label}
              </button>
            ))}
          </div>
          <div className="box">
            <span className="box-label">You get, from every sleeve</span>
            <span style={{ display: "block", fontSize: 20, fontWeight: 700, marginTop: 4 }}>
              {num(units(out0, DEC0))} mWETH + {cents(units(out1, DEC1))} mUSDC
            </span>
          </div>
          <button className="btn btn-pink btn-lg" type="button" onClick={withdraw} disabled={!!tx.busy || wShares === 0n}>
            {tx.busy && <Spinner />}
            {tx.busy ?? gate?.label ?? "Withdraw"}
          </button>
        </>
      ) : (
        <>
          <div className="box" style={{ padding: "24px 20px" }}>
            <p style={{ margin: 0, fontWeight: 700 }}>Nothing to withdraw yet</p>
            <p style={{ margin: "6px 0 0", color: "var(--ink2)", fontSize: 15 }}>
              {u ? "This wallet holds no POD." : "Connect a wallet that holds POD."} A withdrawal pays your share of every sleeve, in both tokens.
            </p>
          </div>
          {gate ? (
            <button className="btn btn-pink btn-lg" type="button" onClick={gate.go}>
              {gate.label}
            </button>
          ) : (
            <button className="btn btn-soft btn-lg" type="button" onClick={() => setTab("deposit")}>
              Deposit first
            </button>
          )}
        </>
      )}

      {tx.done && (
        <p className="ok" role="status">
          {tx.done}
        </p>
      )}
      {tx.error && (
        <p className="err" role="alert">
          {tx.error}
        </p>
      )}
      <p className="note">
        {noGas ? (
          <>
            You need Unichain Sepolia ETH for gas.{" "}
            <a href="https://docs.unichain.org/docs/tools/faucets" target="_blank" rel="noopener">
              Faucets
            </a>
          </>
        ) : lowTokens && tab === "deposit" ? (
          <>
            Test tokens only.{" "}
            <button type="button" className="linkish" onClick={mint} disabled={!!tx.busy}>
              Mint 1 mWETH and 3,000 mUSDC
            </button>
          </>
        ) : (
          "Withdraw in kind at any time. No lockup, no admin key."
        )}
      </p>
    </aside>
  );
}

/** The largest mWETH amount both balances cover at the vault's current mix, trimmed 2% for rounding. */
function maxDeposit(s: Snapshot, bal0: bigint, bal1: bigint): string {
  const by0 = bal0;
  const by1 = s.h1 > 0n ? mulDiv(bal1, s.h0, s.h1) : bal0;
  const a = ((by0 < by1 ? by0 : by1) * 98n) / 100n;
  return String(Math.floor(units(a, DEC0) * 1e6) / 1e6);
}

// ------------------------------------------------------------------ leaderboard

function rangeCell(s: SleeveView): [string, string, string] {
  if (s.kind === "passive") return ["Full range", "Always in range", "st st-in"];
  if (s.status === Status.Demoted) return ["Closed", "Demoted", "st st-dem"];
  if (s.status === Status.Exited) return ["Closed", "Exited", "st st-out"];
  const r = usd(tickToPrice(s.lower), 0) + "–" + usd(tickToPrice(s.upper), 0);
  if (s.status === Status.Retiring) return [r, "Retiring", "st st-out"];
  return [r, s.inRange ? "In range" : "Out of range", s.inRange ? "st st-in" : "st st-out"];
}

function Board({ live }: { live: Live }) {
  const { snap, wallet } = live;
  const rows = snap.sleeves;
  const sig = useMemo(() => new Map(rows.map((s, i) => [s.id, i + ":" + s.weight.toFixed(3)])), [rows]);
  const flash = useBlink(sig, 1800);
  const me = wallet.address?.toLowerCase();
  const minStakeUsd = sharesUsd(snap, snap.config.minStake);

  return (
    <section id="leaderboard" className="card wide board" aria-labelledby="b-h">
      <div className="head">
        <h2 id="b-h">Leaderboard</h2>
        <span>
          Ranked by record against passive. Demotion at {pc(-snap.config.demoteThreshold, 0)}. Skill leaves out what the price alone gave or took.
        </span>
      </div>
      <div className="table-scroll">
        <div role="table" aria-label="Leaderboard" className="tbl">
          <div role="row" className="cols thead">
            <span role="columnheader">#</span>
            <span role="columnheader">Curator</span>
            <span role="columnheader" className="num">
              vs passive
            </span>
            <span role="columnheader" className="num">
              Return
            </span>
            <span role="columnheader" className="num">
              Skill
            </span>
            <span role="columnheader" className="num">
              Weight
            </span>
            <span role="columnheader" className="cell-range">
              Range
            </span>
          </div>
          <div role="rowgroup" className="tbody" style={{ "--n": rows.length } as CSSProperties}>
            {rows.map((s, i) => {
              const [bot, addr] = s.who.split(" · ");
              const [range, state, stCls] = rangeCell(s);
              const cur = s.kind === "curator";
              return (
                <div
                  key={s.id}
                  role="row"
                  className={"trow" + (flash.has(s.id) ? " flash" : "") + (isOut(s) ? " out" : "") + (cur && s.curator.toLowerCase() === me ? " mine" : "")}
                  style={{ "--i": i } as CSSProperties}
                >
                  <div className="cols">
                    <span role="cell" className="rank">
                      {i + 1}
                    </span>
                    <span role="cell" className="cur">
                      <Avatar id={s.id} name={s.name} small />
                      <span style={{ minWidth: 0 }}>
                        <b>{s.name}</b>
                        <small>
                          {cur ? (
                            <a href={`${explorer}/address/${s.curator}`} target="_blank" rel="noopener" style={{ color: "inherit" }}>
                              {bot}
                              {addr && <span className="addr"> · {addr}</span>}
                            </a>
                          ) : (
                            s.who
                          )}
                        </small>
                      </span>
                    </span>
                    <span role="cell" data-label="vs passive" className={"num cell-vs " + (cur ? (s.record > 0 ? "pos" : "") : "muted")} style={{ fontWeight: 700 }}>
                      {cur ? pc(s.record) : "0.00%"}
                    </span>
                    <span role="cell" data-label="Return" className="num cell-return">
                      {pc(s.growth - 1)}
                    </span>
                    <span role="cell" data-label="Skill" className="num cell-skill">
                      {s.skill ? pc(s.skill) : "–"}
                    </span>
                    <span role="cell" data-label="Weight" className="num cell-weight" style={{ fontWeight: 600 }}>
                      {(s.weight * 100).toFixed(1)}%
                    </span>
                    <span role="cell" className="cell-range">
                      <span style={{ display: "block" }}>{range}</span>
                      <span className={stCls}>{state}</span>
                    </span>
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      </div>
      <div className="slots">
        <div>
          <b>{snap.openSlots === 0 ? "Every curator slot is taken" : `${snap.openSlots} curator slot${snap.openSlots === 1 ? "" : "s"} open`}</b>
          <span>Stake {usd(minStakeUsd)} of POD, then keep one range inside the mandate.</span>
        </div>
        <a className="btn btn-soft" href="#curate">
          Register as curator
        </a>
      </div>
    </section>
  );
}

// ------------------------------------------------------------------ activity

const ICON = {
  settle: "M3 8.5 6.5 12 13 4.5",
  fee: "M8 3V13M4.5 6.5 8 3 11.5 6.5",
  demotion: "M8 3V13M4.5 9.5 8 13 11.5 9.5",
  move: "M2.5 8H13.5M10.5 5 13.5 8 10.5 11M5.5 5 2.5 8 5.5 11",
  register: "M8 3V13M3 8H13",
  retire: "M4 4 12 12M12 4 4 12",
  deposit: "M8 2.5V10.5M4.5 7 8 10.5 11.5 7M3 13.5H13",
  withdraw: "M8 13.5V5.5M4.5 9 8 5.5 11.5 9M3 2.5H13",
};
/** Colour only where the event means something: a fee earned, a demotion, a new or a leaving curator. */
const TONE: Record<keyof typeof ICON, string> = {
  settle: "var(--ink2)",
  fee: "var(--pos)",
  demotion: "var(--neg)",
  move: "var(--ink2)",
  register: "var(--pinkink)",
  retire: "var(--warn)",
  deposit: "var(--ink2)",
  withdraw: "var(--ink2)",
};

function describe(e: FeedItem, s: Snapshot, me: string | undefined): { title: string; detail: string } {
  const name = (id: number) => s.sleeves.find((x) => x.id === id)?.name ?? `Sleeve ${id}`;
  const who = (a: Address) => (a.toLowerCase() === me ? "You" : shortAddr(a));
  switch (e.kind) {
    case "settle":
      return { title: `Epoch ${e.epoch} settled`, detail: `Every sleeve scored. Vault at ${usd(units(e.nav, DEC1))}.` };
    case "demotion":
      return { title: `${name(e.sleeve)} demoted`, detail: `Fell ${pc(s.config.demoteThreshold, 0).slice(1)} behind passive. Half its stake burned.` };
    case "fee":
      return { title: `${e.sleeves.map(name).join(" and ")} earned a fee`, detail: "Beat passive above the high-water mark." };
    case "move":
      return { title: `${name(e.sleeve)} moved its range`, detail: `${usd(tickToPrice(e.lower), 0)} to ${usd(tickToPrice(e.upper), 0)}, inside the mandate.` };
    case "register":
      return { title: `${name(e.sleeve)} joined`, detail: `${who(e.curator)} staked POD for sleeve ${e.sleeve}.` };
    case "retire":
      return { title: `${name(e.sleeve)} is retiring`, detail: "It leaves at the next settlement." };
    case "deposit":
      return { title: "Deposit", detail: `${who(e.who)} bought ${share(Number(e.shares) / Number(s.supply))} of the vault.` };
    case "withdraw":
      return { title: "Withdrawal", detail: `${who(e.who)} took out ${share(Number(e.shares) / Number(s.supply + e.shares))} of the vault.` };
  }
}

function Activity({ live }: { live: Live }) {
  const { snap, feed, now, wallet } = live;
  const me = wallet.address?.toLowerCase();
  const rows = snap.sleeves.length + 2; // as tall as the leaderboard beside it
  const items = feed?.slice(0, rows);
  return (
    <section className="card side activity" aria-labelledby="a-h">
      <div className="head">
        <h2 id="a-h">Activity</h2>
        <span>On Unichain Sepolia</span>
      </div>
      {!items ? (
        <ol className="feed" aria-busy="true" aria-label="Reading the last epochs">
          {Array.from({ length: rows }, (_, i) => (
            <li key={i} aria-hidden="true">
              <span className="ic" />
              <span>
                <span className="sk" style={{ width: "48%" }} />
                <span className="sk" style={{ width: "78%" }} />
              </span>
            </li>
          ))}
        </ol>
      ) : items.length === 0 ? (
        <p className="empty-feed">Nothing in the last few epochs. Settlements, moves and deposits show up here.</p>
      ) : (
        <ol className="feed">
          {items.map((e) => {
            const d = describe(e, snap, me);
            return (
              <li key={e.key}>
                <span className="ic" style={{ color: TONE[e.kind] }} aria-hidden="true">
                  <svg width="16" height="16" viewBox="0 0 16 16">
                    <path d={ICON[e.kind]} fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
                  </svg>
                </span>
                <span style={{ minWidth: 0 }}>
                  <span className="feed-top">
                    <strong>{d.title}</strong>
                    <time dateTime={new Date(e.ts * 1000).toISOString()}>{ago(e.ts, now)}</time>
                  </span>
                  <span className="feed-detail">{d.detail}</span>
                </span>
              </li>
            );
          })}
        </ol>
      )}
    </section>
  );
}
