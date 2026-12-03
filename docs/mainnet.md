# From the testnet to real money

Podium is unaudited hackathon code on a test network. This page says what stands between it and a vault with real money, what
that would cost to run, and what real prices already say about the settings. Nothing here is a promise or a date.

## What has to happen first

| Step | Why | Where it stands |
|---|---|---|
| **1. An audit** | There is no admin, no pause and no upgrade, so a bug cannot be patched in place. The audit comes before the money | Not started. The scope is 985 lines of code: the hook and its six libraries. Ready for it: [`SECURITY.md`](../SECURITY.md), 12 invariants, an independent model of the weights, 45 of 45 planted bugs caught |
| **2. A price check on moves** | `setRange` doesn't compare the spot price with the average, so a curator who also trades can take about 1% of the vault with one move and 4% in an epoch ([`SECURITY.md`](../SECURITY.md), reproduced in `SelfTrade.t.sol`) | Not built. Three lines, tried in a scratch copy |
| **3. Kinder settings** | With the live values a new curator starts with 14% of the vault and can cost about 1.4% before it is fired, while the burned half of its stake gives back 0.5% | Constructor values, no new code. Starting a curator at 5% was tested on real prices in three markets ([`markets.md`](markets.md)) |
| **4. A harder price source** | The scores use the pool's own 30-minute average. In a thin pool that can be pushed | Not built. Either a longer window, or a second pool's average that `settle()` must agree with |
| **5. A cap on the first vault** | Nothing in the hook limits how much can be deposited | Not built. A maximum set at deployment would bound the first months' risk |
| **6. Real curators** | Three scripts are not a market | None yet. There is a starter kit ([`curate.md`](curate.md)), and slots are open on the live testnet vault |

Steps 2, 4 and 5 are small changes to a hook that is deliberately frozen. They mean a new deployment, with every replay run again.

## What it costs to run

`settle()` is the only recurring cost, and nobody in particular has to pay it: anyone may call it. If nobody does, scoring
waits, and deposits and exits keep working. A settlement every four hours is 2,190 a year, at 421,473 gas each (the median of
the headline replay, four sleeves):

| Where | Gas price | One settlement | A year |
|---|---|---|---|
| Unichain, 3 December 2026, 11:44 UTC | 0.0015 gwei | $0.001 | **$2** |
| Ethereum, median of the replayed month | 0.065 gwei | $0.05 | $99 |
| Ethereum, 90th percentile of that month | 0.343 gwei | $0.24 | $527 |
| Ethereum, 3 December 2026, 11:44 UTC | 3.33 gwei | $2.34 | $5,127 |

ETH at $1,667, the last price on our tapes (2 December). The Unichain line leaves out the fee for posting data to Ethereum, which
is small because `settle()` sends four bytes.

So the first vault belongs on Unichain, where running it costs about as much as a coffee a year whatever its size. On Ethereum, a
year at the busiest price above would be 5.1% of a $100,000 vault and 0.05% of a $10 million one.

## What a curator can earn and lose

A worked example, with the live settings and a $1,000,000 vault:

- A new curator gets 14.3% of the vault, $143,000, and stakes 1%, $10,000.
- If it beats the passive slice by 5% in a month, it earns 10% of that on its slice: **$715**, in new shares that vest.
- If it falls 10% behind, half its stake is burned: **$5,000**. That is 7 times what it could earn.

Starting curators at 5% of the vault protects depositors better, but it makes the same curator risk about 20 times what it can
earn. So the fee would have to rise, or the stake fall as a record grows. That is the open design question, and the numbers to
answer it are in the replays.

## What will not change

Depositors can leave in kind at any time, and no curator can stop them. Curators can move one range inside five rules and
nothing else. Nobody can change the rules of a vault that people have already put money into: better rules mean a new vault that
people choose to move to.

## Which pool first

On real prices the vault stayed closer to doing nothing in the two WBTC pools than in ETH/USDC: 0.1 points behind on average against
0.2 with the 5% start, and 3.3 points behind at worst against 8.5 with the live settings ([`markets.md`](markets.md)). The gap grows
with the size of the price move, so a calmer pair is the kinder place to start. What our tapes cannot say is which of those pairs has
a pool worth having on Unichain.

## Order of work

1. Price check on moves, settings, second price source and deposit cap, with tests and every replay made again.
2. The audit, and its fixes.
3. One capped vault on Unichain with two or three invited curators, starting at 5% each.
4. Three months of public records before anyone raises the cap, which again means a new vault.
