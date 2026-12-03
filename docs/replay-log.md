# Replay log

Append-only (spec §10.6). Each entry: date, commit, what changed in the hook parameters or the curator rules, why,
and which run prompted it. The **freeze** is an entry here; after it, parameters and curator rules do not change,
and the `holdout`, `full` and `fresh` runs come from commits after it.

Dataset: `mainnet-ethusdc500-26198000-26414000` (swaps sha256 `a9a8a605…30d6`). Development rows 0–29,703,
holdout rows 29,704–47,255 (split at 2026-11-04T00:00:00Z).

---

## 2026-11-20 — first `dev` run

- Parameters: exactly the "Replay" column of spec §6.13 (`etaWad` 2.4822e18, `clampXWad` 0.05e18, floor 0.20,
  cap 0.50, prior 0.25, epoch 4 h, TWAP window 30 min, deviation gate 150 ticks, cooldown 1 h, band 50 bps).
  Seed 2,000 USDC of value in the passive sleeve. Bot widths from `lp_behaviour.json`: steady 1,220, drifter
  1,220, reckless 60.
- Result (first-to-last settlement, 114 scored epochs): vault −3.11%, passive sleeve −2.77%, standalone
  full-range LP −2.80%, Steady −0.96%, Drifter −0.95%, Reckless −8.41% (record −0.060, not demoted).
  Measured regret 0.022 against a worst-case bound of 0.889. 185 moves accepted, 19 deliberate refusals
  (10 × code 2, 9 × code 3). Vault liquidity at most 1.59% of the real pool's.
- Reading: with the tuned learning rate the reckless curator's weight barely leaves its prior (about 0.12), so
  the vault trails passive by about 0.3 percentage points on the development part. This is the trade-off spec
  §16.2 Q3 names (slow rate, strong guarantee).
- Change: none. The spec's parameters are the design; tuning them until the story comes out is an anti-goal
  (spec §2.3). The learning-rate sweep (`sweep-eta-*`) shows what faster rates would have done.

## 2026-11-20 — FREEZE

Parameters and curator rules are frozen at the values above (spec §6.13 "Replay" column, bots as in
`src/demo/bots/`). The `holdout`, `full` and `sweep-eta-*` runs below come from commits after this entry.

## 2026-11-20 — harness fix after the freeze (no parameter or rule change)

- The first `full` attempt stopped when the reckless curator was demoted: the harness kept asking the demoted
  sleeve to make its daily out-of-mandate move, and the hook answered `SleeveNotActive`, which the harness
  treats as fatal. Fix (test code only, commit "fix(replay): stop poking curators whose sleeve was demoted or
  exited"): the harness no longer pokes or prods a sleeve that is not Active. Hook, parameters and bot rules
  are unchanged; every run below was re-made from that commit.

## 2026-11-20 — `holdout`, `full` and `sweep-eta-*` (after the freeze)

- `holdout` (rows 29,704–47,255): vault -10.75%, passive sleeve -8.01%,
  standalone full-range LP -8.08%; Steady -14.04%,
  Drifter -14.45%, Reckless -15.08%; no demotion.
- `full` (rows 0–47,255, the headline): vault -13.30%, passive sleeve -10.74%,
  standalone full-range LP -11.57%; Steady -15.70%,
  Drifter -15.07%, Reckless -14.12% and demoted. Measured regret
  0.0290 against a bound of 1.111.
- Reading, published as it came out (spec §10.6 rule 3): in a month where ETH fell about 21%, every scripted
  curator — each concentrated, so each bought ETH all the way down — did worse than full-range passive, and with
  the tuned learning rate the vault kept 30–43% of its capital with them (43% at the prior, 30% at the end). The vault therefore trails both passive
  benchmarks. The mechanisms did what they are for: the reckless curator was demoted and slashed, its capital
  returned to the others, and every deliberate out-of-mandate move was refused. The sweep shows faster learning
  would not have rescued this month, because all three curators lost together.


## 2026-11-20 — `fresh` (dataset B, after the freeze)

- Dataset `mainnet-ethusdc500-26414001-26452000`: blocks 26,414,001–26,452,000 (2026-11-14 to 2026-11-19), 9,429 swaps, fetched after the freeze,
  pinned, and cross-checked against a second operator (0 missing, 0 extra, 0 different). The curators keep their
  frozen calibration from dataset A (widths 1,220 / 1,220 / 60); dataset B's own LP widths are not used.
- Result: vault -1.87%, passive sleeve -1.51%, standalone
  full-range LP -1.51%; Steady -0.20%, Drifter
  -0.40%, Reckless -6.28%; no demotion. Vault liquidity at most
  5.29% of the real pool's.
- Reading: out of sample, two of the three curators beat passive, but the reckless curator's loss outweighed them at
  the slow learning rate, so the vault again trails passive, by a smaller margin.


## 2026-11-23 — hook fix after the freeze (review at M10; no parameter or rule change)

- The final review with the `code-review` skill found that a curator could call `retire` just before a losing
  settlement: the sleeve became `Exited`, not `Demoted`, and kept its whole stake and unvested fees. Fix (commit
  "fix(hook): address the M10 code review after the freeze"): a `Retiring` sleeve faces the same demotion test as
  an `Active` one (spec §6.9 step 6, amended; §16.5 lists the change). Four smaller fixes in the same commit:
  `settle` and `register` revert before initialisation, staking fresh shares releases them from the same-block
  lock, `retire` / `withdrawStake` / `claimFees` touch the oracle first, and the constructor rejects configs that
  would brick the hook.
- Parameters and bot rules are unchanged. The scripted curators never retire, so the fix cannot change a run.
- Every published run (`dev`, `holdout`, `full`, the six `sweep-eta-*`, `fresh`) was re-made from that commit and
  compared with the committed files: `moves.csv`, `sleeves.csv`, `summary.json` and `checks.json` are
  byte-identical, and `epochs.csv` differs only in `gas_used`. `settle()` costs about 345 gas more per call, from
  the initialisation check and the extra oracle bookkeeping. The new gas figures and commit ids are committed with
  this entry.


## 2026-12-03 — study registration: every 30-day window since 2025 (written before any of these runs)

Written at 2026-12-02T19:07Z on top of commit 8ed070e, before any of the new tapes was replayed. It answers the limit
"one pool, one month" in the README: 35 days of data, both windows falling, three curators with two widths. The hook,
its parameters and the three curators stay frozen. The entry is dated by its author only; nothing outside this
repository timestamps it.

**Windows.** Dataset A starts at block 26,198,000. Counting back from there in steps of 216,000 blocks (about 30 days)
gives 20 complete windows, the oldest from block 21,878,000. The pool was initialised at block 21,688,545; the
incomplete first stretch is left out. All 20 windows are used and none may be dropped for its result. Dataset A,
dataset B and one new short window, blocks 26,452,001 to 26,544,000 (the latest finalized when this was written), are
shown beside the 20 and not counted with them. Same pool, same pipeline: fetched from one operator, every swap compared
with a second, checksums pinned in `data/datasets.toml`.

**Curators.** `three` is the frozen set. `five` adds two curators, whose rules are fixed here and were not tuned on
any window; their widths come from dataset A's `lp_behaviour.json`.

- *Cautious: very wide.* Steady's rule (hold while spot is inside the middle 60% of the range and idle value is under
  20% of the sleeve, otherwise re-place by inventory matching) with a width of 5,110 ticks, the 90th percentile of what
  real LPs added.
- *Adaptive: widens when prices jump.* At each poke it updates an exponential average of squared hourly tick moves
  (weight 1/24 on the new observation). Its width is six daily standard deviations, three on each side, kept between
  120 and 5,110 ticks, and it starts from the median real width (1,220). It re-places by inventory matching when Steady
  would, or when the target width differs from the current one by more than 30%.

**Runs per window.** One fresh vault per window and run, seed 2,000 USDC, as in every run above.

| Run | Curators | Learning rate | Demotion | What it is for |
|---|---|---|---|---|
| `three` | 3 | frozen | on | the frozen design |
| `three-flat` | 3 | 0 | on | what learning adds |
| `five` | 5 | frozen | on | more variety to choose from |
| `five-flat` | 5 | 0 | on | what learning adds there |
| `five-solo` | 5 | 0 | off | each curator's return over the whole window, demoted or not: what a depositor who picked it and stayed would have got |

**Questions, in this order.** Each answer is a count over the 20 windows with the mean and median difference.

1. Does the vault beat the average curator (a depositor who picks blind)? The average is over the curators' returns in
   `five-solo`: the first three for `three`, all five for `five`.
2. Does the vault beat the standalone full-range LP of §10.5?
3. Does learning add anything over fixed weights (`three` against `three-flat`, `five` against `five-flat`)?
4. How much did the worst curator lose in each window, and how much did the vault lose?

**Long run, secondary.** One vault over the joined tape, blocks 21,878,000 to 26,544,000, runs `three`, `three-flat`,
`five` and `five-flat`. Nothing is reset between windows.

**What may change a run after this entry.** (a) If the vault's liquidity exceeds 10% of the real pool's at any row, the
harness refuses the run; the seed is then halved for every run of that window until it passes, and the table says so.
(b) A bug in the harness or in a new curator that makes a run fail is fixed and logged here, and every window is made
again. (c) A window that fails validation or the cross-check is named and left out. Nothing else.

**Publishing.** Every window and both curator sets are published, whatever they show (spec §10.6 rule 3).

**Two pipeline changes made while fetching, before any of these tapes was replayed.** Neither touches datasets A and B.

- The fee in a Swap event includes the protocol fee, which was switched on during 2026, so a window can hold both 500
  and 625. The new datasets list both values in the registry and any other value fails.
- The `amount_signs` check demanded two non-zero amounts. One swap in the third window (block 22,391,210) moved 115 wei
  of ETH for 0 USDC because the output rounds to zero. The check now allows one zero side; equal signs or two zeros
  still fail. Without this, rule (c) would have dropped a whole window over one dust trade.

**One harness fix while running (rule (b)).** The windows ran first. The long run then failed: Solidity never frees
memory, and the few kB a step allocates add up to more than the profile's 512 MB over 1.5 million rows.
`ReplayHarness.runReplay` now resets the free-memory pointer after each row, since nothing a step allocates outlives it.
As the registration requires, every window was made again with the fixed harness: all 345 result files (23 windows, five
runs, three CSVs each) are byte-identical to the first pass, and so are `full` and `fresh`.

## 2026-12-03 — study results, published as they came out

Full tables: `docs/study.md`, `data/results/study.json`, README "Every 30-day window since February 2025". No window was
left out, no seed had to be lowered, and every run passed the checks of §10.5 (the long runs: weights, conservation and
the passive model, run by hand on their own results). Every swap of the 21 new tapes was compared with a second operator:
0 missing, 0 extra, 0 different in each. The `three` run on dataset A equals the published `full` run byte for byte,
`three-flat` equals `sweep-eta-0`, and `three` on dataset B equals `fresh`.

- Question 1, against the average curator: the vault won 19 of 20 windows with three curators (mean +7.70 points) and
  17 of 20 with five (+5.11). Leaving the deliberately reckless bot out, which was not a registered question, it won 11
  of 20 in both sets (+2.40 and +1.85).
- Question 2, against the standalone passive LP: 2 of 20 with three (mean −1.92 points) and 4 of 20 with five (−2.04).
- Question 3, learning against fixed weights: 12 and 13 of 20, by +0.05 and +0.04 points. At the frozen rate it barely
  matters. Firing against never firing (not a registered question, five curators): 15 of 20, mean +2.28.
- Question 4: the worst curator lost 19.70% per window on average and 56.70% at worst; the vault 1.23% and 27.74%.
- Long run, 2025-02-19 to 2026-12-02: vault −20.65% with three curators and −23.79% with five, standalone passive LP
  −16.42%, ETH −38.77%. Every curator was fired by 3 April 2025.
- Reading: the rules protect a depositor from bad managers, but the scripted managers had no skill to find, the vault
  pays to find that out (a new curator can cost it about 1.4% before it is fired, and the burned half-stake returns about
  0.5%), and learning is too slow to change that. No parameter was changed after these results.

## 2026-12-03 — follow-up registration: a stake that covers the damage (written before any of these runs)

Written at 2026-12-02T20:59Z. The study above suggested the change, on the same windows this follow-up uses, so it is a
test of an arithmetic argument and not out-of-sample evidence. Nothing is tuned: both settings follow from the numbers
below, and each is run once.

**The argument.** A curator is fired at a record of −10%. At its entry weight that costs the vault entry weight × 10%.
What the vault gets back is the burned half of the stake. In the frozen design the two do not match: with three curators
the entry weight is 0.25 / 1.75 = 14.29%, so the damage is 1.43% of the vault against a burn of 0.5%. Two constructor
settings can close the gap, and the hook's code does not change:

- `stake3`: `minStakeShares` is 3% of the seed shares instead of 1%, so half of it is 1.5%.
- `entry5`: `entryPriorWad` is 0.06 instead of 0.25, so the entry weight is 0.06 / 1.18 = 5.1% (4.6% with five curators)
  and the damage is about 0.5%, which the present 1% stake already covers.

**Prediction.** `stake3` returns about one point more per firing than the frozen design, so about +1.5 points per window
with three curators and +2 with five. `entry5` costs about as much as it gets back, so the vault should sit close to the
passive LP. If the vault still trails by much, the stake is not the main cause.

**Runs.** `three-stake3`, `three-entry5`, `five-stake3` and `five-entry5`: otherwise identical to `three` and `five`
(learning and demotion on), over the 20 windows, beside them datasets A and B and the late window, and the joined tape.

**Reported.** Against the standalone passive LP and against the frozen design: windows won, mean and median difference,
the long-run return, and for each setting what a curator risks. Both settings are published, whatever they show.

## 2026-12-03 — follow-up results, published as they came out

All 92 window runs and the 4 long runs passed the same checks, with the seeds of the frozen runs. The hook's code and the
frozen runs did not change; the harness edit that adds `STAKE_BPS` and `ENTRY_PRIOR_BPS` leaves `full` (dataset A) and
`five-solo` (dataset B) byte-identical at the default values.

| Run | Against the passive LP | Against the frozen design | Long run (passive LP −16.42%) |
|---|---|---|---|
| `three`, frozen | 2 of 20, mean −1.92 | | −20.65% |
| `three-stake3` | 6 of 20, mean −0.56 | 16 of 20, mean +1.35 | −18.44% |
| `three-entry5` | 7 of 20, mean −0.20 | 19 of 20, mean +1.72 | −16.95% |
| `five`, frozen | 4 of 20, mean −2.04 | | −23.79% |
| `five-stake3` | 10 of 20, mean −0.39 | 16 of 20, mean +1.64 | −20.42% |
| `five-entry5` | 10 of 20, mean −0.24, median −0.01 | 16 of 20, mean +1.80 | −17.98% |

- Against the prediction: +1.5 points per window was predicted for `three-stake3` and +1.35 came out; +2 for `five-stake3`
  and +1.64 came out. `entry5` sits within 0.25 points of the passive LP on average in both sets, as predicted.
- What a curator risks: in a 2,000 USDC vault with three curators, beating passive by 5% earns 1.39 USDC in the frozen
  design against 10 lost if fired (1 to 7), 1.39 against 30 with `stake3` (1 to 22), and 0.50 against 10 with `entry5`
  (1 to 20). The settings move the cost of bad managers from depositors to curators, and the 10% performance fee would
  have to rise to pay for it.
- Reading: the main cause of the frozen design's gap was the stake, as the arithmetic said. A smaller entry weight also
  brings the vault closer to passive simply because it holds more passive, and it would be slower to reward a good
  curator. Neither setting is in the live deployment, whose config is immutable.

## 2026-12-03 — registration: two more markets (written before any of these runs)

Written at 2026-12-03T11:29Z. Every run so far uses one pool, and the two settings of the follow-up above were chosen after seeing
the windows they were tested on. This is the same design on prices nobody has run it on.

**Markets.** A sample of 720 recent mainnet blocks listed the 22 busiest Uniswap v4 pools. These are the ones with the fee
(500) and tick spacing (10) of every other run and no hook, apart from ETH/USDC itself and ETH/USDT, whose price is the
same as ETH/USDC's:

- ETH/WBTC, `0x599326d9cd5e1ea0893305c87d5ec3199e7f05e94d72159f35dea381479a615e`, initialised in block 21,768,516;
- WBTC/USDC, `0x3ea74c37fbb79dfcd6d760870f0f4e00cf4c3960b3259d0d43f211c0547394c1`, initialised in block 21,790,843.

**Seen before writing this.** The number of swaps, the active liquidity and the price at one block, in samples from six of
the windows: between about 1,700 and 35,000 swaps a month, few and thin in the earliest windows. No return of any kind.

**Windows.** The 20 windows of the study, plus the blocks of the headline month (26,198,000 to 26,413,999): 21 per market.

**Runs, per window.** The frozen curators at their frozen widths (dataset A's), the frozen mandate and settings:

| Run | Curators | Difference from `full` |
|---|---|---|
| `three` | 3 | none |
| `three-entry5` | 3 | a new curator starts at 5.1% of the vault instead of 14.3% |
| `three-stake3` | 3 | a 3% stake instead of 1% |
| `five-solo` | 5 | no learning, no demotion: what a depositor who picked one curator and stayed would have got |

**Questions, in this order,** each per market and over both, against the standalone full-range LP of §10.5: windows won,
mean, median and worst difference.

1. Does `three-entry5` hold up outside the windows that suggested it?
2. Does `three-stake3`?
3. Protection: how many curator-windows (the first three curators of `five-solo`, and again without the reckless one) end
   more than 10 and more than 5 points behind, against how many windows of the vault (`three` and `three-entry5`)?
4. The frozen design itself, `three`.

**Predictions.** `three-entry5` within 0.5 points of passive on average and never more than 3 behind; `three` behind by less
than the 1.92 points of the ETH/USDC study, because these prices moved less and the gap there grew with the size of the
move (found after the fact); no window of the vault more than 10 points behind. A mean below −1 point or a window below −5
for `three-entry5` counts against the setting.

**Seeds.** 20,000 USDC and 0.2 WBTC. They are larger than the 2,000 USDC of the other runs because WBTC has 8 decimals and
the checks compare to one part in a million. Rule (a) of the study applies: if the vault exceeds 10% of the real pool's
liquidity at any row, the seed is halved for every run of that window, here at most four times; a window that still fails
is named and left out. Rules (b) and (c) apply unchanged, and so does publishing: every window, whatever it shows. These
windows are reported beside the 20 of the study and never added to its counts.

**Amendment, 2026-12-03T11:48Z, before any market run had finished and before any return was seen.** The first attempt replayed 12 ETH/WBTC
windows and every one stopped inside the harness, during `three`. Two causes, and what was changed:

- WBTC has 8 decimals. A vault of 0.2 WBTC is 20 million units, and the harness's own check that a deposit leaves the share price
  unchanged to one part in 100 million fails on the rounding of a few units. Instead of loosening a check that every published run
  passed, the two markets' tapes now count WBTC with 18 decimals: the square root of every price is multiplied (ETH/WBTC) or
  divided (WBTC/USDC) by 10^5 and the liquidity multiplied by 10^5. Every price ratio is what it was, the other token is
  untouched, and only the tick grid sits a fraction of a tick away. The seed can then be the 2,000 dollars' worth of every other
  run, so it is: 0.02 WBTC and 2,000 USDC. The harness is unchanged (one new option, four curators, belongs to the starter kit and
  is not used here; `full` was made again with it and is byte-identical).
- Both pools were thin at times, and one window has a swap after which the pool held no liquidity at all. The vault cannot be small
  next to an empty pool, so such a window is left out and named under rule (a) without replaying it. Rule (a) otherwise applies as
  registered: halve the seed at most four times, then leave the window out and name it.

What I knew when writing this: for the 14 ETH/WBTC windows fetched by then, the number of swaps, the liquidity (minimum, first
percentile, median) and the lowest, highest, first and last price. Some windows hold price spikes of tens of percent made by single
swaps in a thin moment. They are part of the pool's history and stay in, unless rule (a) removes the window.

**A second pipeline fix, before any WBTC/USDC window with this problem was replayed.** Most WBTC/USDC windows failed our own
`tick_consistent` check. When a falling price ends a swap exactly on a tick, a v4 pool stores that tick's price and the tick below
it, which is a distance of exactly 1; the check allowed 1.0 and floating point made it 1.00000001. It now allows a millionth more, and
a test holds one such swap. Datasets A and B, the study's windows and their checksums are untouched: no row changes, only which
downloads pass.

## 2026-12-03 — two more markets, results as they came out

Full tables: `docs/markets.md`, `data/results/markets.json`, README "Two more markets". 36 of the 42 windows ran, four runs each, and
every run passed the checks of §10.5. Six are left out under rule (a), all in 2025: windows 1 to 3 of ETH/WBTC, and windows 1, 3 and
4 of WBTC/USDC. Every seed that had to be lowered is in the window's row.

- Question 1, `three-entry5`: 0.12 points behind the passive LP on average over both markets (0.13 and 0.10), median 0.15, worst
  0.76, ahead in 13 of 36. Predicted: within 0.5 on average, never more than 3. Nothing that would have counted against it happened.
- Question 2, `three-stake3`: 0.31 behind on average, worst 2.11, ahead in 11 of 36.
- Question 3, protection: one of the three curators held for a month ended more than 10 points behind in 13 of 108 cases (4 of 72
  without the reckless one); the vault in none of 36, with either setting.
- Question 4, the frozen design: 0.70 points behind on average, worst 3.32, ahead in 9 of 36. Predicted: less than the 1.92 of
  ETH/USDC.
- Reading: the cheaper start generalises to two markets nobody had run. It still does not beat doing nothing more often than not, and
  it was never going to: it makes trying managers cheap. No parameter was changed after these results, and the live vault keeps its own.

## 2026-12-03 — which score names the truly best manager (not registered in public first)

Full page: `docs/skill.md`, `data/results/skill.json`. The scores and the referee were defined in a note at 18:30 IST, before the first
number, but that note was not pushed, so this is weaker evidence than the runs above. The 56 months and the `five-solo` runs are the
registered ones.

- `src/PodiumSkill.sol` ran inside every replay as run `five-skill`. The run had to reproduce the `five-solo` files byte for byte, which is
  the check that the contract changes nothing. All 56 did.
- The contract names the truly best of five in 44 of 56 months: 18 of 20, 15 of 18 and 11 of 18. The live record: 21. Fee income: 6. Random
  would be 11, always the widest range 31 (and that costs less on average when wrong, 0.34 points against 0.47).
- Tried afterwards and reported in the page: nine other variants. The 30-minute interval was picked from them.
- No parameter of the hook changed. The contract is a separate, read-only deployment.

