# Podium

**A pod shop for liquidity.** Several curators each manage a slice of one Uniswap v4 vault inside limits the hook
enforces. Every epoch the hook measures what each slice actually earned against a passive range that always
competes, and moves capital toward the better ones. Depositors hold one share token, never pick a manager, and can
always leave in kind.

- App: <https://vedanshshuklaa.github.io/Podium/>, the live vault on Unichain Sepolia (deposit, withdraw, register
  and run a curator sleeve) plus the replay of real mainnet flow: pick any of 21 thirty-day windows and play it. Built by
  `.github/workflows/pages.yml` on every push to `main`, or run it locally: `cd frontend && pnpm install && pnpm dev`. Demo
  runbook: [`docs/demo.md`](docs/demo.md).
- Video: <https://www.youtube.com/watch?v=Q3IO9Jdt5Qc>, five minutes: the pitch, then a live demo on Unichain Sepolia
  (a settlement, a deposit, the hook refusing an out-of-mandate range, a curator registering, the replay).
- Deployments: [`DEPLOYMENTS.md`](DEPLOYMENTS.md). The source of all 12 contracts is verified on Sourcify and Blockscout.
- Tools: `python3 scripts/podium.py verify` checks that the live contracts are this repository and recomputes the live
  settlements; `python3 scripts/podium.py explain` tells one settlement in words. Security notes: [`SECURITY.md`](SECURITY.md).
- Evidence: one month in detail, then [20 more windows](#every-30-day-window-since-february-2025): 1.4 million real
  swaps through the same frozen hook, and [two more markets](#two-more-markets). Each was planned in writing before the first
  run and published as it came out.
- Want to run a slice yourself? [`docs/curate.md`](docs/curate.md): a template, a test on a real month, a launch script.

UHI11 hookathon, themed track (Active Management & Curation). Solo. Unaudited.

## Judges, start here

Three minutes, in this order:

1. **The live vault.** Open <https://vedanshshuklaa.github.io/Podium/>. It reads Unichain Sepolia directly and needs no wallet.
   Each block shows how far a manager's record is above the line where the hook fires it. Two of the three scripted managers
   fell below it, and the contract fired them: no vote, no admin. A keeper replays real ETH prices, so an epoch settles about
   every two minutes.
2. **The evidence.** In the [Replay tab](https://vedanshshuklaa.github.io/Podium/#replay) press **Replay from the start** at
   16×, then click other months at the top. 1.5 million real mainnet swaps went through this hook's own bytecode. Further
   down, pick a range yourself and see whether it beats doing nothing.
3. **The code.** Most of the time is the clone. The tests took 45 seconds on a laptop, compiling included.

```bash
git clone --depth 1 --recurse-submodules --shallow-submodules https://github.com/VedanshShuklaa/Podium && cd Podium
forge test                        # unit, hook, invariant and replay tests
make verify-live                  # the live contracts are this code, and the last 200 live settlements follow the rules
python3 scripts/podium.py try     # a manager of your own (examples/MyCurator.sol) on a real month, offline
```

| Criterion | What we claim | Where to check it |
|---|---|---|
| **Original idea** | One vault that hires several managers at once, scores each against a slice nobody manages, moves money by the score and fires at −10%, on-chain and without an admin. The organisers' own list of ideas names a "Multi-Manager Allocator" that none of 759 past entries had built | [How it works](#how-it-works), [spec, §1.2](docs/superpowers/specs/2026-11-14-podium-design.md) |
| **Unique execution** | The hook owns every position and moves tokens between slices in kind, never by a swap. Real swaps run through the real bytecode, a separate 60-digit model recomputes every weight, and 45 of 45 planted bugs are caught. A read-only contract beside it names the truly best manager in 44 of 56 months, without an outside price | [`src/PodiumHook.sol`](src/PodiumHook.sol), [independent checks](#independent-checks-spec-105), [`test/mutation/results.md`](test/mutation/results.md), [`docs/skill.md`](docs/skill.md) |
| **Impact** | Protection from picking a bad manager, measured on real prices in three markets, one known hole in it written down and reproduced, and what it takes to run this with real money | [The table below](#what-it-changes-for-a-depositor), [`SECURITY.md`](SECURITY.md), [`docs/mainnet.md`](docs/mainnet.md) |
| **Functionality** | Live, the source of all 12 contracts verified, deposits, exits and curator slots open to anyone, and a tool that recomputes every live settlement | [`DEPLOYMENTS.md`](DEPLOYMENTS.md), [`docs/curate.md`](docs/curate.md), [`SECURITY.md`](SECURITY.md) |
| **Pitch** | A five-minute video (the pitch, then a live demo), a deck, and a guide for readers who are new to all of this | [Video](https://www.youtube.com/watch?v=Q3IO9Jdt5Qc), [`docs/podium-deck.pdf`](docs/podium-deck.pdf), [`docs/guide.html`](docs/guide.html) |

### What it changes for a depositor

Podium is not a way to earn more than doing nothing: in most months of real prices it didn't. It is a way to use managers
without betting on one.

<!-- protection:start -->
| More than 10 points behind doing nothing (worst month) | ETH/USDC, 20 months | ETH/WBTC, 18 months | WBTC/USDC, 18 months |
|---|---|---|---|
| One of our three scripted managers, picked blind | 24 of 60 (−47.1) | 7 of 54 (−35.8) | 6 of 54 (−23.1) |
| The same, leaving out the deliberately reckless one | 9 of 40 (−20.2) | 2 of 36 (−14.8) | 2 of 36 (−11.8) |
| **The Podium vault, with the live settings** | 0 of 20 (−8.5) | 0 of 18 (−2.7) | 0 of 18 (−3.3) |
| The Podium vault, new managers start with 5% of it ‡ | 0 of 20 (−1.8) | 0 of 18 (−0.7) | 0 of 18 (−0.8) |

‡ Chosen after seeing the ETH/USDC months, then tested on the other two markets, whose rules were written down and pushed first. "Doing nothing" is a plain full-range LP in the same pool.
<!-- protection:end -->

These are scripts that manage badly, not managers who trade against the vault. One who does can take more than the table shows,
because the hook doesn't check the price a range move is made at: about 1% of the vault in one move and 4% in an epoch, before it is
fired. We found this in our own last check, it is reproduced by a test, and the frozen hook still has it: [`SECURITY.md`](SECURITY.md).

### Who was really the best manager?

Fee income, which is what dashboards show, named the truly best of five managers in 6 of those 56 months and put our reckless
script first in all of them. [`PodiumSkill`](src/PodiumSkill.sol), a read-only contract beside the hook, takes the price risk out
on-chain, with no outside price and no guess about who is a bot. It named the best in **44 of 56**, against 21 for the record the
vault pays on, about 11 for a random pick and 31 for always taking the widest range. The referee was Binance's price, minute by
minute, which none of the scores sees. The 30-minute interval was chosen after looking at these months, and it rates the month that
ended, not the next one. How it works, the test and where it fails: [`docs/skill.md`](docs/skill.md). The app shows it as **Skill**.

---

## The problem

Today a depositor who wants managed liquidity picks a manager by reputation and cannot check the record before
following them. Managers wrap Uniswap from outside, and there is no standard for how a curator is paid or fired.
On-chain lending shows where that leads: [97 curators manage $9.10B and the three largest hold 75% of it](https://castlelabs.io/research/institutional-vaults)
(Castle Labs, from DefiLlama data of 1 December 2026). That is lending and not Uniswap, but it suggests that people choose by
brand. Meanwhile most real liquidity is barely managed at all. In the pool this project replays:

<!-- realstats:start -->
- **47,256 swaps** and **136.0M USDC** of volume passed through the mainnet v4 ETH/USDC 0.05% pool in **30.1 days**.
- In the same window **302 positions** were touched in **377 liquidity transactions**, and only **7** of those transactions removed and re-added liquidity in the same transaction (a rebalance done in two transactions is not counted).
- Real LPs chose ranges **60 ticks** wide at the 10th percentile, **1,220** at the median and **5,110** at the 90th (232 additions).
- The largest one-hour move was a log change of **-13.7%** (-12.8% in price).

Generated from `data/derived/<dataset>/lp_behaviour.json` (definitions inside) by `make report`.
<!-- realstats:end -->

## How it works

```mermaid
flowchart LR
  D[Depositors<br/>one share token] -->|deposit / withdraw in kind, any time| H
  subgraph H[PodiumHook: owns every position in its pool]
    P[Passive sleeve<br/>full range, nobody controls it]
    C1[Curator sleeve 1]
    C2[Curator sleeve …5]
  end
  K[Curators<br/>stake shares] -->|setRange inside the mandate| C1
  S[Anyone] -->|settle every epoch| H
  H -->|score vs passive · exponential weights · move tokens in kind| H
```

1. **One vault, one share.** A deposit buys a pro-rata slice of every sleeve, paid in whatever mix the sleeves hold
   now (no price input, rounded up). A withdrawal pays a pro-rata slice of every sleeve in both tokens (rounded
   down). No curator can block it.
2. **Curators move only their own range, inside a mandate.** `register` needs a stake of vault shares. `setRange`
   reverts `MandateViolation(code)` unless the range is aligned (1), at least 60 ticks wide (2), centred within
   1,000 ticks of the TWAP (3), has not moved more than 1,500 ticks this epoch (4), and the curator's last move was at
   least an hour ago (5). A move never swaps: the position goes to idle and the largest liquidity that fits comes
   back.
3. **Every epoch (4 h) anyone calls `settle()`.** The hook collects fees, values each sleeve (quantities at spot,
   token0 priced at a 30-minute TWAP), scores each curator by its log return minus the passive sleeve's, updates
   weights with exponential weights (Hedge) under a 20% passive floor and a 50% curator cap, and moves tokens between
   sleeves in kind. A settlement is refused while the spot price is more than 150 ticks from the TWAP.
4. **Curator economics.** A performance fee of 10% is paid only on outperformance of passive above a high-water mark,
   in new shares that vest a quarter per epoch. A curator whose record falls 10% behind passive is demoted: half its
   stake and all unvested fees are burned, which raises everyone else's share price, and its capital returns to the
   others.

The full design, with every rule and parameter, is
[`docs/superpowers/specs/2026-11-14-podium-design.md`](docs/superpowers/specs/2026-11-14-podium-design.md).

## Results on real flow

The real price path of every swap in the mainnet v4 ETH/USDC 0.05% pool from 2026-10-15 to 2026-11-14 is replayed,
swap by swap and at the real timestamps, through the real hook bytecode in Foundry. Because fee income per unit of
liquidity depends only on the price path (spec Appendix C.1), a sleeve earns per unit of liquidity what the same
range earned in the real pool. The vault is kept small next to the real pool so it would not have changed that path.

<!-- results:start -->
Run `full`, tape rows 0–47,255 (`a9a8a605a287…`). Generated by `make report`; do not edit by hand.

| Figure | Value |
|---|---|
| Vault (what a depositor got) | -13.30% |
| Passive sleeve | -10.74% |
| Standalone full-range LP (same capital, never sent anyone's tokens) | -11.57% |
| Steady: wide and patient (standalone) | -15.70%, record -0.0572, final weight 0.151, Active |
| Set and forget: the typical LP (standalone) | -15.07%, record -0.0497, final weight 0.154, Active |
| Reckless: narrow and chasing (standalone) | -14.12%, record -0.1163, final weight 0.000, Demoted |
| Best sleeve in hindsight | Passive (full range) |
| Measured regret vs best sleeve | 0.0290 (log) |
| Worst-case regret bound | 1.1108 (log; 2 * clampX * sqrt(T ln N / 2), T=178, N=4) |
| Moves accepted / refused | 221 / 21 (rule 2: 11, rule 3: 10; 21 were deliberate tests) |
| Demotions | 1 |
| Vault liquidity / real pool liquidity | mean 0.48%, max 1.59% |
| `settle()` gas (median) | 421,473 ≈ $0.063 at the median base fee, $0.332 at p90 |
| Scale | 47,255 swaps replayed, 179 settlements, 184 tests |
<!-- results:end -->

**What this run says.** In a month where ETH fell from about $2,355 to $1,851, every scripted curator did worse than
full-range passive: each is concentrated, so each held more ETH as the price fell. The learning rule moved capital
away from them, but slowly (at the tuned rate a curator's weight relative to passive is its prior times
`exp(2.48 × score)`), so the vault kept 30–43% of its capital with them and **trails both passive benchmarks**. The
mechanisms did their jobs: every deliberate out-of-mandate move was refused, the reckless curator was demoted and
slashed when its record reached −10%, settlement conserved tokens, and depositors could leave at every point. The
learning-rate sweep below shows that a faster rate would not have rescued this month, because all three curators
lost together. Out of sample, on a fresh window of five days fetched after the freeze, two of the three curators beat
passive, but the reckless curator's loss outweighed them at the slow learning rate and the vault again trailed
passive, by less. This is published as it came out; the parameters were frozen before the holdout, headline and
fresh runs (see [`docs/replay-log.md`](docs/replay-log.md)).

<!-- runs:start -->
| Run | Rows | Vault | Passive sleeve | Standalone passive LP | Best curator | Demotions |
|---|---|---|---|---|---|---|
| `dev` (tuning allowed) | 0–29,703 | -3.11% | -2.77% | -2.80% | Set and forget -0.95% | 0 |
| `holdout` (after the freeze) | 29,704–47,255 | -10.75% | -8.01% | -8.08% | Steady -14.04% | 0 |
| `full` (headline) | 0–47,255 | -13.30% | -10.74% | -11.57% | Reckless -14.12% | 1 |
| `sweep-eta-0` (learning rate × 0) | 0–47,255 | -13.18% | -10.44% | -11.57% | Reckless -14.11% | 1 |
| `sweep-eta-0.5` (learning rate × 0.5) | 0–47,255 | -13.23% | -10.55% | -11.57% | Reckless -14.12% | 1 |
| `sweep-eta-1` (learning rate × 1) | 0–47,255 | -13.30% | -10.74% | -11.57% | Reckless -14.12% | 1 |
| `sweep-eta-2` (learning rate × 2) | 0–47,255 | -13.39% | -11.13% | -11.57% | Reckless -14.12% | 1 |
| `sweep-eta-4` (learning rate × 4) | 0–47,255 | -13.56% | -11.88% | -11.57% | Reckless -13.99% | 1 |
| `sweep-eta-8` (learning rate × 8) | 0–47,255 | -13.98% | -12.84% | -11.57% | Reckless -13.66% | 1 |
| `fresh` (dataset B, fetched after the freeze: `mainnet-ethusdc500-26414001-26452000`) | 0–9,428 | -1.87% | -1.51% | -1.51% | Steady -0.20% | 0 |

Each row: `make replay RUN=<run>`, `make reference RUN=<run>`, `make report RUN=<run>`; figures from that run's `summary.json`, over its first-to-last settlement window.
<!-- runs:end -->

### Every 30-day window since February 2025

<!-- study:start -->
**20 windows of 30 days, 2025-02-19 to 2026-10-15: 1,415,763 real swaps and 12.16B USDC of volume through the same frozen hook.** ETH moved between -40.21% and +58.82% per window (11 up, 9 down).

![The vault, the average curator and the spread of curators against a passive LP, window by window](docs/study.svg)

| Over the 20 windows | Three curators (the frozen set) | Five curators |
|---|---|---|
| Vault beat the average curator | 19 of 20 (mean +7.70 points, median +6.72, from -1.45 to +19.75) | 17 of 20 (mean +5.11 points, median +4.23, from -1.09 to +15.09) |
| The same, leaving the reckless bot out † | 11 of 20 (mean +2.40 points, median +0.51, from -3.82 to +13.61) | 11 of 20 (mean +1.85 points, median +0.42, from -3.42 to +9.73) |
| Vault beat the standalone passive LP | 2 of 20 (mean -1.92 points, median -1.10, from -8.49 to +0.74) | 4 of 20 (mean -2.04 points, median -1.33, from -9.29 to +0.90) |
| Learning beat fixed weights | 12 of 20 (mean +0.05 points, median +0.05, from -0.39 to +0.35) | 13 of 20 (mean +0.04 points, median +0.05, from -0.47 to +0.31) |
| Firing beat never firing † | not run | 15 of 20 (mean +2.28 points, median +2.28, from -0.16 to +6.75) |
| Mean return: vault / passive LP / worst curator | -1.23% / +0.68% / -19.70% | -1.35% / +0.68% / -19.73% |
| Worst window: vault / passive LP / worst curator | -27.74% / -22.28% / -56.70% | -28.87% / -22.28% / -56.70% |
| Demotions | 30 | 39 |

† Not one of the registered questions: added after seeing the results, from the registered runs.

**When does the vault trail? †** Mostly when ETH moves a lot, in either direction. In the 10 windows with the smallest move (up to 15.1%) it was 0.71 points behind the passive LP on average, in the 10 with the largest (from 15.3%) 3.13. The rank correlation between the size of the move and the gap is −0.77. Rising and falling windows were about the same (2.02 behind over 11, 1.78 over 9). That is what narrow ranges do: a big move leaves them behind, and the hook never swaps to catch up.

**One vault, never reset, 2025-02-19 to 2026-12-02** (1,498,001 swaps, ETH -38.77%): vault -20.65% with three curators (-20.52% with learning off) and -23.79% with five (-23.59% with learning off); standalone passive LP -16.42%.

**Follow-up: a stake that covers the damage.** Registered after the study and before these runs. They use the same windows that suggested the change, so this is not out-of-sample evidence. Wins and differences are in points per window.

| Setting | Against the standalone passive LP | Against the frozen design | Long run |
|---|---|---|---|
| Three curators, frozen: stake 1%, entry weight 14.3% | 2 of 20, mean -1.92, median -1.10 | | -20.65% |
| Three curators: stake 3%, entry weight 14.3% | 6 of 20, mean -0.56, median -0.23 | 16 of 20, mean +1.35, median +0.95 | -18.44% |
| Three curators: stake 1%, entry weight 5.1% | 7 of 20, mean -0.20, median -0.09 | 19 of 20, mean +1.72, median +0.97 | -16.95% |
| Five curators, frozen: stake 1%, entry weight 11.1% | 4 of 20, mean -2.04, median -1.33 | | -23.79% |
| Five curators: stake 3%, entry weight 11.1% | 10 of 20, mean -0.39, median -0.12 | 16 of 20, mean +1.64, median +0.88 | -20.42% |
| Five curators: stake 1%, entry weight 4.6% | 10 of 20, mean -0.24, median -0.01 | 16 of 20, mean +1.80, median +1.06 | -17.98% |
| Standalone passive LP | | | -16.42% |

Every window, curator by curator: [`docs/study.md`](docs/study.md). The windows, runs and questions were written down before the first replay ([`docs/replay-log.md`](docs/replay-log.md), 2026-12-03). Generated by `python3 -m pipeline.study table`; do not edit by hand.
<!-- study:end -->

**What it says.**

- **Firing is worth having.** With five curators it added 2.28 points per window against never firing and helped in
  15 of 20. The vault's worst window was −27.74%; the worst curator's was −56.70%.
- **The vault beat the average curator in 19 of 20 windows, mostly because one of them is reckless on purpose.** Leave
  it out and the vault won 11 of 20, by 2.40 points on average and 0.51 at the median.
- **Learning is too slow to matter** at the frozen rate: +0.05 points per window.
- **The vault does not beat a passive LP.** The standalone full-range LP did better in 18 of 20 windows, by 1.92 points
  on average. None of the five scripted curators beat it on average either, so there was no skill for the vault to find,
  and finding that out costs money. Each of three new curators starts with 14% of the vault and can fall 10% behind
  before it is fired, which can cost the vault about 1.4%. The half of its stake that is burned gives back about 0.5%.
- **In one life of 21 months every curator was fired**, all three of the frozen set by 10 March 2025. Nobody new applies
  in a replay, so the vault then ran as passive, and it ended 4.2 points behind the standalone LP (7.4 with five
  curators). Part of that gap is idle money: a fired curator's tokens arrive in kind, and the hook never swaps.

- **A stake that covers the damage closes most of the gap.** The follow-up in the table above tested two constructor
  settings, with the prediction written down first. With a 3% stake the vault trailed the passive LP by 0.56 points per
  window instead of 1.92 (three curators). Starting each curator at 5% of the vault instead of 14% left it 0.20 behind,
  and with five curators level: 10 windows each, median difference −0.01. Two limits: these are the windows that suggested
  the change, and a smaller start also means the vault simply holds more passive. Both settings also give curators a worse
  deal (they risk about 20 times what they can earn for beating passive by 5% in a window, against 7 times now), so the
  fee would have to rise. The live deployment keeps the frozen settings, because its config is immutable.

### Two more markets

The settings that looked best above were chosen after seeing those months, and every run used one pool. So the same frozen
design, and those two settings, ran on ETH/WBTC and WBTC/USDC over the same windows. The markets, runs, questions and
predictions were written down and pushed before the first replay ([`docs/replay-log.md`](docs/replay-log.md), 2026-12-03).

<!-- markets:start -->
| The vault against a passive LP: months won, mean, median, worst | ETH/USDC | ETH/WBTC | WBTC/USDC | Both new markets |
|---|---|---|---|---|
| Live settings | 2 of 20, −1.9, −1.1, −8.5 | 2 of 18, −0.8, −0.7, −2.7 | 7 of 18, −0.6, −0.3, −3.3 | 9 of 36, −0.7, −0.7, −3.3 |
| New managers start with 5% | 7 of 20, −0.2, −0.1, −1.8 | 5 of 18, −0.1, −0.1, −0.7 | 8 of 18, −0.1, −0.2, −0.8 | 13 of 36, −0.1, −0.1, −0.8 |
| 3% stake | 6 of 20, −0.6, −0.2, −5.2 | 4 of 18, −0.4, −0.5, −1.8 | 7 of 18, −0.3, −0.2, −2.1 | 11 of 36, −0.3, −0.4, −2.1 |

Every window, curator by curator: [`docs/markets.md`](docs/markets.md). Generated by `python3 -m pipeline.markets table`; do not edit by hand.
<!-- markets:end -->

**What it says.**

- **The 5% start holds up outside the months that suggested it.** Over 36 months of the two new markets the vault was 0.12 points
  behind a passive LP on average and 0.76 at worst. The prediction was within 0.5 and never more than 3.
- **The protection holds too.** In 36 months the vault was never more than 10 points behind, with either setting (3.32 at worst with
  the live ones). One of the three scripts, picked blind, was in 13 of 108 cases, and in 4 of 72 without the reckless one.
- **It is still not a way to earn more than doing nothing.** With the 5% start the vault beat the passive LP in 13 of 36 months, and
  with the live settings in 9.
- **Six of the 42 windows are left out,** all in 2025, because the real pool was nearly empty at some swap and a vault cannot be
  small next to that. [`docs/markets.md`](docs/markets.md) names each one. The rule was registered before the first run.

### What is real and what is modelled

| Element | Real or modelled | Detail |
|---|---|---|
| Price path and its timing | **Real** | Every post-swap `sqrtPriceX96` and block timestamp of 47,256 swaps |
| Pool shape | **Real** | Same fee (500), tick spacing (10) and token decimals (18/6) |
| The hook | **Real** | The same bytecode that is tested processes the tape |
| Real pool depth | **Real**, as a yardstick | Used to report how small the vault is next to the real pool |
| LP behaviour | **Real**, for calibration | The curators' widths are real LPs' median and 10th-percentile widths |
| Gas prices | **Real** | Base fees of mainnet blocks in the window |
| Swap sizes | Derived | Each replayed swap trades whatever moves the vault's pool to the real price |
| Curators | **Modelled** | Three scripted bot contracts (two more in part of the study) that read only on-chain state; their decisions are code |
| Vault capital and depositors | **Modelled** | A hypothetical 2,000 USDC vault |
| Competing liquidity | Absent | The vault is the only LP in its own pool |
| Tokens | Mock | `mWETH` (18 decimals), `mUSDC` (6 decimals) |

**Limits.** The result is the per-dollar return of a *marginal* LP in this market; returns at scale are not
measured. The curators are scripted, not real managers, and their placement rule (inventory matching, because the
hook never swaps) means a sleeve only follows the price once it leaves its range. Three pools of one fee tier on one chain:
the headline run covers one month of one of them. Since 2026 the real pools
charge a 125 protocol fee on top of the 500 LP fee; the replay pool charges the LP fee only, which changes LP income
by about one part in 8,000.

### Independent checks (spec §10.5)

Each canonical run is checked by `make reference RUN=<run>` (`sim/checks.py`) and the result is committed beside it
as `checks.json`:

- **Weights**: the on-chain weights at every settlement match a 60-digit reimplementation of the rule within a few
  wei (tolerance 1e-9); scores and records follow their recurrences exactly.
- **Passive**: an independent model of the passive sleeve (position plus idle balances, fees from the closed form)
  reproduces its growth every epoch within 1e-6.
- **Conservation**: settlement changes total token0 and token1 by at most a few raw units (rounding against the vault).
- **Fee growth**: the pool's `feeGrowthGlobal` after replaying the tape matches the closed form of Appendix C.1
  (`forge test --match-contract FeeGrowthTest`; whole tape with `FOUNDRY_PROFILE=replay FEE_GROWTH_FULL=true`).
- **Reader**: the Solidity tape reader matches the Python packer (`TapeReaderTest`).

### Gas

<!-- gas:start -->
| Operation | Gas | At the window's median / p90 base fee |
|---|---|---|
| `afterSwap` overhead per swap | 14,947 | $0.002 / $0.012 |
| `deposit` with four sleeves | 149,846 | $0.022 / $0.118 |
| `withdraw` with four sleeves | 140,913 | $0.021 / $0.111 |
| `setRange` | 241,269 | $0.036 / $0.190 |
| `settle()` with four sleeves | 897,568 | $0.133 / $0.707 |
| `settle()` with six sleeves | 837,478 | $0.124 / $0.659 |

Measured by `forge test --match-test test_gasReport` (written to `data/results/gas.json`); dollars at the tape's median ETH price, $2,296. Reported, not asserted.
<!-- gas:end -->

## Reproduce it

```bash
git clone --recurse-submodules https://github.com/VedanshShuklaa/Podium && cd Podium
forge test                                   # unit, hook, invariant, 2,000-row replay, fee-growth check
make replay RUN=full                         # the whole tape through the hook (about 30 s)
make reference RUN=full && make report RUN=full
python3 scripts/check-local.py               # deploy scripts + 500 tape rows on anvil, with assertions
make verify-live                             # the live contracts and their last 200 settlements, checked (network)
make explain E=125 RUN_ID=full               # the settlement that fired the reckless curator, in words
make try                                     # a curator of your own on the real month (docs/curate.md)
make mutation                                # plants 45 small bugs, one at a time, and checks that a test notices (6 min)
make study-fetch && make study               # the 20-window study: an hour of downloads, then about an hour of replays
make markets-fetch && make markets           # the same windows of ETH/WBTC and WBTC/USDC: two hours, then about one
```

Everything above except `make verify-live` and the last two lines is offline and reads only committed files. The tapes of the
study and of the two markets are not committed: the fetches must reproduce the checksums pinned in `data/datasets.toml`, and the
results are in `data/results/study.json` and `data/results/markets.json`. Optional, network: `make fetch` re-pulls the tape from
public keyless RPC endpoints and must reproduce the three checksums below; `make crosscheck` re-pulls every swap from
a second operator and compares.

The local live demo deploys the real contracts to anvil and feeds the tape at the real timestamps:
`python3 scripts/demo-local.py --rows 5000 --rows-per-second 50`.

## Data provenance

| | |
|---|---|
| Dataset | `mainnet-ethusdc500-26198000-26414000` |
| Pool | Ethereum mainnet v4 ETH/USDC 0.05%, id `0x21c67e77…82ca27`, key checked against the PositionManager |
| Blocks | 26,198,000 – 26,414,000 (2026-10-15T12:46Z – 2026-11-14T15:03Z) |
| `swaps.csv` | 47,256 rows, sha256 `a9a8a605a2876206584d296c9b092bd81cc172e8a57ee9ef48f9eccb0d1a30d6` |
| `liquidity_events.csv` | 697 rows, sha256 `db86c8a9f7b3bbf56d0bd4f18a799fa6551a6d61a04a13c3e4aca4c0c3d09bd5` |
| `blocks.csv` | 181 rows, sha256 `4a792740d3fad9dd04617a273b70cd76288a846f63842fd5e4e47164998edfb9` |
| Sources | `gateway.tenderly.co` (primary), `rpc.mevblocker.io` (cross-check: 0 missing, 0 extra, 0 different) |

See [`data/README.md`](data/README.md) for the layout and how to verify each file.

## Architecture

```
src/PodiumHook.sol            the hook and the ERC-20 vault share (POD); custody, deposit, withdraw, curators, settle
src/PodiumLens.sol            read-only views for the frontend, bots and tests (never trusted by the hook)
src/interfaces/IPodium.sol    Config, Sleeve, events, errors
src/libraries/SettleLogic.sol settlement arithmetic: score, vest, fee, demote, weights, targets (linked library)
src/libraries/SleeveOps.sol   position operations, reallocation, compounding, baselines (linked library)
src/libraries/WeightMath.sol  exponential weights with passive floor and curator cap
src/libraries/TwapOracle.sol  two-checkpoint rolling TWAP
src/libraries/SleeveMath.sol  liquidity and valuation maths
src/libraries/Mandate.sol     the five range rules
src/demo/                     demo tokens, replay router, init-and-seed helper, the scripted curators (three live, two for the study)
examples/MyCurator.sol        a curator to copy and change (docs/curate.md)
script/                       DeployDemoTokens, DeployPodium (CREATE2 hook address, helper as initializer), SeedDemo, LaunchCurator
test/                         unit, hook scenarios, invariants I1–I12, replay harness and runs
pipeline/  sim/               data pipeline (Python stdlib) and the independent reference model
data/                         pinned tape, derived files, committed results
frontend/                     the app: live Unichain Sepolia vault (viem) and the replay site
```

The hook has four permissions: `afterInitialize` (only the configured initializer, only this pool key),
`beforeAddLiquidity` (always reverts: the hook owns every position), `afterSwap` (updates the oracle) and
`beforeDonate` (always reverts: a donation would buy a score). No return deltas, no dynamic fee, no `hookData`, so
the pool stays an ordinary pool for swappers. The hook is 23,957 bytes; settlement arithmetic and position
operations live in two linked libraries.

### Security model

- Tokens stay inside the PoolManager, as positions owned by the hook (`salt = sleeve id`) or ERC-6909 claims; the
  sleeves' idle balances are the ledger and the hook never reads `balanceOf`.
- Every state-changing function is `nonReentrant`; `unlockCallback` runs only when the hook itself asked to unlock.
- A curator key can only move one range inside the mandate; it cannot withdraw, swap, or touch another sleeve
  (invariant I10). It can still be used to trade against its own slice: see the known limits below.
- Deposits and withdrawals take no price input. Shares received from a deposit cannot leave in the same block, which
  stops in-block sandwiches without letting anyone freeze another holder's earlier shares.
- Valuation uses spot quantities at the TWAP price, so moving a range cannot change a score; settlement is gated on
  spot being within 150 ticks of the TWAP.
- Invariants I1–I12 (backing, mirror, share accounting, exit, no free value, flow neutrality, weights, passive,
  mandate, curator reach, conservation, oracle) run under a six-actor handler.
- The tests are tested too: `make mutation` plants one small bug at a time in a copy of the contracts and runs the whole
  suite against it. The first run caught 38 of 46, which led to seven new tests; now all 45 that can matter are caught
  ([`test/mutation/results.md`](test/mutation/results.md)).
- Who can do what, the threats, and an answer to each of Slither's findings: [`SECURITY.md`](SECURITY.md).

**Deliberate omissions.** There is no admin, no pause and no upgrade path, because any of them would be a way to
block exits. The cost is that a bug cannot be patched in place. **This is unaudited hackathon code.**

**Known limits.** A curator who also trades can take from its own slice (about 4% of the vault in an epoch, see above and
[`SECURITY.md`](SECURITY.md)). Curator slots are first come, first served. Sleeves can hold idle tokens because the hook never
swaps; that idle share is measured and reported. The tuned learning rate moves capital slowly by design (a strong
worst-case guarantee in exchange). After `withdrawStake`, a sleeve's PoolManager position can keep liquidity worth
less than 1 wei at spot, because settlement empties a leaving sleeve only when its value is above zero. The next
curator in that slot is unaffected, since each sleeve removes only its own recorded liquidity.

**Review after the freeze.** The final review (spec §16.5) found that a curator could `retire` just before a losing
settlement and exit without the slash. A retiring sleeve now faces the same demotion test as an active one. Four
smaller fixes landed in the same commit: no `settle` or `register` before initialisation, a same-block-lock
miscount after staking, oracle touches in three entrypoints, and constructor checks on the config. The scripted
curators never retire, and every published run was re-made from that commit (`docs/replay-log.md`, 2026-11-23).

## Partner integrations

No partner integrations.

## Credits

- **Harbor** (`https://github.com/VedanshShuklaa/harbor-hook`, commit `c6def9ab2f1250d809f1507cf52f528ca94c65b3`),
  the author's earlier quest hook: the unlock and ERC-6909 custody pattern, the CREATE2 salt search, and the
  hostile-token test utility.
- OpenZeppelin `uniswap-hooks` v1.2.1 (`BaseHook`), Uniswap `v4-core` (`bea7f6d`), `solmate` (`SignedWadMath`),
  OpenZeppelin Contracts.
- Ideas: Hedge, the exponential-weights algorithm (Freund and Schapire, 1997); Bar-On and Mansour, "Uniswap Liquidity
  Provision: An Online Learning Approach" (arXiv:2302.00610); the committed-tape practice of Hindsight (UHI10).

**Hookathon note.** Themed track. All code in this repository was written during the hookathon window; the commit
history shows the work as it happened.
