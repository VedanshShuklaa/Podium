#!/usr/bin/env python3
"""Local live demo: Podium on anvil, fed the real tape (spec §13.2). Standard library + anvil, forge, cast.

    python3 scripts/demo-local.py                         # the whole tape, as fast as anvil goes
    python3 scripts/demo-local.py --rows 3000 --rows-per-second 50

Starts anvil, deploys demo tokens, a PoolManager, the hook (replay parameters) and the three scripted curators,
then replays the tape: every tape block becomes one anvil block at the real timestamp, whose transaction swaps the
pool to each of that block's real post-swap prices. The keeper pokes the bots once per tape hour, makes the reckless
bot try an out-of-mandate move once per tape day, and calls settle() whenever an epoch is over.

Uses anvil's first two built-in test accounts (public, test-only keys). Never point this at a real network.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DATASET = "mainnet-ethusdc500-26198000-26414000"
# anvil's built-in test accounts #0 and #1 (well known, test-only)
DEV = "0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266"
DEV_KEY = "0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80"
USER = "0x70997970C51812dc3A010C7d01b50e0d17dc79C8"
GAS = 30_000_000


class Reverted(RuntimeError):
    pass


# ------------------------------------------------------------------ JSON-RPC and ABI helpers

class Chain:
    def __init__(self, url: str):
        self.url = url
        self.sigs: dict[str, str] = {}

    def rpc(self, method: str, params: list):
        body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
        req = urllib.request.Request(self.url, data=body, headers={"content-type": "application/json"})
        with urllib.request.urlopen(req, timeout=120) as r:
            j = json.loads(r.read())
        if "error" in j:
            raise Reverted(str(j["error"]))
        return j["result"]

    def sel(self, sig: str) -> str:
        if sig not in self.sigs:
            self.sigs[sig] = subprocess.run(["cast", "sig", sig], check=True, capture_output=True,
                                            text=True).stdout.strip()[2:]
        return self.sigs[sig]

    def call(self, to: str, sig: str, *words: str) -> str:
        return self.rpc("eth_call", [{"to": to, "data": "0x" + self.sel(sig) + "".join(words)}, "latest"])

    def send(self, to: str, sig: str, *words: str, frm: str = DEV) -> dict:
        h = self.rpc("eth_sendTransaction", [{"from": frm, "to": to, "gas": hex(GAS),
                                              "data": "0x" + self.sel(sig) + "".join(words)}])
        rc = None
        for _ in range(300):  # anvil mines asynchronously: wait for the receipt
            rc = self.rpc("eth_getTransactionReceipt", [h])
            if rc is not None:
                break
            time.sleep(0.01)
        if rc is None or rc["status"] != "0x1":
            why = ""
            try:  # replay as a call to surface the revert data
                self.rpc("eth_call", [{"from": frm, "to": to, "gas": hex(GAS),
                                       "data": "0x" + self.sel(sig) + "".join(words)}, "latest"])
            except Reverted as e:
                why = f": {e}"
            raise Reverted(f"{sig} reverted{why}")
        return rc

    def block_ts(self) -> int:
        return int(self.rpc("eth_getBlockByNumber", ["latest", False])["timestamp"], 16)

    def set_next_ts(self, ts: int) -> int:
        ts = max(ts, self.block_ts() + 1)
        self.rpc("evm_setNextBlockTimestamp", [ts])
        return ts


def w_uint(v: int) -> str:
    return format(v % (1 << 256), "064x")


def w_addr(a: str) -> str:
    return "0" * 24 + a.lower().replace("0x", "")


def words(hexdata: str) -> list[int]:
    d = hexdata[2:]
    return [int(d[i:i + 64], 16) for i in range(0, len(d), 64)]


def signed(v: int) -> int:
    return v - (1 << 256) if v >> 255 else v


# ------------------------------------------------------------------ setup

def read_tape(rows: int | None):
    blob = (ROOT / "data" / "derived" / DATASET / "replay" / "tape.bin").read_bytes()
    n = len(blob) // 64 if rows is None else min(rows, len(blob) // 64)
    out = []
    for i in range(n):
        b = blob[i * 64:(i + 1) * 64]
        out.append((int.from_bytes(b[0:4], "big"), int.from_bytes(b[4:9], "big"), int.from_bytes(b[9:29], "big")))
    return out  # (block, timestamp, sqrtPriceX96)


def forge_script(name: str, url: str, env: dict) -> dict:
    cmd = ["forge", "script", f"script/{name}.s.sol", "--rpc-url", url, "--private-key", DEV_KEY, "--broadcast",
           "--slow"]
    p = subprocess.run(cmd, cwd=ROOT, env={**os.environ, **env}, capture_output=True, text=True)
    if p.returncode != 0:
        sys.stderr.write(p.stdout[-3000:] + p.stderr[-3000:])
        raise SystemExit(f"forge script {name} failed")
    return dict(re.findall(r"^\s*([A-Z_0-9]+)=(0x[0-9a-fA-F]{40}|\d+)\s*$", p.stdout, re.M))


class Demo:
    def __init__(self, args):
        self.args = args
        self.port = args.port
        self.url = f"http://127.0.0.1:{self.port}"
        self.c = Chain(self.url)
        self.anvil = None
        self.stats = {"blocks": 0, "rows": 0, "settlements": 0, "settle_retries": 0, "moves": 0, "refusals": 0}

    def start(self, tape):
        for tool in ("anvil", "forge", "cast"):
            if shutil.which(tool) is None:
                raise SystemExit(f"{tool} not found: install Foundry")
        t0 = tape[0][1]
        self.anvil = subprocess.Popen(["anvil", "--port", str(self.port), "--timestamp", str(t0 - 120),
                                       "--gas-limit", "1000000000", "--silent"],
                                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(100):
            try:
                self.c.rpc("eth_chainId", [])
                break
            except Exception:  # noqa: BLE001 - anvil still starting
                time.sleep(0.1)
        time.sleep(0.3)
        if self.anvil.poll() is not None:  # something else answered: never deploy onto a chain this script did not start
            raise SystemExit(f"anvil could not start on port {self.port}: is another one running there?")
        tok = forge_script("DeployDemoTokens", self.url, {})
        sp = tape[0][2]
        seed = 2_000 * 10**6 * (1 << 96) // (2 * sp)  # full-range liquidity worth 2,000 USDC at the first price
        dep = forge_script("DeployPodium", self.url, {"TOKEN0": tok["TOKEN0"], "TOKEN1": tok["TOKEN1"],
                                                      "SQRT_PRICE": str(sp), "SEED_SHARES": str(seed),
                                                      "CONFIG": "replay"})
        self.c.rpc("evm_setNextBlockTimestamp", [self.c.block_ts() + 1])
        bots = forge_script("SeedDemo", self.url, {"HOOK": dep["HOOK"], "LENS": dep["LENS"], "DATASET": DATASET})
        self.a = {**tok, **dep, **bots}
        self.start_ts = self.c.block_ts()
        k = words(self.c.call(self.a["HOOK"], "poolKey()"))
        self.key_words = "".join(w_uint(x) for x in k[:5])
        cfg = words(self.c.call(self.a["HOOK"], "getConfig()"))
        self.epoch_len, self.twap_window, self.cooldown = cfg[0], cfg[1], cfg[8]
        print(f"anvil on {self.url}; hook {self.a['HOOK']}; lens {self.a['LENS']}")
        return self.a

    def stop(self):
        if self.anvil:
            self.anvil.terminate()
            self.anvil.wait(timeout=10)

    # ------------------------------------------------------------------ keeper actions

    def swap_block(self, ts: int, prices: list[int]):
        self.c.set_next_ts(ts)
        arr = w_uint(len(prices)) + "".join(w_uint(p) for p in prices)
        self.c.send(self.a["ROUTER"], "swapToPrices((address,address,uint24,int24,address),uint160[])",
                    self.key_words, w_uint(0xc0), arr)
        self.stats["blocks"] += 1
        self.stats["rows"] += len(prices)

    def sleeve(self, i: int) -> list[int]:
        return words(self.c.call(self.a["HOOK"], "getSleeve(uint8)", w_uint(i)))

    def register_bots(self):
        stake = int(self.a["STAKE"])
        self.sleeve_of = {}
        for name in ("STEADY", "DRIFTER", "RECKLESS"):
            self.c.send(self.a["HOOK"], "transfer(address,uint256)", w_addr(self.a[name]), w_uint(stake))
            self.c.send(self.a[name], "register(uint256)", w_uint(stake))
            self.sleeve_of[name] = words(self.c.call(self.a[name], "sleeve()"))[0]
        print(f"  curators registered in sleeves {self.sleeve_of}")

    def poke_all(self):
        for name in ("STEADY", "DRIFTER", "RECKLESS"):
            s = self.sleeve_of[name]
            if self.sleeve(s)[1] != 1:  # not Active
                continue
            before = self.sleeve(s)[5]
            self.c.send(self.a[name], "poke()")
            if self.sleeve(s)[5] > before:
                self.stats["moves"] += 1

    def out_of_mandate(self, kind: int) -> int:
        if self.sleeve(self.sleeve_of["RECKLESS"])[1] != 1:
            return 0
        code = words(self.c.call(self.a["RECKLESS"], "pokeOutOfMandate(uint8)", w_uint(kind)))[0]
        self.c.send(self.a["RECKLESS"], "pokeOutOfMandate(uint8)", w_uint(kind))
        if code:
            self.stats["refusals"] += 1
            print(f"  refused a deliberate out-of-mandate move: rule {code}")
        return code

    def maybe_settle(self) -> bool:
        start = words(self.c.call(self.a["HOOK"], "epochStart()"))[0]
        if self.c.block_ts() + 1 < start + self.epoch_len:
            return False
        try:
            self.c.call(self.a["HOOK"], "settle()")
        except Reverted:
            self.stats["settle_retries"] += 1
            return False
        self.c.send(self.a["HOOK"], "settle()")
        self.stats["settlements"] += 1
        w = words(self.c.call(self.a["HOOK"], "weights()"))
        print(f"  settled epoch {self.stats['settlements'] - 1}: weights "
              + ", ".join(f"{x / 1e18:.3f}" for x in w[:4]))
        return True

    # ------------------------------------------------------------------ the replay

    def run(self, tape, on_block=None):
        groups: list[tuple[int, int, list[int]]] = []
        for bn, ts, sp in tape[1:]:
            if groups and groups[-1][0] == bn:
                groups[-1][2].append(sp)
            else:
                groups.append((bn, ts, [sp]))
        registered = False
        last_poke = last_oom = 0
        kind = 0
        pace = 1.0 / self.args.rows_per_second if self.args.rows_per_second else 0
        for gi, (bn, ts, prices) in enumerate(groups):
            t = time.time()
            self.swap_block(ts, prices)
            now = self.c.block_ts()
            if not registered and now >= self.start_ts + self.twap_window // 2:
                self.register_bots()
                registered = True
                last_poke = last_oom = now
            elif registered:
                if now >= last_poke + self.cooldown:
                    last_poke = now
                    self.poke_all()
                if now >= last_oom + 86_400:
                    last_oom = now
                    self.out_of_mandate(kind)
                    kind = 1 - kind
            self.maybe_settle()
            if on_block:
                on_block(self, gi, registered)
            if pace:
                time.sleep(max(0.0, pace * len(prices) - (time.time() - t)))
            if gi % 500 == 0:
                print(f"  tape block {gi}/{len(groups)} ({self.stats['rows']} rows)")
        return self.stats


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--rows", type=int, default=None, help="replay only the first N tape rows")
    ap.add_argument("--rows-per-second", type=float, default=0, help="pace the replay (0 = as fast as possible)")
    ap.add_argument("--port", type=int, default=8545)
    ap.add_argument("--keep", action="store_true", help="leave anvil running at the end")
    args = ap.parse_args(argv)
    tape = read_tape(args.rows)
    d = Demo(args)
    try:
        d.start(tape)
        stats = d.run(tape)
        print(json.dumps(stats, indent=1))
        if args.keep:
            print(f"anvil left running on {d.url} (pid {d.anvil.pid})")
            d.anvil = None
    finally:
        d.stop()
    return 0


if __name__ == "__main__":
    sys.exit(main())
