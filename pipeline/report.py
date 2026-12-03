"""Turn a replay run into published figures (spec §10.7, §12). Offline.

    python3 -m pipeline.report --dataset <id> --run <run>

Writes data/results/<dataset>/<run>/summary.json (each figure with the file and column it came from),
frontend/public/data/<run>.json and index.json, and — for the headline run — the README table between
<!-- results:start --> and <!-- results:end -->. Nothing here is edited by hand.
"""
from __future__ import annotations

import argparse
import csv
import json
import math
import re
import sys
import time
from decimal import Decimal
from pathlib import Path

from pipeline import common

WAD = 10**18
HEADLINE_RUN = "full"
RUN_LABELS = {
    "full": "Full tape (headline)",
    "dev": "Development part",
    "holdout": "Holdout part (after the freeze)",
    "fresh": "Fresh window (dataset B)",
    "three": "Study window, the frozen three curators",
}
CURATOR_LABELS = {0: "Passive (full range)", 1: "Steady: wide and patient", 2: "Set and forget: the typical LP",
                  3: "Reckless: narrow and chasing"}
STATUS = {0: "Empty", 1: "Active", 2: "Retiring", 3: "Exited", 4: "Demoted"}
REASONS = {1: "misaligned or outside the usable ticks", 2: "narrower than the minimum width",
           3: "centred too far from the market price (TWAP)", 4: "shifted too far within one epoch",
           5: "moved again before the cooldown ended"}


def _rows(p: Path) -> list[dict]:
    with open(p) as f:
        return list(csv.DictReader(f))


def _wad(x) -> float:
    return int(x) / WAD


def _fig(value, source: str, unit: str = ""):
    return {"value": value, "source": source, **({"unit": unit} if unit else {})}


def _price_usd(sqrt_price_x96: int) -> float:
    return (sqrt_price_x96 / 2**96) ** 2 * 1e12  # USDC per ETH for an 18/6-decimal pair (display only)


def _tick_price(tick: int) -> float:
    return 1.0001 ** tick * 1e12


def count_tests() -> int:
    n = 0
    for p in (common.ROOT / "test").rglob("*.sol"):
        n += len(re.findall(r"function (?:test|testFuzz|invariant)_\w*\(", p.read_text()))
    for p in (common.ROOT / "pipeline" / "tests").glob("test_*.py"):
        n += len(re.findall(r"\n    def test_", p.read_text()))
    return n


def summarise(dataset: str, run: str) -> dict:
    d = common.results_dir(dataset, run)
    rj = json.loads((d / "run.json").read_text())
    epochs = _rows(d / "epochs.csv")
    sleeves = _rows(d / "sleeves.csv")
    moves = _rows(d / "moves.csv")
    checks = json.loads((d / "checks.json").read_text()) if (d / "checks.json").exists() else {}
    lp = json.loads((common.derived_dir(dataset) / "lp_behaviour.json").read_text())
    cfg = rj["config"]

    # One window for every figure: from the first settlement (when baselines first exist) to the last.
    vault_log = sum(math.log(_wad(e["vault_growth_wad"])) for e in epochs[1:])
    per: dict[int, dict] = {}
    for r in sleeves:
        s = int(r["sleeve"])
        p = per.setdefault(s, {"curator_id": int(r["curator_id"]), "log_growth": 0.0, "scored": 0, "weights": [],
                               "idle_share": [], "fee_shares": 0, "records": [], "status": 1, "demoted_at": None})
        g = int(r["growth_wad"])
        if g > 0:
            p["log_growth"] += math.log(g / WAD)
            p["scored"] += 1
        p["weights"].append(_wad(r["weight_wad"]))
        st = int(r["status"])
        if st == 4 and p["status"] != 4:
            p["demoted_at"] = int(r["epoch"])
        p["status"] = st
        p["records"].append(_wad(r["record_wad"]))
        p["fee_shares"] += int(r["fee_shares"])
        nav = int(r["nav_after"])
        if nav > 0:
            ep = next(e for e in epochs if e["epoch"] == r["epoch"])
            sp = (1.0001 ** int(ep["twap_tick"])) ** 0.5 * 2**96
            idle = int(r["idle0"]) * (sp / 2**96) ** 2 + int(r["idle1"])
            p["idle_share"].append(min(1.0, idle / nav))
    curators = []
    for s in sorted(per):
        p = per[s]
        peak, dd = 0.0, 0.0
        for rec in p["records"]:
            peak = max(peak, rec)
            dd = max(dd, peak - rec)
        sm = [m for m in moves if int(m["sleeve"]) == s]
        refused = {}
        for m in sm:
            if m["accepted"] == "0":
                refused[m["reason_code"]] = refused.get(m["reason_code"], 0) + 1
        curators.append({
            "sleeve": s, "curator_id": p["curator_id"], "label": CURATOR_LABELS.get(p["curator_id"], f"Curator {s}"),
            "return": math.exp(p["log_growth"]) - 1, "epochs_scored": p["scored"],
            "final_record": p["records"][-1] if s else 0.0, "max_drawdown": dd if s else 0.0,
            "final_weight": p["weights"][-1], "mean_weight": sum(p["weights"]) / len(p["weights"]),
            "mean_idle_share": sum(p["idle_share"]) / len(p["idle_share"]) if p["idle_share"] else 0.0,
            "status": STATUS[p["status"]], "demoted_at_epoch": p["demoted_at"],
            "moves_accepted": sum(1 for m in sm if m["accepted"] == "1"), "moves_refused": refused,
            "fee_shares": str(p["fee_shares"]),
        })
    # A fired curator's return stops at its demotion, so it can't be compared with a whole window.
    best = max((c for c in curators if c["demoted_at_epoch"] is None), key=lambda c: c["return"])
    T = max(c["epochs_scored"] for c in curators)
    n_sleeves = len(curators)
    clamp = int(cfg["clampXWad"]) / WAD
    bound = 2 * clamp * math.sqrt(T * math.log(n_sleeves) / 2)
    regret = math.log(1 + best["return"]) - vault_log

    gas = rj["gas"]
    eth_usd = _price_usd(int(lp["median_sqrt_price_x96"]))
    cost = lambda g, fee: g * int(fee) / 1e18 * eth_usd
    refused_all: dict[str, int] = {}
    for m in moves:
        if m["accepted"] == "0":
            refused_all[m["reason_code"]] = refused_all.get(m["reason_code"], 0) + 1
    out = {
        "dataset": dataset, "run": run, "swaps_sha256": rj["swaps_sha256"], "tape_bin_sha256": rj["tape_bin_sha256"],
        "rows": [rj["row_from"], rj["row_to"]],
        "window": _fig([int(epochs[0]["settle_ts"]), int(epochs[-1]["settle_ts"])],
                       "epochs.csv settle_ts of the first and last settlement: every figure uses this window"),
        "vault_return": _fig(math.exp(vault_log) - 1,
                             "epochs.csv: product of vault_growth_wad after the first settlement, minus 1"),
        "passive_return": _fig(curators[0]["return"], "sleeves.csv sleeve 0: product of growth_wad, minus 1"),
        "standalone_passive_lp_return": _fig(checks.get("standalone_passive_lp", {}).get("return"),
                                             "checks.json: full-range LP from the tape alone (sim/checks.py)"),
        "curators": curators,
        "best_in_hindsight": _fig(best["label"], "largest product of growth_wad per sleeve that was never demoted"),
        "measured_regret": _fig(regret, "ln(best sleeve growth) - ln(vault growth)", "log units"),
        "regret_bound": _fig(bound, f"2 * clampX * sqrt(T ln N / 2), T={T}, N={n_sleeves}", "log units"),
        "moves": _fig({"submitted": len(moves), "accepted": sum(1 for m in moves if m["accepted"] == "1"),
                       "refused_by_reason": refused_all,
                       "deliberate_refusals": sum(1 for m in moves if m["deliberate"] == "1")}, "moves.csv"),
        "demotions": _fig(rj["counts"]["demotions"], "run.json counts.demotions"),
        "liquidity_share": _fig({"mean": int(rj["liquidity_share"]["mean_wad"]) / WAD,
                                 "max": int(rj["liquidity_share"]["max_wad"]) / WAD},
                                "run.json liquidity_share (vault active liquidity / real active liquidity)"),
        "gas": _fig({"settle_median": gas["settle_median"], "set_range_median": gas["set_range_median"],
                     "settle_usd_at_median_base_fee": cost(gas["settle_median"], lp["base_fee_wei"]["p50"]),
                     "settle_usd_at_p90_base_fee": cost(gas["settle_median"], lp["base_fee_wei"]["p90"]),
                     "eth_usd": eth_usd}, "run.json gas; lp_behaviour.json base_fee_wei and median price"),
        "scale": _fig({"swaps_replayed": rj["counts"]["swaps_replayed"], "settlements": rj["counts"]["settlements"],
                       "tests": count_tests()}, "run.json counts; test functions in test/ and pipeline/tests/"),
        "checks": {k: v.get("ok") for k, v in checks.items() if isinstance(v, dict)},
        "settle_retries": {"price_deviation": rj["counts"]["settle_retries_price_deviation"],
                           "longest_delay_seconds": rj["counts"]["longest_settle_delay_seconds"]},
    }
    common.write_json(d / "summary.json", out)
    return out


def bundle(dataset: str, run: str, summary: dict) -> dict:
    """Frontend data for one run (spec §12). Large integers travel as strings."""
    d = common.results_dir(dataset, run)
    ds = common.load_dataset(dataset)
    rj = json.loads((d / "run.json").read_text())
    epochs = _rows(d / "epochs.csv")
    sleeves = _rows(d / "sleeves.csv")
    moves = _rows(d / "moves.csv")
    man = json.loads((common.tape_dir(dataset) / "manifest.json").read_text())
    lp = json.loads((common.derived_dir(dataset) / "lp_behaviour.json").read_text())
    swaps = common.read_csv(common.tape_dir(dataset) / "swaps.csv.gz")
    lo, hi = rj["row_from"], rj["row_to"]
    price: dict[int, tuple[int, int]] = {}
    path: dict[int, float] = {}  # how far the square root of the price travelled in each 15 minutes, as a share of it: what sets LP fees
    prev = int(swaps[lo]["sqrt_price_x96"])
    for s in swaps[lo:hi + 1]:
        ts, sp = int(s["block_timestamp"]), int(s["sqrt_price_x96"])
        price[ts // 900] = (ts, int(s["tick"]))
        path[ts // 900] = path.get(ts // 900, 0.0) + abs(sp - prev) / sp
        prev = sp
    pts = [price[k] for k in sorted(price)]
    by_sleeve: dict[int, dict] = {}
    for r in sleeves:
        s = int(r["sleeve"])
        b = by_sleeve.setdefault(s, {"id": s, "curator_id": int(r["curator_id"]),
                                     "label": CURATOR_LABELS.get(int(r["curator_id"]), f"Curator {s}"),
                                     "kind": "passive" if s == 0 else "curator", "epoch": [], "weight": [],
                                     "score": [], "record": [], "growth": [], "nav": [], "lower": [], "upper": [],
                                     "in_range": [], "status": []})
        b["epoch"].append(int(r["epoch"]))
        b["weight"].append(_wad(r["weight_wad"]))
        b["score"].append(_wad(r["score_wad"]))
        b["record"].append(_wad(r["record_wad"]))
        b["growth"].append(_wad(r["growth_wad"]))
        b["nav"].append(r["nav_after"])
        b["lower"].append(int(r["tick_lower"]))
        b["upper"].append(int(r["tick_upper"]))
        b["in_range"].append(r["in_range"] == "1")
        b["status"].append(STATUS[int(r["status"])])
    events = []
    for m in moves:
        if m["accepted"] == "0":
            code = int(m["reason_code"])
            events.append({"ts": int(m["ts"]), "kind": "refusal", "sleeve": int(m["sleeve"]), "code": code,
                           "deliberate": m["deliberate"] == "1", "text": REASONS.get(code, "refused"),
                           "lower": int(m["tick_lower"]), "upper": int(m["tick_upper"])})
    ep_ts = {e["epoch"]: int(e["settle_ts"]) for e in epochs}
    prev_status: dict[str, str] = {}
    for r in sleeves:
        if int(r["fee_shares"]) > 0:
            events.append({"ts": ep_ts[r["epoch"]], "kind": "fee", "sleeve": int(r["sleeve"]),
                           "shares": r["fee_shares"]})
        if r["status"] == "4" and prev_status.get(r["sleeve"]) != "4":
            events.append({"ts": ep_ts[r["epoch"]], "kind": "demotion", "sleeve": int(r["sleeve"]),
                           "record": _wad(r["record_wad"])})
        prev_status[r["sleeve"]] = r["status"]
    events.sort(key=lambda e: e["ts"])
    cross = next((s for s in man["sources"] if s["role"] == "cross-check"), None)
    return {
        "dataset": {"id": dataset, "label": ds["label"], "chain_id": ds["chain_id"], "pool_id": ds["pool_id"],
                    "blocks": [ds["from_block"], ds["to_block"]], "first_tx": swaps[0]["tx_hash"],
                    "last_tx": swaps[-1]["tx_hash"]},
        "provenance": {"swaps_sha256": rj["swaps_sha256"], "tape_bin_sha256": rj["tape_bin_sha256"],
                       "rows": {k: v["rows"] for k, v in man["files"].items()},
                       "sources": [s["host"] for s in man["sources"]],
                       "cross_check": cross, "git_commit": rj.get("git_commit")},
        "run": {"id": run, "label": RUN_LABELS.get(run, run.replace("sweep-eta-", "Learning rate × ")), "rows": [lo, hi]},
        "config": rj["config"],
        "price": {"ts": [p[0] for p in pts], "tick": [p[1] for p in pts], "path": [round(path[k] * 1e6) for k in sorted(path)]},
        "epochs": {"epoch": [int(e["epoch"]) for e in epochs], "ts": [int(e["settle_ts"]) for e in epochs],
                   "twap_tick": [int(e["twap_tick"]) for e in epochs],
                   "share_price": [_wad(e["share_price_wad"]) for e in epochs],
                   "vault_growth": [_wad(e["vault_growth_wad"]) for e in epochs]},
        "sleeves": [by_sleeve[k] for k in sorted(by_sleeve)],
        "moves": [{"ts": int(m["ts"]), "sleeve": int(m["sleeve"]), "lower": int(m["tick_lower"]),
                   "upper": int(m["tick_upper"]), "accepted": m["accepted"] == "1", "code": int(m["reason_code"]),
                   "deliberate": m["deliberate"] == "1"} for m in moves],
        "events": events,
        "summary": summary,
        "real_stats": {k: v for k, v in lp.items() if k != "definitions"} | {"definitions": lp["definitions"]},
    }


def write_index(fe: Path) -> None:
    """The Replay tab's run list, made from the bundles in `fe`. Each run stands under the month its dataset starts in, and
    the first run of a month is the one the tab opens."""
    day = lambda ts, f: time.strftime(f, time.gmtime(ts))
    runs, data = [], {}
    for p in fe.glob("*.json"):
        if p.stem == "index":
            continue
        b = json.loads(p.read_text())
        a, z = b["summary"]["window"]["value"]
        d = data.setdefault(b["dataset"]["id"], {"from": a, "days": 0, "swaps": b["provenance"]["rows"]["swaps.csv"]})
        d["from"], d["days"] = min(d["from"], a), max(d["days"], (z - a) / 86400)
        if b["run"]["id"] == "three":
            label = f"{day(a, '%-d %b')} to {day(z, '%-d %b %Y')}"
        elif p.stem.startswith("sweep-eta-"):
            label = f"Learning rate × {p.stem.removeprefix('sweep-eta-')} (full tape)"
        else:
            label = RUN_LABELS.get(p.stem, p.stem)
        runs.append({"id": p.stem, "label": label, "dataset": b["dataset"]["id"], "from": a, "to": z})
    order = {"full": 0, "dev": 1, "holdout": 2, "fresh": 4}
    runs.sort(key=lambda r: (order.get(r["id"], 9 if r["id"].startswith("sweep") else 3), r["id"]))
    for r in runs:
        r["month"] = day(data[r.pop("dataset")]["from"], "%Y-%m")
    common.write_json(fe / "index.json", {
        "swaps": sum(d["swaps"] for d in data.values()),
        "windows": sum(d["days"] > 29 for d in data.values()),  # complete 30-day windows: B and the late window are shorter
        "runs": runs})


def readme_table(s: dict) -> str:
    pct = lambda x: f"{x * 100:+.2f}%"
    lines = [
        f"Run `{s['run']}`, tape rows {s['rows'][0]:,}–{s['rows'][1]:,} (`{s['swaps_sha256'][:12]}…`). "
        "Generated by `make report`; do not edit by hand.",
        "",
        "| Figure | Value |",
        "|---|---|",
        f"| Vault (what a depositor got) | {pct(s['vault_return']['value'])} |",
        f"| Passive sleeve | {pct(s['passive_return']['value'])} |",
        f"| Standalone full-range LP (same capital, never sent anyone's tokens) | "
        f"{pct(s['standalone_passive_lp_return']['value'] or 0)} |",
    ]
    for c in s["curators"][1:]:
        lines.append(f"| {c['label']} (standalone) | {pct(c['return'])}, record {c['final_record']:+.4f}, "
                     f"final weight {c['final_weight']:.3f}, {c['status']} |")
    lines += [
        f"| Best sleeve in hindsight | {s['best_in_hindsight']['value']} |",
        f"| Measured regret vs best sleeve | {s['measured_regret']['value']:.4f} (log) |",
        f"| Worst-case regret bound | {s['regret_bound']['value']:.4f} (log; {s['regret_bound']['source']}) |",
        f"| Moves accepted / refused | {s['moves']['value']['accepted']} / "
        f"{sum(s['moves']['value']['refused_by_reason'].values())} "
        "(" + ", ".join(f"rule {k}: {v}" for k, v in sorted(s['moves']['value']['refused_by_reason'].items()))
        + f"; {s['moves']['value']['deliberate_refusals']} were deliberate tests) |",
        f"| Demotions | {s['demotions']['value']} |",
        f"| Vault liquidity / real pool liquidity | mean {s['liquidity_share']['value']['mean'] * 100:.2f}%, "
        f"max {s['liquidity_share']['value']['max'] * 100:.2f}% |",
        f"| `settle()` gas (median) | {s['gas']['value']['settle_median']:,} ≈ "
        f"${s['gas']['value']['settle_usd_at_median_base_fee']:.3f} at the median base fee, "
        f"${s['gas']['value']['settle_usd_at_p90_base_fee']:.3f} at p90 |",
        f"| Scale | {s['scale']['value']['swaps_replayed']:,} swaps replayed, "
        f"{s['scale']['value']['settlements']} settlements, {s['scale']['value']['tests']} tests |",
    ]
    return "\n".join(lines)


def realstats_block(dataset: str) -> str:
    lp = json.loads((common.derived_dir(dataset) / "lp_behaviour.json").read_text())
    days = lp["span_seconds"] / 86400
    w = lp["added_width_ticks"]
    return "\n".join([
        f"- **{lp['swaps']:,} swaps** and **{int(lp['volume_token1_raw']) / 1e12:,.1f}M USDC** of volume passed through "
        f"the mainnet v4 ETH/USDC 0.05% pool in **{days:.1f} days**.",
        f"- In the same window **{lp['positions_touched']} positions** were touched in "
        f"**{lp['liquidity_transactions']} liquidity transactions**, and only **{lp['same_tx_remove_and_add']}** of those "
        "transactions removed and re-added liquidity in the same transaction (a rebalance done in two transactions is "
        "not counted).",
        f"- Real LPs chose ranges **{w['p10']} ticks** wide at the 10th percentile, **{w['p50']:,}** at the median and "
        f"**{w['p90']:,}** at the 90th ({w['n']} additions).",
        f"- The largest one-hour move was a log change of **{lp['largest_hourly_log_move'] * 100:.1f}%** "
        f"({(math.exp(lp['largest_hourly_log_move']) - 1) * 100:.1f}% in price).",
        "",
        "Generated from `data/derived/<dataset>/lp_behaviour.json` (definitions inside) by `make report`.",
    ])


def gas_block(dataset: str) -> str | None:
    g = common.DATA / "results" / "gas.json"
    if not g.exists():
        return None
    gas = json.loads(g.read_text())
    lp = json.loads((common.derived_dir(dataset) / "lp_behaviour.json").read_text())
    eth = _price_usd(int(lp["median_sqrt_price_x96"]))
    usd = lambda n, fee: n * int(fee) / 1e18 * eth
    rows = [("`afterSwap` overhead per swap", gas["after_swap_overhead"]),
            ("`deposit` with four sleeves", gas["deposit_4_sleeves"]),
            ("`withdraw` with four sleeves", gas["withdraw_4_sleeves"]),
            ("`setRange`", gas["set_range"]),
            ("`settle()` with four sleeves", gas["settle_4_sleeves"]),
            ("`settle()` with six sleeves", gas["settle_6_sleeves"])]
    out = ["| Operation | Gas | At the window's median / p90 base fee |", "|---|---|---|"]
    for name, n in rows:
        out.append(f"| {name} | {n:,} | ${usd(n, lp['base_fee_wei']['p50']):.3f} / "
                   f"${usd(n, lp['base_fee_wei']['p90']):.3f} |")
    out += ["", f"Measured by `forge test --match-test test_gasReport` (written to `data/results/gas.json`); dollars at "
            f"the tape's median ETH price, ${eth:,.0f}. Reported, not asserted."]
    return "\n".join(out)


def runs_block(dataset: str) -> str:
    base = common.DATA / "results" / dataset
    order = ["dev", "holdout", "full"] + sorted((p.name for p in base.glob("sweep-eta-*")),
                                                key=lambda n: float(n.split("-")[-1]))
    out = ["| Run | Rows | Vault | Passive sleeve | Standalone passive LP | Best curator | Demotions |",
           "|---|---|---|---|---|---|---|"]
    paths = [base / r / "summary.json" for r in order]
    paths += sorted(p for p in (common.DATA / "results").glob("*/fresh/summary.json"))
    for f in paths:
        r = f.parent.name
        if not f.exists():
            continue
        s = json.loads(f.read_text())
        best = max(s["curators"][1:], key=lambda c: c["return"])
        name = {"dev": "`dev` (tuning allowed)", "holdout": "`holdout` (after the freeze)",
                "full": "`full` (headline)",
                "fresh": f"`fresh` (dataset B, fetched after the freeze: `{f.parent.parent.name}`)"}.get(
            r, f"`{r}` (learning rate × {r.split('-')[-1]})")
        lp = s["standalone_passive_lp_return"]["value"]
        out.append(f"| {name} | {s['rows'][0]:,}–{s['rows'][1]:,} | {s['vault_return']['value'] * 100:+.2f}% | "
                   f"{s['passive_return']['value'] * 100:+.2f}% | {(lp or 0) * 100:+.2f}% | "
                   f"{best['label'].split(':')[0]} {best['return'] * 100:+.2f}% | {s['demotions']['value']} |")
    out += ["", "Each row: `make replay RUN=<run>`, `make reference RUN=<run>`, `make report RUN=<run>`; figures from "
            "that run's `summary.json`, over its first-to-last settlement window."]
    return "\n".join(out)


def _fill(text: str, name: str, body: str) -> str:
    start, end = f"<!-- {name}:start -->", f"<!-- {name}:end -->"
    if start not in text or end not in text:
        return text
    pre, rest = text.split(start, 1)
    _, post = rest.split(end, 1)
    return pre + start + "\n" + body + "\n" + end + post


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dataset", required=True)
    ap.add_argument("--run", required=True)
    a = ap.parse_args(argv)
    s = summarise(a.dataset, a.run)
    fe = common.ROOT / "frontend" / "public" / "data"
    fe.mkdir(parents=True, exist_ok=True)
    (fe / f"{a.run}.json").write_text(json.dumps(bundle(a.dataset, a.run, s), separators=(",", ":")) + "\n")
    write_index(fe)
    readme = common.ROOT / "README.md"
    if a.run == HEADLINE_RUN and readme.exists():
        text = readme.read_text()
        text = _fill(text, "results", readme_table(s))
        text = _fill(text, "realstats", realstats_block(a.dataset))
        text = _fill(text, "runs", runs_block(a.dataset))
        gb = gas_block(a.dataset)
        if gb:
            text = _fill(text, "gas", gb)
        readme.write_text(text)
        print("README generated blocks updated")
    print(json.dumps({k: s[k] for k in ("vault_return", "passive_return", "standalone_passive_lp_return",
                                        "measured_regret", "regret_bound")}, indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main())
