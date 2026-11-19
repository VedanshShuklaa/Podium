# Deployments

## Public networks

None. A Unichain Sepolia deployment (spec §13.3) needs a funded test-only key that only the owner can provide; with
one in `.env` as `DEPLOYER_PRIVATE_KEY`, the commands are:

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
