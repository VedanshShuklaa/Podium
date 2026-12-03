"""Two more markets: the frozen design and the follow-up's settings on prices nobody had run (docs/replay-log.md, 2026-12-03).

    python3 -m pipeline.markets register     # add the 42 windows to data/datasets.toml (idempotent)
    python3 -m pipeline.markets fetch        # network: pull, pin and derive every window that is not on disk yet
    python3 -m pipeline.markets crosscheck   # network: compare every swap of every window with a second operator
    python3 -m pipeline.markets run          # replay every window with every registered run, then the independent checks
    python3 -m pipeline.markets table        # data/results/markets.json, docs/markets.md and two README blocks

The markets, windows, runs, questions and predictions were written down and pushed before the first replay. Like the
study's, the tapes are pinned by checksum but not committed.
"""
from __future__ import annotations

import argparse
import json
import math
import re
import statistics
import sys
import time
from concurrent.futures import ThreadPoolExecutor

from pipeline import common, study

ETH, WBTC, USDC = (
    {"address": "0x0000000000000000000000000000000000000000", "symbol": "ETH", "decimals": 18},
    {"address": "0x2260fac5e5542a773aa44fbcfedf7c193bc2c599", "symbol": "WBTC", "decimals": 8},
    {"address": "0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48", "symbol": "USDC", "decimals": 6},
)
# WBTC has 8 decimals, too few for a small vault's rounding, so the replay counts it with 18 (the amendment in the log): the
# other side of the pool is untouched, the square root of the price changes by 10^5 and the liquidity by 10^5.
UNIT = 10**10
ROOT = 10**5
# seed: the vault's starting value in raw token1, 2,000 dollars' worth as in every other run (0.02 WBTC counted with 18
# decimals, 2,000 USDC); halved at most HALVINGS times (rule (a))
MARKETS = {
    "ethwbtc": {"name": "ETH/WBTC", "currency0": ETH, "currency1": WBTC, "seed": 2 * 10**16,
                "pool_id": "0x599326d9cd5e1ea0893305c87d5ec3199e7f05e94d72159f35dea381479a615e"},
    "wbtcusdc": {"name": "WBTC/USDC", "currency0": WBTC, "currency1": USDC, "seed": 2 * 10**9,
                 "pool_id": "0x3ea74c37fbb79dfcd6d760870f0f4e00cf4c3960b3259d0d43f211c0547394c1"},
}
HALVINGS = 4
RUNS = ["three", "three-entry5", "three-stake3", "five-solo"]


def windows() -> list[tuple[int, int]]:
    """The study's 20 windows and the headline month's blocks."""
    return study.windows() + [(study.A_FROM, study.A_FROM + study.STEP - 1)]


def dataset_id(market: str, w: tuple[int, int]) -> str:
    return f"mainnet-{market}500-{w[0]}-{w[1]}"


def all_ids(market: str | None = None) -> list[str]:
    return [dataset_id(m, w) for m in MARKETS if market in (None, m) for w in windows()]


def market_of(ds: str) -> str:
    return ds.split("-")[1].removesuffix("500")


# ---------------------------------------------------------------- registry and network

def registry_text(market: str, w: tuple[int, int], what: str) -> str:
    a, m = common.load_dataset(study.DATASET_A), MARKETS[market]
    cur = lambda c: f'{{ address = "{c["address"]}", symbol = "{c["symbol"]}", decimals = {c["decimals"]} }}'
    return "\n".join([
        f"[{dataset_id(market, w)}]",
        f'label        = "Ethereum mainnet · v4 {m["name"]} 0.05% · {what}"',
        f'chain_id     = {a["chain_id"]}', f'pool_manager = "{a["pool_manager"]}"',
        f'position_manager = "{a["position_manager"]}"', f'pool_id      = "{m["pool_id"]}"',
        f'currency0    = {cur(m["currency0"])}', f'currency1    = {cur(m["currency1"])}',
        f'fee          = {a["fee"]}', f'tick_spacing = {a["tick_spacing"]}', f'hooks        = "{a["hooks"]}"',
        f"from_block   = {w[0]}", f"to_block     = {w[1]}", "header_every = 7200", f"fee_values   = {study.FEE_VALUES}"]) + "\n"


def register() -> int:
    path, known, added = common.DATA / "datasets.toml", common.load_registry(), 0
    text = path.read_text().rstrip("\n") + "\n"
    for m in MARKETS:
        for i, w in enumerate(windows(), 1):
            if dataset_id(m, w) not in known:
                text += "\n" + registry_text(m, w, f"market window {i:02d}")
                added += 1
    path.write_text(text)
    print(f"{added} windows added to the registry, {len(all_ids()) - added} already there")
    return 0


def rescale(ds: str) -> None:
    """Rewrite the derived tape with WBTC counted in units 10^10 times smaller. Every price ratio stays exactly what it was."""
    from pipeline.derive import pack_record, unpack_record
    d = common.derived_dir(ds) / "replay"
    fx = json.loads((d / "fixture.json").read_text())
    if fx.get("wbtc_decimals"):
        return
    blob, out = (d / "tape.bin").read_bytes(), bytearray()
    quote = MARKETS[market_of(ds)]["currency1"] is WBTC  # WBTC is token1: the price rises by 10^10, else it falls by 10^10
    for i in range(0, len(blob), 64):
        block, ts, sp, liq, amt = unpack_record(blob[i:i + 64])
        out += pack_record(block, ts, sp * ROOT if quote else sp // ROOT, liq * ROOT, amt * UNIT if quote else amt)
    (d / "tape.bin").write_bytes(bytes(out))
    fx.update(wbtc_decimals=18, tape_bin_sha256=common.sha256_file(d / "tape.bin"))
    for k in ("head", "tail", "fee_growth"):  # these describe the unscaled tape, and only dataset A's tests read them
        fx.pop(k, None)
    common.write_json(d / "fixture.json", fx)


def fetch() -> int:
    from pipeline import derive, fetch as f
    failed = []
    for i, ds in enumerate(all_ids(), 1):
        t = time.time()
        try:
            if not (common.tape_dir(ds) / "manifest.json").exists():
                f.main(["--dataset", ds])
            if not (common.derived_dir(ds) / "replay" / "fixture.json").exists():
                derive.derive(ds, common.derived_dir(ds))
            rescale(ds)
        except (SystemExit, IndexError, ValueError) as e:
            print(f"{ds}: {type(e).__name__} {e}", file=sys.stderr, flush=True)
            failed.append(ds)
            continue
        print(f"== {i}/{len(all_ids())} {ds} ready ({time.time() - t:.0f}s)", flush=True)
    print(f"failed: {failed}" if failed else "every window fetched and derived")
    return 1 if failed else 0


def crosscheck() -> int:
    from pipeline import crosscheck as c
    failed = []
    for ds in all_ids():
        path = common.tape_dir(ds) / "manifest.json"
        if not path.exists():
            failed.append(f"{ds}: not fetched")
            continue
        done = [s for s in json.loads(path.read_text())["sources"] if s.get("role") == "cross-check"]
        if (not done or any(done[0][k] for k in ("missing", "extra", "mismatched"))) and c.main(["--dataset", ds]):
            failed.append(ds)
    print(f"failed: {failed}" if failed else "every window matches the second operator")
    return 1 if failed else 0


# ---------------------------------------------------------------- replay

LEFT_OUT = common.DATA / "results" / "markets-left-out.json"


def run_window(ds: str) -> str:
    """Every run of one window with one seed, halved for all of them while the vault is too deep for the pool. Returns ""
    or why the window is left out."""
    if all((common.results_dir(ds, r) / "checks.json").exists() for r in RUNS):
        return ""
    t, start = time.time(), MARKETS[market_of(ds)]["seed"]
    rescale(ds)
    blob = (common.derived_dir(ds) / "replay" / "tape.bin").read_bytes()
    if any(blob[i + 32:i + 48] == bytes(16) for i in range(0, len(blob), 64)):
        why = "the real pool held no liquidity at all after at least one swap"
        print(f"== {ds}: LEFT OUT: {why}", flush=True)
        return why
    halvings, i = 0, 0
    while i < len(RUNS):
        bad = study.replay(ds, RUNS[i], start >> halvings)
        if not bad:
            i += 1
            continue
        if bad != study.TOO_DEEP:
            found = re.search(r"\[FAIL: (.*?)\] test_replay", bad)
            return f"{RUNS[i]}: {found.group(1) if found else bad[-600:]}"
        # The vault's share of the pool goes with its size, so the number of halvings follows from this run's largest share.
        share = int(json.loads((common.results_dir(ds, RUNS[i]) / "run.json").read_text())["liquidity_share"]["max_wad"]) / 10**18
        halvings += max(1, math.ceil(math.log2(share / 0.1)))
        if halvings > HALVINGS:
            why = f"at its thinnest the real pool was so empty that the vault would be more than 10% of it even at a {2**HALVINGS}th of the seed"
            print(f"== {ds}: LEFT OUT: {why} ({share * 100:,.0f}% at this seed)", flush=True)
            return why
        i = 0  # one seed for every run of the window
    ok = [study.check(ds, r) for r in RUNS]
    print(f"== {ds}: {len(RUNS)} runs, seed {start >> halvings:,} raw ({2**halvings}x smaller), checks "
          f"{'ok' if all(ok) else 'FAILED ' + str(ok)} ({time.time() - t:.0f}s)", flush=True)
    return "" if all(ok) else "an independent check failed"


def run(jobs: int) -> int:
    ids = all_ids()
    fetched = lambda ds: (common.derived_dir(ds) / "replay" / "fixture.json").exists()
    with ThreadPoolExecutor(jobs) as pool:
        why = dict(zip(ids, pool.map(lambda ds: run_window(ds) if fetched(ds) else "not fetched", ids)))
    bad = {ds: w[-600:] for ds, w in why.items() if w}
    common.write_json(LEFT_OUT, bad)
    print("\n".join(f"{ds}: {w}" for ds, w in bad.items()) if bad else "every window replayed and checked")
    return 1 if bad else 0


# ---------------------------------------------------------------- figures

def collect(ds: str) -> dict:
    b = {r: study.brief(ds, r) for r in RUNS}
    chk = json.loads((common.results_dir(ds, "three") / "checks.json").read_text())
    cross = next((s for s in json.loads((common.tape_dir(ds) / "manifest.json").read_text())["sources"]
                  if s.get("role") == "cross-check"), None)
    seed = int(json.loads((common.results_dir(ds, "three") / "run.json").read_text())["seed"]["value_token1_raw"])
    return {
        "dataset": ds, "from_ts": b["three"]["ts"][0], "to_ts": b["three"]["ts"][1],
        "price_change": b["three"]["price"][1] / b["three"]["price"][0] - 1,
        "swaps": study.n_rows(ds), "passive_lp": chk["standalone_passive_lp"]["return"],
        "vault": {r: b[r]["vault"] for r in RUNS if r != "five-solo"},
        "curators_alone": {k: v for k, v in b["five-solo"]["sleeves"].items() if k != "0"},
        "demoted": {r: b[r]["demoted"] for r in RUNS if r != "five-solo"}, "seed_token1_raw": seed,
        "cross_check": None if cross is None else {k: cross[k] for k in ("host", "missing", "extra", "mismatched")},
        "checks_ok": all(json.loads((common.results_dir(ds, r) / "checks.json").read_text())["must_pass"] for r in RUNS),
    }


def behind(gaps: list[float]) -> dict:
    """Against the standalone passive LP: how often far behind, and by how much at worst."""
    return {"n": len(gaps), "ahead": sum(g > 0 for g in gaps), "over_5": sum(g < -0.05 for g in gaps),
            "over_10": sum(g < -0.10 for g in gaps), "mean": statistics.mean(gaps), "median": statistics.median(gaps),
            "worst": min(gaps)}


def eth_usdc(ws: list[dict] | None = None) -> list[dict]:
    """The study's 20 windows in the same shape."""
    ws = ws or json.loads((common.DATA / "results" / "study.json").read_text())["windows"]
    return [{"from_ts": w["from_ts"], "to_ts": w["to_ts"], "price_change": w["eth_change"], "swaps": w["swaps"],
             "passive_lp": w["passive_lp"], "curators_alone": w["curators_alone"],
             "vault": {"three": w["vault"]["three"], **{r: w["follow"][r]["vault"] for r in ("three-entry5", "three-stake3")}},
             "demoted": {"three": w["demoted"]["three"], **{r: w["follow"][r]["demoted"] for r in ("three-entry5", "three-stake3")}},
             } for w in ws]


def protection(ws: list[dict]) -> dict:
    """Picking one curator blind and staying, against the vault: each window against the passive LP of that window."""
    solo = lambda ids: behind([w["curators_alone"][k] - w["passive_lp"] for w in ws for k in ids])
    vault = lambda r: behind([w["vault"][r] - w["passive_lp"] for w in ws])
    return {"one_of_three": solo("123"), "without_reckless": solo("12"), "vault": vault("three"),
            "vault_entry5": vault("three-entry5"), "vault_stake3": vault("three-stake3")}


def summary(ws: list[dict]) -> dict:
    lp = [w["passive_lp"] for w in ws]
    return {"windows": len(ws), "swaps": sum(w["swaps"] for w in ws), "protection": protection(ws),
            "runs": {r: {**study.compare([w["vault"][r] for w in ws], lp), "demotions": sum(len(w["demoted"][r]) for w in ws)}
                     for r in RUNS if r != "five-solo"}}


_pts = lambda x: f"{x * 100:+.1f}".replace("-", "−")


def protection_table(named: list[tuple[str, dict]]) -> list[str]:
    """One column per market: how often a month ended more than 10 points behind a plain passive LP, and the worst month."""
    rows = [("One of our three scripted managers, picked blind", "one_of_three"),
            ("The same, leaving out the deliberately reckless one", "without_reckless"),
            ("**The Podium vault, with the live settings**", "vault"),
            ("The Podium vault, new managers start with 5% of it ‡", "vault_entry5")]
    out = ["| More than 10 points behind doing nothing (worst month) | " + " | ".join(
        f"{n}, {s['windows']} months" for n, s in named) + " |", "|---|" + "---|" * len(named)]
    for name, k in rows:
        cell = lambda b: f"{b['over_10']} of {b['n']} ({_pts(b['worst'])})"
        out.append(f"| {name} | " + " | ".join(cell(s["protection"][k]) for _, s in named) + " |")
    return out


def runs_table(named: list[tuple[str, dict]]) -> list[str]:
    rows = [("Live settings", "three"), ("New managers start with 5%", "three-entry5"), ("3% stake", "three-stake3")]
    out = ["| The vault against a passive LP: months won, mean, median, worst | " + " | ".join(n for n, _ in named) + " |",
           "|---|" + "---|" * len(named)]
    for name, r in rows:
        c = lambda s: s["runs"][r]
        out.append(f"| {name} | " + " | ".join(
            f"{c(s)['wins']} of {c(s)['n']}, {_pts(c(s)['mean'])}, {_pts(c(s)['median'])}, {_pts(c(s)['min'])}"
            for _, s in named) + " |")
    return out


def window_table(ws: list[dict]) -> list[str]:
    name = {"1": "Steady", "2": "Set and forget", "3": "Reckless", "4": "Cautious", "5": "Adaptive"}
    out = ["| Window | Price | Swaps | Passive LP | Vault, live settings | 5% start | 3% stake | " + " | ".join(name.values())
           + " | Fired (live settings) | Seed, raw token1 |", "|" + "---|" * 14]
    for w in ws:
        v = [w["passive_lp"], w["vault"]["three"], w["vault"]["three-entry5"], w["vault"]["three-stake3"],
             *(w["curators_alone"][i] for i in name)]
        out.append(f"| {study._day(w['from_ts'])} to {study._day(w['to_ts'])} | {study._pct(w['price_change'])} | {w['swaps']:,} | "
                   + " | ".join(study._pct(x) for x in v)
                   + f" | {', '.join(name[i] for i in w['demoted']['three']) or 'none'} | {w['seed_token1_raw']:,} |")
    return out


def table() -> int:
    from pipeline.report import _fill
    left = json.loads(LEFT_OUT.read_text()) if LEFT_OUT.exists() else {}
    done = lambda ds: ds not in left and all((common.results_dir(ds, r) / "checks.json").exists() for r in RUNS)
    ws = {m: [collect(ds) for ds in all_ids(m) if done(ds)] for m in MARKETS}
    named = [("ETH/USDC", summary(eth_usdc()))] + [(MARKETS[m]["name"], summary(ws[m])) for m in MARKETS if ws[m]]
    new = [w for m in MARKETS for w in ws[m]]
    data = {"registered": "docs/replay-log.md, 2026-12-03", "markets": {m: ws[m] for m in MARKETS}, "left_out": left,
            "summary": dict(named), "both_new_markets": summary(new) if new else None}
    common.write_json(common.DATA / "results" / "markets.json", data)
    top = protection_table(named)
    foot = ("‡ Chosen after seeing the ETH/USDC months, then tested on the other two markets, whose rules were written down and "
            "pushed first. \"Doing nothing\" is a plain full-range LP in the same pool.")
    readme = common.ROOT / "README.md"
    text = _fill(readme.read_text(), "protection", "\n".join([*top, "", foot]))
    both = [("Both new markets", data["both_new_markets"])] if new else []
    body = [*runs_table(named + both), "", "Every window, curator by curator: [`docs/markets.md`](docs/markets.md). Generated by "
            "`python3 -m pipeline.markets table`; do not edit by hand."]
    readme.write_text(_fill(text, "markets", "\n".join(body)))
    page = ["# Two more markets", "", "Generated by `python3 -m pipeline.markets table` from `data/results/markets.json`; do not edit "
            "by hand. The rules are in [`replay-log.md`](replay-log.md), written and pushed before any of these runs.", "",
            *top, "", foot, "", *runs_table(named + both), ""]
    for m in MARKETS:
        if ws[m]:
            page += [f"## {MARKETS[m]['name']}", "", f"{len(ws[m])} windows, {sum(w['swaps'] for w in ws[m]):,} real swaps. Each row is a "
                     "fresh vault; the five curator columns are what that curator returned over the whole window with demotion off.", "",
                     *window_table(ws[m]), ""]
    if left:
        page += ["## Left out", "", *(f"- `{ds}`: {why}" for ds, why in left.items()), ""]
    (common.ROOT / "docs" / "markets.md").write_text("\n".join(page))
    print("\n".join([*top, "", *runs_table(named + both)]))
    return 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("command", choices=["register", "fetch", "crosscheck", "run", "table"])
    ap.add_argument("--jobs", type=int, default=2, help="replays at the same time (each needs about 1 GB)")
    a = ap.parse_args(argv)
    return run(a.jobs) if a.command == "run" else {
        "register": register, "fetch": fetch, "crosscheck": crosscheck, "table": table}[a.command]()


if __name__ == "__main__":
    sys.exit(main())
