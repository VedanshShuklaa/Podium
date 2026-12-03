// Everything the app reads from and sends to the Podium hook: one public client, a polled snapshot of the vault,
// the recent event feed, an injected-wallet hook and a send helper that simulates before it asks the wallet.

import { useCallback, useEffect, useRef, useState } from "react";
import {
  BaseError,
  ContractFunctionRevertedError,
  UserRejectedRequestError,
  createPublicClient,
  createWalletClient,
  custom,
  http,
  parseAbi,
  parseEventLogs,
  type Address,
  type EIP1193Provider,
  type Hash,
} from "viem";
import { hookAbi, lensAbi, tokenAbi } from "./abi";
import { addresses, chain, deployBlock, knownCurators, rpcUrl } from "./config";

export const client = createPublicClient({
  chain,
  transport: http(rpcUrl, { batch: true }),
  batch: { multicall: true },
});

const hook = { address: addresses.hook, abi: hookAbi } as const;
const lens = { address: addresses.lens, abi: lensAbi } as const;
const skill = { address: addresses.skill, abi: parseAbi(["function skill(uint256) view returns (int256)"]) } as const;

// ------------------------------------------------------------------ status, rules and maths

export const Status = { Empty: 0, Active: 1, Retiring: 2, Exited: 3, Demoted: 4 } as const;

export const RULES: Record<number, string> = {
  1: "not on the tick grid",
  2: "narrower than the minimum width",
  3: "centred too far from the market price",
  4: "moved too far this epoch",
  5: "moved again before the cooldown ended",
};

const WAD = 10n ** 18n;
export const wad = (x: bigint): number => Number(x) / 1e18;
export const mulDiv = (a: bigint, b: bigint, d: bigint): bigint => (d === 0n ? 0n : (a * b) / d);
export const mulDivUp = (a: bigint, b: bigint, d: bigint): bigint => (d === 0n ? 0n : (a * b + d - 1n) / d);

/** USDC per ETH at `tick` for the 18/6-decimal pair. */
export const tickToPrice = (tick: number): number => Math.pow(1.0001, tick) * 1e12;
/** Nearest tick on the grid for a USDC-per-ETH price. */
export const priceToTick = (price: number, spacing: number): number =>
  Math.round(Math.log(price / 1e12) / Math.log(1.0001) / spacing) * spacing;

// ------------------------------------------------------------------ snapshot

export interface SleeveView {
  id: number;
  curator: Address;
  name: string;
  who: string;
  kind: "passive" | "curator";
  status: number;
  lower: number;
  upper: number;
  epochStartCentre: number;
  moves: number;
  lastMoveAt: number;
  unlockEpoch: number;
  liquidity: bigint;
  record: number;
  growth: number;
  skill: number | null;
  stake: bigint;
  unvested: bigint;
  claimable: bigint;
  weight: number;
  h0: bigint;
  h1: bigint;
  inRange: boolean;
}

export interface Config {
  epochLength: number;
  twapWindow: number;
  minWidth: number;
  maxCentreDistance: number;
  maxShift: number;
  cooldown: number;
  minStake: bigint;
  demoteThreshold: number;
  perfFeeBps: number;
  slashBps: number;
  unstakeDelayEpochs: number;
  tickSpacing: number;
  passiveFloor: number;
  curatorCap: number;
}

export interface UserView {
  address: Address;
  pod: bigint;
  bal0: bigint;
  bal1: bigint;
  allow0: bigint;
  allow1: bigint;
  eth: bigint;
}

export interface Snapshot {
  block: bigint;
  ts: number;
  epoch: number;
  epochStart: number;
  supply: bigint;
  spotTick: number;
  twapTick: number | null;
  totalNav: bigint;
  sharePrice: bigint;
  h0: bigint;
  h1: bigint;
  sleeves: SleeveView[]; // every non-empty sleeve, ranked
  openSlots: number;
  config: Config;
  user: UserView | null;
}

const short = (a: string) => a.slice(0, 6) + "…" + a.slice(-4);

function rank(rows: SleeveView[]): SleeveView[] {
  const out = (s: SleeveView) => (s.status === Status.Demoted || s.status === Status.Exited ? 1 : 0);
  // Passive wins a tie on record: a curator leads only by beating it (as the headline says), and a sleeve that has
  // just joined, with a record of zero and no growth yet, must not rank above the benchmark.
  const passive = (s: SleeveView) => (s.kind === "passive" ? 1 : 0);
  return rows
    .slice()
    .sort((a, b) => out(a) - out(b) || b.record - a.record || passive(b) - passive(a) || b.growth - a.growth || a.id - b.id);
}

let configCache: Config | null = null;

async function readConfig(): Promise<Config> {
  if (configCache) return configCache;
  const [c, spacing] = await Promise.all([
    client.readContract({ ...hook, functionName: "getConfig" }),
    client.readContract({ ...hook, functionName: "tickSpacing" }),
  ]);
  configCache = {
    epochLength: c.epochLength,
    twapWindow: c.twapWindow,
    minWidth: c.minWidthTicks,
    maxCentreDistance: c.maxCentreDistanceTicks,
    maxShift: c.maxShiftPerEpochTicks,
    cooldown: c.moveCooldown,
    minStake: c.minStakeShares,
    demoteThreshold: wad(c.demoteThresholdWad),
    perfFeeBps: c.perfFeeBps,
    slashBps: c.slashBps,
    unstakeDelayEpochs: c.unstakeDelayEpochs,
    tickSpacing: spacing,
    passiveFloor: wad(c.passiveFloorWad),
    curatorCap: wad(c.curatorCapWad),
  };
  return configCache;
}

export async function readSnapshot(user: Address | null): Promise<Snapshot> {
  const ids = [0, 1, 2, 3, 4, 5] as const;
  const [config, block, epoch, epochStart, supply, spot, twap, sleeves, weights, totalNav, sharePrice, holdings, skills, u] =
    await Promise.all([
      readConfig(),
      client.getBlock(),
      client.readContract({ ...hook, functionName: "epoch" }),
      client.readContract({ ...hook, functionName: "epochStart" }),
      client.readContract({ ...hook, functionName: "totalSupply" }),
      client.readContract({ ...lens, functionName: "spot" }),
      client.readContract({ ...hook, functionName: "twapTick" }).catch(() => null),
      client.readContract({ ...lens, functionName: "sleeves" }),
      client.readContract({ ...lens, functionName: "currentWeights" }).catch(() => null),
      client.readContract({ ...lens, functionName: "totalNav" }).catch(() => null),
      client.readContract({ ...lens, functionName: "sharePrice" }).catch(() => null),
      Promise.all(ids.map((i) => client.readContract({ ...lens, functionName: "holdings", args: [i] }))),
      Promise.all(ids.map((i) => client.readContract({ ...skill, functionName: "skill", args: [BigInt(i)] }))).catch(() => null),
      user ? readUser(user) : Promise.resolve(null),
    ]);
  const spotTick = spot[1];
  let h0 = 0n;
  let h1 = 0n;
  for (const [a0, a1] of holdings) {
    h0 += a0;
    h1 += a1;
  }
  const rows: SleeveView[] = [];
  let openSlots = 0;
  sleeves.forEach((s, i) => {
    if (s.status === Status.Empty) {
      if (i > 0) openSlots++;
      return;
    }
    const known = knownCurators[s.curator.toLowerCase()];
    const passive = i === 0;
    rows.push({
      id: i,
      curator: s.curator,
      name: passive ? "Passive" : known ? known.name : user && s.curator.toLowerCase() === user.toLowerCase() ? "You" : "Curator " + i,
      who: passive ? "Nobody controls it" : (known ? known.bot + " · " : "") + short(s.curator),
      kind: passive ? "passive" : "curator",
      status: s.status,
      lower: s.tickLower,
      upper: s.tickUpper,
      epochStartCentre: s.epochStartCentre,
      moves: s.moves,
      lastMoveAt: Number(s.lastMoveAt),
      unlockEpoch: Number(s.unlockEpoch),
      liquidity: s.liquidity,
      record: wad(s.record),
      growth: wad(s.growthIndex),
      skill: skills ? wad(skills[i]) : null,
      stake: s.stake,
      unvested: s.unvested,
      claimable: s.claimable,
      weight: weights ? wad(weights[i]) : 0,
      h0: holdings[i][0],
      h1: holdings[i][1],
      inRange: s.liquidity > 0n && s.tickLower <= spotTick && spotTick < s.tickUpper,
    });
  });
  // Without a TWAP, value everything at spot so the page still has a NAV.
  const nav = totalNav ?? (await client.readContract({ ...lens, functionName: "navAtSpot" }).catch(() => 0n));
  return {
    block: block.number,
    ts: Number(block.timestamp),
    epoch: Number(epoch),
    epochStart: Number(epochStart),
    supply,
    spotTick,
    twapTick: twap,
    totalNav: nav,
    sharePrice: sharePrice ?? (supply > 0n ? mulDiv(nav, WAD, supply) : 0n),
    h0,
    h1,
    sleeves: rank(rows),
    openSlots,
    config,
    user: u,
  };
}

async function readUser(a: Address): Promise<UserView> {
  const t0 = { address: addresses.token0, abi: tokenAbi } as const;
  const t1 = { address: addresses.token1, abi: tokenAbi } as const;
  const [pod, bal0, bal1, allow0, allow1, eth] = await Promise.all([
    client.readContract({ ...hook, functionName: "balanceOf", args: [a] }),
    client.readContract({ ...t0, functionName: "balanceOf", args: [a] }),
    client.readContract({ ...t1, functionName: "balanceOf", args: [a] }),
    client.readContract({ ...t0, functionName: "allowance", args: [a, addresses.hook] }),
    client.readContract({ ...t1, functionName: "allowance", args: [a, addresses.hook] }),
    client.getBalance({ address: a }),
  ]);
  return { address: a, pod, bal0, bal1, allow0, allow1, eth };
}

/** Share price at the seed deposit: the base for "since launch". The seed is full range, where both sides are worth
 *  the same at the seed price, so its value is twice the token1 paid. */
let launchCache: Promise<number | null> | null = null;
export function readLaunchPrice(): Promise<number | null> {
  launchCache ??= client
    .getContractEvents({ ...hook, eventName: "Deposit", fromBlock: deployBlock, toBlock: deployBlock + 999n })
    .then((logs) => {
      const a = logs[0]?.args;
      if (!a || !a.shares || !a.amount1) return null;
      return (2 * Number(a.amount1)) / Number(a.shares);
    })
    .catch(() => {
      launchCache = null; // a busy public RPC can fail the first try; let the next poll ask again
      return null;
    });
  return launchCache;
}

// ------------------------------------------------------------------ event feed

export type FeedItem =
  | { kind: "settle"; key: string; ts: number; epoch: number; nav: bigint }
  | { kind: "demotion"; key: string; ts: number; epoch: number; sleeve: number }
  | { kind: "fee"; key: string; ts: number; epoch: number; sleeves: number[] }
  | { kind: "move"; key: string; ts: number; sleeve: number; lower: number; upper: number }
  | { kind: "register"; key: string; ts: number; sleeve: number; curator: Address }
  | { kind: "retire"; key: string; ts: number; sleeve: number }
  | { kind: "deposit" | "withdraw"; key: string; ts: number; who: Address; shares: bigint };

/** Hook events from the last 1,000 blocks and from the 1,000 blocks before the latest settlement
 *  (public RPCs cap a log query at 1,000 blocks; Unichain makes one block a second). */
export async function readFeed(snap: Snapshot): Promise<FeedItem[]> {
  const latest = snap.block;
  const settledAt = latest - BigInt(Math.max(0, snap.ts - snap.epochStart));
  const windows: [bigint, bigint][] = [[latest - 999n, latest]];
  if (settledAt < latest - 999n) windows.push([settledAt - 990n, settledAt + 9n]);
  const raw = (
    await Promise.all(
      windows.map(([fromBlock, toBlock]) => client.getLogs({ address: addresses.hook, fromBlock, toBlock }).catch(() => [])),
    )
  ).flat();
  const logs = parseEventLogs({ abi: hookAbi, logs: raw });
  const tsOf = (bn: bigint | null) => snap.ts - Number(latest - (bn ?? latest));
  const items: FeedItem[] = [];
  const fees = new Map<string, FeedItem & { kind: "fee" }>();
  for (const l of logs) {
    const ts = tsOf(l.blockNumber);
    const key = l.transactionHash + ":" + l.logIndex;
    switch (l.eventName) {
      case "EpochSettled":
        items.push({ kind: "settle", key, ts, epoch: Number(l.args.epoch), nav: l.args.totalNav });
        break;
      case "Demoted":
        items.push({ kind: "demotion", key, ts, epoch: Number(l.args.epoch), sleeve: l.args.sleeve });
        break;
      case "FeeAccrued": {
        const k = String(l.args.epoch);
        const f = fees.get(k);
        if (f) f.sleeves.push(l.args.sleeve);
        else {
          const item = { kind: "fee" as const, key, ts, epoch: Number(l.args.epoch), sleeves: [l.args.sleeve] };
          fees.set(k, item);
          items.push(item);
        }
        break;
      }
      case "RangeSet":
        items.push({ kind: "move", key, ts, sleeve: l.args.sleeve, lower: l.args.lower, upper: l.args.upper });
        break;
      case "CuratorRegistered":
        items.push({ kind: "register", key, ts, sleeve: l.args.sleeve, curator: l.args.curator });
        break;
      case "Retired":
        items.push({ kind: "retire", key, ts, sleeve: l.args.sleeve });
        break;
      case "Deposit":
        items.push({ kind: "deposit", key, ts, who: l.args.to, shares: l.args.shares });
        break;
      case "Withdraw":
        items.push({ kind: "withdraw", key, ts, who: l.args.owner, shares: l.args.shares });
        break;
    }
  }
  const seen = new Set<string>();
  return items
    .filter((x) => (seen.has(x.key) ? false : (seen.add(x.key), true)))
    .sort((a, b) => b.ts - a.ts);
}

// ------------------------------------------------------------------ polling hook

export function useVault(user: Address | null) {
  const [snap, setSnap] = useState<Snapshot | null>(null);
  const [feed, setFeed] = useState<FeedItem[] | null>(null); // null until the first read lands: not the same as "nothing happened"
  const [error, setError] = useState<string | null>(null);
  const [launch, setLaunch] = useState<number | null>(null);
  const userRef = useRef(user);
  userRef.current = user;
  const feedAt = useRef(0);

  const refresh = useCallback(async () => {
    try {
      const s = await readSnapshot(userRef.current);
      setSnap(s);
      setError(null);
      if (Date.now() - feedAt.current > 15_000) {
        feedAt.current = Date.now();
        readFeed(s).then(setFeed).catch(() => {});
      }
    } catch (e) {
      setError(e instanceof BaseError ? e.shortMessage : "Could not reach Unichain Sepolia.");
    }
  }, []);

  useEffect(() => {
    if (launch === null && snap) readLaunchPrice().then(setLaunch);
  }, [launch, snap]);

  useEffect(() => {
    refresh();
    const t = setInterval(() => {
      if (document.visibilityState === "visible") refresh();
    }, 5_000);
    return () => clearInterval(t);
  }, [refresh, user]);

  const refreshAll = useCallback(async () => {
    feedAt.current = 0;
    await refresh();
  }, [refresh]);

  return { snap, feed, error, launch, refresh: refreshAll };
}

// ------------------------------------------------------------------ wallet

declare global {
  interface Window {
    ethereum?: EIP1193Provider;
  }
}

export function useWallet() {
  const [address, setAddress] = useState<Address | null>(null);
  const [chainId, setChainId] = useState<number | null>(null);
  const eth = typeof window !== "undefined" ? window.ethereum : undefined;

  useEffect(() => {
    if (!eth) return;
    eth.request({ method: "eth_accounts" }).then((a) => setAddress((a[0] as Address) ?? null)).catch(() => {});
    eth.request({ method: "eth_chainId" }).then((c) => setChainId(Number(c))).catch(() => {});
    const onAccounts = (a: string[]) => setAddress((a[0] as Address) ?? null);
    const onChain = (c: string) => setChainId(Number(c));
    eth.on("accountsChanged", onAccounts);
    eth.on("chainChanged", onChain);
    return () => {
      eth.removeListener("accountsChanged", onAccounts);
      eth.removeListener("chainChanged", onChain);
    };
  }, [eth]);

  const connect = useCallback(async () => {
    if (!eth) {
      window.open("https://metamask.io/download/", "_blank", "noopener");
      return;
    }
    const a = await eth.request({ method: "eth_requestAccounts" });
    setAddress((a[0] as Address) ?? null);
  }, [eth]);

  const switchChain = useCallback(async () => {
    if (!eth) return;
    const id = "0x" + chain.id.toString(16);
    try {
      await eth.request({ method: "wallet_switchEthereumChain", params: [{ chainId: id }] });
    } catch (e) {
      if ((e as { code?: number }).code !== 4902) throw e;
      await eth.request({
        method: "wallet_addEthereumChain",
        params: [
          {
            chainId: id,
            chainName: chain.name,
            nativeCurrency: chain.nativeCurrency,
            rpcUrls: [...chain.rpcUrls.default.http],
            blockExplorerUrls: [chain.blockExplorers.default.url],
          },
        ],
      });
    }
  }, [eth]);

  return { address, chainId, hasWallet: !!eth, onChain: chainId === chain.id, connect, switchChain };
}

// ------------------------------------------------------------------ sending

type Write =
  | { target: "hook"; functionName: string; args: readonly unknown[] }
  | { target: "token0" | "token1"; functionName: "approve" | "mint"; args: readonly unknown[] };

function simulate(account: Address, w: Write) {
  const contract =
    w.target === "hook"
      ? { address: addresses.hook, abi: hookAbi }
      : { address: w.target === "token0" ? addresses.token0 : addresses.token1, abi: tokenAbi };
  // The ABI and function name are checked at the call sites; viem's generic inference cannot follow the union.
  return client.simulateContract({ ...contract, functionName: w.functionName, args: w.args, account } as never);
}

/** Ask the hook, without sending anything, whether it would accept a call. Returns null if it would, otherwise
 *  the reason it gives. Used to show that the mandate is enforced on chain, not only by this page. */
export async function dryRun(account: Address, w: Write): Promise<string | null> {
  try {
    await simulate(account, w);
    return null;
  } catch (e) {
    return explain(e);
  }
}

/** The gas limit to send for an estimate: half as much again. On a custom network MetaMask sends the bare estimate, and a
 *  swap that lands while the user signs can make the hook's oracle write a new checkpoint, so the call then needs more
 *  than was estimated and runs out. Unused gas is refunded. */
export const gasLimit = (estimate: bigint): bigint => (estimate * 3n) / 2n;

/** Simulate, set a gas limit with room to spare, then ask the wallet, then wait for the receipt. Throws a plain sentence
 *  on failure. */
export async function send(account: Address, w: Write): Promise<Hash> {
  const eth = window.ethereum;
  if (!eth) throw new Error("No wallet found.");
  const wallet = createWalletClient({ account, chain, transport: custom(eth) });
  try {
    const { request } = await simulate(account, w);
    const gas = gasLimit(await client.estimateContractGas(request as never));
    const hash = await wallet.writeContract({ ...(request as object), gas } as never);
    const receipt = await client.waitForTransactionReceipt({ hash });
    if (receipt.status !== "success") throw new Error("The transaction reverted.");
    return hash;
  } catch (e) {
    throw new Error(explain(e));
  }
}

const ERRORS: Record<string, string> = {
  Slippage: "The vault's mix moved while you were signing. Try again.",
  SameBlockExit: "Shares from a deposit can't leave the address in the same block.",
  StakeTooLow: "The stake is below the minimum.",
  NoFreeSleeve: "Every curator slot is taken.",
  EpochNotOver: "This epoch isn't over yet.",
  PriceDeviation: "Spot is too far from the TWAP to settle. Wait for the price to calm down.",
  OracleNotReady: "The price oracle needs a little more history.",
  StakeLocked: "The stake is still locked.",
  NotCurator: "This wallet doesn't run that sleeve.",
  SleeveNotActive: "That sleeve isn't active.",
  ZeroShares: "The amount is too small.",
  DeadlineExpired: "The request expired. Try again.",
  ERC20InsufficientBalance: "Not enough POD in this wallet.",
};

export function explain(e: unknown): string {
  if (e instanceof BaseError) {
    if (e.walk((x) => x instanceof UserRejectedRequestError)) return "Cancelled in the wallet.";
    const rev = e.walk((x) => x instanceof ContractFunctionRevertedError);
    if (rev instanceof ContractFunctionRevertedError && rev.data) {
      const name = rev.data.errorName;
      if (name === "MandateViolation") return "Range refused: " + (RULES[Number(rev.data.args?.[0])] ?? "outside the mandate") + ".";
      if (ERRORS[name]) return ERRORS[name];
      return name;
    }
    if (/insufficient funds/i.test(e.message)) return "Not enough Unichain Sepolia ETH for gas.";
    return e.shortMessage;
  }
  return e instanceof Error ? e.message : "Something went wrong.";
}
