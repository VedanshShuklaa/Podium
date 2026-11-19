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
