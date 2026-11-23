# Podium — design

Date: 2026-11-14, revised 2026-11-15 and 2026-11-20 (review fixes, and the rename from Audition to Podium, listed in §16.4). Status: design, ready to build. Nothing is implemented yet.

This is the build specification for **Podium** (called *Audition* in the idea report and in earlier drafts of this document), the UHI11 hookathon entry chosen in `/home/vedansh/Uniswap/UHI11-idea-report.md` (§6.1). It is written for a builder who cannot ask the author questions.

## 0. How to read this

- **Precedence.** Where this document and the idea report disagree, this document wins. It refines the report's sketch, and every difference is listed in §16.1 so the owner can check them.
- **MUST / SHOULD / STRETCH.** MUST is required for the submission. SHOULD is built unless it endangers a MUST. STRETCH is built only when everything else is green, and only if the owner asks.
- **"Verified 2026-11-14"** means the fact was checked that day against a live system (an RPC call, a contract call, a file on this machine). The scripts and their outputs are in `/home/vedansh/Uniswap/uhi11-research/audition-recon/`. Everything else is a design decision or a default.
- **"Builder's call"** marks something deliberately left open. §16.3 collects them.
- **Project root.** Build in `/home/vedansh/Uniswap/audition/` (this document already lives there under `docs/`; the folder keeps its old name, and the pushed repository is named below). Public GitHub name: `podium-hook`, matching the owner's earlier `afterglow-hook`, `headroom-hook` and `harbor-hook`.
- **Research behind this document** is in `/home/vedansh/Uniswap/uhi11-research/` (`course-notes.md`, `landscape.md`, `past-projects.md`, `idea-pool.md`). Read `course-notes.md` §(b) and §(c) before writing the README.

Units used throughout: WAD = 1e18 fixed point. A tick is one 0.01% price step. "token1 units" are the raw smallest units of `currency1`. Timestamps are Unix seconds, dates are ISO-8601 UTC.

---

## 1. Intent

### 1.1 What it is

**One line:** a pod shop for liquidity. Several curators each manage a slice ("sleeve") of one vault inside limits the hook enforces, and every epoch the hook measures what each sleeve actually earned and moves capital toward the better ones. A passive range that nobody controls always competes.

Longer:

- A depositor puts both tokens into one vault and holds one share token. They never choose, rank or fire a manager.
- Each curator controls only the price range of their own sleeve. They cannot withdraw, swap, or touch another sleeve. Every range change is checked against a mandate in the hook.
- Once per epoch anyone calls `settle()`. The hook collects fees, values every sleeve, scores each curator by its return relative to the passive sleeve, updates capital weights with an exponential-weights rule, and moves tokens between sleeves in kind (no swap).
- A curator stakes vault shares to hold a sleeve. Underperforming passive beyond a threshold demotes the sleeve and burns part of the stake. A performance fee is paid only on outperformance of the passive sleeve above a high-water mark, in shares that vest.
- Depositors can leave at any time and receive both tokens pro rata. No curator can block that.
- Swappers see an ordinary v4 pool: static fee, no `hookData`, no return deltas.

### 1.2 Why this, and why now

The UHI11 theme is "Active Management & Curation". The course states the problem as five open issues; Podium answers three of them directly: depositors cannot verify a manager's record before following them, managers wrap Uniswap from outside, and curator economics have no standard. The organisers' deck lists a "Multi-Manager Allocator" that none of 759 past entries built, and notes that of eight am-AMM entries "none let depositors choose or fire their manager".

Evidence the builder should carry into the README (sources in §17):

- Curated lending holds $9.68B with 97 curators and the top three hold 73% (Castle Labs, 2026-11-13). People pick by brand.
- Real LPs barely manage. In the 30 days to 2026-11-14 the mainnet v4 ETH/USDC 0.05% pool processed 47,256 swaps while 302 positions were touched in 377 liquidity transactions, and only 7 of those transactions removed and re-added liquidity in one go (verified 2026-11-14; exact definition in §7.6).
- Zero of 759 past entries mention regret, experts or bandits. Online learning over LP ranges exists in the literature (Bar-On and Mansour, arXiv:2302.00610) but nobody has put it on-chain with managers as the experts.

### 1.3 What winning requires

The rubric is published: Original Idea 30%, Unique Execution 25%, Impact 20%, Functionality 15%, Pitch 10%, each 0–5, after the pass/fail gates (§3.1). Past winners share four habits, and each one drives a part of this design:

| Winner habit | What it requires here |
|---|---|
| Numbers, not claims | A replay of real swaps through the real hook code, with every published number reproducible offline (§7–§10) |
| A frontend or live deployment | A static leaderboard site that plays the replay back, plus a deployment script (§12, §13) |
| Theory imported from elsewhere | Exponential weights with a stated regret bound, shown next to the measured regret (§6.10, Appendix C) |
| An adversarial demo | A reckless curator whose out-of-mandate moves revert and whose weight collapses, on real price data (§10.4) |

The UHI10 winner Hindsight is the bar for evidence. It committed a tape of 55,822 real Unichain swaps as a CSV, kept the fetch script optional, and let judges re-price the tape in the browser. Podium does the same and goes one step further: the tape is replayed through the deployed hook's own bytecode in Foundry, not re-priced by a separate script.

### 1.4 Text for the idea form (due Mon 2026-11-16)

If the form was already sent under the name Audition, say in progress update 1 (Mon 2026-11-23) that the project is now called Podium, so the judges can match the two.

> **Podium** — a pod shop for liquidity. Several curators each manage a slice of one Uniswap v4 vault inside hook-enforced limits. Every epoch the hook measures what each slice actually earned on live flow, relative to a passive range that always competes, and moves capital toward the better ones with a no-regret rule. Curators stake shares, are paid only for beating passive, and are demoted when they don't. Depositors hold one share token, never pick a manager, and can always exit in kind. Themed track. Solo.

---

## 2. Goals, non-goals, anti-goals

### 2.1 Goals (MUST unless marked)

1. A v4 hook that owns all liquidity in one pool, split into a passive sleeve and up to five curator sleeves.
2. In-kind deposit and withdrawal that no curator can block and that no price can distort.
3. Curator range moves bounded by an on-chain mandate, with typed revert reasons.
4. Per-epoch settlement: fee collection, valuation, scoring against passive, exponential-weights update with a passive floor and a curator cap, in-kind reallocation.
5. Curator stake, demotion with slashing, and a performance fee on excess over passive above a high-water mark, vesting.
6. An on-chain track record per curator that any frontend can read: growth index, record against passive, its peak, worst drawdown, moves made.
7. A reproducible data pipeline that pulls real swap, liquidity and gas data without any API key, verifies it against a second source, and pins it by checksum.
8. A replay of that real data through the hook in Foundry, producing committed results that the README and frontend read.
9. Unit, fuzz, invariant and differential tests.
10. SHOULD: a static leaderboard frontend that plays the replay back and shows provenance.
11. SHOULD: deployment and seeding scripts, a local live demo, and a Unichain Sepolia deployment if the owner supplies a funded test key.

### 2.2 Non-goals

- Native ETH as a pool currency. ERC-20 only.
- Fee-on-transfer, rebasing or ERC-777 tokens.
- More than one pool per hook, or upgradeability, or any admin role.
- Swap routing, a custom swap router for users, or dynamic fees.
- A single-token "zap" deposit, EIP-712 signed range intents, zero-capital "paper league" curators, a fee-setting seat for the best curator, a keeper tip through Uniswap's Token Jar. These are STRETCH (§15.4).
- Measuring how returns dilute as the vault grows. The replay measures a marginal LP (§10.1).

### 2.3 Anti-goals (these make the entry a failure even if it works)

- **A number in the README, the video or the site that cannot be regenerated from the repository.** Every published figure comes from a committed results file produced by a committed command.
- **Anything modelled presented as real.** The price path is real. The curators are scripted. The vault's capital is hypothetical. Each surface says so (§7.1).
- **Tuning until the story comes out.** Parameters are fixed before the headline run, changes are logged, and a result that contradicts the pitch is published as it is (§10.6).
- **A wrapper.** If the mandate, the measurement or the exit could be removed from the hook and the product still worked, the design has drifted. The course's phrase is "Auto-rebalancing alone is a bot. A vault alone is a wrapper."
- **A curator power that reaches depositor funds.** A curator key must never be able to withdraw, swap, or change another sleeve.
- **Unbuilt integrations mentioned anywhere.** The hookathon rule is that planned integrations "will not be considered, and should not be mentioned".

---

## 3. Constraints

### 3.1 Hookathon rules (from the course and the Workshop 12 slides, read 2026-11-14)

| Item | Rule |
|---|---|
| Dates (11:59pm PT) | Idea form Mon 2026-11-16. Progress updates Mon 2026-11-23 and Mon 2026-11-30. **Final submission Thu 2026-12-03.** Demo Day Fri 2026-12-11. |
| Gate: repository | Public GitHub repository, correct branch linked. |
| Gate: video | At most 5 minutes. No AI voice. The owner records it; the builder writes the shot list only (§14.3). |
| Gate: valid hook | A real v4 hook. |
| Gate: new code | Some code must be written during the hookathon. Do not backdate commits. If building starts before Nov 16, leave real work for the window. |
| Gate: README | Lists partner integrations and where they are in the code, or states "No partner integrations". |
| Gate: originality | Copied code must be credited with its source. This includes the owner's own earlier repositories. |
| Gate: tests or frontend | At least one. This design ships both. |
| Entry | One final project per developer. Solo. Themed track. |
| Testnet | Not mandatory. |
| Sponsors | No UHI11 sponsor track is confirmed. The Request for Hooks page still lists standing partner sections, including a Unichain section. See §16.2. |

### 3.2 Toolchain (matches the owner's three working quest repositories; verified on this machine 2026-11-14)

| Tool | Version or pin | Note |
|---|---|---|
| Foundry | forge 1.5.0-stable | Default test `gas_limit` is 1,073,741,824 and `memory_limit` 134,217,728. The full replay needs both raised in its own profile (§10.3). |
| Solidity | 0.8.26, `evm_version = "cancun"`, optimizer on, 200 runs | Lower `optimizer_runs` only if the hook exceeds the 24,576-byte limit (§6.16). |
| `lib/v4-core` | commit `bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6` | Same pin as `/home/vedansh/Uniswap/return-delta-hook`. |
| `lib/uniswap-hooks` | OpenZeppelin, tag `v1.2.1` (`acbd604c409a827f7f98c9517236da860c4fca1a`) | Use `src/base/BaseHook.sol`. Its nested `v4-periphery` submodule is not initialised in the sibling repositories, so do not import from it. |
| Remappings | Copy `foundry.toml` from `return-delta-hook` | `@uniswap/v4-core/`, `@openzeppelin/uniswap-hooks/`, `forge-std/`, `solmate/`, `@openzeppelin/contracts/`. |
| Fixed-point `exp` and `ln` | `solmate/src/utils/SignedWadMath.sol` (`wadExp`, `wadLn`), MIT, already vendored through v4-core | No new dependency. |
| Python | 3.12.3, standard library only for the pipeline | `uv` 0.13.6 is installed if an optional chart script needs matplotlib. |
| Node | 24.10.0, pnpm 10.32.0 | Frontend only. |
| Machine | 16 cores, 15 GB RAM with little free, 52 GB disk free | Do not run several `forge` processes at once. |

Other environment facts:

- The shell is zsh. Quote URLs that contain `?` and glob-like arguments (`--include='*.md'`).
- A "GateGuard" hook rejects the first Bash call of a session and the first Write to each new file until a few facts are stated; the identical retry passes. Do not disable it.
- The owner's global rule: use the Context7 MCP for current library documentation (Foundry, viem, React, chart libraries) before writing code against them. For v4-core and uniswap-hooks, the vendored source at the pinned commit is the authority.

### 3.3 Access

- No API keys, no accounts. The builder cannot create accounts or enter credentials. Every data source in §7 works without a key (verified 2026-11-14).
- Testnet deployment needs a funded test key that only the owner can provide. Without it, everything else still ships (§13.3).

---

## 4. Approaches considered

Decisions the owner already made (from the idea report) are marked **owner**. The rest are the author's calls, listed again in §16.1.

### 4.1 Product shape — **owner**

Podium over the other five shortlisted ideas, with a two-stage build and a fallback if multi-sleeve reallocation is not passing by 2026-11-27 (§15.3).

### 4.2 How to produce evidence on real flow

| Approach | What it is | Trade-off |
|---|---|---|
| **A. Price-path replay through the hook in Foundry (chosen)** | Deploy a local PoolManager and the real hook, then for every real swap execute a swap that moves the pool to that swap's real post-trade price, at the real timestamp. | Exercises the actual contract. Deterministic, offline, fast. Fee income per unit of liquidity equals the real pool's (Appendix C.1). Valid for a vault that is small next to the real pool, so the vault is sized that way and the share is reported. |
| B. Off-chain re-pricing script | A Python model computes what each sleeve would have earned. This is what Hindsight did. | Quick to write, but it tests a model of the hook, not the hook. Kept only as a small independent check (§10.5). |
| C. Mainnet-fork replay of real swap amounts | Fork mainnet and replay each swap's real input amount against the new pool. | Needs archive state from an RPC, which was not found keyless. Real amounts were sized for the real pool's depth, so against a small vault the price path diverges within a few swaps. |

### 4.3 Where real data comes from

| Approach | Trade-off |
|---|---|
| **A. Keyless JSON-RPC `eth_getLogs`, cross-checked against a second RPC operator (chosen)** | Standard, reproducible by any judge with any node, no account. Needs chunking and retry logic. Verified working on 2026-11-14: 47,256 swaps, two operators, zero mismatches. |
| B. The Graph subgraph, Dune, Etherscan API | Convenient schemas, but each needs an API key the builder cannot create, and a subgraph or a Dune table is one party's derived view, harder for a judge to re-derive. Left as optional extra checks if the owner adds keys. |
| C. A bulk indexer alone (SQD Portal, HyperSync, Blockscout) | Fast, but single-vendor, and the anonymous quotas were exhausted within minutes during the check (HTTP 429 and 529). Kept as optional third sources. |

### 4.4 Where curator behaviour comes from

| Approach | Trade-off |
|---|---|
| **A. Scripted curators whose parameters are measured from real LP behaviour in the same pool and window (chosen)** | Honest and reproducible. The demo needs a steady, a set-and-forget and a reckless curator; their range widths are the real median and 10th-percentile widths. They run as bot contracts that decide from on-chain state, so they cannot look ahead. Clearly labelled as scripted. |
| B. Replay real managers' actual range histories | The most authentic in principle, but the data is too thin: 7 same-transaction rebalances in 30 days across 302 positions. Kept as STRETCH ("ghost curators"). |
| C. Hand-picked parameters | No link to reality. Rejected. |

### 4.5 Contract architecture

| Approach | Trade-off |
|---|---|
| **A. One hook contract that is also the vault share token, plus a read-only lens (chosen)** | The hook owns positions, enforces the mandate, measures and settles, so nothing a wrapper could replace. Views move to a lens to stay under the code-size limit. |
| B. Hook plus a separate vault contract | Smaller contracts, but it creates a trusted call path between them and weakens "the hook is the guard". |
| C. Hook plus an off-chain allocator | Cheapest gas, but the allocation would be a keeper's word. Rejected: it is the wrapper the theme asks to avoid. |

---

## 5. System overview

```
                 real chain (read only)                         this repository
  ┌──────────────────────────────────────┐      ┌───────────────────────────────────────────────┐
  │ Ethereum mainnet PoolManager logs     │      │ pipeline/  (Python, stdlib)                    │
  │  Swap, ModifyLiquidity, block headers │─────▶│  fetch → validate → cross-check → pin         │
  └──────────────────────────────────────┘      │  data/tape/<dataset>/   canonical CSV + manifest│
                                                 │  derive: LP stats, periods, packed tape        │
                                                 │  pack:   data/derived/<dataset>/replay/*.bin   │
                                                 └───────────────┬───────────────────────────────┘
                                                                 ▼
  ┌──────────────────────────────────────────────────────────────────────────────────────────────┐
  │ Foundry                                                                                        │
  │  src/PodiumHook.sol  (hook + vault shares)      test/replay/Replay*.t.sol                    │
  │  src/PodiumLens.sol  (views)                     local PoolManager, mock tokens, real hook   │
  │  src/libraries/*       (oracle, weights, maths)    swaps to each real price at each real time  │
  └───────────────┬──────────────────────────────────────────────────────────────────────────────┘
                  ▼
     data/results/<dataset>/<run>/  epochs.csv, sleeves.csv, moves.csv, run.json
                  ▼
     pipeline/report.py  → summary.json → README numbers, frontend bundle, static charts
                  ▼
     frontend/  static leaderboard (replay mode)  ──── optional live mode ───▶ anvil / Unichain Sepolia
```

Three rules hold the system together:

1. Data flows one way: `raw → tape → derived → results → report`. Nothing downstream is edited by hand.
2. The tape is immutable once pinned. Its checksum is in the manifest and in the dataset registry, and the replay refuses to run on a tape whose checksum differs.
3. The same hook bytecode serves the tests, the replay, the local demo and the testnet deployment. There is no "replay build" of the hook.

---

## 6. On-chain design

### 6.1 Files

```
src/
  PodiumHook.sol            the hook, the ERC-20 vault share, custody, every state-changing function
  PodiumLens.sol            read-only helper for the frontend, bots and tests (not trusted by the hook)
  interfaces/IPodium.sol    structs, events, errors, external signatures
  libraries/TwapOracle.sol    two-checkpoint tick accumulator (§6.5)
  libraries/SleeveMath.sol    amounts for liquidity, liquidity for amounts, token0-to-token1 value (§6.6)
  libraries/WeightMath.sol    exponential weights with floor and cap (§6.10)
  libraries/Mandate.sol       range checks returning a reason code (§6.8)
  libraries/SettleLogic.sol   scoring, fee, weights and reallocation arithmetic, as an external (linked) library (§6.16)
  demo/DemoToken.sol          open-mint ERC-20 for the demo and testnet only
  demo/ReplayRouter.sol       swaps a pool to a target price, minting demo tokens as needed (demo and testnet only)
  demo/bots/                  the three scripted curators as contracts (§10.4)
```

`PodiumHook` inherits OpenZeppelin `BaseHook`, OpenZeppelin `ERC20` and `ReentrancyGuard`, and implements `IUnlockCallback`, the same shape as `/home/vedansh/Uniswap/return-delta-hook/src/HarborHook.sol`. Port Harbor's unlock, `sync`/`settle`/`mint` and `burn`/`take` code and credit it in the README with its repository and commit.

The share token is `Podium Vault Share`, symbol `POD`, 18 decimals.

### 6.2 Pool and permissions

One pool per hook instance, fixed in the constructor: two sorted ERC-20 currencies of any decimals, a static fee, a tick spacing. The replay and the demo use fee 500 and tick spacing 10 with an 18-decimal `currency0` and a 6-decimal `currency1`. That is the shape of the real ETH/USDC pool, so real `sqrtPriceX96` values and ticks apply unchanged.

| Permission | What the hook does |
|---|---|
| `afterInitialize` | Requires the pool key to equal the constructor's and the caller to be the constructor's `initializer`. Records the initial tick, starts the oracle and starts epoch 0. |
| `beforeAddLiquidity` | Always reverts `OnlyHookLiquidity`. |
| `afterSwap` | Updates the tick accumulator. Nothing else. |
| `beforeDonate` | Always reverts `DonationsDisabled`. |

Notes:

- The hook's own `modifyLiquidity` calls skip its callbacks. v4-core's `Hooks.noSelfCall` returns early when `msg.sender` is the hook (verified in the vendored source). That is why `beforeAddLiquidity` can revert unconditionally.
- `beforeRemoveLiquidity` is not needed: nobody but the hook can ever hold a position in this pool, so there is nothing for an outsider to remove.
- Donations are blocked because v4-core itself warns that a donation inflates `feesAccrued` for in-range positions. Here it would let a curator buy a score.
- No return-delta flags, no dynamic fee, no `hookData`. The pool stays eligible for default routing.
- On a pool with no liquidity anyone can move the price for free. The initializer restriction stops a stranger from creating the pool at a bad price, and the seed deposit's `max0` and `max1` protect the first depositor if the price is moved before the seed. On a live chain, initialise and seed in one transaction through a small helper so there is no window at all (SHOULD).
- `afterInitialize` sees as `sender` whoever called `PoolManager.initialize`. When the helper is used, that is the helper, not the deployer, so the helper's address must be known before the hook is constructed. Deploy the helper with CREATE2 from a fixed salt (or compute its CREATE address from the deployer's nonce) and pass that address as `initializer`. In Foundry tests and the replay, the initializer is the test contract.

### 6.3 State

Immutable configuration is one struct passed to the constructor (parameters and defaults in §6.13), together with the two currencies, the fee, the tick spacing and the `initializer` address. There are no setters, so the constructor rejects (`InvalidPool`) a config that could never seed, average or settle: passive bounds not aligned to the tick spacing, `passiveLower >= passiveUpper`, bounds outside `[MIN_TICK, MAX_TICK]`, `passiveFloorWad` or `curatorCapWad` above `WAD`, or `twapWindow` below 2 seconds. `register` and `settle` revert `InvalidPool` until the pool is initialised.

Storage:

- `sleeves[MAX_SLEEVES]` with `MAX_SLEEVES = 6`. Index 0 is the passive sleeve. Indices 1–5 are curator slots.
- The oracle (§6.5), `epoch`, `epochStart`.
- The ERC-20 share ledger and, per address, `lockBlock` and `lockedShares`: the shares that address received from deposits in block `lockBlock` (§6.7).
- A flag that is true only while the hook itself has asked the PoolManager to unlock.

Per sleeve:

| Field | Meaning |
|---|---|
| `curator` | Address allowed to move the range. Zero for the passive sleeve. |
| `status` | `Empty`, `Active`, `Retiring`, `Exited`, `Demoted`. The passive sleeve is always `Active`. |
| `tickLower`, `tickUpper` | Current range. |
| `liquidity` | Liquidity of the sleeve's position. Mirrors the PoolManager exactly. |
| `idle0`, `idle1` | ERC-6909 claims attributed to this sleeve. |
| `baseline` | NAV per share at the start of the current epoch, WAD-scaled. Zero means "not scored this epoch". |
| `score` | Sum of per-epoch log excess over passive, each term clamped to `±clampX`. WAD, signed. Drives the weights. Always 0 for the passive sleeve. |
| `record` | The same sum with only the upside clamped, so a loss is never truncated. Drives fees and demotion, and is the figure shown to depositors. Always 0 for the passive sleeve. |
| `peakRecord` | Highest `record` reached, the high-water mark. |
| `maxDrawdown` | Largest `peakRecord − record` seen. |
| `growthIndex` | Product of the sleeve's per-epoch growth factors since it was first scored, WAD. "What 1 unit run by this curator became." |
| `prior` | Weight multiplier set at registration (§6.10). |
| `stake`, `unvested`, `claimable` | Share amounts held by the hook for this curator. |
| `lastMoveAt`, `epochStartCentre`, `moves`, `epochsScored`, `unlockEpoch` | Mandate bookkeeping and record keeping. |

The track record a depositor or frontend reads is `growthIndex`, `record`, `peakRecord`, `maxDrawdown`, `epochsScored` and `moves`, plus the events in §6.12. `score` and `record` are equal until a clamp binds.

### 6.4 Custody

- All tokens stay inside the PoolManager, either as liquidity in a position owned by the hook with `salt = bytes32(sleeveId)`, or as ERC-6909 claims owned by the hook. Two sleeves with the same ticks are still separate positions because the salt differs.
- Accounting never reads `balanceOf`. The sleeve fields are the ledger. Tokens or claims sent to the hook directly change nothing.
- Every state-changing function is `nonReentrant` and updates the oracle first. Those that move tokens or liquidity then call `poolManager.unlock`. `unlockCallback` is `onlyPoolManager` and reverts unless the hook-initiated flag is set.
- `modifyLiquidity` returns `(callerDelta, feesAccrued)` and `callerDelta` already includes the fees. Whenever a position is touched, its accrued fees are credited to that sleeve's idle balance **before** any pro-rata arithmetic. Getting this order wrong lets a new depositor take a share of fees earned before they arrived.
- Positive deltas owed to the hook are turned into claims with `mint`. Amounts the hook owes are paid with `burn`. Users pay with `sync` → `safeTransferFrom(user, poolManager)` → `settle()`, and the settled amount must equal the expected amount or the call reverts (this rejects fee-on-transfer tokens). Users are paid with `take`.
- Every unlock ends with all of the hook's deltas at zero.

### 6.5 Oracle

A rolling time-weighted average tick, cheap enough to update on every swap.

```
state:  tickCumulative (int56), lastTick (int24), lastTs (uint32),
        cpOld = (ts, cumulative), cpNew = (ts, cumulative)

init (afterInitialize):       lastTick = initial tick; lastTs = now; cpOld = cpNew = (now, 0)

touch():                      # start of every hook entrypoint, and first thing in afterSwap
    dt = now - lastTs
    if dt > 0: tickCumulative += lastTick * dt; lastTs = now
    if now - cpNew.ts >= twapWindow / 2: cpOld = cpNew; cpNew = (now, tickCumulative)

afterSwap: touch(); lastTick = current pool tick

twapTick():                   # reverts OracleNotReady while now - cpOld.ts < twapWindow / 2
    cumNow = tickCumulative + lastTick * (now - lastTs)
    return floor((cumNow - cpOld.cumulative) / (now - cpOld.ts))
```

`floor` means rounding toward negative infinity. Solidity's signed division rounds toward zero, and every tick in the target pool is negative, so implement it as v3's `OracleLibrary` does: divide, then subtract one when the numerator is negative and the division left a remainder.

The averaging window is therefore between half of `twapWindow` and the whole of it (longer if nobody touched the pool). There is no ring buffer and no cardinality to grow. The price used for valuation is `TickMath.getSqrtPriceAtTick(twapTick())`.

### 6.6 Valuation

The net asset value of sleeve *i*, in token1 units:

```
(a0, a1) = token amounts the sleeve's position would return if burned now, at the pool's spot sqrt price, rounded down
NAV_i    = value1(a0 + idle0_i) + a1 + idle1_i
value1(x) = mulDiv(mulDiv(x, sqrtP_twap, 2^96), sqrtP_twap, 2^96)        # token0 priced at the TWAP
```

Quantities come from the spot state, prices come from the TWAP. This choice matters:

- Turning a position into idle tokens, or idle tokens into a position, does not change NAV. So a curator cannot change their score by moving a range, and reallocation conserves total NAV exactly.
- Deposits and withdrawals scale quantities, so they leave NAV per share unchanged.
- The TWAP keeps the token0 price from being set inside one block. `settle()` additionally requires the spot tick to be within `maxDeviationTicks` of the TWAP tick.

`totalNav = Σ NAV_i`. Share price is `totalNav * WAD / totalSupply`. The numeraire is `currency1` by design; deploy on pairs where `currency1` is the unit depositors think in.

`SleeveMath` computes amounts with v4-core's `SqrtPriceMath` (MIT). For "largest liquidity that fits these two balances in this range at this price" it implements the standard formulas and then checks, with the same round-up the PoolManager uses for additions, that the amounts required do not exceed the balances, stepping the liquidity down if they would. Do not import `v4-core/test/utils/LiquidityAmounts.sol`: its header is `UNLICENSED`.

### 6.7 Deposits and withdrawals

```
deposit(uint256 shares, uint256 max0, uint256 max1, address to, uint256 deadline) returns (uint256 amount0, uint256 amount1)
withdraw(uint256 shares, uint256 min0, uint256 min1, address to, uint256 deadline) returns (uint256 amount0, uint256 amount1)
```

**Deposit, when shares already exist.** With `S = totalSupply()`, for every sleeve that holds anything:

1. If it has liquidity, add `ceil(liquidity * shares / S)` to its position. Credit the fees that call returns to the sleeve's idle balance. The depositor owes the principal.
2. Then top up idle: the depositor owes `ceil(idle0 * shares / S)` and `ceil(idle1 * shares / S)`, computed after step 1 added the fees.
3. Revert `Slippage` if the totals exceed `max0` or `max1`. Pull the totals, mint `shares` to `to`, and lock them: if `lockBlock[to] != block.number` set `lockBlock[to] = block.number` and `lockedShares[to] = shares`, otherwise add `shares` to `lockedShares[to]`.

**Withdraw.** Read `S = totalSupply()` **before** anything else, then burn the shares. Every pro-rata amount below uses that pre-burn `S`; using the supply after the burn would pay a holder of half the supply the whole vault. For every sleeve:

1. If its liquidity is non-zero, remove `floor(liquidity * shares / S)`. A removal that rounds to zero is still sent, because it collects the sleeve's fees. A sleeve with zero liquidity is skipped: v4-core reverts `CannotUpdateEmptyPosition` on a zero change to an empty position, and an empty curator sleeve would otherwise block every exit.
2. Credit the fees to idle, then pay out `floor(idle * shares / S)` of each idle balance.

Revert `Slippage` below the minimums.

The same rule applies everywhere the hook touches a position: settlement step 1, deposit step 1, `setRange` and reallocation call `modifyLiquidity` only on positions with non-zero liquidity, and never add zero liquidity.

**Seed deposit, when no shares exist.** `shares` is read as the liquidity to add to the passive range. `MIN_SHARES = 1000` are minted to `0x…dEaD` and the rest to `to`. Because those shares can never be burned, the pool never returns to zero liquidity.

Properties to hold and test:

- No price is an input. The depositor supplies whatever mix the sleeves hold right now, so depositing at a manipulated spot price transfers no value in either direction.
- Rounding always favours the vault: up on the way in, down on the way out.
- No function a curator can call makes `withdraw` revert.
- **Same-block rule (SHOULD).** Shares received from a deposit cannot leave their address in the block they arrived: a withdrawal or transfer reverts `SameBlockExit` if it would take the balance below `lockedShares` while `lockBlock == block.number`. Transfers to the hook itself for staking are exempt, and count against the newly received shares first: staking them in their deposit block lowers `lockedShares` by the amount staked. This stops a deposit–swap–withdraw sandwich inside one block. Only the newly received shares are locked, never the address's earlier balance, so a stranger who deposits dust to someone else's address cannot block that person's exit.

### 6.8 Curators and the mandate

```
register(int24 lower, int24 upper, uint256 stakeShares) returns (uint8 sleeve)
setRange(uint8 sleeve, int24 lower, int24 upper)
retire(uint8 sleeve)
withdrawStake(uint8 sleeve)
claimFees(uint8 sleeve)
```

- **`register`** is permissionless. It needs `stakeShares >= minStakeShares`, a free slot (`NoFreeSleeve` otherwise) and a range that passes mandate rules 1–3, so it reverts `OracleNotReady` on a pool younger than half the TWAP window. The stake moves into the hook. The sleeve starts `Active`, empty, with `score = record = 0` and `prior = entryPrior`. It receives capital at the next `settle()` and is scored from the epoch after that. A curator may be a contract.
- **`setRange`** is callable only by the sleeve's curator while `Active`. It checks the mandate, removes the whole position into the sleeve's idle balance (skipped if the sleeve has no liquidity), stores the new range, and adds back the largest liquidity that fits at the spot price (skipped if that is zero). Whatever does not fit stays idle. There is no swap, so there is nothing to sandwich.
- **`retire`** marks the sleeve `Retiring`. At the next `settle()` it is scored one last time, emptied, and becomes `Exited`, or `Demoted` if that last scoring meets the demotion test of §6.9 step 6.
- **`withdrawStake`** works once `epoch >= unlockEpoch` for an `Exited` or `Demoted` sleeve. It returns the remaining stake and any vested or unvested fee shares, and frees the slot.
- **`claimFees`** transfers `claimable` shares to the curator.

The mandate is global and immutable. `setRange` reverts `MandateViolation(code)` with the first failing rule:

| Code | Rule | Check |
|---|---|---|
| 1 | Alignment | `lower < upper`, both multiples of `tickSpacing`, both inside the usable tick range |
| 2 | Minimum width | `upper − lower >= minWidthTicks` |
| 3 | Distance from market | `abs((lower + upper) / 2 − twapTick) <= maxCentreDistanceTicks` |
| 4 | Shift per epoch | `abs(newCentre − epochStartCentre) <= maxShiftPerEpochTicks`, where `epochStartCentre` is the sleeve's centre at the last settlement |
| 5 | Cooldown | `block.timestamp >= lastMoveAt + moveCooldown` |

`PodiumLens.checkRange(sleeve, lower, upper)` returns the code without reverting so bots and the frontend can ask first.

Known limit: slots are first come, first served. A curator who copies the passive range holds a slot for free, earns no fee and is never demoted. A challenge rule is STRETCH.

### 6.9 Settlement

`settle()` is permissionless. It reverts `EpochNotOver` before `epochStart + epochLength` and `PriceDeviation` when the spot tick is further than `maxDeviationTicks` from the TWAP tick (the caller simply tries again later). Inside one unlock:

1. **Collect.** Poke every position with liquidity. Fees go to that sleeve's idle balance.
2. **Value.** Compute `NAV_i` for every sleeve, `totalNav`, and `S = totalSupply()`.
3. **Score.** Only if the passive sleeve has a baseline. For each curator sleeve that is `Active` or `Retiring` and has a baseline:
   ```
   g_i = (NAV_i * WAD / S) * WAD / baseline_i            # growth factor this epoch, WAD
   x_i = ln(g_i) − ln(g_0)                               # log excess over passive, unclamped; g_0 is the passive sleeve's g
   score_i  += clamp(x_i, −clampX, +clampX)              # drives the weights
   record_i += min(x_i, +clampX)                         # drives fees and demotion; a loss counts in full
   growthIndex_i = growthIndex_i * g_i / WAD;   epochsScored_i += 1
   ```
   Update `maxDrawdown` from `record`. The passive sleeve only updates its `growthIndex`. If `g_i` rounds to zero (`wadLn(0)` would revert), skip the `ln`, leave `score` unchanged, set `record` to `min(record, −demoteThreshold)` and `growthIndex` to 0, and mark the sleeve for demotion in step 6 whatever its earlier record. A sleeve that lost everything is always demoted.
4. **Vest.** For each curator sleeve move `unvested / 4` to `claimable`.
5. **Fee.** For each `Active` sleeve whose `record` is above `peakRecord`:
   ```
   e          = record_i − peakRecord_i
   attributed = NAV_i * (WAD − exp(−e)) / WAD            # the part of the sleeve's NAV owed to the new high
   feeValue   = attributed * perfFeeBps / 10_000
   feeShares  = feeValue * S / (totalNav − feeValue)     # minted to the hook, added to unvested_i
   peakRecord_i = record_i
   ```
6. **Demote and exit.** An `Active` or `Retiring` sleeve with `record <= −demoteThreshold`, or one marked in step 3, becomes `Demoted`: burn `stake * slashBps / 10_000` and all of `unvested`, and set `unlockEpoch` to the new epoch number plus `unstakeDelayEpochs`. Any other `Retiring` sleeve becomes `Exited` with the same unlock rule. Retiring therefore cannot be used to dodge a slash the next settlement would bring. Burning shares raises the share price for everyone else, which is how depositors are compensated.
7. **Weights.** Over the participating set, which is the passive sleeve and the `Active` curators, per §6.10.
8. **Reallocate.** Targets are `T_i = totalNav * w_i / WAD`; leaving sleeves have a target of zero.
   - If nobody is leaving and `Σ|NAV_i − T_i| / 2 < totalNav * rebalanceBandBps / 10_000`, move nothing.
   - Otherwise each sleeve above target gives up the fraction `(NAV_i − T_i) / NAV_i` of its liquidity and of both idle balances into a pot. Each sleeve below target receives `pot * (T_j − NAV_j) / Σ deficits` of each token, rounded down. Dust goes to the passive sleeve.
9. **Compound.** Every participating sleeve adds the largest liquidity its idle balances allow, in its current range, at the spot price.
10. **Baselines.** With the share supply after steps 5 and 6, set `baseline_i = NAV_i * WAD / supply` for every participating sleeve (zero if it holds nothing) and record each sleeve's centre as `epochStartCentre`.
11. `epoch += 1`, `epochStart = block.timestamp`, emit the events.

Why scores are unaffected by flows: between settlements only deposits and withdrawals change the share supply, and they scale every sleeve by the same factor, so NAV per share of a sleeve moves only with that sleeve's own performance. Fee mints and slashing burns happen after scoring and before the new baselines.

### 6.10 Weights

For sleeve *i* in the participating set, with `E_i = score_i` (zero for passive) and `E_max` the largest of them:

```
s_i = prior_i * exp( eta * (E_i − E_max) )        # passive: prior = 1.0;  curators: prior = entryPrior
w_i = s_i / Σ s
```

Subtracting `E_max` keeps the exponent non-positive so `wadExp` cannot overflow. Then project onto the limits:

1. **Cap.** Repeat at most once per sleeve: any curator with `w_i > curatorCap` is fixed at the cap, and the other unfixed weights are rescaled so the total is 1.
2. **Floor.** If `w_0 < passiveFloor`, set it to the floor and rescale all curators down to share `1 − passiveFloor`.
3. Give any rounding residue to `w_0`. The weights then sum to exactly WAD.

What this rule is: exponential weights (Hedge) over the sleeves, where each sleeve's gain per epoch is its clamped log excess over passive, with a non-uniform prior that starts new curators small. Because the passive sleeve's score is always zero, a curator's weight relative to passive is `entryPrior * exp(eta * score)` before the floor and the cap. Fees and demotion read `record`, which differs from `score` only when a loss was larger than the clamp.

What the mathematics promises (Appendix C.2): without the floor, cap and clamp, and with a uniform prior, the vault's log wealth after *T* epochs trails the best single sleeve's by at most `ln N / eta + eta * T * (2 * clampX)^2 / 8`. With the tuned `eta` this is `2 * clampX * sqrt(T * ln N / 2)`. Because passive is one of the sleeves, the same bound holds against passive LPing. At a 30-day horizon the bound is loose; publish it next to the measured regret and call it a worst-case guarantee, not an expected result.

### 6.11 Stake, fee and demotion in one place

| Element | Rule |
|---|---|
| Stake | At least `minStakeShares` vault shares, escrowed in the hook. It stays invested like any share, so the curator's own money rides on the vault. |
| Performance fee | `perfFeeBps` of the NAV attributable to a new high in `record`. Paid in newly minted shares. No management fee, no fee for matching passive. |
| Vesting | A quarter of the unvested balance becomes claimable at each settlement. |
| Clawback | Demotion burns the whole unvested balance. |
| Demotion | `record <= −demoteThreshold`. Losses are not clamped in `record`, so one catastrophic epoch is enough. The sleeve is emptied at that settlement, `slashBps` of the stake is burned, the rest unlocks after `unstakeDelayEpochs`. |
| Exit | `retire`, one more settlement, then the same unlock delay. |

### 6.12 Events and errors

Events are the track record. A frontend must be able to rebuild every chart from them.

```
Deposit(address indexed sender, address indexed to, uint256 shares, uint256 amount0, uint256 amount1)
Withdraw(address indexed owner, address indexed to, uint256 shares, uint256 amount0, uint256 amount1)
CuratorRegistered(uint8 indexed sleeve, address indexed curator, int24 lower, int24 upper, uint256 stake)
RangeSet(uint8 indexed sleeve, int24 lower, int24 upper, uint128 liquidity, uint256 idle0, uint256 idle1, int24 twapTick)
EpochSettled(uint256 indexed epoch, int24 twapTick, int24 spotTick, uint256 totalNav, uint256 shareSupply)
SleeveSettled(uint256 indexed epoch, uint8 indexed sleeve, uint256 nav, uint256 growthWad, int256 excessWad, int256 scoreWad, int256 recordWad, uint256 weightWad)
FeeAccrued(uint256 indexed epoch, uint8 indexed sleeve, uint256 feeShares)
Demoted(uint256 indexed epoch, uint8 indexed sleeve, uint256 slashedShares, uint256 burnedUnvested)
Retired(uint8 indexed sleeve)
StakeWithdrawn(uint8 indexed sleeve, address indexed curator, uint256 shares)
```

`SleeveSettled.nav` is the value after reallocation and `excessWad` is that epoch's unclamped excess. Custom errors only, no revert strings: `OnlyHookLiquidity`, `DonationsDisabled`, `InvalidPool`, `NotInitializer`, `NotCurator`, `SleeveNotActive`, `NoFreeSleeve`, `StakeTooLow`, `StakeLocked`, `MandateViolation(uint8 code)`, `EpochNotOver`, `PriceDeviation(int24 spotTick, int24 twapTick)`, `OracleNotReady`, `Slippage`, `DeadlineExpired`, `InvalidRecipient`, `ZeroShares`, `SameBlockExit`, `ShortSettlement` (a user's token transfer settled less than expected, §6.4), `NoPendingOperation` (`unlockCallback` called while the hook-initiated flag is not set, §6.4).

### 6.13 Parameters

All immutable. "Replay" is the configuration for the canonical run on the real tape. "Compressed demo" is for a live chain where time cannot be warped (§13.3). These are starting values; §10.6 says how they may change.

| Parameter | Meaning | Replay | Compressed demo |
|---|---|---|---|
| `epochLength` | Seconds between settlements | 14,400 (4 h) | 120 |
| `twapWindow` | Oracle window, seconds | 1,800 | 20 |
| `maxDeviationTicks` | Spot-to-TWAP gate for `settle()` | 150 | 150 |
| `passiveLower`, `passiveUpper` | Passive range | −887,270 / 887,270 (full range at spacing 10) | same |
| `minWidthTicks` | Narrowest allowed range | 60 | 60 |
| `maxCentreDistanceTicks` | Centre to TWAP | 1,000 | 1,000 |
| `maxShiftPerEpochTicks` | Centre movement per epoch | 1,500 | 1,500 |
| `moveCooldown` | Seconds between moves by one curator. The harness pokes bots on the same cadence (§10.3), so a bot is never refused for cooldown by accident | 3,600 | 30 |
| `etaWad` | Learning rate | 2.4822e18 (tuned for `T = 180`, `N = 4`) | same |
| `clampXWad` | Clamp on per-epoch log excess: both sides for `score`, upside only for `record` | 0.05e18 | same |
| `passiveFloorWad` | Minimum passive weight | 0.20e18 | same |
| `curatorCapWad` | Maximum weight per curator | 0.50e18 | same |
| `entryPriorWad` | Prior of a new curator relative to passive | 0.25e18 | same |
| `minStakeShares` | Stake to hold a sleeve | 1% of the planned seed shares (known before deployment, because seed shares equal seed liquidity) | same |
| `slashBps` | Stake burned on demotion | 5,000 | same |
| `demoteThresholdWad` | How far below zero `record` may fall before demotion | 0.10e18 | same |
| `perfFeeBps` | Fee on attributed excess | 1,000 | same |
| `unstakeDelayEpochs` | Epochs before stake unlocks | 2 | same |
| `rebalanceBandBps` | Turnover below which nothing moves | 50 | same |

The passive sleeve is full range on purpose: it is always in range, needs nobody, and is what "passive" means to most people (a v2-style position). The measured real median LP width is used for a scripted curator instead (§10.4).

`minWidthTicks = 60` is the 10th-percentile width real LPs chose in this pool (§7.6), so the reckless curator's range is one that real people actually use.

`maxCentreDistanceTicks = 1,000` leaves room for a median-width range placed wholly on one side of the price (its centre is 610 ticks away), which a sleeve holding a single token needs (§10.4).

### 6.14 Invariants

Each becomes a Foundry invariant or a fuzz property (§11).

| # | Invariant |
|---|---|
| I1 | Backing: the hook's ERC-6909 balance of each currency is at least the sum of the sleeves' idle balances, and equal when nobody has gifted claims. |
| I2 | Mirror: each sleeve's stored liquidity equals the PoolManager's liquidity for the position `(hook, tickLower, tickUpper, salt = id)`, and the pool's active liquidity equals the sum over in-range sleeves. |
| I3 | Shares: the hook's own share balance equals the sum of `stake + unvested + claimable` over sleeves. |
| I4 | Exit: for any holder, withdrawing their full balance succeeds in any later block, whatever curators have done. |
| I5 | No free value: a deposit followed by a withdrawal of the same shares returns at most what was paid in, in both tokens. |
| I6 | Flow neutrality: a deposit or withdrawal never lowers the NAV per share of the other holders. |
| I7 | Weights: they sum to WAD, passive is at or above the floor, every curator is at or below the cap, and non-participating sleeves have zero. |
| I8 | Passive: `score_0 == record_0 == 0`, the passive range never changes, and no address is its curator. |
| I9 | Mandate: after any successful `setRange` the stored range satisfies rules 1–5 as evaluated in that block. |
| I10 | Curator reach: no sequence of curator calls changes another sleeve's liquidity or idle balances, or moves any token out of the PoolManager. |
| I11 | Conservation: across `settle()`, total token0 and total token1 held for the vault (position amounts at spot plus idle) are unchanged up to one unit per position operation. |
| I12 | Oracle: `twapTick()` lies between the lowest and highest tick recorded inside its window. |

### 6.15 Threat model

| Threat | Mitigation | Proven by |
|---|---|---|
| A stranger calls a callback or the unlock callback | `BaseHook` checks, `onlyPoolManager`, hook-initiated flag | Unit tests calling each entry directly |
| Rounding drains the vault over many operations (the Bunni v2 failure) | Round against the actor everywhere; sleeve ledgers never mixed; sequence fuzzing | I1, I5, I6, I11 |
| Reentrancy through a token | One guard on every external function; effects before interactions; standard ERC-20 only; short-settlement check | Hostile-token test (reuse Harbor's `HostileToken`) |
| Share inflation by the first depositor | Shares are requested, assets are charged rounded up; dead shares; ledger ignores gifts | Fuzz on first and second deposit |
| Curator key stolen | The key can only move one range inside the mandate | I10 |
| A rogue curator parks a narrow range where informed flow will hit it | Minimum width, cooldown and shift limits bound the loss per move; the cap bounds the capital exposed; `record` counts losses in full, so demotion follows at `demoteThreshold` | Scenario test; replay |
| Curator scores by moving ranges around settlement | Valuation is invariant to position-versus-idle (§6.6) | Unit test: `setRange` leaves NAV unchanged |
| Price pushed at settlement to inflate a mark | TWAP price, deviation gate, clamp on per-epoch excess, fee vesting, high-water mark; pushing the price costs the attacker more than the fee it can mint | Test that measures attacker cost against fee minted |
| Wash trading or donations to raise a score | Donations revert; the full-range passive sleeve is always in range, so it and the other sleeves take most of any fee a curator pays | Unit test |
| Lucky narrow range, or many sybil curators | Stake per sleeve, minimum width, per-curator cap, small entry prior, demotion | Replay |
| Sandwich of a deposit or a rebalance | Deposits are in kind; range moves do not swap; same-block rule | I5; unit test |
| Griefing an exit with dust deposits to the victim's address | The same-block lock covers only newly received shares | Unit test |
| An empty curator sleeve blocks withdrawals | Positions with zero liquidity are never touched | I4; unit test |
| Free price moves on an empty pool | Initializer restriction, seed in the deploy script, dead shares keep liquidity above zero | Deploy script test |
| Stale oracle after a quiet period | The accumulator carries the last tick forward; `settle()` gate | I12 |
| `settle()` runs out of gas | `MAX_SLEEVES = 6`; settlement is its own transaction | Gas test at six sleeves |

Deliberate omissions, to state in the README: there is no admin, no pause and no upgrade path, because any of them would be a way to block exits. The cost is that a bug cannot be patched in place. This is unaudited hackathon code.

### 6.16 Size and gas

- The hook must stay under 24,576 bytes of runtime code. Check with `forge build --sizes` in CI. A hook that is also an ERC-20 and carries settlement, weights and fee arithmetic will very likely not fit, so plan for it from the start instead of fixing it later: views go in the lens from M2, and the settlement arithmetic (scoring, fee, weights, reallocation targets) goes in `SettleLogic`, an external library with `public` functions that is linked at deployment, from M4. The hook keeps storage, custody and the PoolManager calls. If it is still over, lower `optimizer_runs` (Hindsight shipped at 50), and use `via_ir` last. Deployment scripts deploy the library first and link it; the replay uses the same linked bytecode.
- Report, do not hard-assert, these measured costs in the README: `afterSwap` overhead, `deposit` and `withdraw` at four sleeves, `setRange`, `settle()` at four and at six sleeves. Convert `settle()` to dollars with the real base fees in the tape (§7.4).

### 6.17 Lens

`PodiumLens` holds no state and is given the hook address. It SHOULD expose: all sleeves in one call, `sleeveNav(i)`, `totalNav()`, `sharePrice()`, current and target weights, `previewDeposit(shares)`, `previewWithdraw(shares)`, `checkRange(...)`, `previewFit(sleeve, lower, upper)` (the liquidity that would fit and the idle balances left over), `twapTick()`, epoch timing, and the configuration struct.

---

## 7. Real data

### 7.1 What is real and what is modelled

This table is the authenticity contract. The README, the site header and the video must all say the same thing.

| Element | Real or modelled | Detail |
|---|---|---|
| Price path and its timing | **Real** | Every post-swap `sqrtPriceX96` and block timestamp of 47,256 swaps in the mainnet v4 ETH/USDC 0.05% pool |
| Pool shape | **Real** | Same fee, tick spacing and token decimals as that pool, so real prices and ticks are used as they are |
| The hook | **Real** | The same bytecode that is tested and deployed processes the tape |
| Real pool depth | **Real**, used as a yardstick | The pool's active liquidity at each swap, to report how small the vault is next to it |
| LP behaviour | **Real**, used for calibration | Range widths and rebalance counts of real positions in the same pool and window |
| Gas prices | **Real** | Base fees of mainnet blocks in the window, to price `settle()` in dollars |
| Swap sizes | Derived | Each replayed swap trades whatever amount moves the vault's pool to the real price |
| Curators | **Modelled** | Three scripted strategies, run as bot contracts that read only on-chain state. Their widths come from the real data; their decisions are code |
| Vault capital and depositors | **Modelled** | A hypothetical vault, sized to be a marginal participant |
| Competing liquidity | Absent | The vault is the only LP in its own pool (§10.1 explains why the result is still meaningful) |
| Tokens | Mock | `mWETH` (18 decimals) and `mUSDC` (6 decimals), open-mint, demo only |

### 7.2 Dataset A (pinned)

Verified 2026-11-14 by `/home/vedansh/Uniswap/uhi11-research/audition-recon/fetch_reference_tape.py`. The project's own pipeline must re-fetch this and reproduce the three checksums exactly. If it cannot, stop and find out why before going further.

| Field | Value |
|---|---|
| Dataset id | `mainnet-ethusdc500-26198000-26414000` |
| Chain | Ethereum mainnet, chain id 1 |
| PoolManager | `0x000000000004444c5dc75cB358380D2e3dE08A90` |
| Pool id | `0x21c67e77068de97969ba93d4aab21826d33ca12bb9f565d8496e8fda8a82ca27` |
| Pool key | `currency0 = 0x0000000000000000000000000000000000000000` (native ETH), `currency1 = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48` (USDC), `fee = 500`, `tickSpacing = 10`, `hooks = 0x0`. Read from `poolKeys(bytes25)` on the v4 PositionManager `0xbD216513d74C8cf14cf4747E6AaA6420FF64ee9e`. |
| Block range | 26,198,000 to 26,414,000 inclusive |
| Swaps | 47,256 rows. sha256 of the uncompressed canonical CSV: `a9a8a605a2876206584d296c9b092bd81cc172e8a57ee9ef48f9eccb0d1a30d6` |
| First swap | block 26,198,002, log index 40, timestamp 1792068371 (2026-10-15T12:46:11Z), tx `0xf3dec3e393865c69dd07c547da43215058d1cc1252005a03883762b6211cd063` |
| Last swap | block 26,413,998, log index 312, timestamp 1794668615 (2026-11-14T15:03:35Z), tx `0x178b4cb57c0a4e1e7bf80fdba0333d8ce04ffe208497a08b24e88e21306a7d51` |
| Liquidity events | 697 rows. sha256 `db86c8a9f7b3bbf56d0bd4f18a799fa6551a6d61a04a13c3e4aca4c0c3d09bd5` |
| Block headers | 181 rows (every 1,200th block from 26,198,000). sha256 `4a792740d3fad9dd04617a273b70cd76288a846f63842fd5e4e47164998edfb9` |
| Cross-check | All 47,256 swaps fetched again from a second operator (`rpc.mevblocker.io`, 22 calls): 0 missing, 0 extra, 0 field mismatches |

What the tape contains (useful for choosing parameters, and as test expectations):

| Statistic | Value |
|---|---|
| Span | 30.10 days, 39,645 distinct blocks, 708 distinct swap senders |
| Price (USDC per ETH) | start 2,354.59, end 1,851.29, low 1,716.38, high 2,772.78 |
| Ticks | −201,841 to −197,045 |
| Volume | 136.02M USDC, about 4.5M a day |
| `fee` field in every Swap event | 625. That is the 500 LP fee plus a 125 protocol fee: protocol fees are switched on for this pool. |
| Real active liquidity (p10 / p50 / p90) | 1.24e17 / 1.51e17 / 1.82e17 |
| Seconds between swaps (p50 / p99 / max) | 24 / 444 / 2,088 |
| Consecutive swaps with identical price | 0 |
| Absolute log price move per 1 h (p50 / p99 / max) | 0.21% / 2.46% / 13.71% |
| Per 4 h (180 periods) | 0.49% / 4.89% / 7.26% |
| Largest hourly move | −13.71% in the hour starting 2026-10-29T21:00Z |
| Mainnet base fee, gwei (p10 / p50 / p90 / max) | 0.039 / 0.065 / 0.343 / 31.66 |

This window is useful because it is not calm: a rise, a fall of about a third, and one violent hour.

### 7.3 Sources (all keyless; behaviour verified 2026-11-14)

| Source | Endpoint | Observed behaviour | Role |
|---|---|---|---|
| Tenderly public gateway | `https://gateway.tenderly.co/public/mainnet` | Historical `eth_getLogs`. Rejects a call that would return more than 20,000 logs and suggests a range. 40,000-block chunks worked for one pool. Logs carry `blockTimestamp`. Historical `eth_getBlockByNumber` works. | **Primary** |
| MEV Blocker | `https://rpc.mevblocker.io` | Historical `eth_getLogs` in 10,000-block chunks; 50,000 answers "service temporarily unavailable". Logs carry `blockTimestamp`. | **Cross-check** (different operator) |
| Flashbots | `https://rpc.flashbots.net` | Historical `eth_getLogs`, at most 2,000 blocks per call. | Fallback |
| PublicNode | `https://ethereum-rpc.publicnode.com` | Recent blocks only: 5,000 blocks back works, 10,000 back answers "Archive requests require a personal token" (HTTP 403). `eth_call` at latest works. | Latest-state calls only (pool key lookup) |
| Blockscout | `https://eth.blockscout.com/api?module=logs&action=getLogs&…` | Etherscan-style, 1,000 logs per page, includes `timeStamp`. The anonymous quota ran out after one burst (HTTP 429). | Optional spot check, with long backoff |
| SQD Portal | `https://portal.sqd.dev/datasets/ethereum-mainnet/stream` | NDJSON stream with block timestamps. Worked once, then HTTP 529 under an anonymous usage quota. | Optional |
| dRPC, 1RPC, BlastAPI public, LlamaRPC, Cloudflare | — | Refused history, limited `eth_getLogs` to 10–50 blocks, or were down. | Do not use |
| The Graph, Dune, Etherscan API, HyperSync queries | — | Need an account or key. | Only if the owner adds a key; never required |

Rules for using them:

- Read the RPC list from the environment variable `PODIUM_RPC_URLS` (comma separated), defaulting to the first three rows. Endpoints change; the code must not depend on any one of them.
- Never write a full URL into a committed file. Record the hostname only, so a user-supplied URL with a key in it cannot leak.
- Send a generic user agent such as `podium-pipeline`. No contact details.
- Be polite: one request at a time, a short pause between requests, exponential backoff on 429 and 5xx, and honour `Retry-After`.
- The two operators used for fetch and cross-check must be different organisations.

Event signatures (computed with `cast sig-event`, matching the vendored `IPoolManager`):

| Event | topic0 |
|---|---|
| `Swap(bytes32,address,int128,int128,uint160,uint128,int24,uint24)` | `0x40e9cecb9f5f1f1c5b9c97dec2917b7ee92e57ba5563708daca94dd84ad7112f` |
| `ModifyLiquidity(bytes32,address,int24,int24,int256,bytes32)` | `0xf208f4912782fd25c7f114ca3723a2d5dd6f3bcc3ac8db5af63baa85f711d5ec` |
| `Initialize(bytes32,address,address,uint24,int24,address,uint160,int24)` | `0xdd466e674ea557f56295e2d0218a125ea4b4f0f6f3307b95f85e6110838d6438` |

Filter every `eth_getLogs` call by `address = PoolManager` and `topics = [topic0, poolId]`. The pool id is indexed, so the node does the filtering.

### 7.4 What each real series is used for

| Series | Used for |
|---|---|
| Swap: `sqrtPriceX96`, block timestamp, block number | The replay's price path and clock (§10) |
| Swap: `liquidity` | The vault's share of real depth, reported with every run (§10.1) |
| Swap: `amount1` | Real volume, for context figures only |
| ModifyLiquidity: `tickLower`, `tickUpper`, `liquidityDelta`, `sender`, `salt`, tx hash | LP behaviour statistics that set the scripted curators' widths and back the "LPs barely manage" claim (§7.6) |
| Block headers: `baseFeePerGas` | Dollar cost of `settle()` and `setRange` at real gas prices, priced with the tape's own ETH price |
| Pool key from the PositionManager | Proof that the pool id is the pool the README says it is |

### 7.5 Further datasets

| Dataset | Purpose | Status |
|---|---|---|
| **B. Fresh window** (SHOULD): the same pool from block 26,414,001 to a finalized block near 2026-12-01 | Out-of-sample evidence on data that did not exist when the parameters were frozen. Fetch it only after the freeze (§10.6). | To fetch late in the build |
| **C. Unichain** (STRETCH): Unichain PoolManager `0x1F98400000000000000000000000000000000004`, pool `0x3258f413c7a88cda2fa8709a589d221a80f6574f63df5a5b6774485d8acc39d9` (ETH/USDC, fee 500 per its Swap events) | A second chain and a busier pool (about 2,000 swaps per 100 minutes on 2026-11-14). | Only recent logs were tested (`https://unichain-rpc.publicnode.com`, 2,000-block chunks). Historical availability and the pool key are unverified. This is the pool Hindsight replayed in UHI10. |

The pipeline takes a dataset id, so adding either one is a registry entry (§8.3), not new code.

### 7.6 Real statistics that may be quoted, with their definitions

All from dataset A. Recompute them with the pipeline; quote the recomputed values.

| Statement | Definition |
|---|---|
| "47,256 swaps, 136.0M USDC of volume, in 30.1 days" | Rows of `swaps.csv`; sum of `abs(amount1) / 1e6`; last minus first timestamp |
| "302 positions touched in 377 liquidity transactions; 7 of them removed and re-added liquidity in the same transaction" | `liquidity_events.csv`: distinct `(sender, salt)`; distinct `tx_hash`; transactions with at least one negative and one positive `liquidity_delta`. A manager who rebalances across two transactions is not counted, so say "in the same transaction". |
| "Real LPs chose ranges 60 ticks wide at the 10th percentile, 1,220 at the median and 5,110 at the 90th" | `tick_upper − tick_lower` over rows with `liquidity_delta > 0` (232 rows), sorted ascending, element at index `floor(n * p)` |
| "The largest one-hour move was −13.7%" | Log change between the last price of consecutive clock hours |

Do not claim more than these support. In particular the 7-in-377 figure describes one pool for one month.

---

## 8. Data organisation

### 8.1 Layout

```
data/
  README.md                  data card: what each folder is, where it came from, how to verify it
  datasets.toml              registry: one table per dataset (§8.3)
  raw/                       NOT committed. Verbatim JSON-RPC responses, one gzip file per request
    <dataset>/<host>/<event>/logs_<fromBlock>_<toBlock>.json.gz
  tape/                      committed. Canonical decoded records. Immutable once pinned
    <dataset>/
      swaps.csv.gz
      liquidity_events.csv.gz
      blocks.csv.gz
      manifest.json
  derived/                   committed. Everything computed from tape/ by deterministic code
    <dataset>/
      lp_behaviour.json
      periods.csv
      replay/tape.bin
      replay/fixture.json
  results/                   canonical runs committed; scratch runs ignored
    <dataset>/<run-id>/
      run.json   epochs.csv   sleeves.csv   moves.csv   summary.json
docs/replay-log.md           append-only log of parameter changes and when each run was made
```

### 8.2 Rules

1. **One direction.** `raw → tape → derived → results`. No file is edited by hand. A wrong value is fixed in the code that produces it.
2. **Immutable tape.** Once `manifest.json` exists for a dataset, its three CSVs never change. A different range is a different dataset id.
3. **Checksums are over content, not containers.** sha256 is taken over the uncompressed CSV bytes. Write gzip with `mtime = 0` so the `.gz` files are byte-stable too.
4. **Deterministic derivation.** Running the derive step twice gives identical bytes. No timestamps, random numbers or dictionary-order dependence in derived files. CI runs it and requires `git diff --exit-code data/derived`.
5. **Offline by default.** `forge test`, the full replay, the report and the site build read only committed files. Only `fetch` and `crosscheck` touch the network, and nothing else depends on them having run.
6. **Provenance travels with the data.** Every results file and the frontend bundle carry the dataset id and the tape checksum they came from.
7. **Size budget.** Committed data stays under 20 MB. Dataset A is about 4.1 MB compressed for the tape, mostly transaction hashes, and about 3 MB for `tape.bin`.
8. **Scratch stays out of git.** `data/raw/` and `data/results/*/scratch*/` are in `.gitignore`.
9. **Integers stay integers.** `sqrtPriceX96`, liquidity and amounts exceed 2^53. Keep them as decimal strings in CSV and JSON and as Python `int`; never pass them through a float or a JavaScript number.

### 8.3 Registry (`data/datasets.toml`)

```toml
[mainnet-ethusdc500-26198000-26414000]
label        = "Ethereum mainnet · v4 ETH/USDC 0.05% · 2026-10-15 to 2026-11-14"
chain_id     = 1
pool_manager = "0x000000000004444c5dc75cb358380d2e3de08a90"
position_manager = "0xbd216513d74c8cf14cf4747e6aaa6420ff64ee9e"
pool_id      = "0x21c67e77068de97969ba93d4aab21826d33ca12bb9f565d8496e8fda8a82ca27"
currency0    = { address = "0x0000000000000000000000000000000000000000", symbol = "ETH",  decimals = 18 }
currency1    = { address = "0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48", symbol = "USDC", decimals = 6 }
fee          = 500
tick_spacing = 10
hooks        = "0x0000000000000000000000000000000000000000"
from_block   = 26198000
to_block     = 26414000
header_every = 1200
swaps_sha256            = "a9a8a605a2876206584d296c9b092bd81cc172e8a57ee9ef48f9eccb0d1a30d6"
liquidity_events_sha256 = "db86c8a9f7b3bbf56d0bd4f18a799fa6551a6d61a04a13c3e4aca4c0c3d09bd5"
blocks_sha256           = "4a792740d3fad9dd04617a273b70cd76288a846f63842fd5e4e47164998edfb9"
```

A dataset without checksums is unpinned; `fetch` fills them in on first success and refuses to overwrite them afterwards.

### 8.4 Tape schemas

Canonical text: a header line, comma separators, `\n` line ends including the last line, integers in base 10 with no padding, hashes and addresses in lowercase `0x` hex, rows sorted by `(block_number, log_index)`. The reference script produces exactly this.

`swaps.csv`

| Column | Type | Source |
|---|---|---|
| `block_number`, `log_index` | integer | log |
| `tx_hash` | hex | log |
| `block_timestamp` | Unix seconds | the log's `blockTimestamp` field; if a source omits it, fetch the header |
| `sender` | address | topic 2 (usually a router) |
| `amount0`, `amount1` | signed integer | data words 0 and 1. Negative means the swapper paid that token into the pool |
| `sqrt_price_x96` | integer | word 2, the price after the swap |
| `liquidity` | integer | word 3, active liquidity after the swap |
| `tick` | signed integer | word 4 |
| `fee` | integer | word 5, the total swap fee in hundredths of a basis point, protocol fee included |

`liquidity_events.csv`: `block_number, log_index, tx_hash, block_timestamp, sender, tick_lower, tick_upper, liquidity_delta, salt`. For positions made through the PositionManager, `sender` is the PositionManager and `salt` is the position's token id.

`blocks.csv`: `block_number, timestamp, base_fee_per_gas` for every `header_every`-th block starting at `from_block`.

### 8.5 Manifest (`data/tape/<dataset>/manifest.json`)

```json
{
  "schema": 1,
  "dataset": "mainnet-ethusdc500-26198000-26414000",
  "pinned_at": "<ISO-8601 time of pinning>",
  "files": {
    "swaps.csv":            { "rows": 47256, "sha256": "a9a8…30d6" },
    "liquidity_events.csv": { "rows": 697,   "sha256": "db86…9bd5" },
    "blocks.csv":           { "rows": 181,   "sha256": "4a79…dfb9" }
  },
  "sources": [
    { "role": "primary",     "host": "gateway.tenderly.co", "method": "eth_getLogs", "requests": 12 },
    { "role": "cross-check", "host": "rpc.mevblocker.io",   "method": "eth_getLogs", "requests": 22,
      "compared": "swaps", "missing": 0, "extra": 0, "mismatched": 0 }
  ],
  "checks": { "chain_id": true, "pool_id_matches_key": true, "key_matches_position_manager": true,
              "to_block_finalized": true, "no_removed_logs": true, "sorted_unique": true,
              "amount_signs": true, "tick_consistent": true, "timestamps_monotone": true },
  "tool": { "script": "pipeline/fetch.py", "git_commit": "<commit>", "python": "3.12.3" }
}
```

Checksums are the full 64 hex characters (shortened above) and the request counts are whatever the fetch needed. `pinned_at` is the only timestamp in the tape folder and is written once.

### 8.6 Derived files

- **`lp_behaviour.json`**: the §7.6 statistics with their definitions as strings beside the values. The replay and the deploy scripts read the bots' range widths from this file.
- **`periods.csv`** (SHOULD): one row per clock-aligned 4-hour bucket: `bucket_start, first_swap_index, last_swap_index, open_sqrt_price_x96, close_sqrt_price_x96, low_tick, high_tick, swaps, volume_token1, log_return`. For chart annotations and volatility context. On-chain epochs are not these buckets; they are whatever `settle()` produced.
- **`replay/tape.bin`**: 64 bytes per swap, big-endian, in `swaps.csv` order, no header.

  | Bytes | Field |
  |---|---|
  | 0–3 | block number, `uint32` |
  | 4–8 | block timestamp, `uint40` |
  | 9–28 | `sqrtPriceX96`, `uint160` |
  | 29–31 | zero |
  | 32–47 | real active liquidity, `uint128` |
  | 48–63 | `abs(amount1)`, `uint128` |

- **`replay/fixture.json`**: the record count, sha256 of `tape.bin` and of `swaps.csv`, the layout version, the first three and last three records decoded (so a Solidity test can prove its reader matches the packer), and the expected fee-growth totals of Appendix C.1 for the whole tape and for its first 2,000 rows.

Binary because Foundry reads a file of this size instantly with `vm.readFileBinary` and one `mload` per field, while `vm.parseJson` on 47,256 objects is slow and memory hungry. The CSV stays the human-readable truth; the `.bin` is a build artefact of it.

### 8.7 Results (`data/results/<dataset>/<run-id>/`)

Written by the replay test with `vm.writeLine`, except `summary.json` which the report step writes.

- **`run.json`**: `run_id`, dataset id, `swaps_sha256`, `tape_bin_sha256`, the swap index range replayed, the full hook configuration, the seed size, the curator list, counts (swaps replayed, swaps skipped for equal price, settlements, settlement retries for price deviation, moves submitted, moves refused per reason code, demotions), the vault's liquidity share of the real pool (mean and maximum), gas per `settle()` and per `setRange` (minimum, median, maximum), forge version and git commit.
- **`epochs.csv`**: `epoch, settle_swap_index, settle_block, settle_ts, twap_tick, spot_tick, total_nav, share_supply, share_price_wad, vault_growth_wad, gas_used`.
- **`sleeves.csv`**: `epoch, sleeve, curator_id, status, tick_lower, tick_upper, in_range, nav_before, nav_after, growth_wad, excess_wad, score_wad, record_wad, weight_wad, liquidity, idle0, idle1, fee_shares, stake_shares`.
- **`moves.csv`**: `after_swap_index, ts, sleeve, curator_id, tick_lower, tick_upper, accepted, reason_code, deliberate, gas_used`. One row per attempt to move a range. `deliberate` marks the reckless bot's intentional out-of-mandate attempts.
- **`summary.json`**: the headline figures of §10.7, each with the file and column it was computed from.

Run ids: `dev`, `holdout`, `full`, `fresh`, and `sweep-eta-<value>` (§10.6). Anything starting with `scratch` is ignored by git.

### 8.8 Validation (`pipeline/validate.py`, run by `fetch` and in CI on the committed tape)

- The chain id reported by the RPC equals the registry's.
- `keccak256(abi.encode(poolKey))` equals the pool id (computed locally), and the PositionManager's `poolKeys(bytes25(poolId))` returns the same key. Python's `hashlib` has no Keccak-256 (`sha3_256` is a different function), so shell out to `cast keccak` and `cast abi-encode`, or carry a small pure-Python Keccak.
- `to_block` is at or below the chain's `finalized` block at fetch time.
- Every log has `address == pool_manager`, `topics[1] == pool_id`, and is not `removed`.
- Rows are sorted and unique by `(block_number, log_index)`; timestamps never decrease.
- In each swap `amount0` and `amount1` have opposite signs; `tick` is within one of the tick implied by `sqrt_price_x96`; `fee` takes a single value across the tape (report it).
- Row counts and checksums equal the registry's, when pinned.

---

## 9. Pipeline

Python 3.12, standard library only, in `pipeline/`. One entry per stage, each taking `--dataset <id>`. A `Makefile` wraps them.

| Command | Stage | Network | Reads → writes |
|---|---|---|---|
| `make fetch DATASET=…` | Pull logs and headers, decode, validate, pin | yes | RPC → `data/raw/`, `data/tape/` |
| `make crosscheck DATASET=…` | Re-pull swaps from a second operator and compare | yes | RPC, `tape/` → `manifest.json` |
| `make derive DATASET=…` | LP statistics, period table, packed tape, expected fee growth | no | `tape/` → `derived/` |
| `make test` | `forge test` on the default profile | no | — |
| `make replay DATASET=… RUN=full` | Full replay through the hook | no | `derived/` → `results/` |
| `make report DATASET=… RUN=full` | Summary, reference checks, README table, frontend bundle, static charts | no | `results/` → `summary.json`, `README.md` between markers, `frontend/public/data/`, `docs/img/` |
| `make evidence` | derive, test, the canonical replays, report, in order | no | — |

Fetch details:

- Port `/home/vedansh/Uniswap/uhi11-research/audition-recon/fetch_reference_tape.py` (decode, canonical writer) and `verify_second_source.py` (comparison). Credit is not needed for the owner's own research scripts, but keep the canonical format byte-identical.
- Chunking is adaptive: start at 40,000 blocks; on an error that mentions a result or range limit, or on HTTP 413/429/5xx, halve the chunk (minimum 500) and retry with backoff; rotate to the next endpoint after repeated failures.
- Resumable: a chunk already in `data/raw/` is not fetched again.
- The cross-check compares, for every `(block_number, log_index)`, the transaction hash and all six decoded data fields. Any difference fails the stage. If the second operator cannot cover the range, record `"cross-check": "partial"` with the covered range and say so in the README.

---

## 10. Replay

### 10.1 Method and what it is valid for

For each tape row in order: set the block time and number to the real ones, then execute one swap on the vault's pool with `sqrtPriceLimitX96` set to the row's real post-swap price and an input amount large enough that the limit is what stops it. The vault's pool therefore follows the real pool's price path exactly, swap by swap.

Why this measures something real: in a concentrated-liquidity pool the fee earned per unit of liquidity over a price move depends only on the move and the fee rate, not on how much liquidity is there (Appendix C.1). So a sleeve in the replay earns per unit of liquidity what a position with the same range earned in the real pool over the same swaps. Inventory changes follow the same real path.

What it assumes: that the vault's presence would not have changed the real price path. That is true for a participant small next to the pool, and false for a large one, whose extra depth would have damped the small back-and-forth moves that pay fees. So:

- Size the vault as a marginal participant. Default seed: **2,000 USDC of total value**. For scale, a 60-tick range holding 2,166 USDC equals 10% of the real pool's median active liquidity, while a full-range position would need about 1.4M USDC to reach 10%.
- After every swap compute `share = vault active liquidity / real active liquidity` (the real figure is in the tape) and record its mean and maximum in `run.json`.
- **The canonical runs must keep the maximum share at or below 10%.** If a run exceeds it, lower the seed and rerun. Publish the figure.
- Say plainly what the result is: per-dollar returns of a marginal LP in the ETH/USDC 0.05% market. Returns at scale are not measured.

Two small approximations, both to be stated: the real pool charges a 125 protocol fee on top of the 500 LP fee, which changes LP fee income by about one part in 8,000; and fee amounts round up by at most one unit per swap step, about 0.05 USDC over the whole run.

### 10.2 Setup

1. Fresh PoolManager and routers from v4-core's `Deployers`.
2. `mWETH` (18 decimals) and `mUSDC` (6 decimals) placed with `deployCodeTo` at fixed addresses such that `mWETH < mUSDC`. This makes `currency0` the 18-decimal token, as in the real pool.
3. The hook placed with `deployCodeTo` at an address whose low 14 bits equal `AFTER_INITIALIZE | BEFORE_ADD_LIQUIDITY | AFTER_SWAP | BEFORE_DONATE` (the pattern in Harbor's test).
4. Warp and roll to the first row. Initialise the pool at the first row's `sqrtPriceX96`. Replay starts at the second row.
5. Seed the passive sleeve so total NAV is the seed size. Deploy the three bot contracts of §10.4 with widths read from `lp_behaviour.json`. At the first row at least half a TWAP window after the start, each bot is given `minStakeShares` and registers. The shares come from a deposit made in an earlier block, because of the same-block rule.

### 10.3 Loop and profile

For row *k*:

1. `vm.warp(timestamp_k)`, `vm.roll(blockNumber_k)`.
2. If the row's price differs from the pool's, swap to it through `PoolSwapTest` with `takeClaims = false`, `settleUsingBurn = false`, from an account holding effectively unlimited mock tokens. A swap whose limit equals the current price reverts in v4, so equal prices are skipped and counted.
3. Update the liquidity-share statistics.
4. At the first row at least `moveCooldown` (3,600 s) after the previous poke round (the first round is at the first row after registration), call `poke()` on each bot, each in a `try`. Tying the cadence to the cooldown matters: "the first row past each clock hour" can put two pokes less than 3,600 s apart, which would make the reckless bot silently skip moves. Record the range it set, or the `MandateViolation` code if the hook refused it; a bot that decides not to move records nothing. Once every 24 hours also call the reckless bot's deliberate out-of-mandate move and record the refusal. Any other revert fails the test.
5. If the epoch is over, try `settle()`. `PriceDeviation` and `OracleNotReady` are counted and retried after the next row; any other revert fails the test. After a successful settlement append to `epochs.csv` and `sleeves.csv`. Expect long retry runs in fast markets: in the crash hour of 2026-10-29 the spot price can sit more than 150 ticks from a 30-minute TWAP for a long time. Epochs therefore have uneven lengths. `run.json` records the longest delay, and the report shows real epoch lengths rather than assuming 4 hours.

At two fixed points (rows at one third and two thirds of the range) a second depositor deposits and later withdraws, and the test asserts the share price is continuous across both (SHOULD).

Configuration:

```toml
[profile.default]
fs_permissions = [
  { access = "read", path = "out" },
  { access = "read", path = "data/derived" },
  { access = "read-write", path = "data/results" },
]

[profile.replay]
gas_limit = "18446744073709551615"
memory_limit = 536870912
```

- The default profile runs a short replay (the first 2,000 rows) so `forge test` stays fast and still exercises the whole loop.
- The test deletes the files of its run folder before writing, so a rerun never appends to old output.
- `FOUNDRY_PROFILE=replay RUN_ID=full forge test --match-contract ReplayFull -vv` runs the whole tape. The run id and the swap index range come from environment variables.
- Measure the wall time of the full run and record it in the README. If it exceeds ten minutes, pause gas metering around harness bookkeeping before considering anything else.

### 10.4 Scripted curators

Three bot contracts in `src/demo/bots/`. Each one is a registered curator: it holds its own stake and exposes `poke()`, which anyone may call and which applies the bot's fixed rule to what it can read on-chain at that moment, through the lens. A bot sees only chain state, so it cannot look ahead, and the same contracts run in the Foundry replay, the local demo and the testnet.

The hook never swaps, so a sleeve that holds mostly one token cannot fund a range centred on the price. The bots therefore place ranges by **inventory matching**. Among ranges of the bot's width that are aligned to the tick spacing, that either contain the spot tick or sit directly beside it, and that pass `checkRange`, take the one for which `previewFit` leaves the least idle value; break ties toward the most centred. A sleeve holding only USDC ends up with a range just below the price, a bid. One holding only ETH ends up just above.

| Bot | Label | Rule on `poke()` | Width |
|---|---|---|---|
| `SteadyBot` | "Steady: wide and patient" | Do nothing while the spot tick is inside the middle 60% of the current range and idle value is under 20% of the sleeve's NAV. Otherwise re-place by inventory matching. | p50 of real added widths (1,220 ticks) |
| `DrifterBot` | "Set and forget: the typical LP" | Registers a range centred on the price and never moves it. | p50 |
| `RecklessBot` | "Reckless: narrow and chasing" | Re-places by inventory matching on every poke. It also has `pokeOutOfMandate(kind)`, which submits a range the mandate must refuse: kind 0 is 20 ticks wide, kind 1 is centred 2,000 ticks from the price. | p10 (60 ticks) |

Every bot registers with a range of its width centred on the TWAP tick, and does nothing while its sleeve holds no capital. The harness pokes every bot on the cooldown cadence of §10.3 (about hourly), and calls `pokeOutOfMandate` once every 24 hours, alternating the kind. Widths are constructor arguments read from `lp_behaviour.json` and rounded to the tick spacing.

`DrifterBot` exists because it is what the real data shows most LPs do. `RecklessBot` supplies the refusals and, if the data cooperates, the collapse. Neither outcome is guaranteed, and the rules must not be tuned to produce one.

STRETCH, "ghost curators": replay the actual range history of a real address from `liquidity_events.csv`. Candidates seen on 2026-11-14 include direct callers `0x1ae93536628051d60bc91088d4e64bd47188201e` (53 events, 18 distinct ranges) and `0xff38d120a6e61f6b19860e3d785fc27a1e7948c3` (53 events in one transaction). They use many ranges at once, which a one-range sleeve cannot represent, so this needs design work first.

### 10.5 Independent checks

| Check | What it proves | Level |
|---|---|---|
| **Reader.** A Solidity test decodes the first and last three records of `tape.bin` and compares them with `fixture.json`. | The packer and the reader agree. | MUST |
| **Fee growth.** After a replay with a large seed (so rounding is negligible), the pool's `feeGrowthGlobal0X128` and `feeGrowthGlobal1X128` equal the closed forms of Appendix C.1, which the derive step computes from the tape and stores in `fixture.json`, within 1e-6 relative. Run it on the first 2,000 rows in the default profile and on the whole tape in the replay profile. These runs are separate from the canonical ones and exempt from the 10% share rule. | The replay engine reproduces the price path and the pool charges what the theory says. | MUST |
| **Weights.** `sim/reference.py` recomputes `score`, `record` and the weights from `sleeves.csv` and the configuration with high-precision arithmetic; they match the on-chain values within 1e-9. The same module generates `test/vectors/weights.json` (at least 200 random cases) for a unit test of `WeightMath`. | The allocation rule is implemented as specified. | MUST |
| **Passive.** A Python model of the passive sleeve reproduces its `growthIndex` within 1e-6. The model must carry idle balances: the passive sleeve is not a pure full-range position, because fees arrive in whatever ratio the swaps produce, and reallocation pots arrive in whatever mix the giving sleeves held, so part of it sits idle after compounding. The model takes each settlement's post-reallocation liquidity and idle balances from `sleeves.csv` and computes forward to the next settlement. | Fee collection, valuation and compounding are right end to end. | SHOULD |
| **Standalone passive LP.** `sim/reference.py` also computes, from the tape alone, a full-range LP that starts with the same capital, compounds its fees at the same settlement rows and is never sent anyone else's tokens. | Gives the true "just LP passively" benchmark, separate from the passive sleeve, which is weakened by the idle balances it absorbs. | MUST |
| **Conservation.** Total token0 and token1 before and after each settlement, from `sleeves.csv`. | Reallocation moves value, it does not create it. | MUST (also invariant I11) |

### 10.6 Runs, and the rule against tuning

The tape is split at 2026-11-04T00:00:00Z (timestamp 1793750400): rows 0–29,703 are the **development** part, rows 29,704–47,255 the **holdout**.

| Run id | Rows | Purpose |
|---|---|---|
| `dev` | 0–29,703 | The only run parameters may be adjusted against |
| `holdout` | 29,704–47,255 | Run once, after the freeze. Published as it comes out |
| `full` | 0–47,255 | The headline, with frozen parameters |
| `fresh` | all of dataset B | Out-of-sample on data fetched after the freeze (SHOULD) |
| `sweep-eta-*` | 0–47,255 | Learning rate at 0, 0.5, 1, 2, 4 and 8 times the tuned value. Zero means weights stay at the prior, which shows what the learning adds. (SHOULD) |

Rules:

1. `docs/replay-log.md` is append-only. Each entry: date, commit, what changed in the hook parameters or the curator rules, why, and which run prompted it.
2. The **freeze** is an entry in that log. After it, parameters and curator rules do not change. The `holdout`, `full` and `fresh` runs must come from commits after the freeze.
3. If a result contradicts the pitch (the vault trails passive, the reckless curator wins, nobody is demoted), publish it and say so. A null result reported honestly is worth more to the judges than a tuned one, and UHI10's winner led its evidence section with its own null test.

### 10.7 What gets published

`summary.json` holds these, and the README table is generated from it between two marker comments:

| Figure | Definition |
|---|---|
| Vault return | Product of `vault_growth_wad` over epochs, minus 1 |
| Passive return, and each curator's standalone return | Final `growthIndex`, minus 1 |
| Standalone passive LP return | From the §10.5 reference model. The vault is compared with **both** this and the passive sleeve, and the difference between the two (the cost of the idle balances the passive sleeve absorbs) is shown |
| Best sleeve in hindsight | Largest final `growthIndex` |
| Measured regret | `ln(best growthIndex) − ln(vault growth)` |
| Regret bound | `2 * clampX * sqrt(T * ln N / 2)` with the run's *T* and *N*, shown beside the measured value |
| Final and time-averaged weights | From `weight_wad` |
| Moves accepted and refused, by reason | From `moves.csv` |
| Demotions and shares burned | From `sleeves.csv` and `run.json` |
| Idle share | Time-average of idle value over NAV per sleeve, the cost of not swapping |
| Liquidity share of the real pool | Mean and maximum, from `run.json` |
| Gas | `settle()` median gas, and its dollar cost at the window's median and 90th-percentile base fee and the tape's median ETH price |
| Scale of the evidence | Swaps replayed, settlements, test count |

---

## 11. Tests

```
test/
  unit/        TwapOracle, WeightMath (with vectors/weights.json), SleeveMath, Mandate
  hook/        Permissions, Deposit, Withdraw, Curator, Settle, Fees, Demotion, Access
  invariant/   PodiumInvariants + Handler
  replay/      TapeReader, ReplaySample (default profile), ReplayFull (replay profile)
  fork/        UnichainSepoliaSmoke (SHOULD; skips loudly when the RPC is unreachable)
  utils/       HostileToken (from Harbor), ReplayHarness
pipeline/tests/  canonical format, LP statistics, pack and unpack round trip   (unittest, stdlib)
```

Scenario tests that back the demo's claims, one test each (MUST):

| Claim | Test proves |
|---|---|
| A curator cannot leave the mandate | Each of the five reason codes reverts with its code |
| A curator cannot reach funds | No curator call moves tokens out, changes another sleeve, or mints shares |
| Depositors can always leave | A holder withdraws in full while a curator is mid-misbehaviour and after a demotion |
| Moving a range cannot game the score | `setRange` leaves the sleeve's NAV unchanged to within rounding |
| Capital follows results | After epochs in which sleeve A out-earns sleeve B, A's weight and NAV exceed B's |
| Underperformance costs the curator | Demotion burns stake and unvested fees, and the share price of everyone else rises |
| Losses are never hidden | A single-epoch loss larger than the clamp is counted in full in `record` and demotes at once |
| Fees are for outperformance only | No fee when the curator matches or trails passive; a fee only above the high-water mark |
| The mark cannot be bought cheaply | Pushing the price before `settle()` either trips the deviation gate or costs the attacker more than the fee minted |
| The pool is closed to outsiders | Outside liquidity and donations revert; only the initializer can initialise |
| No in-block sandwich | Deposit and exit in one block reverts |
| Nobody can freeze another holder's exit | A dust deposit to a holder's address in the same block leaves that holder's earlier shares withdrawable |
| An empty sleeve cannot block exits | A full withdrawal succeeds while a curator sleeve has zero liquidity (registered and not yet funded, and after a `setRange` where nothing fits) |
| Withdrawals use the pre-burn supply | A holder of a fraction *f* of the supply receives *f* of every sleeve, to within rounding, including when *f* is large |
| Total loss always demotes | A sleeve whose value rounds to zero is demoted even if its earlier record was positive |

Invariant suite: a handler with three depositors, three curators, a swapper and a keeper, exercising deposit, withdraw, bounded swaps in both directions, time warps, valid and invalid `setRange`, `settle`, `register`, `retire`, `withdrawStake`, `claimFees`, and gifts of tokens and claims to the hook. It asserts I1–I12. Keep the default profile quick (for example 64 runs at depth 100) and add a deeper profile for a pre-submission run.

Before any milestone is called done, run its commands and paste the output into `docs/verification.md`, as the sibling repositories do. A claim without output is not a result.

---

## 12. Frontend (SHOULD)

**Purpose.** A judge opens one URL and, within half a minute, sees curators competing on real prices, capital moving, a refusal and a demotion, and can check where the data came from. No wallet, no backend.

**Stack.** Vite, React, TypeScript, pnpm. `viem` for live mode. The chart library and the visual design are the builder's call: load the `dataviz` and `frontend-design` skills before writing chart or layout code, and Context7 for the chosen libraries.

**Data.** `pipeline/report.py` writes `frontend/public/data/index.json` (the list of runs) and one bundle per run:

```
dataset      id, label, chain, block range, first and last swap transaction hashes
provenance   tape sha256, row counts, source hostnames, cross-check result
config       the hook parameters of the run
price        timestamps and ticks, down-sampled to the last tick per 15 minutes
epochs       epoch, timestamp, twap tick, share price, vault growth
sleeves      per sleeve: id, label, kind, and per-epoch arrays of weight, score, record,
             growth index, NAV, range, in-range flag, status
moves        timestamp, sleeve, range, accepted, reason code
events       refusals, fees, demotions
summary      the §10.7 figures
real_stats   the §7.6 statistics
```

Large integers travel as strings.

**One page, top to bottom:**

1. Name, one line, and a permanent strip saying what is real and what is modelled, with the provenance behind a click.
2. **The race.** The real price as a line, each sleeve's range as a band through time, a playhead with play, pause and speed.
3. **Capital.** Weights as a 100% stacked area on the same time axis and playhead.
4. **Scoreboard** at the playhead: status, range in prices, in range or not, weight, epoch excess, record, standalone growth, worst drawdown, moves accepted and refused, stake, fees.
5. **Event feed:** each refused move with the mandate rule in words, each fee, each demotion.
6. **Summary:** vault against passive against the best curator; measured regret beside the bound; liquidity share; gas cost.
7. A run selector (full, dev, holdout, fresh, sweeps) and a four-step "how it works".

**Live mode (SHOULD).** Reads a hook through the lens and its events, given an RPC URL and addresses from `frontend/public/deployments.json`. Read-only. Wallet actions are STRETCH.

**Rules.** No sample or placeholder data in the build: a missing bundle shows an explicit empty state. Each sleeve keeps one colour and one label everywhere, and colour is never the only cue. Usable at phone width and by keyboard. Published with a GitHub Pages workflow.

---

## 13. Deployment and live demo

### 13.1 Scripts

- `script/DeployDemoTokens.s.sol`: deploys `mWETH` and `mUSDC`, redeploying `mUSDC` with a new salt until its address is the larger one.
- `script/DeployPodium.s.sol`: deploys and links `SettleLogic` (§6.16), computes the address of the init-and-seed helper (CREATE2 from a fixed salt) and passes it to the hook as `initializer`, mines a CREATE2 salt for the four permission flags against the deterministic deployer `0x4e59b44847b379578588920cA78FbF26c0B4956C` (port `HarborSalt` from Harbor's deploy script), deploys the hook and the lens, then deploys the helper, which initialises the pool at the given price and seeds the passive sleeve in one transaction (§6.2).
- `script/SeedDemo.s.sol`: deploys the three bot contracts with widths from `lp_behaviour.json`, gives each its stake, and registers them once the oracle is ready.
- `src/demo/ReplayRouter.sol`: `swapToPrices(key, uint160[] targets)`, so a keeper can feed many tape rows per transaction.

### 13.2 Local live demo (SHOULD)

`scripts/demo-local.py`, standard library plus `anvil` and `cast` as subprocesses, the pattern of Harbor's `scripts/check-local.py`. It starts anvil, deploys with the **replay** parameters, then feeds the tape using `evm_setNextBlockTimestamp` so block times follow the real ones, pokes the bots each tape hour and calls `settle()` when an epoch ends. With one tape row per block the behaviour matches the Foundry replay; putting several rows in a block is faster and slightly less faithful. The frontend's live mode can watch it happen. A `--rows-per-second` option sets the pace. This is what the video shows.

`scripts/check-local.py` is the same on the first 500 rows, with assertions: at least one settlement, weights sum to one, at least one refused move, a deposit and a withdrawal succeed. It runs in CI.

### 13.3 Testnet (SHOULD, needs the owner)

Target: Unichain Sepolia, chain id 1301, RPC `https://sepolia.unichain.org`, PoolManager `0x00B036B58a818B1BC34d502D3fE730Db729e62AC` (Appendix A).

- A live chain cannot follow tape timestamps, so use the **compressed demo** parameters (§6.13) and a keeper that feeds roughly four hours of tape per 120 seconds, pokes the bots and calls `settle()`. Label it everywhere as a time-compressed replay.
- It needs a funded test-only key in `.env` as `DEPLOYER_PRIVATE_KEY`. Only the owner can provide it. Never print it, never commit it. `.env` is ignored and `.env.example` lists variable names only.
- Without the key, skip this step and do not mention a testnet deployment anywhere.
- Record addresses and transaction hashes in `DEPLOYMENTS.md`.

---

## 14. Deliverables

### 14.1 Repository

```
src/  script/  test/  lib/            contracts (§6, §11, §13)
pipeline/  sim/  scripts/  Makefile   data pipeline, reference model, local demo and check
data/                                 §8
frontend/                             §12
docs/  superpowers/specs/ (this file), replay-log.md, verification.md, img/
README.md  DEPLOYMENTS.md  LICENSE (MIT)  .env.example  .gitignore  .github/workflows/
```

### 14.2 README, in this order

1. Name, one line, links: live site, video, deployments.
2. The problem, with the real figures of §7.6.
3. How it works: sleeves, mandate, settlement, stake and fee, exit. One diagram.
4. **Results on real flow:** the generated table of §10.7, the real-or-modelled table of §7.1, and the limits: marginal LP only, scripted curators, one pool, one month. If a result is unflattering it is in this section.
5. Reproduce it: clone, `forge test`, the replay command, `make report`, optional `make fetch`.
6. Data provenance: dataset id, block range, checksums, sources, cross-check.
7. Architecture and file map. Security model, deliberate omissions, known limits. "Unaudited."
8. **Partner integrations.** Exactly one of: the sentence "No partner integrations." or a list with file paths. See §16.2.
9. Credits (§14.5). Hookathon note: theme track, which commits fall inside the hookathon.

### 14.3 Video (owner records, own voice, at most 5 minutes)

The builder writes `docs/video-shots.md` and makes sure each shot can be produced with one command.

| Time | Shot |
|---|---|
| 0:00–0:30 | "Today you choose a liquidity manager by reputation. Podium chooses by results." The real figure: 302 positions touched, 7 same-transaction rebalances in a month. |
| 0:30–1:15 | How it works, on the diagram: sleeves, mandate, settle, stake. |
| 1:15–2:45 | The race on real prices: weights start at the prior, capital moves, the 29 October crash arrives. |
| 2:45–3:30 | A refused move with its reason. A demotion and the stake burning. A depositor withdrawing in the middle of it. |
| 3:30–4:30 | The numbers: vault, passive, best curator, measured regret beside the bound, holdout, gas. What is real and what is modelled. |
| 4:30–5:00 | "Curators race; capital follows proof." Repository and site. |

### 14.4 CI

`forge fmt --check`; `forge build --sizes` failing above 24,576 bytes for the hook; `forge test`; pipeline unit tests; `make derive` followed by `git diff --exit-code data/derived`; `scripts/check-local.py`; frontend build. The full replay runs on demand, not on every push.

### 14.5 Credits to state

- Harbor (`https://github.com/VedanshShuklaa/harbor-hook`), the owner's earlier quest hook: unlock, ERC-6909 custody, CREATE2 salt search, hostile-token test, local check script. Name the commit ported from.
- OpenZeppelin `uniswap-hooks` (`BaseHook`), Uniswap `v4-core`, `solmate` (`SignedWadMath`), OpenZeppelin Contracts.
- Ideas: Hedge, the exponential-weights algorithm (Freund and Schapire, 1997); Bar-On and Mansour, arXiv:2302.00610; the committed-tape practice of Hindsight (UHI10).

---

## 15. Build order

### 15.1 Milestones

| # | Milestone | Done when |
|---|---|---|
| M0 | Scaffold: repository, `foundry.toml` and submodules at the §3.2 pins, CI skeleton, licence | `forge build` and CI are green |
| M1 | Data: fetch, validate, cross-check, pin dataset A, LP statistics | `make fetch` reproduces the three §7.2 checksums; cross-check reports zero differences; manifest committed |
| M2 | Vault core: permissions, initialiser guard, custody, passive sleeve, seed, deposit, withdraw, same-block rule, basic lens | Unit and fuzz tests for I1–I6 pass |
| M3 | Oracle, mandate, curators: `register`, `setRange`, `retire`, `withdrawStake` | A test per reason code; I9, I10, I12 pass |
| M4 | Settlement: scoring, weights, reallocation, compounding, baselines, in the linked `SettleLogic` library | Settlement tests and the weight vectors pass; I7, I8, I11 pass; `forge build --sizes` shows the hook under 24,576 bytes |
| M5 | Economics: fee, vesting, demotion, slashing | Fee and demotion scenario tests pass |
| M6 | Replay: bot contracts, packed tape, reader, sample and full replay, results, report, the §10.5 checks, the `dev` run | Every MUST check of §10.5 passes; `dev` results committed; replay log started |
| M7 | Hardening: invariant suite, hostile token, size and gas report, **freeze**, then `holdout` and `full` | I1–I12 pass; freeze entry written; both runs committed |
| M8 | Frontend: bundle export, site, Pages workflow | Site builds from committed data and shows the `full` run |
| M9 | Deployment: scripts, local demo, `check-local.py` in CI, testnet if the key exists | Local demo runs end to end; CI green |
| M10 | Finish: dataset B and the `fresh` run, README with generated numbers, `DEPLOYMENTS.md`, video shot list, final review | README numbers match `summary.json`; a review with the `code-review` skill is addressed |

M1 does not depend on any contract and can be done first or alongside M2.

### 15.2 Calendar (the owner's plan)

| By | What |
|---|---|
| Mon 2026-11-16 | Idea form (§1.4) |
| Sun 2026-11-22 | M0–M3. Progress update 1 on the 23rd |
| Fri 2026-11-27 | **Cut line.** M4 green, or switch to the fallback |
| Sun 2026-11-29 | M4–M7. Progress update 2 on the 30th |
| Wed 2026-12-02 | M8–M10, video recorded |
| Thu 2026-12-03 | Submit |

Commit as the work happens so the history shows work inside the hookathon. Do not rewrite dates.

### 15.3 Cut line — **owner**

If multi-sleeve reallocation (M4) is not passing by 2026-11-27, stop and ask the owner whether to ship the fallback in Appendix B. It reuses M2, M3 and M5 and most of M6.

### 15.4 Stretch, in rough order of value

Only on the owner's request: wallet actions in the frontend; EIP-712 signed range intents relayed by anyone, with refused intents recorded on-chain; ghost curators (§10.4); "paper league" zero-capital curators scored through dust positions; a challenge rule for occupied slots; dataset C; single-token zap; a keeper tip through Uniswap's Token Jar; a fee-setting seat for the leading curator.

### 15.5 Skills to use while building

This document is the design. Do not brainstorm it again: go to `superpowers:writing-plans` and turn it into a plan, milestone by milestone. Then `superpowers:test-driven-development` for the contracts, `superpowers:systematic-debugging` when something fails, `ecc:defi-amm-security` as a checklist on every external function (reentrancy and ordering, internal accounting instead of balances, `SafeERC20`, measured receipts, TWAP, slippage and deadline, `mulDiv`), `ecc:evm-token-decimals` for the 18/6 pair, `dataviz` and `frontend-design` for the site, `superpowers:verification-before-completion` before each milestone is called done, and `code-review` at M10.

---

## 16. Decisions and open items

### 16.1 The author's calls (for the owner to check)

Each refines or departs from the idea report's §6.1.

| # | Call | Why |
|---|---|---|
| 1 | Permissions are `afterInitialize`, `beforeAddLiquidity`, `afterSwap`, `beforeDonate`. The report had `beforeRemoveLiquidity` and no donate guard. | Removal by outsiders is impossible once additions revert; donations are a way to buy a score. |
| 2 | The passive sleeve is full range. The report said "a passive wide range". | Always in range, no parameter to argue about, the common meaning of passive. |
| 3 | Sleeves are scored by log excess over passive. `score` (clamped both ways) sets weights as `prior * exp(eta * score)`; `record` (upside clamped only) sets fees and demotion. The report had `w ← w * exp(eta * r)` on raw returns and one threshold on cumulative excess. | Same weights after normalising, and the bound is exact on log wealth. Leaving losses unclamped in `record` means a catastrophic epoch demotes at once and cannot be hidden. |
| 4 | NAV uses spot quantities at the TWAP price. The report said "values each sleeve at the pool's own TWAP". | Makes range moves, deposits and reallocation NAV-neutral, which removes a way to game the score. |
| 5 | New curators start with a prior of 0.25 relative to passive. | The report's "capital arrives gradually". |
| 6 | Vesting is a quarter of the unvested balance per epoch, and demotion claws back the unvested balance. The report had a four-epoch schedule and clawback as stretch. | One storage slot instead of a schedule; clawback then costs nothing extra. |
| 7 | `solmate` `SignedWadMath` for `exp` and `ln`, not Solady. | Already vendored, MIT. |
| 8 | Six sleeve slots from the start; the replay uses three curators. | The demo script needs three; the cost is a loop bound. |
| 9 | Same-block exit rule and initializer restriction. | Two cheap closures of known holes. |
| 10 | The replay vault holds about 2,000 USDC. | The method is valid only for a marginal LP; honesty over a big headline number. |
| 11 | Dataset A is the mainnet v4 ETH/USDC 0.05% pool over 30 days. | Recognisable, deep, volatile month, and not the Unichain tape the UHI10 winner used. |
| 12 | Curators are scripted bot contracts with widths calibrated from real LPs; real range histories are stretch. | The real data is too sparse to drive a demo. Contracts that read only chain state cannot look ahead, and the same bots serve the replay, the local demo and the testnet. |
| 13 | Development and holdout split, a freeze log, a fresh window. | Evidence that survives the question "did you tune it?". |
| 14 | The frontend is SHOULD, not stretch. | 85% of UHI10 winners had a frontend or a live deployment. |
| 15 | A turnover band below which settlement moves nothing. | Avoids churn and gas for negligible changes. |
| 16 | No admin, pause or upgrade. | Any of them could block exits; stated as a deliberate trade. |
| 17 | Bots place ranges to match the sleeve's inventory, and `maxCentreDistanceTicks` is 1,000 to allow it. | The hook never swaps, so a sleeve holding one token cannot fund a range centred on the price. |

### 16.2 Questions for the owner (none blocks the build; defaults in italics)

1. **Partner integrations line.** The Request for Hooks page has a standing Unichain section saying its prize track rewards "the best innovation of any kind", and the Workshop 12 slides point to a "Sponsor Hooks page", but no UHI11 sponsor track is confirmed. If the hook is deployed on Unichain Sepolia, should the README and the form name Unichain? *Default: "No partner integrations.", with the deployment listed as a fact in `DEPLOYMENTS.md`.*
2. **Testnet key.** Will you put a funded test-only key in `.env`? *Default: no testnet deployment.*
3. **Learning rate shown in the video.** The tuned rate moves weights slowly: a curator 10% ahead of passive gets about 1.28 times its prior. The 50 bps rebalance band adds to this: a typical epoch's score change shifts weights by well under 0.5% of the vault, so in many epochs no capital moves at all, and the headline run may look nearly flat. A faster rate makes a better picture and a weaker guarantee. *Default: the headline is the tuned run; the sweep table shows the others; any other run on screen is labelled. Check the `dev` run early (M6) to see how much movement there is, so the video plan is not a surprise.*
4. **Repository visibility.** *Default: public as `podium-hook` from the first push.*
5. **Workshop 12 recording** was not posted on 2026-11-14. Its slides match the rules used here. Watch it when it appears.

### 16.3 Left to the builder

Storage packing and the split of internal functions; names beyond those given; extra lens views; gas optimisation; the chart library and the whole visual design; how the pipeline is split into modules; whether to add static charts with matplotlib; explorer verification of deployed contracts; the exact handler design of the invariant suite.

### 16.4 Review changes (2026-11-20)

A review on 2026-11-20 checked the data facts against the recon files (row counts, checksums, LP widths, the dev and holdout split, timestamps: all correct), the mathematics of Appendix C (correct), and the design against the vendored v4-core. It changed the following:

| # | Section | Change | Why |
|---|---|---|---|
| 1 | §6.7 | Withdraw reads `S` before burning | Read after the burn, the formula overpays; a holder of half the supply would get everything |
| 2 | §6.7, §6.8 | Positions with zero liquidity are never touched, and zero liquidity is never added | v4-core reverts `CannotUpdateEmptyPosition`; an empty curator sleeve would have blocked every withdrawal (I4) |
| 3 | §6.3, §6.7 | The same-block lock covers only newly deposited shares | Locking the whole address let anyone freeze a holder's exit with dust deposits |
| 4 | §10.5, §10.7 | Passive check models idle balances; a standalone full-range LP is added as a second benchmark | The passive sleeve absorbs idle tokens, so it is not a pure passive LP |
| 5 | §6.2, §13.1 | The init-and-seed helper's address is fixed in advance and passed as `initializer` | `afterInitialize` sees the helper as `sender` |
| 6 | §6.9 | A sleeve whose value rounds to zero is always demoted | It previously escaped demotion if its earlier record was positive |
| 7 | §10.3, §10.4 | Bots are poked on the cooldown cadence, not clock hours | Clock-hour pokes can come less than 3,600 s apart and be refused |
| 8 | §6.1, §6.16, §15.1 | `SettleLogic` is a linked library from M4 | The hook would very likely exceed the code-size limit |
| 9 | §6.5 | `twapTick` floors toward negative infinity explicitly | Solidity rounds toward zero, and every tick in this pool is negative |
| 10 | §6.12 | Documented `ShortSettlement` and `NoPendingOperation` (the error for an uninvited `unlockCallback`) | Their purpose was not stated |
| 11 | §10.3 | Settlement delays in fast markets are expected and reported | The deviation gate can hold settlement off for long stretches |
| 12 | §16.2 | Q3 notes that the rebalance band adds to the slow learning rate | The headline run may look flat |
| 13 | Whole document | Renamed from Audition to Podium: `podium-hook`, `PodiumHook`, `PodiumLens`, `IPodium`, share symbol `POD`, `PODIUM_RPC_URLS`, `podium-pipeline`, `DeployPodium.s.sol`, the video lines. The project folder and the `audition-recon` research folder keep their paths. | Owner's choice. "Pod shop" and a ranking in one word |

### 16.5 Review changes (2026-11-23, after the freeze)

The M10 review with the `code-review` skill (§15.1) found one design hole and five smaller defects. The owner chose to fix the hole and the smaller ones that fit the code-size limit, and to list the rest as known limits. None changes a frozen parameter or bot rule; the replay runs were re-made from the fixing commit (replay log, 2026-11-23).

| # | Section | Change | Why |
|---|---|---|---|
| 1 | §6.8, §6.9 | A `Retiring` sleeve faces the demotion test too | A curator who saw a losing settlement coming could `retire` first, exit as `Exited` and keep the whole stake and unvested fees |
| 2 | §6.2 | `register` and `settle` revert `InvalidPool` before initialisation | Before it, `settle` ran an empty settlement and advanced the epoch number |
| 3 | §6.7 | Staking fresh shares in their deposit block releases them from the same-block lock | Otherwise the lock counted shares already staked and froze the address's earlier balance |
| 4 | §6.4 | `retire`, `withdrawStake` and `claimFees` touch the oracle first | §6.4 says every state-changing function does; these three did not |
| 5 | §6.2 | The constructor rejects configs that would brick the hook | No setters: a bad config could never seed, average or settle |
| — | Known limit | Not fixed: `withdrawStake` can leave a position whose liquidity is worth less than 1 wei at spot in the PoolManager | The fix touches the hook, `SettleLogic` and `SleeveOps` for value below 1 wei; the next curator in that slot is unaffected, as each sleeve removes only its own recorded liquidity |

---

## 17. Sources

**Hookathon and course** (lesson pages need the owner's Atrium login)

- Course: `https://learn.atrium.academy/course/4b6c25df-f4c8-4b92-ab38-a930284d237e/`; notes in `/home/vedansh/Uniswap/uhi11-research/course-notes.md`
- Workshop 12 slides, "Hookathon Guidelines & Process" (read 2026-11-14): <https://docs.google.com/presentation/d/1fvYgrzqbPk8MT3-Effo4ICRTCrvNOlottyShTWUOnts/edit?usp=sharing>
- Workshop 9 slides (theme): <https://docs.google.com/presentation/d/17elLqdAwWWMMrb1N6A1YNwRAUhX43uo7143VM3CW1XQ/edit?usp=sharing>
- Request for Hooks: <https://rfh.atrium.academy/>
- Forms: idea <https://tally.so/r/wLNXMl>, final <https://tally.so/r/mVNEAE>. Hooks directory: <https://hooks.atrium.academy>

**Prior work**

- Hindsight (UHI10 winner; committed tape, `fetch.py`, in-browser explorer): <https://github.com/OoJae/hindsight-hook>
- Atrium's export of all past entries: <https://github.com/AtriumAcademy/UHI-Hook-Data>
- Nearby repositories: <https://github.com/syed-ghufran-hassan/vault-curator>, <https://github.com/SakshiShah29/CuratedLP>

**Theory**

- Bar-On and Mansour, "Uniswap Liquidity Provision: An Online Learning Approach": <https://arxiv.org/abs/2302.00610>
- Exponential weights bound `ln N / eta + n * eta / 8`, giving `sqrt((n/2) ln N)` at `eta = sqrt(8 ln N / n)` for losses in [0, 1]: restated in <https://arxiv.org/pdf/1011.5668> (a note on Cesa-Bianchi and Lugosi, *Prediction, Learning, and Games*, ch. 2) and in <https://courses.cs.washington.edu/courses/cse599i/18wi/resources/lecture2/lecture2.pdf>. The original algorithm is Freund and Schapire (1997); cite the book or the paper, and check the theorem number before quoting one.

**Market context**

- Castle Labs on curated vaults: <https://castlelabs.io/research/institutional-vaults>
- MixBytes on curator risk: <https://mixbytes.io/blog/where-defi-curator-risk-management-breaks>
- Trail of Bits on v4 hook security: <https://blog.trailofbits.com/2026/07/30/building-secure-uniswap-v4-hooks/>

**Verified locally**

- Vendored v4-core at `bea7f6d`: `src/libraries/Hooks.sol` (flags, `noSelfCall`), `src/interfaces/IPoolManager.sol` (events, the `feesAccrued` warning), `src/libraries/ProtocolFeeLibrary.sol` (`calculateSwapFee`), `src/libraries/StateLibrary.sol`
- Data checks: `/home/vedansh/Uniswap/uhi11-research/audition-recon/` (`fetch_reference_tape.py`, `verify_second_source.py`, `stats.json`, `verification_rpc.json`, and the three reference CSVs)

---

## Appendix A. Addresses

Checked 2026-11-14 with `cast`. "Code present" means `eth_getCode` returned bytecode; it does not prove the label, except where a call is noted.

| Chain | Contract | Address | Check |
|---|---|---|---|
| Ethereum mainnet (1) | PoolManager | `0x000000000004444c5dc75cB358380D2e3dE08A90` | Emits the logs in dataset A |
| | PositionManager | `0xbD216513d74C8cf14cf4747E6AaA6420FF64ee9e` | `poolManager()` returns the address above; `poolKeys(bytes25)` returns the §7.2 key |
| | USDC | `0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48` | From the pool key |
| Unichain (130) | PoolManager | `0x1F98400000000000000000000000000000000004` | Code present; emits Swap logs |
| | PositionManager | `0x4529A01c7A0410167c5740C487A8DE60232617bf` | Code present, same size as mainnet's |
| Unichain Sepolia (1301) | PoolManager | `0x00B036B58a818B1BC34d502D3fE730Db729e62AC` | Code present, same size as on Sepolia and Base Sepolia |
| | PositionManager | `0xf969Aee60879C54bAAed9F3eD26147Db216Fd664` | Code present (label unverified) |
| | StateView | `0xc199F1072a74D4e905ABa1A84d9a45E2546B6222` | Code present (label unverified) |
| | CREATE2 deployer | `0x4e59b44847b379578588920cA78FbF26c0B4956C` | Code present |
| Sepolia (11155111) | PoolManager | `0xE03A1074c86CFeDd5C142C4F04F1a1536e203543` | Code present |
| Base Sepolia (84532) | PoolManager | `0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408` | Code present |

Podium needs only a PoolManager and the CREATE2 deployer. Confirm the PoolManager against Uniswap's deployments page before broadcasting.

## Appendix B. Fallback: two sleeves ("Front Seat")

Build only if the owner invokes the cut line (§15.3). It is the idea report's §6.2.

- One curator sleeve and the passive sleeve. No weights, no reallocation: the curator sleeve holds a fixed share of capital (about 90%) and the passive sleeve the rest, as the benchmark.
- Each settlement compares the two growth factors. If the curator sleeve did worse, burn curator stake worth the shortfall on the managed capital, up to the whole stake. If it did better, the §6.9 fee applies.
- Deposits are capped at a multiple of the value of the stake.
- When the stake is exhausted the vault enters safe mode: the managed sleeve folds into the passive range and the curator loses control.
- Everything else (custody, mandate, oracle, valuation, exit, replay, data, frontend) is unchanged, with two scripted runs: a competent curator and a careless one.

## Appendix C. Mathematics

### C.1 Fee growth depends only on the price path

Let *s* be the square-root price in Q96, *f* the LP fee in hundredths of a basis point, *L* the active liquidity during one swap step.

Price up from `s_a` to `s_b` (token1 in). Net input is `L * (s_b − s_a) / 2^96`. v4 charges `net * f / (1e6 − f)` on top and adds `fee * 2^128 / L` to `feeGrowthGlobal1X128`:

```
Δ feeGrowthGlobal1X128 = (s_b − s_a) * f / (1e6 − f) * 2^32
```

Price down from `s_a` to `s_b` (token0 in). Net input is `L * 2^96 * (s_a − s_b) / (s_a * s_b)`:

```
Δ feeGrowthGlobal0X128 = (s_a − s_b) / (s_a * s_b) * f / (1e6 − f) * 2^224
```

*L* cancels in both. Summing over the tape gives the two closed forms the fee-growth check of §10.5 compares against the pool's globals. They hold as long as some liquidity is active at every price on the path, which the full-range passive sleeve guarantees. A position of liquidity ℓ that is in range during a step earns ℓ times that step's growth divided by 2^128, the same as it would in the real pool. The one thing the identity does not cover is whether the path itself would have differed had the position been there, which is why the vault is kept marginal (§10.1).

### C.2 The regret bound

*N* sleeves. In epoch *t* sleeve *i* has gain `x_{i,t}` in `[−X, X]`: its log growth minus the passive sleeve's (so the passive sleeve's gain is 0). In the hook these are the clamped terms that add up to `score`. Weights are `p_{i,t} ∝ exp(eta * Σ_{u<t} x_{i,u})`. The standard analysis of exponential weights (a potential function and Hoeffding's lemma, with a gain range of `2X`) gives, for every sleeve *j*:

```
Σ_t Σ_i p_{i,t} x_{i,t}  ≥  Σ_t x_{j,t}  −  ln N / eta  −  eta * T * (2X)^2 / 8
```

With `eta = (1 / 2X) * sqrt(8 ln N / T)` the last two terms sum to `2X * sqrt(T ln N / 2)`.

From gains to wealth: if capital is split `p_{i,t}` at the start of epoch *t* and sleeve *i* grows by `g_{i,t}`, the vault grows by `G_t = Σ_i p_{i,t} g_{i,t}`, and by Jensen's inequality

```
ln(G_t / g_{0,t}) = ln Σ_i p_{i,t} exp(x_{i,t})  ≥  Σ_i p_{i,t} x_{i,t}
```

Summing over epochs, `ln(vault wealth) ≥ ln(wealth of sleeve j) − bound` for every *j*, including the passive sleeve.

What weakens it in the real system: the clamp when it binds; the floor and the cap; the non-uniform prior (which replaces `ln N` by `ln(1 / π_j)` for sleeve *j*'s normalised prior `π_j`); capital weights that differ from *p* because of the turnover band, rounding and idle balances; sleeves joining and leaving. So the bound is quoted as the guarantee of the rule and the measured regret as the result.

### C.3 Worked numbers for the replay defaults

`X = 0.05`, `N = 4`, `T = 180`: `eta = 10 * sqrt(8 * 1.386294 / 180) = 2.4822`, and the bound is `0.1 * sqrt(180 * 1.386294 / 2) = 1.117` in log units. That is far larger than a month of LP returns, so at this horizon the bound says little; the average regret per epoch it implies is 0.62%, falling as `1 / sqrt(T)`.
