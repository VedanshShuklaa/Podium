#!/usr/bin/env python3
"""The live vault from the command line: check it, have one settlement explained, or try a curator of your own.
Standard library only.

    python3 scripts/podium.py verify                  # live contracts = this repository, settlements = the rules
    python3 scripts/podium.py explain                 # the latest settlement on the live vault, in words
    python3 scripts/podium.py explain 125 --run full  # a settlement from a committed replay run
    python3 scripts/podium.py try                     # examples/MyCurator.sol on a real month (docs/curate.md), offline

`verify` compares the runtime code of every contract in DEPLOYMENTS.md with this repository's build (run `forge build`
first), apart from constructor-set immutables and linked library addresses. Then it reads the hook's settlements and
recomputes them: weights with the 60-digit model (sim/reference.py), scores, records, firings and fees from the hook's
rules. Everything is read from the chain itself. The public RPC allows about 70 reads before it makes you wait half
a minute, so `verify` checks the last 200 settlements and `verify --all` every one since the deployment (minutes).
`explain` keeps what it read in cache/podium-logs.json. Nothing is sent, and no key is needed.
"""
from __future__ import annotations

import argparse
import csv
import json
import os
import re
import subprocess
import sys
import time
import urllib.request
from decimal import Decimal
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from sim.reference import WAD, weights  # noqa: E402

RPC = "https://sepolia.unichain.org"
DEPLOY_BLOCK = 68_945_781
RECENT = 200  # settlements `verify` checks by default
STEP = 25_000  # blocks per step when walking back: one batch of 25 calls
LOG_RANGE = 1_000  # blocks per eth_getLogs call: the public endpoint refuses more
CACHE = ROOT / "cache" / "podium-logs.json"
W = 10**18
MODEL_TOLERANCE = 10**9  # the same as sim/checks.py: one part in 1e9; a real match is a few units
ART = {"mWETH": "DemoToken", "mUSDC": "DemoToken"}
BOT_NAMES = {"SteadyBot": "Steady", "DrifterBot": "Set and forget", "RecklessBot": "Reckless"}
SLEEVE_SEL = "a6c549cd"  # getSleeve(uint8)
T_EPOCH = "0x3dc5807b0dd959f81047165e2cb6676402f76f8d70cad5e42d25f5ad45817d76"
T_SLEEVE = "0x5c5c8245866c03b4f2c246c6b5be0de861351dd1000d4e5828fb76658055e5e1"
T_FEE = "0x5942041dcfc7ea2f501ff08e67058261b80f35baeeb005132f95cb65955254d6"
T_DEMOTED = "0xa7f5ca1d173a0cd468e6f41f9cb575b3d35a47b7d87c57f8c7526232e10fb371"
T_REGISTERED = "0x3cf54f1a3793d21f35fa0fd3159691af7a36f5a8181c1eeb40b638c21a693e2a"
T_RETIRED = "0x1dff009f2ec6cd21d1506583aa635ec322b0b074140d00779292dfe073ddb4f9"
TOPICS = (T_EPOCH, T_SLEEVE, T_FEE, T_DEMOTED, T_REGISTERED, T_RETIRED)


# ---------------------------------------------------------------- chain access

def http(url: str, body=None):
    req = urllib.request.Request(url, data=None if body is None else json.dumps(body).encode(),
                                 headers={"content-type": "application/json", "user-agent": "podium-cli"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.loads(r.read())


def rpc_batch(url: str, calls: list[tuple[str, list]]) -> list:
    """Several JSON-RPC calls, 25 at a time. The public endpoint refuses part of a batch when it is rate limited, so only
    the calls that failed are asked again, after a pause that grows while nothing gets through."""
    out: dict[int, object] = {}
    waiting = list(range(len(calls)))
    wait = 0.0
    while waiting:
        part = waiting[:25]
        done = []
        try:
            for o in http(url, [{"jsonrpc": "2.0", "id": i, "method": calls[i][0], "params": calls[i][1]} for i in part]):
                if "result" in o:
                    out[o["id"]] = o["result"]
                    done.append(o["id"])
        except (OSError, ValueError, TypeError, KeyError):
            pass
        waiting = [i for i in waiting if i not in out]
        if done:
            wait = 0.25
        elif wait >= 60:
            raise SystemExit(f"{url} kept refusing")
        else:
            wait = max(1.0, wait * 2)
        if len(calls) > 100 and sys.stderr.isatty():
            print(f"\r  {len(out)} of {len(calls)} requests", end="" if waiting else "\r" + " " * 40 + "\r", file=sys.stderr)
        if waiting:
            time.sleep(wait)
    return [out[i] for i in range(len(calls))]


def words(data: str) -> list[int]:
    d = data[2:]
    return [int(d[i:i + 64], 16) for i in range(0, len(d), 64)]


def signed(x: int) -> int:
    return x - (1 << 256) if x >> 255 else x


def deployments() -> dict[str, str]:
    text = (ROOT / "DEPLOYMENTS.md").read_text().split("## Unichain Sepolia", 1)[1].split("\n## ", 1)[0]
    return dict(re.findall(r"^\| (\w+)[^|]*\| `(0x[0-9a-fA-F]{40})`", text, re.M))


# ---------------------------------------------------------------- bytecode

def same_code(art: dict, got: str, library: bool) -> bool:
    """Runtime code equal to a build artifact, apart from immutables, linked library addresses and (for a library) the
    address the compiler writes into its own call guard."""
    want = art["object"].removeprefix("0x").lower()
    got = got.removeprefix("0x").lower()
    if len(want) != len(got):
        return False
    spans = [(r["start"] * 2, r["length"] * 2) for refs in (art.get("immutableReferences") or {}).values() for r in refs]
    spans += [(m.start(), 40) for m in re.finditer(r"__\$[0-9a-f]{34}\$__", want)]
    if library:
        spans.append((2, 40))
    keep = [True] * len(want)
    for start, length in spans:
        keep[start:start + length] = [False] * length
    return all(a == b for a, b, k in zip(want, got, keep) if k)


def check_code(url: str, where: dict[str, str]) -> list[str]:
    names = [n for n in where if n != "PoolManager"]
    codes = rpc_batch(url, [("eth_getCode", [where[n], "latest"]) for n in names])
    bad = []
    for n, code in zip(names, codes):
        src = ART.get(n, n)
        path = ROOT / "out" / f"{src}.sol" / f"{src}.json"
        if not path.exists():
            raise SystemExit("no build artifacts: run `forge build` first")
        art = json.loads(path.read_text())["deployedBytecode"]
        if not same_code(art, code, library=src in ("SettleLogic", "SleeveOps")):
            bad.append(n)
    return bad


# ---------------------------------------------------------------- history from the chain

def block_windows(start: int, head: int) -> list[tuple[int, int]]:
    return [(b, min(b + LOG_RANGE - 1, head)) for b in range(start, head + 1, LOG_RANGE)]


def by_position(logs: list[dict]) -> list[dict]:
    unique = {(int(x["blockNumber"], 16), int(x["logIndex"], 16)): x for x in logs}
    return [unique[k] for k in sorted(unique)]


def extend_back(known: dict | None, at: int, enough, read) -> tuple[tuple[int, int], list[dict]]:
    """Settlement events in one continuous block range that ends at `at`, walking back a step at a time until `enough`
    (given the EpochSettled events found) is satisfied or the deployment is reached. `known` is an earlier result."""
    lo, logs = at + 1, []
    if known:
        lo, logs = known["from"], list(known["logs"])
        if at > known["to"]:
            logs += read(known["to"] + 1, at)
        at = max(at, known["to"])
    while lo > DEPLOY_BLOCK and not enough([x for x in logs if x["topics"][0] == T_EPOCH]):
        to, lo = lo - 1, max(DEPLOY_BLOCK, lo - STEP)
        logs += read(lo, to)
    return (lo, at), by_position(logs)


def last_settlement_block(url: str, hook: str) -> int:
    """The hook stores when the open epoch started, and blocks are a second apart."""
    b, e = rpc_batch(url, [("eth_getBlockByNumber", ["latest", False]), ("eth_call", [{"to": hook, "data": "0x15e5a1e5"},
                                                                                      "latest"])])
    started = words(e)[0]
    head = int(b["number"], 16)
    at = head - (int(b["timestamp"], 16) - started)
    for _ in range(3):  # correct for any blocks that were not a second apart
        off = started - int(rpc_batch(url, [("eth_getBlockByNumber", [hex(min(at, head)), False])])[0]["timestamp"], 16)
        if off == 0:
            break
        at += off
    return min(at, head)


def live_logs(url: str, hook: str, enough, cached: bool) -> tuple[tuple[int, int], list[dict]]:
    def read(a: int, b: int) -> list[dict]:
        got = rpc_batch(url, [("eth_getLogs", [{"address": hook, "fromBlock": hex(x), "toBlock": hex(y),
                                               "topics": [list(TOPICS)]}]) for x, y in block_windows(a, b)])
        return [x for part in got for x in part]

    known = None
    if cached and CACHE.exists():
        c = json.loads(CACHE.read_text())
        known = c if c["hook"] == hook else None
    cover, logs = extend_back(known, last_settlement_block(url, hook), enough, read)
    if not any(x["topics"][0] == T_EPOCH for x in logs):
        raise SystemExit("the hook has not settled an epoch yet")
    CACHE.parent.mkdir(exist_ok=True)
    CACHE.write_text(json.dumps({"hook": hook, "from": cover[0], "to": cover[1], "logs": logs}))
    return cover, logs


def live_history(url: str, enough, cached: bool) -> tuple[list[dict], dict[int, str], dict, bool]:
    where = deployments()
    hook = where["PodiumHook"]
    cover, logs = live_logs(url, hook, enough, cached)
    curator: dict[int, str] = {}
    names: dict[int, str] = {0: "Passive (full range)"}
    bots = {where[b].lower(): n for b, n in BOT_NAMES.items()}
    sleeves = rpc_batch(url, [("eth_call", [{"to": hook, "data": "0x" + SLEEVE_SEL + f"{i:064x}"}, "latest"])
                              for i in range(1, 6)])
    for i, data in enumerate(sleeves, 1):
        who = "0x" + data[2:66][-40:]
        if int(who, 16):
            names[i] = bots.get(who.lower(), who[:6] + "…" + who[-4:])
    cur: dict = {}
    out: list[dict] = []
    registered: dict[int, int] = {}
    retired: dict[int, int] = {}
    for x in logs:
        t, d = x["topics"], words(x["data"])
        top = t[0]
        if top == T_REGISTERED:
            i = int(t[1], 16)
            curator[i] = "0x" + t[2][-40:]
            names[i] = bots.get(curator[i].lower(), curator[i][:6] + "…" + curator[i][-4:])
            registered[i] = len(out)
            retired.pop(i, None)
            continue
        if top == T_RETIRED:
            retired[int(t[1], 16)] = len(out)
            continue
        e = int(t[1], 16)
        if cur.get("epoch") != e:
            cur = {"epoch": e, "ts": 0, "block": int(x["blockNumber"], 16), "twap_tick": 0, "spot_tick": 0,
                   "total_nav": 0, "supply": 0, "sleeves": {}, "registered": dict(registered), "retired": dict(retired)}
            out.append(cur)
        if top == T_EPOCH:
            cur.update(twap_tick=signed(d[0]), spot_tick=signed(d[1]), total_nav=d[2], supply=d[3])
            cur["ts"] = int(x.get("blockTimestamp", "0x0"), 16)
            continue
        i = int(t[2], 16)
        s = cur["sleeves"].setdefault(i, dict(nav=0, growth=0, excess=0, score=0, record=0, weight=0, fee=0, slashed=0,
                                              burned=0))
        if top == T_SLEEVE:
            s.update(nav=d[0], growth=d[1], excess=signed(d[2]), score=signed(d[3]), record=signed(d[4]), weight=d[5])
        elif top == T_FEE:
            s["fee"] = d[0]
        else:
            s.update(slashed=d[0], burned=d[1])
    if not all(h["ts"] for h in out):
        heads = rpc_batch(url, [("eth_getBlockByNumber", [hex(h["block"]), False]) for h in out])
        for h, b in zip(out, heads):
            h["ts"] = int(b["timestamp"], 16)
    return out, names, registered, cover[0] == DEPLOY_BLOCK


def live_config(url: str, hook: str) -> dict[str, int]:
    c = words(rpc_batch(url, [("eth_call", [{"to": hook, "data": "0xc3f909d4"}, "latest"])])[0])
    return {"eta": c[9], "clamp": c[10], "floor": c[11], "cap": c[12], "prior": c[13], "threshold": c[16]}


# ---------------------------------------------------------------- the rules, recomputed

def check_history(history: list[dict], registered: dict[int, int], cfg: dict[str, int], complete: bool = True) -> dict:
    """Recompute every settlement. `registered`: sleeve -> index of the first settlement after its registration. A history
    that starts in the middle (complete=False) takes its first settlement as given and checks everything after it."""
    bad: list[str] = []
    worst = firings = fees = updates = 0
    state: dict[int, dict] = {}
    eta, floor, cap = (Decimal(cfg[k]) / WAD for k in ("eta", "floor", "cap"))
    for n, s in enumerate(history):
        e, rows = s["epoch"], s["sleeves"]
        if n and e != history[n - 1]["epoch"] + 1:
            bad.append(f"epoch {e} follows epoch {history[n - 1]['epoch']}")
        if sum(r["weight"] for r in rows.values()) != W:
            bad.append(f"epoch {e}: weights do not add up to 1")
        scores, part = [Decimal(0)] * 6, [True] + [False] * 5
        for i, r in rows.items():
            if i == 0:
                continue
            given = n == 0 and not complete
            p = state.setdefault(i, {"score": r["score"], "record": r["record"], "peak": r["record"], "out": not r["weight"]}
                                 if given else {"score": 0, "record": 0, "peak": 0, "out": False})
            if not given and s.get("registered", registered).get(i) == n:  # a new curator in this slot starts from zero
                p.update(score=0, record=0, peak=0, out=False)
            if r["growth"] > 0 and not p["out"] and not given:
                updates += 1
                x, c = r["excess"], cfg["clamp"]
                if r["score"] != p["score"] + max(-c, min(c, x)):
                    bad.append(f"epoch {e} sleeve {i}: score does not follow the clamped excess")
                if r["record"] != p["record"] + min(c, x):
                    bad.append(f"epoch {e} sleeve {i}: record does not follow the excess")
            fired = r["slashed"] > 0 or r["burned"] > 0
            if fired:
                firings += 1
                if r["record"] > -cfg["threshold"]:
                    bad.append(f"epoch {e} sleeve {i}: fired at a record above the line")
                if r["weight"]:
                    bad.append(f"epoch {e} sleeve {i}: fired but still holds weight")
                p["out"] = True
            elif not p["out"] and r["growth"] > 0 and r["record"] <= -cfg["threshold"]:
                bad.append(f"epoch {e} sleeve {i}: below the line but not fired")
            if r["fee"]:
                fees += 1
                if r["record"] <= p["peak"] and not given:
                    bad.append(f"epoch {e} sleeve {i}: a fee without a new high")
            p.update(score=r["score"], record=r["record"], peak=max(p["peak"], r["record"]))
            if i in s.get("retired", {}) and n >= s["retired"][i]:
                p["out"] = True
            if not p["out"]:
                part[i], scores[i] = True, Decimal(r["score"]) / WAD
            elif r["weight"]:
                bad.append(f"epoch {e} sleeve {i}: out of the race but holds weight")
        w = weights(scores, [Decimal(1)] + [Decimal(cfg["prior"]) / WAD] * 5, part, eta, floor, cap)
        for i, r in rows.items():
            off = abs(int((w[i] * WAD).to_integral_value()) - r["weight"])
            worst = max(worst, off)
            if off > MODEL_TOLERANCE:
                bad.append(f"epoch {e} sleeve {i}: weight differs from the model by {off}")
    return {"settlements": len(history), "updates": updates, "firings": firings, "fees": fees,
            "worst_weight_error": worst, "problems": bad}


# ---------------------------------------------------------------- one settlement in words

def pct(x: float, n: int = 1) -> str:
    return f"{x * 100:+.{n}f}%".replace("-", "−")


def price(tick: int) -> float:
    return 1.0001**tick * 1e12


def explain(history: list[dict], epoch: int, names: dict[int, str]) -> str:
    at = {h["epoch"]: n for n, h in enumerate(history)}
    if epoch not in at:
        raise SystemExit(f"no settlement for epoch {epoch}: this history has epochs {history[0]['epoch']} to "
                         f"{history[-1]['epoch']}")
    n = at[epoch]
    s, prev = history[n], history[n - 1] if n else None
    share = s["total_nav"] / s["supply"]
    out = [f"Epoch {epoch}, settled {time.strftime('%d %b %Y %H:%M', time.gmtime(s['ts']))} UTC"]
    p = price(s["twap_tick"])
    moved = f", {pct(p / price(prev['twap_tick']) - 1)} since the last settlement" if prev else ""
    out += [f"ETH at {p:,.2f} USDC (average of the last window){moved}. The vault is worth ${s['total_nav'] / 1e6:,.2f}.", "",
            f"{'':24}{'return':>9}{'vs passive':>12}{'record':>9}{'weight':>18}{'holds now':>12}"]
    notes = []
    for i in sorted(s["sleeves"]):
        r = s["sleeves"][i]
        was = prev["sleeves"].get(i) if prev else None
        name = names.get(i, f"Sleeve {i}")
        if i and not r["growth"] and not r["nav"] and not r["slashed"] and was and not was["nav"]:
            continue
        ret = pct(r["growth"] / W - 1, 2) if r["growth"] else "not scored"
        vs = pct(r["excess"] / W, 2) if i and r["growth"] else "·"
        rec = pct(r["record"] / W) if i else "·"
        wt = (f"{was['weight'] / W * 100:.1f}% → " if was else "") + f"{r['weight'] / W * 100:.1f}%"
        out.append(f"{name:24}{ret:>9}{vs:>12}{rec:>9}{wt:>18}{'$' + format(r['nav'] / 1e6, ',.2f'):>12}")
        if r["slashed"] or r["burned"]:
            notes.append(f"{name} was fired: its record of {pct(r['record'] / W)} is past the −10% line. Half its stake "
                         f"({r['slashed'] * share / 1e6:,.2f} USDC) was burned for everyone else, and its money went back "
                         "to the others in kind.")
        if r["fee"]:
            notes.append(f"{name} reached a new high against passive and earned {r['fee'] * share / 1e6:,.4f} USDC of new "
                         "shares, vesting over the next settlements.")
        if was and i and not r["slashed"] and r["weight"] and abs(r["weight"] - was["weight"]) >= 5 * 10**14:
            dirn = "more" if r["weight"] > was["weight"] else "less"
            notes.append(f"{name} now gets {dirn} of the vault: {pct(r['weight'] / W - was['weight'] / W, 2)} points of "
                         "weight.".replace("% points", " points"))
    if not notes:
        notes.append("Nobody was fired, nobody earned a fee, and no weight moved by as much as 0.05 points.")
    return "\n".join(out + [""] + notes)


def replay_history(dataset: str, run: str) -> tuple[list[dict], dict[int, str], dict[int, int]]:
    d = ROOT / "data" / "results" / dataset / run
    if not (d / "epochs.csv").exists():
        raise SystemExit(f"no replay run at {d.relative_to(ROOT)}")
    rows = lambda f: list(csv.DictReader((d / f).read_text().splitlines()))
    labels = {0: "Passive (full range)"}
    cur = json.loads((d / "run.json").read_text())["curators"]
    for c in (json.loads(cur) if isinstance(cur, str) else cur).values():
        labels[c["sleeve"]] = c["label"].split(":")[0]
    h: dict[int, dict] = {}
    for r in rows("epochs.csv"):
        h[int(r["epoch"])] = {"epoch": int(r["epoch"]), "ts": int(r["settle_ts"]), "block": int(r["settle_block"]),
                              "twap_tick": int(r["twap_tick"]), "spot_tick": int(r["spot_tick"]),
                              "total_nav": int(r["total_nav"]), "supply": int(r["share_supply"]), "sleeves": {}}
    stake: dict[int, int] = {}
    was: dict[int, str] = {}
    for r in rows("sleeves.csv"):
        i, fired = int(r["sleeve"]), r["status"] == "4" and was.get(int(r["sleeve"])) != "4"
        h[int(r["epoch"])]["sleeves"][i] = {
            "nav": int(r["nav_after"]), "growth": int(r["growth_wad"]), "excess": int(r["excess_wad"]),
            "score": int(r["score_wad"]), "record": int(r["record_wad"]), "weight": int(r["weight_wad"]),
            "fee": int(r["fee_shares"]), "slashed": stake.get(i, 0) - int(r["stake_shares"]) if fired else 0, "burned": 0}
        stake[i], was[i] = int(r["stake_shares"]), r["status"]
    return [h[e] for e in sorted(h)], labels, {i: 0 for i in labels if i}


# ---------------------------------------------------------------- commands

def verify(url: str, everything: bool) -> int:
    where = deployments()
    print(f"Contracts: comparing {len(where) - 1} with this repository's build", flush=True)
    bad = check_code(url, where)
    print("  " + (f"DIFFERENT: {', '.join(bad)}" if bad else "all equal, metadata included"))
    print("Settlements: reading " + ("every one since the deployment" if everything else f"the last {RECENT}") +
          " from the chain", flush=True)
    history, _, registered, complete = live_history(url, (lambda f: False) if everything else (lambda f: len(f) >= RECENT),
                                                    cached=False)
    r = check_history(history, registered, live_config(url, where["PodiumHook"]), complete)
    print(f"  {r['settlements']} settlements, epochs {history[0]['epoch']} to {history[-1]['epoch']}"
          + (" (all of them)" if complete else " (--all checks every one)") + ", last on "
          f"{time.strftime('%d %b %Y %H:%M', time.gmtime(history[-1]['ts']))} UTC")
    print(f"  weights: at most {r['worst_weight_error']} units in the 18th decimal from the 60-digit model")
    print(f"  {r['updates']} score and record updates, {r['firings']} firings and {r['fees']} fees, all recomputed")
    for p in r["problems"][:20]:
        print(f"  PROBLEM {p}")
    ok = not bad and not r["problems"]
    print("PASS: the live vault is this code, and it did what the rules say" if ok else "FAIL")
    return 0 if ok else 1


def try_curator(dataset: str) -> int:
    """examples/MyCurator.sol as a fourth curator beside the three scripted ones, over one tape, through the real hook."""
    tape = ROOT / "data" / "derived" / dataset / "replay" / "tape.bin"
    if not tape.exists():
        raise SystemExit(f"no tape for {dataset}: the repository has the two of data/derived, `make study-fetch` gets the rest")
    rows = tape.stat().st_size // 64
    print(f"Replaying {rows - 1:,} real swaps through the hook with your curator as the fourth (under a minute)", flush=True)
    p = subprocess.run(["forge", "test", "--match-contract", "ReplayFull"], cwd=ROOT, capture_output=True, text=True, env=dict(
        os.environ, FOUNDRY_PROFILE="replay", DATASET=dataset, RUN_ID="scratch-try", ROW_FROM="0", ROW_TO=str(rows - 1), CURATORS="4"))
    if p.returncode:
        print((p.stdout + p.stderr)[-2500:])
        return 1
    history, names, _ = replay_history(dataset, "scratch-try")
    print(scoreboard(history, names, list(csv.DictReader(
        (ROOT / "data" / "results" / dataset / "scratch-try" / "moves.csv").read_text().splitlines()))))
    return 0


def scoreboard(history: list[dict], names: dict[int, str], moves: list[dict]) -> str:
    """How every sleeve did over a whole run: its own return while it held capital, its record, its moves, its end."""
    a, z = history[0], history[-1]
    out = [f"{(z['ts'] - a['ts']) / 86400:.0f} days, price {pct(price(z['twap_tick']) / price(a['twap_tick']) - 1)}", "",
           f"{'':24}{'return':>9}{'vs passive':>12}{'moves':>7}{'refused':>9}   {'in the end'}"]
    for i in sorted(z["sleeves"]):
        g, fired = 1.0, None
        for h in history:
            r = h["sleeves"].get(i)
            if r and r["growth"]:
                g *= r["growth"] / W
            if r and r["slashed"]:
                fired = h["ts"]
        mine = [m for m in moves if int(m["sleeve"]) == i]
        end = f"fired on {time.strftime('%d %b', time.gmtime(fired))}" if fired else (
            f"holds {z['sleeves'][i]['weight'] / W * 100:.1f}% of the vault")
        out.append(f"{names.get(i, f'Sleeve {i}'):24}{pct(g - 1):>9}{pct(z['sleeves'][i]['record'] / W) if i else '·':>12}"
                   f"{sum(m['accepted'] == '1' for m in mine) if i else '·':>7}"
                   f"{sum(m['accepted'] == '0' for m in mine) if i else '·':>9}   {end}")
    share = lambda h: h["total_nav"] / h["supply"]
    return "\n".join(out + ["", f"The vault with all of them in it: {pct(share(z) / share(a) - 1)}. A curator's return stops when it is fired."])


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("command", choices=["verify", "explain", "try"])
    ap.add_argument("epoch", nargs="?", type=int, help="explain: the epoch number (default: the latest)")
    ap.add_argument("--run", help="explain a committed replay run, such as full, instead of the live vault")
    ap.add_argument("--dataset", default="mainnet-ethusdc500-26198000-26414000")
    ap.add_argument("--all", action="store_true", help="verify: check every settlement since the deployment (minutes)")
    ap.add_argument("--rpc", default=RPC)
    a = ap.parse_args(argv)
    if a.command == "verify":
        return verify(a.rpc, a.all)
    if a.command == "try":
        return try_curator(a.dataset)
    if a.run:
        history, names, _ = replay_history(a.dataset, a.run)
    else:
        first = lambda found: min(int(x["topics"][1], 16) for x in found) if found else None
        enough = (lambda f: len(f) >= 2) if a.epoch is None else (lambda f: first(f) is not None and first(f) < a.epoch)
        history, names, _, _ = live_history(a.rpc, enough, cached=True)
    print(explain(history, history[-1]["epoch"] if a.epoch is None else a.epoch, names))
    return 0


if __name__ == "__main__":
    sys.exit(main())
