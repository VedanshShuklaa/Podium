"""Fetch, validate and pin a dataset (spec §9). The only stage besides crosscheck that touches the network.

    python3 -m pipeline.fetch --dataset mainnet-ethusdc500-26198000-26414000

Endpoints come from PODIUM_RPC_URLS (comma separated) or the keyless defaults. Raw responses are cached
under data/raw/ (not committed), so an interrupted fetch resumes. If the registry already pins checksums,
the fetched tape must reproduce them exactly or nothing is written.
"""
from __future__ import annotations

import argparse
import json
import platform
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from pipeline import common, validate


def _git_commit() -> str:
    try:
        return subprocess.run(["git", "rev-parse", "HEAD"], cwd=common.ROOT, capture_output=True, text=True,
                              check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return "unknown"


def _with_rotation(fn, urls: list[str]):
    """Run fn(rpc) against each endpoint in turn until one succeeds."""
    last = None
    for url in urls:
        rpc = common.Rpc(url)
        try:
            return fn(rpc), rpc
        except common.RpcError as e:
            print(f"  {rpc.host} failed: {e}; rotating", file=sys.stderr)
            last = e
    raise SystemExit(f"every endpoint failed: {last}")


def _fill_timestamps(rpc: common.Rpc, logs: list[dict]) -> None:
    missing = sorted({l["blockNumber"] for l in logs if "blockTimestamp" not in l})
    ts = {}
    for bn in missing:
        ts[bn] = rpc.call("eth_getBlockByNumber", [bn, False])["timestamp"]
    for l in logs:
        if "blockTimestamp" not in l:
            l["blockTimestamp"] = ts[l["blockNumber"]]


def fetch_logs(ds: dict, urls: list[str], topic: str, event: str):
    def run(rpc):
        logs = common.get_logs(rpc, ds["id"], event, ds["pool_manager"], [topic, ds["pool_id"]],
                               ds["from_block"], ds["to_block"])
        _fill_timestamps(rpc, logs)
        return logs
    return _with_rotation(run, urls)


def fetch_blocks(ds: dict, urls: list[str]):
    def run(rpc):
        out = []
        for n in range(ds["from_block"], ds["to_block"] + 1, ds["header_every"]):
            h = rpc.call("eth_getBlockByNumber", [hex(n), False])
            out.append((n, int(h["timestamp"], 16), int(h["baseFeePerGas"], 16)))
        return out
    return _with_rotation(run, urls)


def _pin_registry(dataset: str, shas: dict) -> None:
    """Append checksums to an unpinned registry table. Never overwrites existing ones."""
    path = common.DATA / "datasets.toml"
    text = path.read_text()
    m = re.search(r"^\[" + re.escape(dataset) + r"\]\n(.*?)(?=^\[|\Z)", text, re.S | re.M)
    block = m.group(0)
    if "swaps_sha256" in block:
        return
    add = "".join(f'{k}_sha256 = "{v}"\n' for k, v in shas.items())
    new_block = block.rstrip("\n") + "\n" + add + ("\n" if m.end() < len(text) else "")
    path.write_text(text[:m.start()] + new_block + text[m.end():])


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dataset", required=True)
    a = ap.parse_args(argv)
    ds = common.load_dataset(a.dataset)
    urls = common.rpc_urls()
    print(f"fetching {ds['id']} blocks {ds['from_block']}..{ds['to_block']} from {[common.host_of(u) for u in urls]}")

    primary = common.Rpc(urls[0])
    if int(primary.call("eth_chainId", []), 16) != ds["chain_id"]:
        raise SystemExit("chain id mismatch")

    swap_logs, rpc_s = fetch_logs(ds, urls, common.TOPIC_SWAP, "swap")
    mod_logs, rpc_m = fetch_logs(ds, urls, common.TOPIC_MODIFY, "modify")
    blocks, rpc_b = fetch_blocks(ds, urls)
    checks = {"no_removed_logs": validate.check_logs(swap_logs + mod_logs, ds)}
    swaps = [common.decode_swap(l) for l in swap_logs]
    mods = [common.decode_modify(l) for l in mod_logs]
    row_checks, fees = validate.check_rows(swaps, mods, blocks, ds.get("fee_values"))
    checks.update(row_checks)
    checks.update(validate.online_checks(primary, ds))
    bad = [k for k, v in checks.items() if not v]
    if bad:
        raise SystemExit(f"validation failed: {bad}")

    td = common.tape_dir(ds["id"])
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        shas = {}
        rows = {}
        for name, header, data in (("swaps", common.SWAP_HEADER, swaps),
                                   ("liquidity_events", common.MODIFY_HEADER, mods),
                                   ("blocks", common.BLOCK_HEADER, blocks)):
            shas[name], rows[name] = common.write_canonical_csv(tmp / f"{name}.csv.gz", header, data)
        pinned = all(ds.get(f"{k}_sha256") for k in shas)
        if pinned:
            wrong = {k: v for k, v in shas.items() if v != ds[f"{k}_sha256"]}
            if wrong:
                raise SystemExit(f"fetched tape does not reproduce the pinned checksums: {wrong}. Nothing written.")
        td.mkdir(parents=True, exist_ok=True)
        for name in shas:
            (td / f"{name}.csv.gz").write_bytes((tmp / f"{name}.csv.gz").read_bytes())

    man_path = td / "manifest.json"
    old = json.loads(man_path.read_text()) if man_path.exists() else {}
    manifest = {
        "schema": 1,
        "dataset": ds["id"],
        "pinned_at": old.get("pinned_at") or time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "files": {f"{k}.csv": {"rows": rows[k], "sha256": shas[k]} for k in shas},
        "fee_values_in_swap_events": fees,
        "sources": [{"role": "primary", "host": rpc_s.host, "method": "eth_getLogs",
                     "requests": rpc_s.requests + (rpc_m.requests if rpc_m is not rpc_s else 0)},
                    {"role": "headers", "host": rpc_b.host, "method": "eth_getBlockByNumber",
                     "requests": rpc_b.requests}]
        + [s for s in old.get("sources", []) if s.get("role") == "cross-check"],
        "checks": checks,
        "tool": {"script": "pipeline/fetch.py", "git_commit": _git_commit(), "python": platform.python_version()},
    }
    common.write_json(man_path, manifest)
    if not pinned:
        _pin_registry(ds["id"], shas)
    for k in shas:
        print(f"{k}.csv rows {rows[k]} sha256 {shas[k]}")
    print("pinned" if not pinned else "reproduced the pinned checksums")
    return 0


if __name__ == "__main__":
    sys.exit(main())
