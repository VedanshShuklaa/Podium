# Planted bugs

**45 of 45 caught.** 2026-12-03. Each row is one small bug, planted on its own in a copy of the repository, with the whole suite run against it (`python3 test/mutation/run.py`). The last column is the first test that failed.

The first run, on 2026-12-03, caught 38 of 46. Seven of the eight misses were real gaps in the tests, and each got one: four in `test/hook/Gaps.t.sol`, and one each in `TwapOracle.t.sol`, `SettleLogic.t.sol` and `Mandate.t.sol`. The eighth bug could not change anything and was dropped (see the comment in `run.py`). None of the eight was a bug in the contracts, which did not change.

| File | Planted bug | Result | First failing test |
|---|---|---|---|
| `PodiumHook.sol` | anyone may initialise the pool | caught | `test_nobodyElseCanInitialiseThePool` |
| `PodiumHook.sol` | outsiders may add liquidity | caught | `test_outsideLiquidityReverts` |
| `PodiumHook.sol` | donations are allowed | caught | `test_donationsRevert` |
| `PodiumHook.sol` | a swap does not update the oracle's tick | caught | `test_bigLossIsCountedInFullAndDemotesAtOnce` |
| `PodiumHook.sol` | a deposit's liquidity rounds down, in the depositor's favour | caught | `test_aDepositBuysLiquidityRoundedUpToTheUnit` |
| `PodiumHook.sol` | a deposit's idle top-up rounds down | caught | `test_aDepositTopsUpIdleRoundedUpToTheUnit` |
| `PodiumHook.sol` | a deposit ignores the buyer's maximum | caught | `test_slippageGuards` |
| `PodiumHook.sol` | a withdrawal reads the supply after burning | caught | `testFuzz_roundTripNeverProfits` |
| `PodiumHook.sol` | a withdrawal ignores the seller's minimum | caught | `test_slippageGuards` |
| `PodiumHook.sol` | deposited shares may leave in the same block | caught | `test_stakingFreshSharesKeepsTheEarlierBalanceFree` |
| `PodiumHook.sol` | settle() works before the epoch is over | caught | `test_settleBeforeEpochEndReverts` |
| `PodiumHook.sol` | settle() ignores a spot price far from the average | caught | `test_settleRevertsOnPriceDeviation` |
| `PodiumHook.sol` | setRange ignores the mandate | caught | `test_recklessOutOfMandateMovesAreRefused` |
| `PodiumHook.sol` | setRange does not record the time, so the cooldown never bites | caught | `test_checkRangeAgreesWithTheHook` |
| `PodiumHook.sol` | a curator may register without a stake | caught | `test_registerRejectsLowStakeAndBadRanges` |
| `PodiumHook.sol` | anyone may act for a curator | caught | `test_onlyTheCuratorMovesTheirSleeve` |
| `PodiumHook.sol` | a stake can be withdrawn before the delay | caught | `test_demotionBurnsUnvestedFees` |
| `PodiumHook.sol` | fees can be claimed twice | caught | `test_feesVestAQuarterPerEpochAndCanBeClaimed` |
| `PodiumHook.sol` | a token that pays short is accepted | caught | `test_feeOnTransferTokenIsRejected` |
| `PodiumHook.sol` | an expired request still runs | caught | `test_deadlineAndRecipientChecks` |
| `PodiumHook.sol` | a fired curator's unvested fees stay | caught | `test_demotionBurnsUnvestedFees` |
| `SettleLogic.sol` | the score is not clamped | caught | `test_downsideCountsInFullInRecordOnly` |
| `SettleLogic.sol` | a large loss is clamped in the record | caught | `test_downsideCountsInFullInRecordOnly` |
| `SettleLogic.sol` | the high-water mark never moves, so the same gain is paid again | caught | `test_feeOnlyAboveTheHighWaterMark` |
| `SettleLogic.sol` | fees vest twice as fast | caught | `test_demotionBurnsUnvestedFees` |
| `SettleLogic.sol` | firing burns no stake | caught | `test_bigLossIsCountedInFullAndDemotesAtOnce` |
| `SettleLogic.sol` | retiring dodges the firing test | caught | `test_retiringBeforeABigLossStillDemotes` |
| `SettleLogic.sol` | a record of exactly the threshold is not fired | caught | `test_aRecordOfExactlyTheThresholdIsDemoted` |
| `SettleLogic.sol` | money moves even inside the 0.5% band | caught | `test_smallWeightChangesMoveNothing` |
| `WeightMath.sol` | no curator cap | caught | `test_matchesReferenceVectors` |
| `WeightMath.sol` | no passive floor | caught | `test_capAndFloorHold` |
| `WeightMath.sol` | learning at half the rate | caught | `test_matchesReferenceVectors` |
| `Mandate.sol` | the narrowest allowed range is refused | caught | `test_code2MinimumWidth` |
| `Mandate.sol` | a range exactly at the allowed distance is refused | caught | `test_code3DistanceFromMarket` |
| `Mandate.sol` | a shift of exactly the limit is refused | caught | `test_rangesExactlyAtTheLimitsPass` |
| `Mandate.sol` | a move exactly at the end of the cooldown is refused | caught | `test_code5Cooldown` |
| `SleeveMath.sol` | liquidity is sized by the larger balance | caught | `testFuzz_maxLiquidityIsTight` |
| `SleeveMath.sol` | token0 is valued at the square root of the price | caught | `test_value1PricesToken0AtTheGivenPrice` |
| `SleeveOps.sol` | collected token0 fees are not credited to the sleeve | caught | `test_aDepositBuysLiquidityRoundedUpToTheUnit` |
| `SleeveOps.sol` | sleeves are valued at the spot price instead of the average | caught | `test_settlementValuesToken0AtTheAverageNotAtSpot` |
| `SleeveOps.sol` | rounding dust disappears in a reallocation | caught | `invariant_I12_oracle` |
| `SleeveOps.sol` | the per-epoch shift limit is never reset | caught | `test_theShiftLimitStartsAgainFromTheNewCentreEachEpoch` |
| `TwapOracle.sol` | the oracle's checkpoints rotate half as often | caught | `test_checkpointsRotateEveryHalfWindow` |
| `TwapOracle.sol` | the average tick rounds toward zero | caught | `test_floorsNegativeAverages` |
| `TwapOracle.sol` | the oracle answers before it has enough history | caught | `test_notReadyBeforeHalfWindow` |
