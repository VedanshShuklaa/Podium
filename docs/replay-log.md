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
