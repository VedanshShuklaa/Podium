# Security notes

Podium is **unaudited hackathon code**. Do not put real money into it. The live deployment holds test tokens that anyone can
mint. This page says who can do what, what stops them, which test shows it, and what a static analyser says about the code.
Report a problem by opening an issue on the repository.

There is no admin, no pause and no upgrade, because each of them would be a way to block exits. The other side of that choice
is that a bug cannot be patched in place: a fix is a new deployment that people choose to move to.

## Who can do what

| Actor | Can | Cannot |
|---|---|---|
| Depositor | Deposit and withdraw in kind at any time | Withdraw shares in the block they were bought, or take more than their share |
| Curator | Move one sleeve's range inside the mandate, claim vested fees, retire, take the stake back after the delay | Move coins out, swap, touch another sleeve, or change the number of shares |
| Anyone | Trade in the pool, call `settle()` when an epoch is over, call `mark()` on the skill scoreboard, register with a stake | Add liquidity or donate to the pool, or settle while the spot price is far from the average |
| Deployer | Nothing after the deployment. Initialises the pool once | Change a parameter, pause, upgrade, or touch deposits |

## Threats

| Threat | What stops it | Shown by |
|---|---|---|
| A curator walks off with the money | It cannot withdraw, swap or touch another sleeve. Its only power is a range move, which puts the position into the sleeve's own idle balance and back. **A curator who also trades can still take from its own slice:** see the first item under *What is still open* | `test_curatorCallsReachNothingElse`, invariants I8 to I11 |
| A curator parks its money where it loses | Five rules checked in the hook, then demotion at a record of −10% | `test_setRangeRevertsWithEachReasonCode`, `test_bigLossIsCountedInFullAndDemotesAtOnce` |
| Retiring just before a loss | A retiring sleeve faces the same demotion test | `test_retiringBeforeABigLossStillDemotes` |
| Buying a score with a donation | Donations revert, and only the hook may add liquidity | `test_donationsRevert`, `test_outsideLiquidityReverts` |
| Pushing the price before `settle()` | Quantities are valued at spot but token0 is priced at the TWAP, and settlement is refused beyond 150 ticks | `test_pushingThePriceBeforeSettleCostsMoreThanTheFee`, `test_settleRevertsOnPriceDeviation` |
| Sandwiching a deposit inside one block | Deposits take no price, round up, and the shares cannot leave in the same block | `test_depositedSharesCannotLeaveInTheSameBlock`, `testFuzz_roundTripNeverProfits` |
| Freezing somebody by sending them dust | Only freshly bought shares are locked, never the earlier balance | `test_dustDepositToVictimDoesNotFreezeTheirEarlierShares` |
| First-depositor share inflation | Dead shares, and the books never read a token balance | `test_seedMintsDeadSharesAndBacksThePassiveRange`, `test_giftedTokensAndClaimsChangeNothing` |
| Reentrancy from a token | All eight functions that change state are `nonReentrant` (plain share transfers call nobody), and the callback runs only when the hook asked for it | `test_hostileTokenCannotReenter`, `test_strangerCannotCallUnlockCallback` |
| A token that takes a fee on transfer | The PoolManager must receive the exact amount | `test_feeOnTransferTokenIsRejected` |
| Pushing the price before `mark()` (the skill scoreboard) | A mark is refused while spot is more than 150 ticks from the average, like a settlement, and the scoreboard pays nobody | `test_tooEarlyAndFarFromTheAverageAreRefused` |
| A curator blocking exits | A withdrawal takes a slice of every sleeve without asking anyone | `test_unfundableRangeLeavesCapitalIdleAndExitsStillWork`, invariant I4 |

The tests themselves are tested: `make mutation` plants one small bug at a time in a copy of the contracts and runs the whole
suite against it. The first run caught 38 of 46. Seven misses were gaps in the tests and got one new test each; the eighth bug
could not change anything and was dropped. All 45 are caught now: [`test/mutation/results.md`](test/mutation/results.md).

## What is still open

- **A curator who also trades can take from its own slice.** We found this ourselves on 3 December, in a last check, and the
  hook is frozen, so it isn't fixed. A range move never swaps, but it places the slice's tokens beside the *spot* price, and
  `setRange` doesn't compare that price with the average. Only `settle()` does. So a curator can push the price (9% in the test;
  rule 3 lets a range sit up to 1,000 ticks from the average), move its range beside it and let the price come back. The slice
  buys dear or sells cheap, the trader keeps the difference, and it takes one transaction. The pool has no other liquidity.
  [`SelfTrade.t.sol`](test/hook/SelfTrade.t.sol) reproduces it with the live settings: one move takes about 1% of the vault, an epoch
  of four moves about 4%, and then the curator is fired and loses half of its 1% stake. Three curators together took about 12% in
  four hours. The fix is known: refuse a move while spot is too far from the average, as `settle()` does. In a scratch copy with
  `settle()`'s 150 ticks the moves above were refused, the hook stayed 367 bytes under the size limit, and a push of 1.2% still took
  about 0.4% of the vault per epoch. A real vault needs a tighter limit than that and the smaller starting weight that the study tested
  ([`docs/mainnet.md`](docs/mainnet.md)).
- **A curator can cost more than its stake returns.** With the frozen settings a new curator starts with about 14% of the
  vault and can fall 10% behind before it is demoted, which costs about 1.4%. Half of its 1% stake gives back 0.5%. The study in
  the README tests two settings that close that gap.
- **The oracle is the pool itself.** The TWAP covers 30 minutes (20 seconds in the demo). Holding the price off the market for
  that long costs whoever tries it the arbitrage losses, but a thin pool makes it cheaper. A production deployment should use a
  longer window or a second price source.
- **Curator slots are first come, first served**, and a stake is a fixed number of shares, so it shrinks relative to a growing vault.
- **Idle money.** The hook never swaps, so a sleeve can hold tokens it cannot place, and a fired curator's tokens arrive in kind.
- **Settlement needs a caller.** If nobody calls `settle()`, scoring waits. Deposits and withdrawals keep working.

## Static analysis (Slither)

Run on 2026-12-03 with `slither . --filter-paths "lib/|src/demo"`: 61 findings of high, medium or low severity. Three of them are in
`PodiumSkill` (two `calls-loop`, one `timestamp`). Each type, and why it stands:

| Finding | Count | Answer |
|---|---|---|
| `arbitrary-send-erc20` (high) | 1 | `PodiumHook._pay` pulls from `payer`. `deposit()` is the only function that fills it in, always with `msg.sender`, and the data can only come back through the hook's own unlock |
| `weak-prng` (high) | 1 | Not randomness. `delta % d` in `TwapOracle.twapTick` rounds a negative average toward minus infinity, as v3's library does |
| `incorrect-equality` | 2 | Intended: the same-block rule compares block numbers, and `elapsed == 0` guards a division |
| `reentrancy-no-eth` | 3 | The external calls are to the PoolManager, which runs no hook callback for the hook's own calls, inside functions reached only through `nonReentrant` entry points |
| `uninitialized-local` | 21 | Memory structs and counters that start at zero on purpose |
| `unused-return` | 6 | `getSlot0` returns four values and one or two are needed |
| `missing-zero-check` | 1 | `initializer_` at zero would mean a pool nobody can initialise, with no funds in it. The deploy script sets it |
| `calls-loop` | 16 | Loops over at most six sleeves, and read-only lens calls |
| `reentrancy-benign`, `reentrancy-events` | 4 | Same calls to the PoolManager as above |
| `timestamp` | 6 | Epochs, cooldowns and the TWAP are measured in minutes and hours. A few seconds of drift do not matter |
