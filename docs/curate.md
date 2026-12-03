# Run your own curator

The live vault on Unichain Sepolia has curator slots open (the [Vault tab](https://vedanshshuklaa.github.io/Podium/) says how
many). You can take one in about fifteen minutes, with test tokens that cost nothing: by hand in the app, or with a contract
that follows your own rule. The contract path was run from the deposit to getting the stake back on a fork of the live chain on
2026-12-03.

## What you get, and what you risk

- **You control one thing: the price range of your slice.** You cannot withdraw the money, swap it, or touch another slice.
- **Five rules, checked by the hook on every move.** On the tick grid (1), at least 60 ticks wide (2), centred within 1,000
  ticks of the average price (3), moved at most 1,500 ticks per epoch (4), and one cooldown apart (5): an hour in production,
  30 seconds on the demo vault. Break one and the call reverts with `MandateViolation(rule)`. Nothing else happens.
- **Every epoch the hook compares your slice with the passive one** and adds the difference to your record.
- **Paid for new highs only.** 10% of every new high of your record, in new vault shares. Each epoch a quarter of what is still
  locked becomes yours to claim.
- **Fired at −10%.** Half your stake and the fees still locked are burned for the depositors. The other half is yours three
  settlements later. The smallest stake is 1% of the shares the vault started with.

None of our five scripts beat a plain passive position on average over 20 months of real prices ([`study.md`](study.md)). That is the
job: if you know something they don't, the hook will notice.

## By hand

1. **Vault tab:** connect a wallet with a little Unichain Sepolia ETH, mint the test tokens with the link under the button,
   and deposit. You get POD, the vault's share.
2. **Curate tab:** pick a range, pick a stake, **Register**. Your slice gets its first money at the next settlement.

## With a contract

```bash
git clone --recurse-submodules https://github.com/VedanshShuklaa/Podium && cd Podium
```

**1. Write the rule.** [`examples/MyCurator.sol`](../examples/MyCurator.sol) is a whole curator in 70 lines. Change `WIDTH`
and `poke()`. Useful things to read: `lens.spot()` (price and tick now), `hook.twapTick()` (the average the rules use),
`hook.getSleeve(sleeve)` (your range, record and last move), `lens.holdings(sleeve)`, `lens.sleeveNav(sleeve)` and
`lens.idleValue(sleeve)`. `_replace()` picks the allowed range of your width that puts the most of your tokens to work:
moving never swaps, so after a big price move some tokens wait on the side.

**2. Try it on a real month,** through the real hook, beside our three scripts. No network and no key, about half a minute:

```
$ python3 scripts/podium.py try
Replaying 47,255 real swaps through the hook with your curator as the fourth (under a minute)
30 days, price −22.2%

                           return  vs passive  moves  refused   in the end
Passive (full range)       −10.9%           ·      ·        ·   holds 60.2% of the vault
Steady                     −15.7%       −5.6%     23        0   holds 13.1% of the vault
Set and forget             −15.1%       −4.9%      0        0   holds 13.3% of the vault
Reckless                   −14.1%      −11.6%    198       21   fired on 05 Nov
Yours                      −14.9%       −4.6%      6        0   holds 13.4% of the vault

The vault with all of them in it: −13.6%. A curator's return stops when it is fired.
```

That is the template as it is. `--dataset mainnet-ethusdc500-26414001-26452000` runs a second, five-day stretch that is in the
repository; `make study-fetch` downloads twenty more months. One month proves little: try several before you believe a rule.

**3. Launch it.** Buy POD in the app first, with the same wallet: shares can't move in the block they were bought in, so the
deposit can't be part of the script. Use a throwaway key that holds test ETH only:

```bash
forge script script/LaunchCurator.s.sol --rpc-url https://sepolia.unichain.org --private-key $KEY --broadcast --slow
```

It deploys your contract, hands it the smallest stake, registers it and prints `BOT=0x…`.

**4. Wake it up.** Anyone may call `poke()`; run it on a timer. Always give a gas limit: a swap that lands between the estimate
and your transaction can make the hook write one more oracle checkpoint, and a bare estimate then runs out of gas.

```bash
while true; do cast send $BOT 'poke()' --gas-limit 3000000 --rpc-url https://sepolia.unichain.org --private-key $KEY; sleep 60; done
```

**5. Watch it.** Your slice is on the leaderboard under its address. `python3 scripts/podium.py explain` tells the latest
settlement in words: what your slice earned, its record, and whether money moved to you.

**6. Leave with your stake.** `retire()` now, `leave()` three settlements later. The slot is then free for the next person.

```bash
cast send $BOT 'retire()' --gas-limit 1000000 --rpc-url https://sepolia.unichain.org --private-key $KEY
cast send $BOT 'leave()'  --gas-limit 1000000 --rpc-url https://sepolia.unichain.org --private-key $KEY
```

## From your own code

A curator is any address. The whole interface, from [`src/PodiumHook.sol`](../src/PodiumHook.sol):

| Call | What it does |
|---|---|
| `register(int24 lower, int24 upper, uint256 stakeShares)` | takes a free slot and locks the stake; returns the sleeve number |
| `setRange(uint8 id, int24 lower, int24 upper)` | moves the range, or reverts with the rule it breaks |
| `claimFees(uint8 id)` | pays out vested fees in POD |
| `retire(uint8 id)` | leaves at the next settlement |
| `withdrawStake(uint8 id)` | returns the stake and fees after the delay, and frees the slot |

`SleeveSettled(epoch, sleeve, nav, growthWad, excessWad, scoreWad, recordWad, weightWad)` is your report card, once per epoch.
Addresses are in [`DEPLOYMENTS.md`](../DEPLOYMENTS.md).
