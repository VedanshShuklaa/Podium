# Data card

Data flows one way: `raw → tape → derived → results → report`. Nothing below `tape/` is edited by hand; a wrong value
is fixed in the code that produces it (spec §8).

| Folder | Committed | What it is | Made by |
|---|---|---|---|
| `datasets.toml` | yes | Registry: chain, pool, block range and the pinned checksums of each dataset | by hand once; `fetch` fills checksums on first pin |
| `raw/<dataset>/<host>/…` | no | Verbatim JSON-RPC responses, one gzip file per request (lets a fetch resume) | `make fetch` |
| `tape/<dataset>/` | yes | Canonical decoded CSVs (`swaps`, `liquidity_events`, `blocks`) and `manifest.json`. Immutable once pinned | `make fetch`, `make crosscheck` |
| `derived/<dataset>/` | yes | `lp_behaviour.json` (statistics with their definitions), `periods.csv`, `replay/tape.bin` (64 bytes per swap) and `replay/fixture.json` | `make derive` (deterministic: CI re-runs it and requires no diff) |
| `results/<dataset>/<run>/` | canonical runs | `run.json`, `epochs.csv`, `sleeves.csv`, `moves.csv` from the replay; `checks.json` from the reference model; `summary.json` from the report | `make replay`, `make reference`, `make report` |
| `results/gas.json` | yes | Gas of each hook operation | `forge test --match-test test_gasReport` |

## Dataset A: `mainnet-ethusdc500-26198000-26414000`

Ethereum mainnet, v4 PoolManager `0x000000000004444c5dc75cB358380D2e3dE08A90`, pool
`0x21c67e77068de97969ba93d4aab21826d33ca12bb9f565d8496e8fda8a82ca27` (native ETH / USDC, fee 500, tick spacing 10, no
hooks), blocks 26,198,000 to 26,414,000 inclusive.

| File | Rows | sha256 of the uncompressed CSV |
|---|---|---|
| `swaps.csv` | 47,256 | `a9a8a605a2876206584d296c9b092bd81cc172e8a57ee9ef48f9eccb0d1a30d6` |
| `liquidity_events.csv` | 697 | `db86c8a9f7b3bbf56d0bd4f18a799fa6551a6d61a04a13c3e4aca4c0c3d09bd5` |
| `blocks.csv` | 181 | `4a792740d3fad9dd04617a273b70cd76288a846f63842fd5e4e47164998edfb9` |

Fetched from `gateway.tenderly.co`; every swap fetched again from `rpc.mevblocker.io` (a different operator) and
compared field by field: 0 missing, 0 extra, 0 different. `manifest.json` records the checks: chain id, the pool id
recomputed from the key, the key read back from the v4 PositionManager, the end block finalized, no removed logs,
sorted and unique rows, opposite amount signs, ticks consistent with prices, monotone timestamps.

## Verify it yourself

```bash
python3 -m pipeline.validate --dataset mainnet-ethusdc500-26198000-26414000          # offline: checksums and row checks
python3 -m pipeline.validate --dataset mainnet-ethusdc500-26198000-26414000 --online # also chain id, pool key, finality
make fetch && make crosscheck                                                       # re-pull from the network
```

`make fetch` refuses to write anything if the re-pulled tape does not reproduce the pinned checksums. Endpoints come
from `PODIUM_RPC_URLS` (comma separated) or keyless public defaults; only hostnames are ever written to disk.

## Formats

Canonical CSV: a header, comma separators, `\n` line ends including the last, base-10 integers without padding,
lowercase `0x` hex, rows sorted by `(block_number, log_index)`, gzip with `mtime = 0`. Large integers
(`sqrt_price_x96`, liquidity, amounts) are never passed through a float.

`replay/tape.bin`, per swap, big-endian: block `uint32` (bytes 0–3), timestamp `uint40` (4–8), `sqrtPriceX96`
`uint160` (9–28), zero (29–31), real active liquidity `uint128` (32–47), `abs(amount1)` `uint128` (48–63).

`epochs.csv` carries the §8.7 columns plus `tokens0_before, tokens1_before, tokens0_after, tokens1_after`, the vault's
token totals around each settlement, used by the conservation check.
