# Verification

A claim without output is not a result (spec §11).

## Re-run on 2026-12-03

Outputs pasted as produced on 2026-12-03T01:42Z, from the working tree committed right after `b488ef1`. The hook and its
libraries have not changed since `a5f3076` (`git diff a5f3076 -- src` shows two more demo bots and nothing else). The first
record, from 23 November, is kept below.

### forge test

```
Ran 9 tests for test/unit/Mandate.t.sol:MandateTest
Suite result: ok. 9 passed; 0 failed; 0 skipped; finished in 3.81ms (775.97µs CPU time)
Ran 1 test for test/replay/ReplayFull.t.sol:ReplayFullTest
Suite result: ok. 0 passed; 0 failed; 1 skipped; finished in 7.34ms (1.05ms CPU time)
Ran 7 tests for test/unit/SettleLogic.t.sol:SettleLogicTest
Suite result: ok. 7 passed; 0 failed; 0 skipped; finished in 6.56ms (6.09ms CPU time)
Ran 1 test for test/replay/TapeReader.t.sol:TapeReaderTest
Suite result: ok. 1 passed; 0 failed; 0 skipped; finished in 35.12ms (33.11ms CPU time)
Ran 8 tests for test/unit/SleeveMath.t.sol:SleeveMathTest
Suite result: ok. 8 passed; 0 failed; 0 skipped; finished in 80.79ms (123.37ms CPU time)
Ran 4 tests for test/hook/Deploy.t.sol:DeployTest
Suite result: ok. 4 passed; 0 failed; 0 skipped; finished in 101.25ms (3.14ms CPU time)
Ran 3 tests for test/hook/Lens.t.sol:LensTest
Suite result: ok. 3 passed; 0 failed; 0 skipped; finished in 163.31ms (9.24ms CPU time)
Ran 6 tests for test/hook/Bots.t.sol:BotsTest
Suite result: ok. 6 passed; 0 failed; 0 skipped; finished in 175.50ms (45.97ms CPU time)
Ran 11 tests for test/hook/Curator.t.sol:CuratorTest
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 209.48ms (27.56ms CPU time)
Ran 4 tests for test/hook/Gaps.t.sol:GapsTest
Suite result: ok. 4 passed; 0 failed; 0 skipped; finished in 214.58ms (24.94ms CPU time)
Ran 2 tests for test/hook/Hardening.t.sol:HardeningTest
Suite result: ok. 2 passed; 0 failed; 0 skipped; finished in 219.13ms (89.30ms CPU time)
Ran 9 tests for test/hook/Economics.t.sol:EconomicsTest
Suite result: ok. 9 passed; 0 failed; 0 skipped; finished in 241.08ms (160.52ms CPU time)
Ran 11 tests for test/hook/Settle.t.sol:SettleTest
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 273.71ms (313.46ms CPU time)
Ran 7 tests for test/hook/StudyBots.t.sol:StudyBotsTest
Suite result: ok. 7 passed; 0 failed; 0 skipped; finished in 478.96ms (645.51ms CPU time)
Ran 1 test for test/replay/FeeGrowth.t.sol:FeeGrowthTest
Suite result: ok. 1 passed; 0 failed; 0 skipped; finished in 858.23ms (849.34ms CPU time)
Ran 1 test for test/replay/ReplaySample.t.sol:ReplaySampleTest
Suite result: ok. 1 passed; 0 failed; 0 skipped; finished in 1.10s (1.09s CPU time)
Ran 5 tests for test/unit/WeightMath.t.sol:WeightMathTest
Suite result: ok. 5 passed; 0 failed; 0 skipped; finished in 2.03s (4.01s CPU time)
Ran 21 tests for test/hook/Vault.t.sol:VaultTest
Suite result: ok. 21 passed; 0 failed; 0 skipped; finished in 12.84s (3.10s CPU time)
Ran 7 tests for test/unit/TwapOracle.t.sol:TwapOracleTest
Suite result: ok. 7 passed; 0 failed; 0 skipped; finished in 12.93s (12.93s CPU time)
Ran 8 tests for test/invariant/PodiumInvariants.t.sol:PodiumInvariants
Suite result: ok. 8 passed; 0 failed; 0 skipped; finished in 29.54s (83.81s CPU time)
Ran 20 test suites in 29.55s (61.51s CPU time): 125 tests passed, 0 failed, 1 skipped (126 total tests)
```

### Deep invariant run

`FOUNDRY_PROFILE=deep forge test --match-path 'test/invariant/*'` (512 runs at depth 300), started 2026-12-02T23:22Z with forge
1.5.0-stable. It was run again because `afterInvariant` changed: every run now ends with a settlement.

```
Ran 8 tests for test/invariant/PodiumInvariants.t.sol:PodiumInvariants
[PASS] invariant_I12_oracle() (runs: 512, calls: 153600, reverts: 0)
[PASS] invariant_I1_backing() (runs: 512, calls: 153600, reverts: 0)
[PASS] invariant_I2_mirror() (runs: 512, calls: 153600, reverts: 0)
[PASS] invariant_I3_shares() (runs: 512, calls: 153600, reverts: 0)
[PASS] invariant_I4_exit() (runs: 512, calls: 153600, reverts: 0)
[PASS] invariant_I7_weights() (runs: 512, calls: 153600, reverts: 0)
[PASS] invariant_I8_passive() (runs: 512, calls: 153600, reverts: 0)
[PASS] invariant_noRecordedViolation() (runs: 512, calls: 153600, reverts: 0)
Suite result: ok. 8 passed; 0 failed; 0 skipped; finished in 555.42s (1767.92s CPU time)
```

### Hook size

```
| Contract                        | Runtime Size (B) | Initcode Size (B) | Runtime Margin (B) | Initcode Margin (B) |
| PodiumHook                      | 23,957           | 27,088            | 619                | 22,064              |
| PodiumLens                      | 9,425            | 9,964             | 15,151             | 39,188              |
| SettleLogic                     | 6,710            | 6,762             | 17,866             | 42,390              |
| SleeveOps                       | 6,816            | 6,868             | 17,760             | 42,284              |
15 |     PodiumHook public immutable hook;
16 |     PodiumLens public immutable lens;
20 |     PodiumHook public immutable hook;
```

### Pipeline unit tests

```
Ran 41 tests in 1.397s

OK
```

### Tape validation (offline) and derived files

```
swaps.csv sha256 a9a8a605a2876206584d296c9b092bd81cc172e8a57ee9ef48f9eccb0d1a30d6 OK
liquidity_events.csv sha256 db86c8a9f7b3bbf56d0bd4f18a799fa6551a6d61a04a13c3e4aca4c0c3d09bd5 OK
blocks.csv sha256 4a792740d3fad9dd04617a273b70cd76288a846f63842fd5e4e47164998edfb9 OK
rows: swaps 47256, liquidity events 697, blocks 181; fee values [625]
  sorted_unique: True
  timestamps_monotone: True
  amount_signs: True
  tick_consistent: True
  single_fee_value: True
VALID
derived files written to data/derived/mainnet-ethusdc500-26198000-26414000
git diff --exit-code data/derived -> 0
```

### Independent checks of the canonical runs

```
[dev]
tick_math: {"rows": 47256, "inconsistent": 0, "ok": true}
weights: {"epochs": 115, "max_abs_error_wad": 3, "score_record_recurrence_errors": 0, "ok": true}
conservation: {"settlements": 115, "max_abs_unit_difference": 4, "ok": true}
passive_model: {"epochs_compared": 114, "max_relative_error": 1.2496116334066216e-07, "ok": true}
standalone_passive_lp: {"initial_value_token1_raw": "2030626446", "final_value_token1_raw": "1973753739", "return": -0.0280074688833241, "ok": true}
MUST checks: PASS
[holdout]
tick_math: {"rows": 47256, "inconsistent": 0, "ok": true}
weights: {"epochs": 63, "max_abs_error_wad": 2, "score_record_recurrence_errors": 0, "ok": true}
conservation: {"settlements": 63, "max_abs_unit_difference": 4, "ok": true}
passive_model: {"epochs_compared": 62, "max_relative_error": 1.3973104003859194e-07, "ok": true}
standalone_passive_lp: {"initial_value_token1_raw": "1986664321", "final_value_token1_raw": "1826161340", "return": -0.08079018649673529, "ok": true}
MUST checks: PASS
[full]
tick_math: {"rows": 47256, "inconsistent": 0, "ok": true}
weights: {"epochs": 179, "max_abs_error_wad": 3, "score_record_recurrence_errors": 0, "ok": true}
conservation: {"settlements": 179, "max_abs_unit_difference": 4, "ok": true}
passive_model: {"epochs_compared": 178, "max_relative_error": 1.3161664562969754e-07, "ok": true}
standalone_passive_lp: {"initial_value_token1_raw": "2030626446", "final_value_token1_raw": "1795654514", "return": -0.1157140115371077, "ok": true}
MUST checks: PASS
```

### Local end-to-end check on anvil

```
{'blocks': 419, 'rows': 499, 'settlements': 1, 'settle_retries': 0, 'moves': 2, 'refusals': 1}
  PASS  at least one settlement
  PASS  weights sum to one
  PASS  at least one refused move
  PASS  a second depositor deposited
  PASS  and withdrew in full
check-local: PASS
```

### The live deployment

`python3 scripts/podium.py verify`

```
Contracts: comparing 11 with this repository's build
  all equal, metadata included
Settlements: reading the last 200 from the chain
  259 settlements, epochs 0 to 258 (all of them), last on 03 Dec 2026 01:42 UTC
  weights: at most 3 units in the 18th decimal from the 60-digit model
  504 score and record updates, 2 firings and 93 fees, all recomputed
PASS: the live vault is this code, and it did what the rules say
```

### Planted bugs

`make mutation`: 45 of 45 caught. See [`test/mutation/results.md`](../test/mutation/results.md), which also says what the first run missed.

### Frontend build

```
✓ built in 594ms
```

## Re-run on 2026-12-03, evening, with the skill scoreboard

From the working tree that adds `src/PodiumSkill.sol`, its tests and the starter kit (15:10Z to 15:30Z). The hook and its libraries are
still as they were at `a5f3076`. The `forge test` and pipeline lines were run again later that evening, with the three tests of
`SelfTrade.t.sol` that reproduce the known hole ([`SECURITY.md`](../SECURITY.md)).

```
$ forge test
Ran 7 tests for test/hook/Skill.t.sol:SkillTest
Ran 3 tests for test/hook/SelfTrade.t.sol:SelfTradeTest
Ran 23 test suites in 28.32s (47.99s CPU time): 137 tests passed, 0 failed, 1 skipped (138 total tests)
$ python3 -m unittest discover -s pipeline/tests -t .
Ran 46 tests in 1.420s
OK
$ make validate | tail -1
VALID
$ for r in dev holdout full; do make reference RUN=$r; done
MUST checks: PASS
MUST checks: PASS
MUST checks: PASS
$ python3 scripts/check-local.py
check-local: PASS
$ python3 -m pipeline.skill run --jobs 3 | tail -1
every month replayed, and the scoreboard changed nothing
$ make verify-live
Contracts: comparing 12 with this repository's build
  all equal, metadata included
Settlements: reading the last 200 from the chain
  357 settlements, epochs 253 to 609 (--all checks every one), last on 03 Dec 2026 15:21 UTC
  weights: at most 1 units in the 18th decimal from the 60-digit model
  356 score and record updates, 0 firings and 0 fees, all recomputed
PASS: the live vault is this code, and it did what the rules say
```

| PodiumHook                      | 23,957           | 27,088            | 619                | 22,064              |
| PodiumLens                      | 9,425            | 9,964             | 15,151             | 39,188              |
| PodiumSkill                     | 3,048            | 3,986             | 21,528             | 45,166              |

## First record, 2026-11-23

Command outputs pasted as produced on 2026-11-23T16:11Z at commit `a5f3076` (before this file was committed). A claim without output is not a result (spec §11).

## forge test

```
Ran 8 tests for test/unit/Mandate.t.sol:MandateTest
Suite result: ok. 8 passed; 0 failed; 0 skipped; finished in 813.14µs (335.59µs CPU time)
Ran 1 test for test/replay/ReplayFull.t.sol:ReplayFullTest
Suite result: ok. 0 passed; 0 failed; 1 skipped; finished in 3.68ms (66.66µs CPU time)
Ran 6 tests for test/unit/SettleLogic.t.sol:SettleLogicTest
Suite result: ok. 6 passed; 0 failed; 0 skipped; finished in 4.05ms (3.49ms CPU time)
Ran 1 test for test/replay/TapeReader.t.sol:TapeReaderTest
Suite result: ok. 1 passed; 0 failed; 0 skipped; finished in 28.53ms (28.14ms CPU time)
Ran 4 tests for test/hook/Deploy.t.sol:DeployTest
Suite result: ok. 4 passed; 0 failed; 0 skipped; finished in 61.65ms (3.27ms CPU time)
Ran 8 tests for test/unit/SleeveMath.t.sol:SleeveMathTest
Suite result: ok. 8 passed; 0 failed; 0 skipped; finished in 95.47ms (149.46ms CPU time)
Ran 3 tests for test/hook/Lens.t.sol:LensTest
Suite result: ok. 3 passed; 0 failed; 0 skipped; finished in 146.29ms (8.65ms CPU time)
Ran 11 tests for test/hook/Curator.t.sol:CuratorTest
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 175.81ms (12.43ms CPU time)
Ran 6 tests for test/hook/Bots.t.sol:BotsTest
Suite result: ok. 6 passed; 0 failed; 0 skipped; finished in 178.26ms (46.63ms CPU time)
Ran 2 tests for test/hook/Hardening.t.sol:HardeningTest
Suite result: ok. 2 passed; 0 failed; 0 skipped; finished in 184.33ms (66.70ms CPU time)
Ran 11 tests for test/hook/Settle.t.sol:SettleTest
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 238.30ms (262.37ms CPU time)
Ran 1 test for test/replay/FeeGrowth.t.sol:FeeGrowthTest
Suite result: ok. 1 passed; 0 failed; 0 skipped; finished in 880.52ms (876.70ms CPU time)
Ran 1 test for test/replay/ReplaySample.t.sol:ReplaySampleTest
Suite result: ok. 1 passed; 0 failed; 0 skipped; finished in 1.64s (1.64s CPU time)
Ran 5 tests for test/unit/WeightMath.t.sol:WeightMathTest
Suite result: ok. 5 passed; 0 failed; 0 skipped; finished in 2.33s (2.43s CPU time)
Ran 21 tests for test/hook/Vault.t.sol:VaultTest
Suite result: ok. 21 passed; 0 failed; 0 skipped; finished in 6.58s (3.32s CPU time)
Ran 6 tests for test/unit/TwapOracle.t.sol:TwapOracleTest
Suite result: ok. 6 passed; 0 failed; 0 skipped; finished in 6.67s (6.67s CPU time)
Ran 9 tests for test/hook/Economics.t.sol:EconomicsTest
Suite result: ok. 9 passed; 0 failed; 0 skipped; finished in 7.57s (163.39ms CPU time)
Ran 8 tests for test/invariant/PodiumInvariants.t.sol:PodiumInvariants
Suite result: ok. 8 passed; 0 failed; 0 skipped; finished in 23.08s (72.67s CPU time)
Ran 18 test suites in 23.08s (49.87s CPU time): 111 tests passed, 0 failed, 1 skipped (112 total tests)
```

## Deep invariant run (pre-submission)

`FOUNDRY_PROFILE=deep forge test --match-path 'test/invariant/*'` (512 runs at depth 300), run on 2026-11-25 at
commit `050ed9d` with forge 1.5.0-stable. Contracts are unchanged since `a5f3076`; `050ed9d` touched this file only.

```
Ran 8 tests for test/invariant/PodiumInvariants.t.sol:PodiumInvariants
[PASS] invariant_I12_oracle() (runs: 512, calls: 153600, reverts: 0)
[PASS] invariant_I1_backing() (runs: 512, calls: 153600, reverts: 0)
[PASS] invariant_I2_mirror() (runs: 512, calls: 153600, reverts: 0)
[PASS] invariant_I3_shares() (runs: 512, calls: 153600, reverts: 0)
[PASS] invariant_I4_exit() (runs: 512, calls: 153600, reverts: 0)
[PASS] invariant_I7_weights() (runs: 512, calls: 153600, reverts: 0)
[PASS] invariant_I8_passive() (runs: 512, calls: 153600, reverts: 0)
[PASS] invariant_noRecordedViolation() (runs: 512, calls: 153600, reverts: 0)
Suite result: ok. 8 passed; 0 failed; 0 skipped; finished in 551.29s (1673.23s CPU time)
```

## Hook size

```
| Contract                        | Runtime Size (B) | Initcode Size (B) | Runtime Margin (B) | Initcode Margin (B) |
| PodiumHook                      | 23,957           | 27,088            | 619                | 22,064              |
| PodiumLens                      | 9,425            | 9,964             | 15,151             | 39,188              |
| SettleLogic                     | 6,710            | 6,762             | 17,866             | 42,390              |
| SleeveOps                       | 6,816            | 6,868             | 17,760             | 42,284              |
```

## Pipeline unit tests

```
Ran 17 tests in 1.352s
OK
```

## Tape validation (offline)

```
swaps.csv sha256 a9a8a605a2876206584d296c9b092bd81cc172e8a57ee9ef48f9eccb0d1a30d6 OK
liquidity_events.csv sha256 db86c8a9f7b3bbf56d0bd4f18a799fa6551a6d61a04a13c3e4aca4c0c3d09bd5 OK
blocks.csv sha256 4a792740d3fad9dd04617a273b70cd76288a846f63842fd5e4e47164998edfb9 OK
rows: swaps 47256, liquidity events 697, blocks 181; fee values [625]
  sorted_unique: True
  timestamps_monotone: True
  amount_signs: True
  tick_consistent: True
  single_fee_value: True
VALID
```

## Derived files reproduce

```
derived files written to data/derived/mainnet-ethusdc500-26198000-26414000
git diff --exit-code data/derived -> 0
```

## Independent checks of the canonical runs

```
[dev]
tick_math: {"rows": 47256, "inconsistent": 0, "ok": true}
weights: {"epochs": 115, "max_abs_error_wad": 3, "score_record_recurrence_errors": 0, "ok": true}
conservation: {"settlements": 115, "max_abs_unit_difference": 4, "ok": true}
passive_model: {"epochs_compared": 114, "max_relative_error": 1.2496116334066216e-07, "ok": true}
standalone_passive_lp: {"initial_value_token1_raw": "2030626446", "final_value_token1_raw": "1973753739", "return": -0.0280074688833241, "ok": true}
MUST checks: PASS
[holdout]
tick_math: {"rows": 47256, "inconsistent": 0, "ok": true}
weights: {"epochs": 63, "max_abs_error_wad": 2, "score_record_recurrence_errors": 0, "ok": true}
conservation: {"settlements": 63, "max_abs_unit_difference": 4, "ok": true}
passive_model: {"epochs_compared": 62, "max_relative_error": 1.3973104003859194e-07, "ok": true}
standalone_passive_lp: {"initial_value_token1_raw": "1986664321", "final_value_token1_raw": "1826161340", "return": -0.08079018649673529, "ok": true}
MUST checks: PASS
[full]
tick_math: {"rows": 47256, "inconsistent": 0, "ok": true}
weights: {"epochs": 179, "max_abs_error_wad": 3, "score_record_recurrence_errors": 0, "ok": true}
conservation: {"settlements": 179, "max_abs_unit_difference": 4, "ok": true}
passive_model: {"epochs_compared": 178, "max_relative_error": 1.3161664562969754e-07, "ok": true}
standalone_passive_lp: {"initial_value_token1_raw": "2030626446", "final_value_token1_raw": "1795654514", "return": -0.1157140115371077, "ok": true}
MUST checks: PASS
[fresh]
tick_math: {"rows": 9429, "inconsistent": 0, "ok": true}
weights: {"epochs": 31, "max_abs_error_wad": 3, "score_record_recurrence_errors": 0, "ok": true}
conservation: {"settlements": 31, "max_abs_unit_difference": 4, "ok": true}
passive_model: {"epochs_compared": 30, "max_relative_error": 2.2271923191468345e-08, "ok": true}
standalone_passive_lp: {"initial_value_token1_raw": "1989549654", "final_value_token1_raw": "1959413859", "return": -0.015147043422320134, "ok": true}
MUST checks: PASS
```

## Full-tape fee-growth check

```
[PASS] test_feeGrowthMatchesClosedForm() (gas: 5911981547)
```

## Local end-to-end check on anvil

```
{'blocks': 419, 'rows': 499, 'settlements': 1, 'settle_retries': 0, 'moves': 2, 'refusals': 1}
  PASS  at least one settlement
  PASS  weights sum to one
  PASS  at least one refused move
  PASS  a second depositor deposited
  PASS  and withdrew in full
check-local: PASS
```

## Frontend build

```
✓ built in 460ms
```

