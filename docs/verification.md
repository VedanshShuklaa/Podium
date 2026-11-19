# Verification

Command outputs pasted as produced on 2026-11-19T20:37Z at commit `a25c9b3` (before this file was committed). A claim without output is not a result (spec §11).

## forge test

```
Ran 8 tests for test/unit/Mandate.t.sol:MandateTest
Suite result: ok. 8 passed; 0 failed; 0 skipped; finished in 840.21µs (349.91µs CPU time)
Ran 1 test for test/replay/ReplayFull.t.sol:ReplayFullTest
Suite result: ok. 0 passed; 0 failed; 1 skipped; finished in 8.39ms (73.71µs CPU time)
Ran 6 tests for test/unit/SettleLogic.t.sol:SettleLogicTest
Suite result: ok. 6 passed; 0 failed; 0 skipped; finished in 7.18ms (6.64ms CPU time)
Ran 3 tests for test/hook/Lens.t.sol:LensTest
Suite result: ok. 3 passed; 0 failed; 0 skipped; finished in 32.94ms (17.58ms CPU time)
Ran 1 test for test/replay/TapeReader.t.sol:TapeReaderTest
Suite result: ok. 1 passed; 0 failed; 0 skipped; finished in 49.77ms (49.42ms CPU time)
Ran 6 tests for test/hook/Bots.t.sol:BotsTest
Suite result: ok. 6 passed; 0 failed; 0 skipped; finished in 74.76ms (40.68ms CPU time)
Ran 8 tests for test/unit/SleeveMath.t.sol:SleeveMathTest
Suite result: ok. 8 passed; 0 failed; 0 skipped; finished in 124.34ms (179.67ms CPU time)
Ran 4 tests for test/hook/Deploy.t.sol:DeployTest
Suite result: ok. 4 passed; 0 failed; 0 skipped; finished in 137.26ms (5.73ms CPU time)
Ran 6 tests for test/hook/Economics.t.sol:EconomicsTest
Suite result: ok. 6 passed; 0 failed; 0 skipped; finished in 159.18ms (147.03ms CPU time)
Ran 11 tests for test/hook/Settle.t.sol:SettleTest
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 221.49ms (293.51ms CPU time)
Ran 10 tests for test/hook/Curator.t.sol:CuratorTest
Suite result: ok. 10 passed; 0 failed; 0 skipped; finished in 231.22ms (227.33ms CPU time)
Ran 6 tests for test/unit/TwapOracle.t.sol:TwapOracleTest
Suite result: ok. 6 passed; 0 failed; 0 skipped; finished in 230.82ms (230.92ms CPU time)
Ran 1 test for test/replay/FeeGrowth.t.sol:FeeGrowthTest
Suite result: ok. 1 passed; 0 failed; 0 skipped; finished in 822.69ms (820.04ms CPU time)
Ran 1 test for test/replay/ReplaySample.t.sol:ReplaySampleTest
Suite result: ok. 1 passed; 0 failed; 0 skipped; finished in 1.64s (1.64s CPU time)
Ran 19 tests for test/hook/Vault.t.sol:VaultTest
Suite result: ok. 19 passed; 0 failed; 0 skipped; finished in 1.65s (2.61s CPU time)
Ran 5 tests for test/unit/WeightMath.t.sol:WeightMathTest
Suite result: ok. 5 passed; 0 failed; 0 skipped; finished in 2.07s (4.11s CPU time)
Ran 2 tests for test/hook/Hardening.t.sol:HardeningTest
Suite result: ok. 2 passed; 0 failed; 0 skipped; finished in 11.53s (11.58s CPU time)
Ran 8 tests for test/invariant/PodiumInvariants.t.sol:PodiumInvariants
Suite result: ok. 8 passed; 0 failed; 0 skipped; finished in 29.08s (83.57s CPU time)
Ran 18 test suites in 29.08s (48.08s CPU time): 105 tests passed, 0 failed, 1 skipped (106 total tests)
```

## Hook size

```
| Contract                        | Runtime Size (B) | Initcode Size (B) | Runtime Margin (B) | Initcode Margin (B) |
| PodiumHook                      | 23,735           | 26,705            | 841                | 22,447              |
| PodiumLens                      | 9,425            | 9,964             | 15,151             | 39,188              |
| SettleLogic                     | 6,676            | 6,728             | 17,900             | 42,424              |
| SleeveOps                       | 6,816            | 6,868             | 17,760             | 42,284              |
15 |     PodiumHook public immutable hook;
16 |     PodiumLens public immutable lens;
  --> src/libraries/SettleLogic.sol:77:28
  --> src/libraries/SettleLogic.sol:95:34
 --> src/libraries/SleeveOps.sol:6:9
20 |     PodiumHook public immutable hook;
  --> src/libraries/SleeveOps.sol:31:18
  --> src/libraries/SleeveOps.sol:37:46
  --> src/libraries/SleeveOps.sol:38:46
  --> src/libraries/SleeveOps.sol:39:50
  --> src/libraries/SleeveOps.sol:39:58
  --> src/libraries/SleeveOps.sol:39:90
  --> src/libraries/SleeveOps.sol:39:98
  --> src/libraries/SleeveOps.sol:48:20
  --> src/libraries/SleeveOps.sol:49:20
  --> src/libraries/SleeveOps.sol:58:24
  --> src/libraries/SleeveOps.sol:59:24
   --> src/libraries/SleeveOps.sol:125:61
   --> src/libraries/SleeveOps.sol:126:18
   --> src/libraries/SleeveOps.sol:127:18
```

## Pipeline unit tests

```
Ran 16 tests in 1.234s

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
```

## Full-tape fee-growth check

```
[PASS] test_feeGrowthMatchesClosedForm() (gas: 6279419569)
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
✓ built in 313ms
```
