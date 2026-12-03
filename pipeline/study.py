"""Every 30-day window since February 2025, through the frozen hook (docs/replay-log.md, 2026-12-03).

    python3 -m pipeline.study register     # add the windows to data/datasets.toml (idempotent)
    python3 -m pipeline.study fetch        # network: pull, pin and derive every window that is not on disk yet
    python3 -m pipeline.study crosscheck   # network: compare every swap of every window with a second operator
    python3 -m pipeline.study run          # replay every window with every curator set, then the independent checks
    python3 -m pipeline.study long         # one vault over the joined tape
    python3 -m pipeline.study follow       # the same windows and long run with a stake that covers the damage
    python3 -m pipeline.study table        # data/results/study.json, docs/study.md and the README block
    python3 -m pipeline.study bundles      # frontend/public/data: every window as a run the Replay tab can play

The windows, the runs and the questions were written down before the first replay and are not edited here to suit a
result. The new tapes are pinned by checksum but not committed (about 115 MB): `fetch` must reproduce them exactly.
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
import math
import os
import statistics
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from pipeline import common

POOL = "mainnet-ethusdc500"
POOL_INITIALISED = 21_688_545  # block of the pool's Initialize event
DATASET_A = f"{POOL}-26198000-26414000"
DATASET_B = f"{POOL}-26414001-26452000"
A_FROM = 26_198_000
STEP = 216_000
COUNT = 20
LATE = (26_452_001, 26_544_000)
JOINED = f"{POOL}-{A_FROM - STEP * COUNT}-{LATE[1]}"
SEED = 2_000_000_000  # raw USDC: the 2,000 USDC vault of every other run
FEE_VALUES = [500, 625]  # LP fee alone, and with the 125 protocol fee switched on during 2026

# run: (curators, learning rate in bps of the frozen one, demotion on)
RUNS = {
    "three": (3, 10_000, True),
    "three-flat": (3, 0, True),
    "five": (5, 10_000, True),
    "five-flat": (5, 0, True),
    "five-solo": (5, 0, False),
}
LONG_RUNS = ["three", "three-flat", "five", "five-flat"]
# The follow-up of 2026-12-03, learning and demotion on: (curators, stake in bps of the seed shares, entry prior in bps)
FOLLOW = {
    "three-stake3": (3, 300, 2_500),
    "three-entry5": (3, 100, 600),
    "five-stake3": (5, 300, 2_500),
    "five-entry5": (5, 100, 600),
}
TOO_DEEP = "vault liquidity exceeded 10%"  # the harness's own assertion message


# ---------------------------------------------------------------- the registered windows

def windows() -> list[tuple[int, int]]:
    """The 20 complete windows before dataset A, oldest first."""
    return [(A_FROM - STEP * k, A_FROM - STEP * (k - 1) - 1) for k in range(COUNT, 0, -1)]


def dataset_id(b: tuple[int, int]) -> str:
    return f"{POOL}-{b[0]}-{b[1]}"


def study_ids() -> list[str]:
    return [dataset_id(w) for w in windows()]


def all_ids() -> list[str]:
    """In block order: the 20 windows, then datasets A and B and the late window."""
    return study_ids() + [DATASET_A, DATASET_B, dataset_id(LATE)]


def registry_text(blocks: tuple[int, int], what: str) -> str:
    """One datasets.toml table: dataset A's pool, another block range."""
    a = common.load_dataset(DATASET_A)
    cur = lambda c: f'{{ address = "{c["address"]}", symbol = "{c["symbol"]}", decimals = {c["decimals"]} }}'
    return "\n".join([
        f"[{dataset_id(blocks)}]",
        f'label        = "Ethereum mainnet · v4 ETH/USDC 0.05% · {what}"',
        f'chain_id     = {a["chain_id"]}',
        f'pool_manager = "{a["pool_manager"]}"',
        f'position_manager = "{a["position_manager"]}"',
        f'pool_id      = "{a["pool_id"]}"',
        f'currency0    = {cur(a["currency0"])}',
        f'currency1    = {cur(a["currency1"])}',
        f'fee          = {a["fee"]}',
        f'tick_spacing = {a["tick_spacing"]}',
        f'hooks        = "{a["hooks"]}"',
        f"from_block   = {blocks[0]}",
        f"to_block     = {blocks[1]}",
        "header_every = 7200",
        f"fee_values   = {FEE_VALUES}",
    ]) + "\n"


def register() -> None:
    path = common.DATA / "datasets.toml"
    known = common.load_registry()
    new = [(w, f"study window {i:02d}") for i, w in enumerate(windows(), 1)] + [(LATE, "late window")]
    text = path.read_text().rstrip("\n") + "\n"
    added = 0
    for blocks, what in new:
        if dataset_id(blocks) not in known:
            text += "\n" + registry_text(blocks, what)
            added += 1
    path.write_text(text)
    print(f"{added} windows added to the registry, {len(new) - added} already there")


# ---------------------------------------------------------------- network stages

def fetch() -> int:
    from pipeline import derive, fetch as f
    failed = []
    for i, ds in enumerate(study_ids() + [dataset_id(LATE)], 1):
        t = time.time()
        if not (common.tape_dir(ds) / "manifest.json").exists():
            try:
                f.main(["--dataset", ds])
            except SystemExit as e:
                print(f"{ds}: {e}", file=sys.stderr)
                failed.append(ds)
                continue
        if not (common.derived_dir(ds) / "replay" / "fixture.json").exists():
            derive.derive(ds, common.derived_dir(ds))
        print(f"== {i}/21 {ds} ready ({time.time() - t:.0f}s)", flush=True)
    print(f"failed: {failed}" if failed else "every window fetched and derived")
    return 1 if failed else 0


def crosscheck() -> int:
    from pipeline import crosscheck as c
    failed = []
    for ds in study_ids() + [dataset_id(LATE)]:
        path = common.tape_dir(ds) / "manifest.json"
        if not path.exists():
            failed.append(f"{ds}: not fetched yet")
            continue
        man = json.loads(path.read_text())
        done = [s for s in man["sources"] if s.get("role") == "cross-check"]
        if done and not any(done[0][k] for k in ("missing", "extra", "mismatched")):
            continue
        if c.main(["--dataset", ds]):
            failed.append(ds)
    print(f"failed: {failed}" if failed else "every window matches the second operator")
    return 1 if failed else 0


# ---------------------------------------------------------------- replay

def n_rows(ds: str) -> int:
    return (common.derived_dir(ds) / "replay" / "tape.bin").stat().st_size // 64


def _provenance() -> dict[str, str]:
    """The commit and compiler for run.json; `+` marks a working tree with uncommitted changes."""
    out = lambda *a: subprocess.run(a, cwd=common.ROOT, capture_output=True, text=True).stdout.strip()
    dirty = "+" if out("git", "status", "--porcelain", "src", "test") else ""
    return {"GIT_COMMIT": out("git", "rev-parse", "HEAD") + dirty, "FORGE_VERSION": out("forge", "--version").split("\n")[0]}


def env_for(run: str) -> dict[str, str]:
    """The settings a registered run differs by, as the harness's environment variables."""
    stake, prior = 100, 2_500
    if run in RUNS:
        curators, eta, firing = RUNS[run]
    else:
        (curators, stake, prior), eta, firing = FOLLOW[run], 10_000, True
    return {"CURATORS": str(curators), "ETA_MULT_BPS": str(eta), "NO_FIRING": str(not firing).lower(),
            "STAKE_BPS": str(stake), "ENTRY_PRIOR_BPS": str(prior)}


def replay(ds: str, run: str, seed: int) -> str:
    """Replay one run. Returns "" on success, or the reason the harness refused it."""
    env = dict(os.environ, FOUNDRY_PROFILE="replay", DATASET=ds, RUN_ID=run, ROW_FROM="0", ROW_TO=str(n_rows(ds) - 1),
               SEED_TOKEN1=str(seed), **env_for(run), **_provenance())
    p = subprocess.run(["forge", "test", "--match-contract", "ReplayFull"], cwd=common.ROOT, env=env,
                       capture_output=True, text=True)
    if p.returncode == 0:
        return ""
    out = p.stdout + p.stderr
    return TOO_DEEP if TOO_DEEP in out else out[-2000:]


def check(ds: str, run: str) -> bool:
    p = subprocess.run([sys.executable, "-m", "sim.reference", "--dataset", ds, "--run", run], cwd=common.ROOT,
                       capture_output=True, text=True)
    if p.returncode:
        print(f"{ds} {run}: independent checks FAILED\n{p.stdout}{p.stderr}", file=sys.stderr)
    return p.returncode == 0


def run_window(ds: str) -> str:
    """All runs of one window with one seed (halved for the whole window if the vault is too deep for the pool)."""
    t = time.time()
    seed = SEED
    while True:
        bad = ""
        for run in RUNS:
            bad = replay(ds, run, seed)
            if bad:
                break
        if bad != TOO_DEEP:
            break
        seed //= 2
    if bad:
        return f"{ds}: {run} failed: {bad}"
    ok = all(check(ds, run) for run in RUNS)
    print(f"== {ds}: {len(RUNS)} runs, seed {seed // 10**6} USDC, checks {'ok' if ok else 'FAILED'} "
          f"({time.time() - t:.0f}s)", flush=True)
    return "" if ok else f"{ds}: checks failed"


def run(jobs: int) -> int:
    todo = [ds for ds in all_ids() if not all((common.results_dir(ds, r) / "checks.json").exists() for r in RUNS)]
    ready = [ds for ds in todo if (common.derived_dir(ds) / "replay" / "fixture.json").exists()]
    with ThreadPoolExecutor(jobs) as pool:
        bad = [b for b in pool.map(run_window, ready) if b]
    bad += [f"{ds}: not fetched yet" for ds in todo if ds not in ready]
    print("\n".join(bad) if bad else "every window replayed and checked")
    return 1 if bad else 0


# ---------------------------------------------------------------- the joined tape

def join() -> None:
    out = common.derived_dir(JOINED) / "replay"
    out.mkdir(parents=True, exist_ok=True)
    h, pins, rows = hashlib.sha256(), [], 0
    with open(out / "tape.bin", "wb") as f:
        for ds in all_ids():
            blob = (common.derived_dir(ds) / "replay" / "tape.bin").read_bytes()
            fx = json.loads((common.derived_dir(ds) / "replay" / "fixture.json").read_text())
            if hashlib.sha256(blob).hexdigest() != fx["tape_bin_sha256"]:
                raise SystemExit(f"{ds}: tape.bin does not match its fixture")
            f.write(blob)
            h.update(blob)
            rows += len(blob) // 64
            pins.append(fx["swaps_sha256"])
    common.write_json(out / "fixture.json", {
        "dataset": JOINED, "layout_version": 1, "record_bytes": 64, "records": rows, "parts": all_ids(),
        "tape_bin_sha256": h.hexdigest(), "swaps_sha256": hashlib.sha256("".join(pins).encode()).hexdigest()})
    print(f"joined {rows:,} rows")


def long_run(jobs: int) -> int:
    join()
    seed = SEED
    while True:
        with ThreadPoolExecutor(jobs) as pool:
            res = list(pool.map(lambda r: replay(JOINED, r, seed), LONG_RUNS))
        if TOO_DEEP not in res:
            break
        seed //= 2
        print(f"vault too deep for the pool somewhere: seed halved to {seed // 10**6} USDC", flush=True)
    for r, bad in zip(LONG_RUNS, res):
        print(f"long {r}: {'ok' if not bad else bad}")
    return 1 if any(res) else 0


def follow(jobs: int) -> int:
    """The follow-up runs: every window, then the long run, each with the seed the window's frozen run used."""
    def one(ds: str) -> str:
        t = time.time()
        seed = int(json.loads((common.results_dir(ds, "three") / "run.json").read_text())["seed"]["value_token1_raw"])
        for r in FOLLOW:
            if not (common.results_dir(ds, r) / "checks.json").exists():
                bad = replay(ds, r, seed)
                if bad or not check(ds, r):
                    return f"{ds} {r}: {bad or 'checks failed'}"
        print(f"== {ds}: {len(FOLLOW)} follow-up runs, checks ok ({time.time() - t:.0f}s)", flush=True)
        return ""
    with ThreadPoolExecutor(jobs) as pool:
        bad = [b for b in pool.map(one, all_ids()) if b]
    if not bad:
        seed = int(json.loads((common.results_dir(JOINED, "three") / "run.json").read_text())["seed"]["value_token1_raw"])
        with ThreadPoolExecutor(min(jobs, 2)) as pool:
            res = list(pool.map(lambda r: replay(JOINED, r, seed), FOLLOW))
        bad = [f"long {r}: {b}" for r, b in zip(FOLLOW, res) if b]
    print("\n".join(bad) if bad else "every follow-up run done")
    return 1 if bad else 0


# ---------------------------------------------------------------- figures

def _rows(p: Path) -> list[dict]:
    with open(p) as f:
        return list(csv.DictReader(f))


def brief(ds: str, run: str) -> dict:
    """A run's returns over its first-to-last settlement window: the same products as pipeline.report."""
    d = common.results_dir(ds, run)
    epochs = _rows(d / "epochs.csv")
    per: dict[int, dict] = {}
    for r in _rows(d / "sleeves.csv"):
        c = per.setdefault(int(r["curator_id"]), {"log": 0.0, "status": 1})
        if int(r["growth_wad"]) > 0:
            c["log"] += math.log(int(r["growth_wad"]) / 10**18)
        c["status"] = int(r["status"])
    rj = json.loads((d / "run.json").read_text())
    return {
        "vault": math.exp(sum(math.log(int(e["vault_growth_wad"]) / 10**18) for e in epochs[1:])) - 1,
        "sleeves": {str(i): math.exp(c["log"]) - 1 for i, c in sorted(per.items())},
        "demoted": [str(i) for i, c in sorted(per.items()) if c["status"] == 4],
        "settlements": rj["counts"]["settlements"], "moves": rj["counts"]["moves_accepted"],
        "seed_usdc": int(rj["seed"]["value_token1_raw"]) // 10**6,
        "price": [1.0001 ** int(epochs[i]["twap_tick"]) * 1e12 for i in (0, -1)],
        "ts": [int(epochs[i]["settle_ts"]) for i in (0, -1)],
    }


def market(ds: str) -> dict:
    """Swaps, volume and hourly volatility of a window, from its packed tape."""
    from pipeline.derive import unpack_record
    blob = (common.derived_dir(ds) / "replay" / "tape.bin").read_bytes()
    hours, vol, n = {}, 0, len(blob) // 64
    for i in range(n):
        _, ts, sp, _, amt = unpack_record(blob[i * 64:i * 64 + 64])
        hours[ts // 3600] = 2 * math.log(sp)
        vol += amt
    k = sorted(hours)
    r = [(hours[b] - hours[a]) / math.sqrt(b - a) for a, b in zip(k, k[1:])]
    return {"swaps": n, "volume_usdc": vol / 1e6,
            "volatility": math.sqrt(sum(x * x for x in r) / len(r) * 8760)}


def compare(a: list[float], b: list[float]) -> dict:
    """How often a beats b, and by how much."""
    d = [x - y for x, y in zip(a, b)]
    return {"wins": sum(x > 0 for x in d), "n": len(d), "mean": statistics.mean(d), "median": statistics.median(d),
            "min": min(d), "max": max(d)}


def collect(ds: str) -> dict:
    b = {r: brief(ds, r) for r in RUNS}
    chk = json.loads((common.results_dir(ds, "three") / "checks.json").read_text())
    solo = {k: v for k, v in b["five-solo"]["sleeves"].items() if k != "0"}
    man = json.loads((common.tape_dir(ds) / "manifest.json").read_text())
    cross = next((s for s in man["sources"] if s.get("role") == "cross-check"), None)
    return {
        "dataset": ds, "from_ts": b["three"]["ts"][0], "to_ts": b["three"]["ts"][1],
        "eth_change": b["three"]["price"][1] / b["three"]["price"][0] - 1, **market(ds),
        "vault": {r: b[r]["vault"] for r in RUNS}, "passive_lp": chk["standalone_passive_lp"]["return"],
        "passive_sleeve": b["three"]["sleeves"]["0"], "curators_alone": solo,
        "average_of_three": statistics.mean(solo[k] for k in "123"), "average_of_five": statistics.mean(solo.values()),
        "demoted": {r: b[r]["demoted"] for r in ("three", "five")}, "seed_usdc": b["three"]["seed_usdc"],
        "settlements": b["three"]["settlements"],
        "cross_check": None if cross is None else {k: cross[k] for k in ("host", "missing", "extra", "mismatched")},
        "checks_ok": all(json.loads((common.results_dir(ds, r) / "checks.json").read_text())["must_pass"] for r in RUNS),
        "follow": {r: {k: brief(ds, r)[k] for k in ("vault", "demoted")} for r in FOLLOW
                   if (common.results_dir(ds, r) / "checks.json").exists()},
    }


def big_moves(ws: list[dict]) -> dict:
    """Not registered, found after the fact: the vault's distance from the passive LP against the size of ETH's move."""
    gap = lambda w: w["vault"]["three"] - w["passive_lp"]
    mean = lambda xs: statistics.mean(gap(w) for w in xs)
    by, half, n = sorted(ws, key=lambda w: abs(w["eth_change"])), len(ws) // 2, len(ws)
    rank = lambda xs: [sorted(xs).index(x) for x in xs]
    d2 = sum((i - j) ** 2 for i, j in zip(rank([abs(w["eth_change"]) for w in ws]), rank([gap(w) for w in ws])))
    up, down = [w for w in ws if w["eth_change"] > 0], [w for w in ws if w["eth_change"] <= 0]
    return {"half": half, "calm": mean(by[:half]), "calm_up_to": abs(by[half - 1]["eth_change"]),
            "wild": mean(by[half:]), "wild_from": abs(by[half]["eth_change"]), "rank_correlation": 1 - 6 * d2 / (n * (n * n - 1)),
            "up": mean(up), "n_up": len(up), "down": mean(down), "n_down": len(down)}


def answers(ws: list[dict]) -> dict:
    out = {}
    for s, avg in (("three", "average_of_three"), ("five", "average_of_five")):
        v = [w["vault"][s] for w in ws]
        ids = "123" if s == "three" else "12345"
        worst = [min(w["curators_alone"][k] for k in ids) for w in ws]
        best = [max(w["curators_alone"][k] for k in ids) for w in ws]
        lp = [w["passive_lp"] for w in ws]
        rest = [statistics.mean(w["curators_alone"][k] for k in ids if k != "3") for w in ws]
        out[s] = {
            "vs_average_curator": compare(v, [w[avg] for w in ws]),
            "vs_passive_lp": compare(v, lp),
            "learning": compare(v, [w["vault"][f"{s}-flat"] for w in ws]),
            "vs_worst_curator": compare(v, worst), "vs_best_curator": compare(v, best),
            "mean_vault": statistics.mean(v), "mean_worst_curator": statistics.mean(worst),
            "worst_vault": min(v), "worst_curator": min(worst),
            "demotions": sum(len(w["demoted"][s]) for w in ws),
            "mean_passive_lp": statistics.mean(lp), "worst_passive_lp": min(lp),
            # Not registered: added after seeing the results, from the registered runs.
            "after_vs_average_without_reckless": compare(v, rest),
        }
    out["five"]["after_firing"] = compare([w["vault"]["five-flat"] for w in ws], [w["vault"]["five-solo"] for w in ws])
    out["three"]["after_big_moves"] = big_moves(ws)
    return out


def follow_answers(ws: list[dict]) -> dict:
    """The follow-up's questions: each setting against the standalone passive LP and against the frozen design."""
    out = {}
    for r in FOLLOW:
        v = [w["follow"][r]["vault"] for w in ws]
        out[r] = {"vs_passive_lp": compare(v, [w["passive_lp"] for w in ws]),
                  "vs_frozen": compare(v, [w["vault"][r.split("-")[0]] for w in ws]),
                  "mean_vault": statistics.mean(v), "worst_vault": min(v),
                  "demotions": sum(len(w["follow"][r]["demoted"]) for w in ws)}
    return out


def long_figures() -> dict | None:
    if not all((common.results_dir(JOINED, r) / "run.json").exists() for r in LONG_RUNS):
        return None
    from sim import checks
    b = {r: brief(JOINED, r) for r in LONG_RUNS}
    d = common.results_dir(JOINED, "three")
    blob = (common.derived_dir(JOINED) / "replay" / "tape.bin").read_bytes()
    tape = [int.from_bytes(blob[i + 9:i + 29], "big") for i in range(0, len(blob), 64)]
    lp = checks.standalone_lp(json.loads((d / "run.json").read_text()), _rows(d / "epochs.csv"), tape)
    return {"dataset": JOINED, "rows": len(tape), "from_ts": b["three"]["ts"][0], "to_ts": b["three"]["ts"][1],
            "eth_change": b["three"]["price"][1] / b["three"]["price"][0] - 1, "passive_lp": lp["return"],
            "runs": b, "follow": {r: brief(JOINED, r)["vault"] for r in FOLLOW
                                  if (common.results_dir(JOINED, r) / "run.json").exists()}}


def _pct(x: float) -> str:
    return f"{x * 100:+.2f}%"


def _day(ts: int) -> str:
    return time.strftime("%Y-%m-%d", time.gmtime(ts))


def _vs(c: dict) -> str:
    return (f"{c['wins']} of {c['n']} (mean {c['mean'] * 100:+.2f} points, median {c['median'] * 100:+.2f}, "
            f"from {c['min'] * 100:+.2f} to {c['max'] * 100:+.2f})")


def big_moves_text(m: dict) -> str:
    pts = lambda x: f"{abs(x) * 100:.2f}"
    return (f"**When does the vault trail? †** Mostly when ETH moves a lot, in either direction. In the {m['half']} windows with "
            f"the smallest move (up to {m['calm_up_to'] * 100:.1f}%) it was {pts(m['calm'])} points behind the passive LP on "
            f"average, in the {m['half']} with the largest (from {m['wild_from'] * 100:.1f}%) {pts(m['wild'])}. The rank "
            f"correlation between the size of the move and the gap is {m['rank_correlation']:.2f}. Rising and falling windows "
            f"were about the same ({pts(m['up'])} behind over {m['n_up']}, {pts(m['down'])} over {m['n_down']}). That is what "
            "narrow ranges do: a big move leaves them behind, and the hook never swaps to catch up.").replace(" -0", " −0")


def readme_block(d: dict) -> str:
    w, a, n = d["windows"], d["answers"], len(d["windows"])
    three, five = a["three"], a["five"]
    row = lambda name, f: f"| {name} | {f(three)} | {f(five)} |"
    out = [
        f"**{n} windows of 30 days, {_day(w[0]['from_ts'])} to {_day(w[-1]['to_ts'])}: "
        f"{sum(x['swaps'] for x in w):,} real swaps and {sum(x['volume_usdc'] for x in w) / 1e9:,.2f}B USDC of volume "
        f"through the same frozen hook.** ETH moved between {_pct(min(x['eth_change'] for x in w))} and "
        f"{_pct(max(x['eth_change'] for x in w))} per window ({sum(x['eth_change'] > 0 for x in w)} up, "
        f"{sum(x['eth_change'] <= 0 for x in w)} down).",
        "",
        "![The vault, the average curator and the spread of curators against a passive LP, window by window]"
        "(docs/study.svg)",
        "",
        "| Over the 20 windows | Three curators (the frozen set) | Five curators |",
        "|---|---|---|",
        row("Vault beat the average curator", lambda s: _vs(s["vs_average_curator"])),
        row("The same, leaving the reckless bot out †", lambda s: _vs(s["after_vs_average_without_reckless"])),
        row("Vault beat the standalone passive LP", lambda s: _vs(s["vs_passive_lp"])),
        row("Learning beat fixed weights", lambda s: _vs(s["learning"])),
        row("Firing beat never firing †", lambda s: _vs(s["after_firing"]) if "after_firing" in s else "not run"),
        row("Mean return: vault / passive LP / worst curator", lambda s: f"{_pct(s['mean_vault'])} / "
            f"{_pct(s['mean_passive_lp'])} / {_pct(s['mean_worst_curator'])}"),
        row("Worst window: vault / passive LP / worst curator", lambda s: f"{_pct(s['worst_vault'])} / "
            f"{_pct(s['worst_passive_lp'])} / {_pct(s['worst_curator'])}"),
        row("Demotions", lambda s: str(s["demotions"])),
        "",
        "† Not one of the registered questions: added after seeing the results, from the registered runs.",
        "", big_moves_text(three["after_big_moves"]),
    ]
    if d["long"]:
        g, r = d["long"], d["long"]["runs"]
        out += ["", f"**One vault, never reset, {_day(g['from_ts'])} to {_day(g['to_ts'])}** ({g['rows']:,} swaps, ETH "
                f"{_pct(g['eth_change'])}): vault {_pct(r['three']['vault'])} with three curators "
                f"({_pct(r['three-flat']['vault'])} with learning off) and {_pct(r['five']['vault'])} with five "
                f"({_pct(r['five-flat']['vault'])} with learning off); standalone passive LP {_pct(g['passive_lp'])}."]
    if "follow" in a:
        out += ["", *follow_table(d)]
    out += ["", "Every window, curator by curator: [`docs/study.md`](docs/study.md). The windows, runs and questions were "
            "written down before the first replay ([`docs/replay-log.md`](docs/replay-log.md), 2026-12-03). Generated by "
            "`python3 -m pipeline.study table`; do not edit by hand."]
    return "\n".join(out)


def follow_table(d: dict) -> list[str]:
    """The follow-up of 2026-12-03: a burned half-stake that covers what a curator costs before it is fired."""
    a, f, g = d["answers"], d["answers"]["follow"], d["long"]
    short = lambda c: f"{c['wins']} of {c['n']}, mean {c['mean'] * 100:+.2f}, median {c['median'] * 100:+.2f}"
    name = {"three": "Three curators", "five": "Five curators"}
    weight = {("three", 2500): "14.3%", ("five", 2500): "11.1%", ("three", 600): "5.1%", ("five", 600): "4.6%"}
    out = ["**Follow-up: a stake that covers the damage.** Registered after the study and before these runs. They use the "
           "same windows that suggested the change, so this is not out-of-sample evidence. Wins and differences are in "
           "points per window.", "",
           "| Setting | Against the standalone passive LP | Against the frozen design | Long run |", "|---|---|---|---|"]
    for s in ("three", "five"):
        out.append(f"| {name[s]}, frozen: stake 1%, entry weight {weight[s, 2500]} | {short(a[s]['vs_passive_lp'])} | | "
                   f"{_pct(g['runs'][s]['vault'])} |")
        for r in (f"{s}-stake3", f"{s}-entry5"):
            _, stake, prior = FOLLOW[r]
            out.append(f"| {name[s]}: stake {stake / 100:.0f}%, entry weight {weight[s, prior]} | "
                       f"{short(f[r]['vs_passive_lp'])} | {short(f[r]['vs_frozen'])} | {_pct(g['follow'][r])} |")
    out.append(f"| Standalone passive LP | | | {_pct(g['passive_lp'])} |")
    return out


def follow_windows(ws: list[dict]) -> list[str]:
    head = ["Passive LP", "Frozen (3)", "Stake 3% (3)", "Entry 5% (3)", "Frozen (5)", "Stake 3% (5)", "Entry 5% (5)"]
    out = ["| Window | " + " | ".join(head) + " |", "|" + "---|" * 8]
    for w in ws:
        v = [w["passive_lp"], w["vault"]["three"], w["follow"]["three-stake3"]["vault"], w["follow"]["three-entry5"]["vault"],
             w["vault"]["five"], w["follow"]["five-stake3"]["vault"], w["follow"]["five-entry5"]["vault"]]
        out.append(f"| {_day(w['from_ts'])} to {_day(w['to_ts'])} | " + " | ".join(_pct(x) for x in v) + " |")
    return out


def window_table(ws: list[dict]) -> list[str]:
    name = {"1": "Steady", "2": "Set and forget", "3": "Reckless", "4": "Cautious", "5": "Adaptive"}
    out = ["| Window | ETH | Volatility | Swaps | Vault (3) | Vault (5) | Passive LP | " + " | ".join(name.values())
           + " | Demoted in 3 / 5 | Seed |", "|" + "---|" * 14]
    for w in ws:
        gone = " / ".join(", ".join(name[i] for i in w["demoted"][s]) or "none" for s in ("three", "five"))
        out.append(f"| {_day(w['from_ts'])} to {_day(w['to_ts'])} | {_pct(w['eth_change'])} | {w['volatility'] * 100:.0f}% | "
                   f"{w['swaps']:,} | {_pct(w['vault']['three'])} | {_pct(w['vault']['five'])} | {_pct(w['passive_lp'])} | "
                   + " | ".join(_pct(w["curators_alone"][i]) for i in name) + f" | {gone} | {w['seed_usdc']:,} |")
    return out


def chart_svg(d: dict) -> str:
    """Each window's distance from the standalone passive LP: the vault, the average curator and the spread between
    the best and the worst curator (three curators, each held for the whole window)."""
    ws = d["windows"]
    rel = [{"v": w["vault"]["three"] - w["passive_lp"], "a": w["average_of_three"] - w["passive_lp"],
            "lo": min(w["curators_alone"][k] for k in "123") - w["passive_lp"],
            "hi": max(w["curators_alone"][k] for k in "123") - w["passive_lp"]} for w in ws]
    pts = [x * 100 for r in rel for x in r.values()] + [0.0]
    step = next(s for s in (1, 2, 5, 10, 20) if (max(pts) - min(pts)) / s <= 8)
    top, bot = math.ceil(max(pts) / step) * step, math.floor(min(pts) / step) * step
    W, H, L, R, T, B = 960, 430, 58, 18, 58, 62
    x = lambda i: L + (W - L - R) * (i + 0.5) / len(ws)
    y = lambda p: T + (H - T - B) * (top - p) / (top - bot)
    ink, soft, line, pink = "#1b1b1f", "#5c5c66", "#e4e4ea", "#e0157a"
    s = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" role="img" font-family="system-ui, sans-serif" '
         'font-size="12">',
         "<title>The vault, the average curator and the spread of curators against a passive LP, window by window</title>",
         f'<rect width="{W}" height="{H}" fill="#ffffff"/>']
    for p in range(bot, top + 1, step):
        zero = p == 0
        s.append(f'<line x1="{L}" x2="{W - R}" y1="{y(p):.1f}" y2="{y(p):.1f}" stroke="{ink if zero else line}" '
                 f'stroke-width="{1.5 if zero else 1}"/>')
        label = "0" if zero else f"{p:+d}".replace("-", "−")
        s.append(f'<text x="{L - 8}" y="{y(p) + 4:.1f}" text-anchor="end" fill="{ink if zero else soft}">{label}</text>')
    for i, (w, r) in enumerate(zip(ws, rel)):
        s.append(f'<line x1="{x(i):.1f}" x2="{x(i):.1f}" y1="{y(r["hi"] * 100):.1f}" y2="{y(r["lo"] * 100):.1f}" '
                 'stroke="#c9c9d3" stroke-width="2"/>')
        s.append(f'<circle cx="{x(i):.1f}" cy="{y(r["a"] * 100):.1f}" r="4.5" fill="#ffffff" stroke="{soft}" '
                 'stroke-width="2"/>')
        s.append(f'<circle cx="{x(i):.1f}" cy="{y(r["v"] * 100):.1f}" r="5.5" fill="{pink}" stroke="#ffffff" '
                 f'stroke-width="2"><title>{_day(w["from_ts"])}: vault {r["v"] * 100:+.2f}, average curator '
                 f'{r["a"] * 100:+.2f} points against passive</title></circle>')
        if i % 2 == 0:
            s.append(f'<text x="{x(i):.1f}" y="{H - B + 20}" text-anchor="middle" fill="{soft}">'
                     f'{time.strftime("%b %y", time.gmtime(w["from_ts"]))}</text>')
    s.append(f'<text x="{L}" y="{H - 12}" fill="{soft}">Start of each 30-day window. Percentage points against a standalone '
             'full-range LP (the black line).</text>')
    key = [(f'<circle cx="6" cy="-4" r="5.5" fill="{pink}"/>', "Vault (three curators)"),
           (f'<circle cx="6" cy="-4" r="4.5" fill="#ffffff" stroke="{soft}" stroke-width="2"/>', "Average curator"),
           ('<line x1="6" x2="6" y1="-12" y2="4" stroke="#c9c9d3" stroke-width="2"/>', "Best to worst curator")]
    for i, (mark, name) in enumerate(key):
        s.append(f'<g transform="translate({L + 190 * i},30)">{mark}<text x="20" fill="{ink}">{name}</text></g>')
    return "\n".join(s + ["</svg>"]) + "\n"


def study_page(d: dict) -> str:
    return "\n".join([
        "# Every 30-day window since February 2025", "",
        "Generated by `python3 -m pipeline.study table` from `data/results/study.json`; do not edit by hand. The rules are "
        "in [`replay-log.md`](replay-log.md), entry 2026-12-03, written before any of these runs.", "",
        readme_block(d).replace("docs/study.", "study.").replace("docs/replay-log.md", "replay-log.md"), "",
        "## The 20 windows", "",
        "Each row is a fresh vault. The five curator columns are what that curator returned over the whole window with "
        "demotion off, so a depositor who picked it and stayed would have got that. The vault columns are the real design: "
        "learning and demotion on. Volatility is hourly, per year. Every return runs from the first settlement to the last.",
        "", *window_table(d["windows"]), "",
        "## Beside the 20, not counted", "",
        "Dataset A (the headline run), dataset B (the fresh window) and the days since.", "", *window_table(d["beside"]), "",
        *(["## The follow-up, window by window", "", *follow_windows(d["windows"]), "", *follow_windows(d["beside"])[2:], ""]
          if "follow" in d["answers"] else []),
        "## Make it again", "", "```bash",
        "python3 -m pipeline.study fetch && python3 -m pipeline.study crosscheck   # network, about an hour",
        "python3 -m pipeline.study run && python3 -m pipeline.study long && python3 -m pipeline.study follow",
        "python3 -m pipeline.study table && python3 -m pipeline.study bundles", "```", "",
        "The tapes are not in the repository (about 115 MB). `fetch` pulls them from public endpoints without a key and "
        "refuses to write anything that does not reproduce the checksums in `data/datasets.toml`.", ""])


def web_bundle(d: dict) -> dict:
    """What the app's Replay tab shows of the study (frontend/public/study.json)."""
    from pipeline import markets
    three, five = d["answers"]["three"], d["answers"]["five"]
    protection = markets.protection(markets.eth_usdc(d["windows"]))
    ws = [{"from": w["from_ts"], "eth": w["eth_change"], "vault": w["vault"]["three"], "passive": w["passive_lp"],
           "average": w["average_of_three"], "worst": min(w["curators_alone"][k] for k in "123"),
           "best": max(w["curators_alone"][k] for k in "123")} for w in d["windows"]]
    return {
        "windows": [{k: round(v, 6) for k, v in w.items()} for w in ws],
        "swaps": sum(w["swaps"] for w in d["windows"]), "volume_usdc": round(sum(w["volume_usdc"] for w in d["windows"])),
        "vs_average": three["vs_average_curator"], "vs_average_without_reckless": three["after_vs_average_without_reckless"],
        "vs_passive": three["vs_passive_lp"], "learning": three["learning"], "firing_five": five["after_firing"],
        "follow": {r: d["answers"]["follow"][r]["vs_passive_lp"] for r in ("three-stake3", "three-entry5")},
        "big_moves": three["after_big_moves"],
        "protection": {k: protection[k] for k in ("one_of_three", "without_reckless", "vault")},
        "long": {"from": d["long"]["from_ts"], "to": d["long"]["to_ts"], "vault": d["long"]["runs"]["three"]["vault"],
                 "passive": d["long"]["passive_lp"]},
    }


def table() -> int:
    from pipeline.report import _fill
    data = {"registered": "docs/replay-log.md, 2026-12-03", "windows": [collect(ds) for ds in study_ids()],
            "beside": [collect(ds) for ds in (DATASET_A, DATASET_B, dataset_id(LATE))], "long": long_figures()}
    data["answers"] = answers(data["windows"])
    if all(len(w["follow"]) == len(FOLLOW) for w in data["windows"] + data["beside"]) and data["long"] \
            and len(data["long"]["follow"]) == len(FOLLOW):
        data["answers"]["follow"] = follow_answers(data["windows"])
    common.write_json(common.DATA / "results" / "study.json", data)
    (common.ROOT / "docs" / "study.svg").write_text(chart_svg(data))
    if "follow" in data["answers"]:
        common.write_json(common.ROOT / "frontend" / "public" / "study.json", web_bundle(data))
    (common.ROOT / "docs" / "study.md").write_text(study_page(data))
    readme = common.ROOT / "README.md"
    readme.write_text(_fill(readme.read_text(), "study", readme_block(data)))
    print(readme_block(data))
    return 0


def bundles() -> int:
    """Every window's three-curator run (the headline run's settings) as a file the app's Replay tab can play."""
    from pipeline import report
    fe = common.ROOT / "frontend" / "public" / "data"
    for ds in study_ids() + [dataset_id(LATE)]:
        b = report.bundle(ds, "three", report.summarise(ds, "three"))
        name = _day(b["summary"]["window"]["value"][0])
        (fe / f"{name}.json").write_text(json.dumps(b, separators=(",", ":")) + "\n")
        print(f"{name}: {b['summary']['scale']['value']['swaps_replayed']:,} swaps")
    report.write_index(fe)
    return 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("command", choices=["register", "fetch", "crosscheck", "run", "long", "follow", "table", "bundles"])
    ap.add_argument("--jobs", type=int, default=2, help="replays at the same time (each needs about 1 GB)")
    a = ap.parse_args(argv)
    if a.command == "run":
        return run(a.jobs)
    if a.command == "long":
        return long_run(a.jobs)
    if a.command == "follow":
        return follow(a.jobs)
    return {"register": register, "fetch": fetch, "crosscheck": crosscheck, "table": table,
            "bundles": bundles}[a.command]() or 0


if __name__ == "__main__":
    sys.exit(main())
