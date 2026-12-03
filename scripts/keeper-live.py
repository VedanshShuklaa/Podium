#!/usr/bin/env python3
"""Live keeper for the Unichain Sepolia deployment: a time-compressed replay of the tape (spec §13.3).

    set -a; source .env; set +a
    python3 scripts/keeper-live.py                 # start, or resume from cache/keeper-live-state.json
    python3 scripts/keeper-live.py --max-seconds 600
    python3 scripts/keeper-live.py --loop          # after the tape, keep going: run it backwards, then forwards, ...
    python3 scripts/keeper-live.py --loop --speed 12 --tick 20   # slower and several times cheaper: to leave running

A live chain cannot follow tape timestamps, so tape time runs COMPRESSION (120) times faster than wall time: one
compressed 120 s epoch carries one replay epoch (4 tape hours). --speed changes that: most of the cost is the swaps, so
a slower tape costs less per hour while epochs still settle every two minutes. Each tick (6 s) the keeper sends one
transaction that swaps the pool through every tape price now due. It registers the three curators once the oracle
window has passed, pokes them on the 30 s cooldown (one tape hour), makes the reckless bot try an out-of-mandate move
once per tape day (720 s) and calls settle() when an epoch is over.

Public RPC round trips take one to three seconds, so transactions are signed offline with `cast mktx` (explicit
nonce, chain, fees and gas), each tick's transactions go out in one JSON-RPC batch, and their receipts are read in one
batch on the next tick. Transactions from one sender run in nonce order, so a poke sent after a swap sees the swapped
price. With --loop the keeper does not stop at the end of the tape: it plays the tape backwards and then forwards
again, so the price path stays continuous (each lap starts where the last one ended) and the vault keeps settling,
which keeps the live site moving for a demo. Addresses come from DEPLOYMENTS.md. DEPLOYER_PRIVATE_KEY comes from the environment and is never printed.
"""
from __future__ import annotations

import argparse
import importlib.util
import json
import os
import re
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
_spec = importlib.util.spec_from_file_location("demo_local", ROOT / "scripts" / "demo-local.py")
demo = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(demo)
read_tape, words, w_uint, w_addr = demo.read_tape, demo.words, demo.w_uint, demo.w_addr

RPC = "https://sepolia.unichain.org"
CHAIN_ID = 1301
COMPRESSION = 120  # tape seconds per wall second: 14,400 s replay epoch / 120 s compressed epoch
STATE = ROOT / "cache" / "keeper-live-state.json"
MAX_PRICES_PER_TX = 150
BOTS = ("STEADY", "DRIFTER", "RECKLESS")
NAMES = {"PodiumHook": "HOOK", "PodiumLens": "LENS", "SteadyBot": "STEADY", "DrifterBot": "DRIFTER",
         "RecklessBot": "RECKLESS", "ReplayRouter": "ROUTER", "PodiumSkill": "SKILL"}
SWAP = "swapToPrices((address,address,uint24,int24,address),uint160[])"
# Fixed gas limits, about twice what each call used on a fork of the deployment (only gas used is charged). A swap
# costs about 125k plus 24k per price. eth_estimateGas is not used: it is too low for settle() and poke(), which then
# run out of gas at exactly the estimate.
GAS = {"settle()": 3_000_000, "poke()": 5_000_000, "register(uint256)": 3_000_000,
       "pokeOutOfMandate(uint8)": 5_000_000, "transfer(address,uint256)": 200_000, "mark()": 1_200_000}
PRIORITY_FEE = 1_000_000  # wei


def swap_gas(n: int) -> int:
    return 300_000 + 40_000 * n


def log(msg: str) -> None:
    print(time.strftime("%H:%M:%S"), msg, flush=True)


def addresses() -> dict:
    text = (ROOT / "DEPLOYMENTS.md").read_text()
    section = text.split("## Unichain Sepolia", 1)[1].split("\n## ", 1)[0]
    a = {}
    for name, addr in re.findall(r"^\| (\w+)[^|]*\| `(0x[0-9a-fA-F]{40})`", section, re.M):
        if name in NAMES:
            a[NAMES[name]] = addr
    missing = set(NAMES.values()) - set(a)
    if missing:
        raise SystemExit(f"DEPLOYMENTS.md is missing {sorted(missing)}")
    return a


class RpcError(RuntimeError):
    pass


class Live:
    def __init__(self, key: str, rpc: str):
        self.url = rpc
        self.key = key
        self.sigs: dict[str, str] = {}
        self.sender = subprocess.run(["cast", "wallet", "address", "--private-key", key], capture_output=True,
                                     text=True, check=True).stdout.strip()
        self.a = addresses()
        if int(self.rpc("eth_chainId", []), 16) != CHAIN_ID:
            raise SystemExit("RPC is not Unichain Sepolia")
        self.nonce = self.chain_nonce()
        self.max_fee = 0
        self.refresh_fee()
        self.outbox: list[tuple[str, str]] = []  # (label, raw transaction) to send this tick
        self.pending: list[tuple[str, str]] = []  # (label, hash) awaiting a receipt
        self.gas = self.txs = self.reverts = 0

    # -- JSON-RPC
    def batch(self, calls: list[tuple[str, list]]) -> list:
        """One HTTP request for several calls. Each result is the value or an RpcError."""
        if not calls:
            return []
        body = json.dumps([{"jsonrpc": "2.0", "id": i, "method": m, "params": p}
                           for i, (m, p) in enumerate(calls)]).encode()
        req = urllib.request.Request(self.url, data=body, headers={"content-type": "application/json",
                                                                    "user-agent": "podium-keeper"})
        with urllib.request.urlopen(req, timeout=60) as r:
            out = json.loads(r.read())
        if isinstance(out, dict):  # the endpoint rejected the batch as a whole
            raise RpcError(str(out.get("error", out)))
        res = {o["id"]: (RpcError(str(o["error"])) if "error" in o else o.get("result")) for o in out}
        return [res.get(i, RpcError("no response")) for i in range(len(calls))]

    def rpc(self, method: str, params: list):
        r = self.batch([(method, params)])[0]
        if isinstance(r, RpcError):
            raise r
        return r

    def sel(self, sig: str) -> str:
        if sig not in self.sigs:
            self.sigs[sig] = subprocess.run(["cast", "sig", sig], check=True, capture_output=True,
                                            text=True).stdout.strip()[2:]
        return self.sigs[sig]

    def call(self, to: str, sig: str, *w: str) -> list[int]:
        data = "0x" + self.sel(sig) + "".join(w)
        return words(self.rpc("eth_call", [{"from": self.sender, "to": to, "data": data}, "latest"]))

    def sleeve(self, i: int) -> list[int]:
        return self.call(self.a["HOOK"], "getSleeve(uint8)", w_uint(i))

    def block_ts(self) -> int:
        return int(self.rpc("eth_getBlockByNumber", ["latest", False])["timestamp"], 16)

    def chain_nonce(self) -> int:
        return int(self.rpc("eth_getTransactionCount", [self.sender, "pending"]), 16)

    def refresh_fee(self) -> None:
        base = int(self.rpc("eth_getBlockByNumber", ["latest", False])["baseFeePerGas"], 16)
        self.max_fee = 3 * base + PRIORITY_FEE

    # -- transactions
    def queue(self, to: str, sig: str, *args: str, gas: int | None = None, label: str | None = None) -> None:
        """Sign offline and queue for this tick's batch."""
        cmd = ["cast", "mktx", to, sig, *args, "--private-key", self.key, "--chain", str(CHAIN_ID),
               "--nonce", str(self.nonce), "--gas-limit", str(gas or GAS[sig]), "--gas-price", str(self.max_fee),
               "--priority-gas-price", str(PRIORITY_FEE)]
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
        if p.returncode != 0:
            raise RpcError(f"cast mktx {sig} failed")
        self.outbox.append((label or sig, p.stdout.strip()))
        self.nonce += 1

    def flush(self) -> None:
        """Send this tick's transactions in one batch, and read the receipts of the earlier ones."""
        calls = [("eth_sendRawTransaction", [raw]) for _, raw in self.outbox]
        calls += [("eth_getTransactionReceipt", [h]) for _, h in self.pending]
        res = self.batch(calls)
        sent, receipts = res[:len(self.outbox)], res[len(self.outbox):]
        still = []
        for (label, h), rc in zip(self.pending, receipts):
            if rc is None or isinstance(rc, RpcError):
                still.append((label, h))
                continue
            self.gas += int(rc["gasUsed"], 16)
            self.txs += 1
            if rc["status"] != "0x1":
                self.reverts += 1
                log(f"reverted: {label} {h}")
        self.pending = still
        failed = False
        for (label, _), r in zip(self.outbox, sent):
            if isinstance(r, RpcError):
                log(f"not accepted: {label}: {str(r)[:160]}")
                failed = True
            else:
                self.pending.append((label, r))
        self.outbox = []
        if failed:  # a rejected transaction leaves a nonce gap: take the next nonce from the chain again
            self.nonce = self.chain_nonce()

    def wait_all(self, limit: float = 60) -> None:
        t = time.time()
        while self.pending and time.time() - t < limit:
            time.sleep(1)
            self.flush()


def load_state(path: Path) -> dict:
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return {}


def save_state(path: Path, s: dict) -> None:
    path.parent.mkdir(exist_ok=True)
    path.write_text(json.dumps(s, indent=1))


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--max-seconds", type=float, default=None, help="stop after this many wall seconds")
    ap.add_argument("--tick", type=float, default=6.0, help="wall seconds between ticks")
    ap.add_argument("--speed", type=float, default=COMPRESSION,
                    help="tape seconds per wall second (default 120: one replay epoch per compressed epoch)")
    ap.add_argument("--rpc", default=RPC, help="JSON-RPC endpoint (a local fork of Unichain Sepolia for a dry run)")
    ap.add_argument("--state", type=Path, default=STATE, help="progress file")
    ap.add_argument("--loop", action="store_true", help="at the end of the tape, play it backwards, then forwards, ...")
    args = ap.parse_args(argv)
    speed = args.speed
    if not 1 <= speed <= COMPRESSION:
        raise SystemExit("--speed must be between 1 and 120")
    key = os.environ.get("DEPLOYER_PRIVATE_KEY", "")
    if not re.fullmatch(r"0x[0-9a-fA-F]{64}", key):
        raise SystemExit("DEPLOYER_PRIVATE_KEY is not set: run `set -a; source .env; set +a` first")

    k = Live(key, args.rpc)
    a = k.a
    tape = read_tape(None)
    tape_t0 = tape[0][1]
    lap_len = tape[-1][1] - tape_t0  # tape seconds in one lap
    forward = [(ts - tape_t0, price) for _, ts, price in tape]
    backward = [(lap_len - t, price) for t, price in reversed(forward)]

    def lap_rows(lap: int) -> list[tuple[int, int]]:
        """(tape seconds into the lap, sqrtPriceX96). Odd laps run the tape backwards, from where the last lap ended."""
        return forward if lap % 2 == 0 else backward
    cfg = k.call(a["HOOK"], "getConfig()")
    epoch_len, twap_window, cooldown, stake = cfg[0], cfg[1], cfg[8], cfg[14]
    if epoch_len != 120:
        raise SystemExit(f"hook epochLength is {epoch_len}, expected the compressed config (120)")
    pk = k.call(a["HOOK"], "poolKey()")
    spacing = pk[3] - (1 << 256) if pk[3] >> 255 else pk[3]
    key_tuple = f"(0x{pk[0]:040x},0x{pk[1]:040x},{pk[2]},{spacing},0x{pk[4]:040x})"

    st = load_state(args.state)
    st.setdefault("lap", 0)
    if args.loop and st.get("next_row", 0) >= len(tape):  # the last lap is finished: start the next one now
        st["lap"] += 1
        st["next_row"] = 1
        log(f"starting lap {st['lap']} ({'backwards' if st['lap'] % 2 else 'forwards'})")
    if "wall0" not in st:
        st = {"wall0": time.time(), "lap": 0, "next_row": 1, "registered": False, "sleeves": {}, "last_poke": 0,
              "last_oom": 0, "kind": 0, "settlements": 0, "refusals": 0, "rows": 0, "gas": 0, "txs": 0,
              "reverts": 0}
        log(f"starting the compressed replay: {len(tape) - 1} tape rows, about "
            f"{(tape[-1][1] - tape[0][1]) / speed / 3600:.1f} h of wall time")
    elif st["next_row"] < len(tape):  # resume: shift the clock so that the next row is due now
        st["wall0"] = time.time() - lap_rows(st["lap"])[st["next_row"]][0] / speed
        st.setdefault("reverts", 0)
        log(f"resuming at tape row {st['next_row']}")
    t_start = time.time()
    epoch_start = k.call(a["HOOK"], "epochStart()")[0]
    active: dict[str, bool] = {}

    def refresh_active():
        for name, s in st["sleeves"].items():
            active[name] = k.sleeve(s)[1] == 1

    def commit():
        st["gas"] += k.gas
        st["txs"] += k.txs
        st["reverts"] += k.reverts
        k.gas = k.txs = k.reverts = 0
        save_state(args.state, st)

    refresh_active()
    while st["next_row"] < len(tape) or args.loop:
        loop_t = time.time()
        if args.max_seconds and loop_t - t_start > args.max_seconds:
            log("stopping: --max-seconds reached")
            break
        if st["next_row"] >= len(tape):  # --loop: the lap is over, the next one starts at its last price
            st["lap"] += 1
            st["next_row"] = 1
            st["wall0"] += lap_len / speed
            log(f"starting lap {st['lap']} ({'backwards' if st['lap'] % 2 else 'forwards'})")
        rows = lap_rows(st["lap"])
        due = (loop_t - st["wall0"]) * speed
        i = st["next_row"]
        prices = []
        while i < len(rows) and rows[i][0] <= due and len(prices) < MAX_PRICES_PER_TX:
            prices.append(rows[i][1])
            i += 1
        try:
            now = k.block_ts()
            if prices:
                k.queue(a["ROUTER"], SWAP, key_tuple, "[" + ",".join(map(str, prices)) + "]",
                        gas=swap_gas(len(prices)), label=f"swap x{len(prices)}")
                st["next_row"] = i
                st["rows"] += len(prices)
            if not st["registered"]:
                if loop_t - st["wall0"] >= twap_window:
                    k.flush()
                    k.wait_all()  # the swaps must be in before the oracle is read
                    for name in BOTS:
                        if k.call(a[name], "sleeve()")[0] == 0:
                            if k.call(a["HOOK"], "balanceOf(address)", w_addr(a[name]))[0] < stake:
                                k.queue(a["HOOK"], "transfer(address,uint256)", a[name], str(stake))
                            k.queue(a[name], "register(uint256)", str(stake), label=f"register {name}")
                    k.flush()
                    k.wait_all()
                    for name in BOTS:
                        st["sleeves"][name] = k.call(a[name], "sleeve()")[0]
                    if all(st["sleeves"].values()):
                        st["registered"] = True
                        st["last_poke"] = st["last_oom"] = now
                        refresh_active()
                        log(f"curators registered in sleeves {st['sleeves']}")
            else:
                if now >= st["last_poke"] + cooldown + 1:
                    st["last_poke"] = now
                    for name in BOTS:
                        if active.get(name):
                            k.queue(a[name], "poke()", label=f"poke {name}")
                # The skill scoreboard (docs/skill.md): once per half hour of tape, and often enough to fit between settlements.
                if now >= st.get("last_mark", 0) + min(1_800 / speed, epoch_len / 3):
                    st["last_mark"] = now
                    k.queue(a["SKILL"], "mark()")
                if now >= st["last_oom"] + 86_400 / speed and active.get("RECKLESS"):
                    st["last_oom"] = now
                    code = k.call(a["RECKLESS"], "pokeOutOfMandate(uint8)", w_uint(st["kind"]))[0]
                    k.queue(a["RECKLESS"], "pokeOutOfMandate(uint8)", str(st["kind"]))
                    st["kind"] = 1 - st["kind"]
                    if code:
                        st["refusals"] += 1
                        log(f"refused a deliberate out-of-mandate move: rule {code}")
            if now + 1 >= epoch_start + epoch_len:
                k.flush()
                k.wait_all()  # settle against the swaps and pokes already sent
                try:
                    k.call(a["HOOK"], "settle()")
                    ok = True
                except RpcError:
                    ok = False  # deviation gate: retry on the next tick
                if ok:
                    k.queue(a["HOOK"], "settle()")
                    k.flush()
                    k.wait_all()
                    epoch_start = k.call(a["HOOK"], "epochStart()")[0]
                    st["settlements"] += 1
                    w = k.call(a["HOOK"], "weights()")
                    refresh_active()
                    k.refresh_fee()
                    log(f"settled epoch {st['settlements'] - 1}: weights "
                        + ", ".join(f"{x / 1e18:.3f}" for x in w[:6]) + f"; lap {st['lap']}, tape row {st['next_row']}/{len(tape)}"
                        + f"; {st['txs'] + k.txs} txs, {st['gas'] + k.gas} gas")
            k.flush()
        except (RpcError, subprocess.SubprocessError, OSError, ValueError, KeyError) as e:  # log it, carry on
            log(f"error: {str(e)[:200]}")
            k.outbox = []
            try:
                k.nonce = k.chain_nonce()
            except (RpcError, OSError, ValueError):
                pass
        commit()
        time.sleep(max(0.0, args.tick - (time.time() - loop_t)))

    k.wait_all()
    commit()
    log("summary " + json.dumps({x: st[x] for x in ("lap", "next_row", "rows", "settlements", "refusals", "txs", "gas",
                                                     "reverts")}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
