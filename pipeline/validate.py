"""Validation of a tape (spec §8.8). Offline checks run on the committed CSVs; online checks need an RPC.

    python3 -m pipeline.validate --dataset <id>            # offline checks on the committed tape
    python3 -m pipeline.validate --dataset <id> --online   # also chain id, pool key, finalized block
"""
from __future__ import annotations

import argparse
import math
import shutil
import subprocess
import sys

from pipeline import common


def _cast(*args: str) -> str:
    if shutil.which("cast") is None:
        raise SystemExit("validate needs Foundry's `cast` for Keccak-256 (Python's hashlib has no Keccak)")
    return subprocess.run(["cast", *args], check=True, capture_output=True, text=True).stdout.strip()


def pool_id_from_key(ds: dict) -> str:
    enc = _cast("abi-encode", "f(address,address,uint24,int24,address)", ds["currency0"]["address"],
                ds["currency1"]["address"], str(ds["fee"]), str(ds["tick_spacing"]), ds["hooks"])
    return _cast("keccak", enc).lower()


def tick_at_sqrt_price(sqrt_price_x96: int) -> float:
    # Float is fine here: this is a consistency check, not a stored value.
    return 2 * (math.log(sqrt_price_x96) - 96 * math.log(2)) / math.log(1.0001)


def check_logs(logs: list[dict], ds: dict) -> bool:
    pm, pid = ds["pool_manager"].lower(), ds["pool_id"].lower()
    return all(l["address"].lower() == pm and l["topics"][1].lower() == pid and not l.get("removed") for l in logs)


def check_rows(swaps: list[tuple], mods: list[tuple], blocks: list[tuple], allowed_fees: list[int] | None = None):
    """Offline row checks. Rows are tuples in canonical column order with Python ints.

    The fee in a Swap event includes the protocol fee, so a window in which that was switched on holds two values:
    such a dataset lists them in the registry (`fee_values`) and any other value fails."""
    keys = [(s[0], s[1]) for s in swaps]
    mkeys = [(m[0], m[1]) for m in mods]
    checks = {
        "sorted_unique": keys == sorted(set(keys)) and mkeys == sorted(set(mkeys)),
        "timestamps_monotone": all(a[3] <= b[3] for a, b in zip(swaps, swaps[1:]))
        and all(a[3] <= b[3] for a, b in zip(mods, mods[1:]))
        and all(a[1] <= b[1] for a, b in zip(blocks, blocks[1:])),
        # A dust swap can round one side to zero; equal signs or two zeros never happen.
        "amount_signs": all(s[5] * s[6] <= 0 and (s[5] or s[6]) for s in swaps),
        # A swap that ends exactly on a tick while the price falls stores the tick below it: a distance of exactly 1, which
        # floating point can push a hair further.
        "tick_consistent": all(abs(tick_at_sqrt_price(s[7]) - s[9]) <= 1.0 + 1e-6 for s in swaps),
    }
    fees = sorted({s[10] for s in swaps})
    if allowed_fees:
        checks["fee_values_listed"] = set(fees) <= set(allowed_fees)
    else:
        checks["single_fee_value"] = len(fees) == 1
    return checks, fees


def rows_from_tape(dataset: str):
    td = common.tape_dir(dataset)
    ints = lambda r, hexcols: tuple(r[k] if k in hexcols else int(r[k]) for k in r)
    swaps = [ints(r, {"tx_hash", "sender"}) for r in common.read_csv(td / "swaps.csv.gz")]
    mods = [ints(r, {"tx_hash", "sender", "salt"}) for r in common.read_csv(td / "liquidity_events.csv.gz")]
    blocks = [ints(r, set()) for r in common.read_csv(td / "blocks.csv.gz")]
    return swaps, mods, blocks


def online_checks(rpc: common.Rpc, ds: dict) -> dict:
    out = {"chain_id": int(rpc.call("eth_chainId", []), 16) == ds["chain_id"]}
    out["pool_id_matches_key"] = pool_id_from_key(ds) == ds["pool_id"].lower()
    fin = rpc.call("eth_getBlockByNumber", ["finalized", False])
    out["to_block_finalized"] = ds["to_block"] <= int(fin["number"], 16)
    if ds.get("position_manager"):
        data = _cast("calldata", "poolKeys(bytes25)", ds["pool_id"][:52])
        res = rpc.call("eth_call", [{"to": ds["position_manager"], "data": data}, "latest"])
        w = common.words(res)
        key = ("0x" + w[0][-40:], "0x" + w[1][-40:], int(w[2], 16), common.signed(w[3]), "0x" + w[4][-40:])
        want = (ds["currency0"]["address"].lower(), ds["currency1"]["address"].lower(), ds["fee"],
                ds["tick_spacing"], ds["hooks"].lower())
        out["key_matches_position_manager"] = key == want
    return out


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dataset", required=True)
    ap.add_argument("--online", action="store_true")
    a = ap.parse_args(argv)
    ds = common.load_dataset(a.dataset)
    td = common.tape_dir(a.dataset)
    ok = True
    for name in ("swaps", "liquidity_events", "blocks"):
        got = common.sha256_uncompressed(td / f"{name}.csv.gz")
        want = ds.get(f"{name}_sha256")
        good = want is None or got == want
        ok &= good
        print(f"{name}.csv sha256 {got} {'OK' if good else 'MISMATCH (registry ' + str(want) + ')'}")
    swaps, mods, blocks = rows_from_tape(a.dataset)
    checks, fees = check_rows(swaps, mods, blocks, ds.get("fee_values"))
    print(f"rows: swaps {len(swaps)}, liquidity events {len(mods)}, blocks {len(blocks)}; fee values {fees}")
    if a.online:
        checks.update(online_checks(common.Rpc(common.rpc_urls()[0]), ds))
    for k, v in checks.items():
        print(f"  {k}: {v}")
        ok &= bool(v)
    print("VALID" if ok else "INVALID")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
