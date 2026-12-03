# Which manager was really the best?

Fee income is what dashboards show. Over 56 real months it put our deliberately reckless script first every single time, and it ordered
the five scripts almost backwards. Podium's own score, the record against the passive slice, is what depositors should care about, but it
still rewards a manager whose range happened to lean toward the token that rose.

[`src/PodiumSkill.sol`](../src/PodiumSkill.sol) takes the price risk out, on-chain, with no outside price and no guess about who is a bot.
It is read-only: the hook doesn't know it exists, and nobody is paid or fired by it. It is live at
[`0x06456D80126F8b5bc38df461eD56540729a7c43F`](https://unichain-sepolia.blockscout.com/address/0x06456D80126F8b5bc38df461eD56540729a7c43F?tab=contract)
and the app shows it as the **Skill** column.

## What it measures

Anyone may call `mark()` once per interval. Between two marks, a slice's score moves by

    (change in its token0 × price now  +  change in its token1)  ÷  its value at the last mark

with everything per vault share, so deposits and withdrawals change nothing. That means:

- **Fees count in full.** They are tokens the slice didn't have before.
- **Losses to arbitrage count in full.** A slice that sold its ETH too cheap now holds less, at the price now, than the ETH was worth.
- **Holding the token that went up counts for nothing.** The amount didn't change.

An interval that contains a settlement is left out, because a settlement moves tokens between slices. A mark is refused while the pool's
price is more than `maxDeviationTicks` from its average, as a settlement is. A new manager in a slot starts at zero.

## Does it name the truly best manager?

**The referee.** The five curators of the `five-solo` runs (equal fixed weights, nobody fired) are measured over each month with the price
risk taken out by an outside price: the ETH or BTC each one holds is hedged every minute at Binance's 1-minute closes (ETHUSDT, BTCUSDT,
ETHBTC). What is left is what it earned in fees minus what arbitrageurs took. None of the scores below sees that price.

**The test.** All 56 months that were replayed: 20 of ETH/USDC, 18 of ETH/WBTC, 18 of WBTC/USDC. `PodiumSkill` itself ran inside every
replay, beside the hook, and the other files of each run had to come out byte-identical to the run without it. For each score: in how many
months its first curator was the truly best one, and in brackets how many points its pick was worse than the best, on average.

<!-- scores:start -->
| Names the truly best of five curators (what its pick gives up, points) | All, 56 months | ETH/USDC, 20 months | ETH/WBTC, 18 months | WBTC/USDC, 18 months | Order of all five, 1 is right and −1 is backwards |
|---|---|---|---|---|---|
| Fee income, what dashboards show | 6 of 56 (13.61) | 1 of 20 (23.20) | 3 of 18 (8.39) | 2 of 18 (8.17) | −0.73 |
| Podium's live score, the record against passive | 21 of 56 (0.61) | 5 of 20 (0.81) | 10 of 18 (0.11) | 6 of 18 (0.88) | 0.43 |
| The same without price exposure, once per settlement | 31 of 56 (1.20) | 11 of 20 (1.78) | 13 of 18 (0.28) | 7 of 18 (1.48) | 0.50 |
| **`PodiumSkill`, the contract, every 30 minutes** | 44 of 56 (0.47) | 18 of 20 (0.47) | 15 of 18 (0.57) | 11 of 18 (0.38) | 0.72 |
| A curator picked at random | 11.2 of 56 (3.54) | 4 of 20 (5.79) | 3.6 of 18 (2.35) | 3.6 of 18 (2.24) | · |
| Always the widest range | 31 of 56 (0.34) | 13 of 20 (0.22) | 12 of 18 (0.40) | 6 of 18 (0.42) | · |
<!-- scores:end -->

The truly best curator was Cautious (the widest range) in 31 months, Set and forget in 13, Reckless in 6 and Adaptive in 6.

## What this doesn't show

- **30 minutes was chosen after looking at these months.** The scores were defined in writing before the first number, but that note was
  not pushed, and the length of the interval was picked from the second table below. The nearby choices do about as well: 10 to 30 minutes
  name the best in 42 to 46 of 56. One minute does much worse, and so does once per settlement (first table). Read the 44 as the result of
  the version we shipped, on months it was chosen from, not as a forecast.
- **When it misses, it usually misses toward Reckless:** 6 of its 12 misses, and they cost up to 9.2 points. That is why always picking
  the widest range gives up less on average (0.34 points against 0.47), though it names the best in 31 months only.
- **It rates the month that just ended.** Nothing here tests whether it predicts the next one.
- **Our scripts had little skill to find.** By the referee, the best of the five lost money in 41 of the 56 months.
- **The pool's own price can be pushed.** A mark far from the average is refused, so pushing buys little, and a score that pays nobody
  gives nobody a reason to push. Paying on it would need a harder price source first ([`mainnet.md`](mainnet.md)).

<!-- variants:start -->
| Variant | Names the best of 56 (cost) |
|---|---|
| each swap at the pool's price right after it | 21 of 56 (5.46) |
| each swap at the pool's price 1 min later | 27 of 56 (2.71) |
| each swap at the pool's price 5 min later | 48 of 56 (0.16) |
| each swap at the pool's price 10 min later | 49 of 56 (0.08) |
| each swap at the pool's price 30 min later | 41 of 56 (0.45) |
| hedged at the pool's price every 1 min | 13 of 56 (7.19) |
| hedged at the pool's price every 5 min | 35 of 56 (1.09) |
| hedged at the pool's price every 10 min | 42 of 56 (0.43) |
| hedged at the pool's price every 30 min | 46 of 56 (0.33) |
<!-- variants:end -->

The first group marks each swap at the pool's price some minutes later. It did better (48 and 49 of 56 at 5 and 10 minutes), but it has to
see every swap, which means new code in the hook, and the hook is frozen. The second group hedges at the pool's price every few minutes,
the idea the contract uses, worked out offline. The contract's own 44 is the count from inside the replays.

## On the demo vault

Epochs last two minutes there, so the keeper calls `mark()` every 40 seconds instead of every half hour. A mark costs about 470,000 gas.
The pool is quiet, so the column stays near zero for a while. That is what it should say.

## Do it again

```bash
make study-fetch markets-fetch          # the tapes (about three hours of downloads)
python3 -m pipeline.skill run           # the contract inside every replay, about 10 minutes on three cores
python3 -m pipeline.skill prices        # Binance 1-minute closes, the referee (about 110 MB, kept out of git)
python3 -m pipeline.skill table         # fills this page and data/results/skill.json
forge test --match-contract Skill       # seven tests of the contract
```
