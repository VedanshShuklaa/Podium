# Deployments

## Unichain Sepolia (chain id 1301)

Deployed on 2026-11-27 from commit `ab9c4c4` with Foundry 1.5.0, using the commands below and the **compressed demo**
config (§6.13: 120 s epochs, 20 s TWAP window, 30 s move cooldown). This deployment is a time-compressed demo, not a
replay at the tape's real timestamps. Deployer: `0x0cdF60D07589f9b989dbD4c5F1D1F961Bb7c572d`. Total cost: about
0.000011 ETH.

Seed parameters: `SQRT_PRICE=3844473380358301063055715` (the first price on dataset A's tape) and
`SEED_SHARES=20608326466518` (full-range liquidity worth 2,000 mUSDC at that price), as in the local demo.

| Contract | Address | Transaction |
|---|---|---|
| mWETH (DemoToken, 18 decimals, currency0) | `0x784330C80C375BA36E526DCb1Ee879DeB4877c74` | `0x483a131e4cad516e351596f91890d6a52e16a7c588f24ff4e252fa8e59e4770c` |
| mUSDC (DemoToken, 6 decimals, currency1) | `0xCf33518D0928D80f658FBFfd1e491f8eea69e294` | `0xf3edadfa36b617093235516bc041db17d7055755a40b3a87019f3c0c4ead49e0` |
| PoolManager (Uniswap's) | `0x00B036B58a818B1BC34d502D3fE730Db729e62AC` | not deployed by Podium |
| SettleLogic (linked library) | `0xe3FAe015960d78A9C5f3cc925a5932990Cf9E346` | `0xd695c60bd3d27a56162798f6abdb4c790555aa2aa8b614318c9e54fb2211875d` |
| SleeveOps (linked library) | `0x86a4B26D8731C36AaCb519F8e0ACAE775273A532` | `0xe155b5c9a63898fc96c4cdd631ecabfb615659f18a7430fa4c5dc6cb49f0cb1c` |
| PodiumHook | `0x639d3D988c89c2854544cc9707897A7154201860` | `0x4dd4875dfbfa864e5939d13f4fabb8953aacac8016ee7935a717dd865bb85333` |
| InitSeedHelper | `0x402bD8c5168bD06e1a40334f4F39A53b449Ae1f9` | `0xfbdea3df4ac640fb3c751cdb1cc30a3e098d28a0664ba0b51a2a61f8c7b7b737` |
| PodiumLens | `0x142A1Ce557B9A13cdf6704e24A03956536f5eD19` | `0xc49a7691c526cb761a9abcc99876351cf60e8930ffc471127d4fc04251589f98` |
| PodiumSkill (2026-12-03, read-only, `interval` 15 s) | `0x06456D80126F8b5bc38df461eD56540729a7c43F` | `0x80ac7c4d603036df36332e509868faabda4d8da14eeb28199387facb22d558f0` |
| SteadyBot | `0xFb026c30efBACFfd61411164608767B1dE70Da7c` | `0x21d097a7e534ec8112f32fc5b116babb1f7d3b7831a3148b4eecd1ee949f9c9b` |
| DrifterBot | `0x9aF11bb3c5445b4f20b9472CA35Cfcad7ece483D` | `0xa982bcfb83d9948ac7f26d4b4f22574a7e6dc67b2fc4fcd6719e8e09dd2484cb` |
| RecklessBot | `0x75c26E6B8F8AD516E3dd0b3Ab3f2B8dC3443E42c` | `0x978c6e75daca57fb0235e2afd6f199d31b6e29ffb821df08d39f8911d6304980` |
| ReplayRouter | `0x65E09b7C66b72BE7E2bE0fF2745228F195313D09` | `0xc3c518f43135c93e426bd95e8a28d6f20a3e3de813dd5069ad3a136d0bd886d7` |

Other transactions:

| Step | Transaction |
|---|---|
| mint mWETH to the deployer | `0xc8b6a65fd790feaf92d43af3d21ab3ac8a8c7a921d7908c776c73e639916af2f` |
| mint mUSDC to the deployer | `0x0458d325d6075ca9380bde6c9c413fdeef0773b35a8d9efc8f8c912b4d6bf809` |
| approve mWETH to the helper | `0xa2588faa268d54fd9a917872c27626c6855722c759f8df1fde5bcc55d23fe883` |
| approve mUSDC to the helper | `0x27170dbecef566addcf18aaec444a9fefb1b10c4e80712cafb166e4eb4fec958` |
| `initAndSeed`: pool initialised, passive sleeve seeded | `0x5b9f3e8d60089c793151d3b96d93d584ab89a29ac87537ba21d9907621b980d6` |
| approve mWETH to the hook | `0x4093f40ffc3e7a3b8f5b831897adcce27501c76e7f8ec483c6d58a6dbd1456bc` |
| approve mUSDC to the hook | `0xd04506dc5c8edc5dc03dd3330353dba10cf5c4df1bfc298ab38ef68ef662c815` |
| `deposit` of 3 × the stake (206083264665 shares each) for the bots | `0xabfe68b6702cef0c618948ca192737da24c25bd2de621f8815982a1978dd97d6` |

Checked on-chain after deployment: `poolManager()` and `currency0()` return the addresses above, `totalSupply()` is
`21226576260513` (seed plus 3 × stake), and `getConfig()` starts with `epochLength = 120` and `twapWindow = 20`.

### Verified source

All 12 contracts Podium deployed (every row above except the PoolManager) are verified on [Sourcify](https://repo.sourcify.dev/1301/0x639d3D988c89c2854544cc9707897A7154201860)
and on [Blockscout](https://unichain-sepolia.blockscout.com/address/0x639d3D988c89c2854544cc9707897A7154201860?tab=contract)
(2026-12-03). `python3 scripts/podium.py verify` compares their runtime code with this repository's build.

### Keeper

`scripts/keeper-live.py` runs the time-compressed replay against this deployment: tape time runs 120 times faster
than wall time, so each 120 s epoch carries one 4-hour replay epoch and the whole tape takes about 6 hours. It swaps
the pool through the tape's prices through the ReplayRouter, registers the three curators (sleeves 1, 2 and 3, with
206083264665 shares staked each), pokes them on the 30 s cooldown, makes the reckless bot try an out-of-mandate move
once per tape day, and calls `settle()` when an epoch is over. It was first run on 2026-11-27 from the deployer.

```bash
set -a; source .env; set +a
python3 scripts/keeper-live.py        # resumes from cache/keeper-live-state.json if stopped
python3 scripts/keeper-live.py --loop # after the tape: backwards, then forwards again, until stopped
```

The first pass finished on 2026-11-28 (170 settlements, 4,945 transactions, no reverts). `--loop` keeps the live
site moving for a demo; see [`docs/demo.md`](docs/demo.md).

Each transaction gets a fixed gas limit, because `eth_estimateGas` is too low for `settle()` and `poke()` and they
then run out of gas. Transactions are signed offline with `cast mktx` and sent in JSON-RPC batches, because public RPC
round trips take one to three seconds each.

### Commands

The deployment uses a funded test-only key in `.env` as `DEPLOYER_PRIVATE_KEY`. Load it into the shell first with
`set -a; source .env; set +a`. The commands are:

```bash
forge script script/DeployDemoTokens.s.sol --rpc-url https://sepolia.unichain.org --private-key $DEPLOYER_PRIVATE_KEY --broadcast
TOKEN0=<mWETH> TOKEN1=<mUSDC> POOL_MANAGER=0x00B036B58a818B1BC34d502D3fE730Db729e62AC CONFIG=compressed \
SQRT_PRICE=<price> SEED_SHARES=<liquidity> \
forge script script/DeployPodium.s.sol --rpc-url https://sepolia.unichain.org --private-key $DEPLOYER_PRIVATE_KEY --broadcast
HOOK=<hook> LENS=<lens> forge script script/SeedDemo.s.sol --rpc-url https://sepolia.unichain.org --private-key $DEPLOYER_PRIVATE_KEY --broadcast
```

Confirm the PoolManager address against Uniswap's deployments page before broadcasting. Record the addresses and
transaction hashes here.

## Local (anvil)

`python3 scripts/demo-local.py` and `python3 scripts/check-local.py` deploy everything to a fresh anvil chain
(chain id 31337) with the same scripts: demo tokens, a PoolManager, the two linked libraries, the hook at a CREATE2
address carrying its four permission flags, the lens, the init-and-seed helper (the hook's initializer), the three
scripted curators and the replay router. Addresses are printed at start-up; they are deterministic for a fresh anvil.
