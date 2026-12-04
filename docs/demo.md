# Live demo runbook

How to get the app into a state worth recording: the vault on Unichain Sepolia moving on its own, a wallet that can
deposit and register a curator, and a rehearsal setup that spends nothing on the live chain. The shot list itself is
[`video-shots.md`](video-shots.md).

## What is live

The deployment in [`DEPLOYMENTS.md`](../DEPLOYMENTS.md) (compressed config: 120 s epochs, 20 s TWAP window, 30 s move
cooldown). The keeper has already played the whole tape through it once (2026-11-27/28), so the leaderboard carries
real history: Steady and Reckless were demoted and half their stakes burned, and Set and forget is still racing
passive. Slots 1–3 are taken by the scripted curators, whose contracts have no way to leave. **Two curator slots are
open (sleeves 4 and 5).** A curator you register yourself can free its slot: **Retire**, wait three settlements (about
six minutes with the keeper running), then **Withdraw stake**. Free the slot after each take, or rehearse the curator
flow on a fork (below).

## 1. A wallet for the recording (once)

Use a browser wallet such as MetaMask with an account that is **not** the deployer key in `.env`. The keeper signs
with that key and tracks its own nonces, so a transaction sent from the same account in the wallet would collide
with it.

1. Open the app and press **Connect**, then **Switch network**. The app asks the wallet to add Unichain Sepolia
   (chain id 1301) if it does not know it.
2. Fund the account with a little Unichain Sepolia ETH. Gas costs about 0.0015 gwei, so 0.002 ETH covers hundreds of
   transactions. Either use a faucet (docs.unichain.org/docs/tools/faucets) or send some from the deployer:

   ```bash
   set -a; source .env; set +a
   cast send <your address> --value 0.002ether --private-key $DEPLOYER_PRIVATE_KEY --rpc-url https://sepolia.unichain.org
   ```

3. Test tokens come from the app itself: the **Mint 1 mWETH and 3,000 mUSDC** link under the deposit card. They
   are open-mint demo tokens and worth nothing.

## 2. Start the app

```bash
cd frontend && pnpm install && pnpm dev        # http://localhost:5173
```

Reads go to the public endpoint `https://sepolia.unichain.org`. If it rate-limits during a take, point the app at
another Unichain Sepolia endpoint: `VITE_RPC_URL=<url> pnpm dev`. The wallet sends transactions through its own RPC
either way.

## 3. Start the keeper about five minutes before recording

Without the keeper the chain sits still: no swaps, no settlements, and the activity feed shows only old entries. With
it the price moves (the real tape at 120× speed), the countdown runs to a settlement every two minutes, and capital
moves on screen.

```bash
set -a; source .env; set +a
python3 scripts/keeper-live.py --loop        # leave it running; Ctrl+C to stop, run again to resume
```

`--loop` plays the tape backwards after its end and forwards again after that, so the price never jumps. The first
pass finished at about $1,851; the backward lap climbs back towards $2,355 over six hours. It costs the deployer about
0.0004 ETH an hour; the deployer had 0.0054 ETH on 2026-11-30. Progress is in the terminal; append
`| tee -a cache/keeper-live.log` to keep a log.

To keep the vault moving between takes, or for visitors, run the cheap mode in the background instead: `make keeper-start`
(about 0.00008 ETH an hour, the tape at 12× speed, still a settlement every two minutes), `make keeper-log` and
`make keeper-stop`. It needs Linux with systemd, and a reboot stops it. Stop it before a take and start the fast one above:
two keepers would use the same nonces.

After a settlement on camera, `python3 scripts/podium.py explain` says in words who beat passive, where capital moved and who
was paid or fired.

The keeper settles each epoch within a few seconds of it ending, so the **Settle epoch N** button on the vault page
rarely shows while it runs. To film a settlement by hand, stop the keeper (Ctrl+C), wait for the countdown to reach
zero, press the button, then start the keeper again.

## 4. Rehearse on a fork (spends nothing)

Everything the video does (mint, deposit, settle, register, move a range, ask the hook about a bad range, the
withdraw quote) was run on 2026-11-30 against a local fork of the live deployment. To rehearse the same way:

```bash
anvil --fork-url https://sepolia.unichain.org --port 8545 --block-time 1
cd frontend && VITE_RPC_URL=http://127.0.0.1:8545 pnpm dev --port 5174
```

In the wallet, add a network with RPC `http://127.0.0.1:8545` and chain id 1301 (the fork keeps the live chain id),
and fund your account on the fork with 1 ETH:

```bash
cast rpc anvil_setBalance <your address> 0xDE0B6B3A7640000 --rpc-url http://127.0.0.1:8545
```

To make the fork move as well, run the keeper against it with its own progress file:

```bash
cp cache/keeper-live-state.json /tmp/fork-state.json
python3 scripts/keeper-live.py --loop --rpc http://127.0.0.1:8545 --state /tmp/fork-state.json
```

The first reads on a fresh fork take 10–20 s while anvil fetches state; after that it is quick.

## Things to know on camera

- Deposits take both tokens in the vault's current mix: type the mWETH amount and the mUSDC amount fills itself.
- Shares from a deposit cannot leave the address in the same block. Wait one block (about a second) before a
  withdraw.
- A new sleeve shows as **You** on the leaderboard at 0% weight and "Out of range" (its range holds no liquidity
  yet) until the next settlement, which gives it a starting share (about 15% on the demo deployment). After that its
  weight follows its record against passive.
- The checklist on the Curate page refuses a bad range before anything is sent. **Ask the hook anyway** puts the same
  call to the contract as a free simulation (nothing is signed or sent) and shows the hook's own refusal, for
  example "Range refused: centred too far from the market price."
- The Replay tab needs no chain at all: it plays the committed files in `frontend/public/data/`, one per 30-day window.
  It opens on the headline run; the months at the top play any other window.
