"""Re-pull the swaps from a second operator and compare every row (spec §9).

    python3 -m pipeline.crosscheck --dataset <id>

Compares, for every (block_number, log_index), the transaction hash and all six decoded data fields.
Any difference fails the stage. The result is recorded in the tape's manifest.json.
"""
from __future__ import annotations

import argparse
import json
import sys

from pipeline import common

# Operators known to be different organisations from the primary (spec §7.3).
CROSS_DEFAULT = ["https://rpc.mevblocker.io", "https://rpc.flashbots.net"]


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dataset", required=True)
    a = ap.parse_args(argv)
    ds = common.load_dataset(a.dataset)
    td = common.tape_dir(ds["id"])
    man_path = td / "manifest.json"
    manifest = json.loads(man_path.read_text())
    primary_host = next(s["host"] for s in manifest["sources"] if s["role"] == "primary")
    candidates = [u for u in common.rpc_urls() + CROSS_DEFAULT if common.host_of(u) != primary_host]
    if not candidates:
        raise SystemExit("no second operator available")

    tape = {}
    for r in common.read_csv(td / "swaps.csv.gz"):
        tape[(int(r["block_number"]), int(r["log_index"]))] = (
            r["tx_hash"], int(r["amount0"]), int(r["amount1"]), int(r["sqrt_price_x96"]), int(r["liquidity"]),
            int(r["tick"]), int(r["fee"]))

    other, rpc, last = None, None, None
    for url in candidates:
        rpc = common.Rpc(url)
        try:
            logs = common.get_logs(rpc, ds["id"], "swap", ds["pool_manager"], [common.TOPIC_SWAP, ds["pool_id"]],
                                   ds["from_block"], ds["to_block"], start_chunk=10_000)
            other = {}
            for l in logs:
                d = common.decode_swap(dict(l, blockTimestamp=l.get("blockTimestamp", "0x0")))
                other[(d[0], d[1])] = (d[2], d[5], d[6], d[7], d[8], d[9], d[10])
            break
        except common.RpcError as e:
            print(f"  {rpc.host} failed: {e}", file=sys.stderr)
            last = e
    if other is None:
        raise SystemExit(f"cross-check could not cover the range: {last}")

    missing = sorted(set(tape) - set(other))
    extra = sorted(set(other) - set(tape))
    mism = [k for k in set(tape) & set(other) if tape[k] != other[k]]
    entry = {"role": "cross-check", "host": rpc.host, "method": "eth_getLogs", "requests": rpc.requests,
             "compared": "swaps", "missing": len(missing), "extra": len(extra), "mismatched": len(mism)}
    manifest["sources"] = [s for s in manifest["sources"] if s.get("role") != "cross-check"] + [entry]
    common.write_json(man_path, manifest)
    print(json.dumps(entry, indent=2))
    if missing or extra or mism:
        print(f"first differences: missing {missing[:3]} extra {extra[:3]} mismatched {mism[:3]}", file=sys.stderr)
        return 1
    print("cross-check: 0 missing, 0 extra, 0 mismatched")
    return 0


if __name__ == "__main__":
    sys.exit(main())
