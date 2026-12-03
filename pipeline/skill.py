"""Does a score that needs no outside price and no bot detection name the truly best curator? (docs/skill.md)

    python3 -m pipeline.skill run      # src/PodiumSkill.sol inside the five-curator replay of every month (the tapes must be fetched)
    python3 -m pipeline.skill prices   # network: Binance 1-minute closes, the referee (about 110 MB, in data/raw/klines)
    python3 -m pipeline.skill table    # data/results/skill.json and docs/skill.md (needs numpy)
"""
from __future__ import annotations

import argparse
import csv
import io
import json
import os
import statistics
import subprocess
import sys
import urllib.request
import zipfile
from concurrent.futures import ThreadPoolExecutor

from pipeline import common, markets, study

RUN = "five-skill"  # the study's five-solo run (five curators, fixed weights, nobody fired) with the scoreboard beside it


def months() -> list[tuple[str, str, int]]:
    """(dataset, market, seed) of the 56 months that were replayed."""
    left = json.loads(markets.LEFT_OUT.read_text())
    seed = lambda ds: int(json.loads((common.results_dir(ds, "five-solo") / "run.json").read_text())["seed"]["value_token1_raw"])
    ids = [(ds, "ethusdc") for ds in study.study_ids()] + [(ds, markets.market_of(ds)) for ds in markets.all_ids() if ds not in left]
    return [(ds, m, seed(ds)) for ds, m in ids]


def replay(x: tuple[str, str, int]) -> str:
    ds, _, seed = x
    out = common.results_dir(ds, RUN) / "skill.csv"
    if out.exists():
        return ""
    env = dict(os.environ, FOUNDRY_PROFILE="replay", DATASET=ds, RUN_ID=RUN, ROW_FROM="0", ROW_TO=str(study.n_rows(ds) - 1),
               SEED_TOKEN1=str(seed), CURATORS="5", ETA_MULT_BPS="0", NO_FIRING="true")
    p = subprocess.run(["forge", "test", "--match-contract", "ReplayFull"], cwd=common.ROOT, env=env, capture_output=True, text=True)
    same = all((out.parent / f).read_bytes() == (common.results_dir(ds, "five-solo") / f).read_bytes()
               for f in ("epochs.csv", "sleeves.csv", "moves.csv")) if p.returncode == 0 else False
    print(f"{ds}: {'ok' if same else 'FAILED'}", flush=True)
    return "" if same else f"{ds}: {'differs from five-solo' if p.returncode == 0 else (p.stdout + p.stderr)[-400:]}"


def run(jobs: int) -> int:
    with ThreadPoolExecutor(jobs) as pool:
        bad = [b for b in pool.map(replay, months()) if b]
    print("\n".join(bad) if bad else "every month replayed, and the scoreboard changed nothing")
    return 1 if bad else 0


# ---------------------------------------------------------------- the referee: an outside price, minute by minute

KLINES = common.DATA / "raw" / "klines"
SYMBOL = {"ethusdc": ("ETHUSDT", 1e-12), "ethwbtc": ("ETHBTC", 1.0), "wbtcusdc": ("BTCUSDT", 1e-12)}  # and raw token1 per raw token0


def prices() -> int:
    KLINES.mkdir(parents=True, exist_ok=True)
    month = [f"2025-{m:02d}" for m in range(2, 13)] + [f"2026-{m:02d}" for m in range(1, 11)]
    parts = [("monthly", m) for m in month] + [("daily", f"2026-11-{d:02d}") for d in range(1, 16)]
    for sym, _ in SYMBOL.values():
        for kind, when in parts:
            f = KLINES / f"{sym}-1m-{when}.zip"
            if not f.exists():
                f.write_bytes(urllib.request.urlopen(f"https://data.binance.vision/data/spot/{kind}/klines/{sym}/1m/{f.name}", timeout=60).read())
    print(f"{len(list(KLINES.glob('*.zip')))} files")
    return 0


def closes(sym: str):
    """Times (the end of each minute, seconds) and closing prices."""
    import numpy as np
    at = {}
    for f in sorted(KLINES.glob(f"{sym}-1m-*.zip")):
        z = zipfile.ZipFile(f)
        for line in io.TextIOWrapper(z.open(z.namelist()[0])):
            a = line.split(",")
            if a[0].isdigit():
                ts = int(a[0])
                at[(ts // 10**6 if ts > 10**14 else ts // 1000) + 60] = float(a[4])  # microseconds since 2025, else milliseconds
    k = sorted(at)
    return np.array(k), np.array([at[x] for x in k])


# ---------------------------------------------------------------- one month, rebuilt from the tape

FEE = 0.0005 / 0.9995
DELAYS = (60, 300, 600, 1800)  # seconds, for the variants that are not the contract's


def month(ds: str, market: str, kl) -> dict:
    """Every curator of the run that never fires: the truth and each score over the month, from the tape and the recorded states.
    `error` is the largest difference between an epoch's growth rebuilt here and the one the hook recorded."""
    import numpy as np
    from pipeline.derive import unpack_record
    kt, kc = kl[SYMBOL[market][0]]
    outside = lambda t: np.interp(t, kt, kc) * SYMBOL[market][1]
    blob = (common.derived_dir(ds) / "replay" / "tape.bin").read_bytes()
    rec = [unpack_record(blob[i:i + 64]) for i in range(0, len(blob), 64)]
    ts, sp = np.array([r[1] for r in rec]), np.array([r[2] / 2**96 for r in rec])
    after = {h: sp[np.searchsorted(ts, ts + h, side="right") - 1] ** 2 for h in DELAYS}
    d = common.results_dir(ds, RUN)
    rows = lambda f: list(csv.DictReader(open(d / f)))
    epochs, sleeve = rows("epochs.csv"), {}
    for r in rows("sleeves.csv"):
        sleeve.setdefault(int(r["sleeve"]), {})[int(r["epoch"])] = r
    moves = [m for m in rows("moves.csv") if m["accepted"] == "1"]
    on_chain = {int(r["curator_id"]): int(r["skill_wad"]) / 1e18 for r in rows("skill.csv")}
    E, at = [int(e["epoch"]) for e in epochs], {int(e["epoch"]): int(e["settle_swap_index"]) for e in epochs}
    twap = {int(e["epoch"]): 1.0001 ** int(e["twap_tick"]) for e in epochs}
    sqrt = lambda tick: 1.0001 ** (int(tick) / 2)

    def amounts(L, lo, hi, p):
        c = np.clip(p, lo, hi)
        return L * (1 / c - 1 / hi), L * (c - lo)

    out, error = {}, 0.0
    for s in sorted(sleeve):
        if s == 0:
            continue
        cid = int(sleeve[s][E[0]]["curator_id"])
        tot = {"truth": 0.0, "fees": 0.0, "exposure_out": 0.0, **{f"later_{h}": 0.0 for h in (0, *DELAYS)}, **{f"pool_{h}": 0.0 for h in DELAYS}}
        mine = [(int(m["after_swap_index"]), sqrt(m["tick_lower"]), sqrt(m["tick_upper"])) for m in moves if int(m["sleeve"]) == s]
        for e0, e1 in zip(E, E[1:]):
            a, z, k0, k1 = sleeve[s][e0], sleeve[s].get(e1), at[e0], at[e1]
            if z is None or int(a["nav_after"]) == 0:
                continue
            L, lo, hi = float(a["liquidity"]), sqrt(a["tick_lower"]), sqrt(a["tick_upper"])
            i0, i1 = float(a["idle0"]), float(a["idle1"])
            x0, x1 = amounts(L, lo, hi, sp[k0])
            start0, start1 = x0 + i0, x1 + i1
            # Clocks on which the holdings are read: every minute for the truth, every h seconds for the pool-price variants.
            clock = {h: np.unique(np.concatenate([np.arange(ts[k0], ts[k1], h), [ts[k1]]])) for h in (*DELAYS, 60)}
            row = {h: np.clip(np.searchsorted(ts, c, side="right") - 1, k0, k1) for h, c in clock.items()}
            price = {h: sp[r] ** 2 for h, r in row.items()}
            minutes = np.concatenate([[ts[k0]], np.arange((ts[k0] // 60 + 1) * 60, ts[k1], 60), [ts[k1]]])
            mrow, mprice = np.clip(np.searchsorted(ts, minutes, side="right") - 1, k0, k1), outside(minutes)
            fee0 = fee1 = all0 = all1 = held = 0.0
            swap = {h: 0.0 for h in (0, *DELAYS)}
            pool = {h: 0.0 for h in DELAYS}
            cur = k0
            for cut, l, u in [m for m in mine if k0 < m[0] < k1] + [(k1, None, None)]:
                c = np.clip(sp[cur:cut + 1], lo, hi)
                up, dn = np.diff(c), np.diff(1 / c)
                f0, f1 = L * dn[dn > 0].sum() * FEE, L * up[up > 0].sum() * FEE
                fee0, fee1, all0, all1 = fee0 + f0, fee1 + f1, all0 + f0, all1 + f1
                swap[0] += (L * dn * sp[cur + 1:cut + 1] ** 2 + L * up).sum()
                for h in DELAYS:
                    swap[h] += (L * dn * after[h][cur + 1:cut + 1] + L * up).sum()

                def hold(r):  # token0 held at each point of a clock that falls in this stretch, zero elsewhere
                    inside = (r[:-1] >= cur) & ((r[:-1] < cut) | (l is None))
                    return np.where(inside, amounts(L, lo, hi, sp[r[:-1]])[0] + i0, 0.0)
                held += (hold(mrow) * np.diff(mprice)).sum()
                for h in DELAYS:
                    pool[h] += (hold(row[h]) * np.diff(price[h])).sum()
                if l is None:
                    break
                p = sp[cut]
                x0, x1 = amounts(L, lo, hi, p)
                h0, h1, fee0, fee1, lo, hi = x0 + i0 + fee0, x1 + i1 + fee1, 0.0, 0.0, l, u
                L = h0 / (1 / lo - 1 / hi) if p <= lo else h1 / (hi - lo) if p >= hi else min(h0 / (1 / p - 1 / hi), h1 / (p - lo))
                x0, x1 = amounts(L, lo, hi, p)
                i0, i1, cur = h0 - x0, h1 - x1, cut
            x0, x1 = amounts(L, lo, hi, sp[k1])
            end0, end1 = x0 + i0 + fee0, x1 + i1 + fee1
            v0 = start0 * mprice[0] + start1
            tot["truth"] += (end0 * mprice[-1] + end1 - v0 - held) / v0
            P0, P1 = twap[e0], twap[e1]
            n0, n1, g = start0 * P0 + start1, end0 * P1 + end1, int(z["growth_wad"]) / 1e18
            error = max(error, abs(n1 / n0 - g))
            fees = all0 * P1 + all1
            tot["fees"] += fees / n0
            tot["exposure_out"] += g - 1 - start0 * P0 / n0 * (P1 / P0 - 1)
            for h in swap:
                tot[f"later_{h}"] += (fees + swap[h]) / n0
            for h in DELAYS:
                q0 = start0 * price[h][0] + start1
                tot[f"pool_{h}"] += (end0 * price[h][-1] + end1 - q0 - pool[h]) / q0
        out[cid] = {**tot, "record": int(sleeve[s][E[-1]]["record_wad"]) / 1e18, "contract": on_chain[cid]}
    return {"dataset": ds, "market": market, "error": error, "curators": {str(k): v for k, v in sorted(out.items())}}


# ---------------------------------------------------------------- how often each score names the truly best curator

SCORES = [("fees", "Fee income, what dashboards show"), ("record", "Podium's live score, the record against passive"),
          ("exposure_out", "The same without price exposure, once per settlement"),
          ("contract", "**`PodiumSkill`, the contract, every 30 minutes**")]
VARIANTS = [("later_0", "each swap at the pool's price right after it"), *((f"later_{h}", f"each swap at the pool's price {h // 60} min later") for h in DELAYS),
            *((f"pool_{h}", f"hedged at the pool's price every {h // 60} min") for h in DELAYS)]


def score(ms: list[dict], key) -> dict:
    """Months in which the score's first curator is the truly best one, and what its pick gives up on average (points of the truth)."""
    hits, cost = 0, []
    for m in ms:
        c = m["curators"]
        best = max(c, key=lambda k: c[k]["truth"])
        picks = key(c)
        hits += statistics.mean(p == best for p in picks)
        cost.append(statistics.mean(c[best]["truth"] - c[p]["truth"] for p in picks))
    return {"hits": round(hits, 1), "months": len(ms), "cost": statistics.mean(cost)}


def agreement(ms: list[dict], k: str) -> float:
    """Mean rank correlation between a score and the truth over the five curators: 1 is the same order, -1 the reverse."""
    import numpy as np
    rank = lambda m, k: np.argsort(np.argsort([c[k] for c in m["curators"].values()]))
    return float(np.mean([np.corrcoef(rank(m, k), rank(m, "truth"))[0, 1] for m in ms]))


def table() -> int:
    kl = {sym: closes(sym) for sym, _ in SYMBOL.values()}
    ms = [month(ds, m, kl) for ds, m, _ in months()]
    best = lambda k: lambda c: [max(c, key=lambda i: c[i][k])]
    groups = [("All", ms)] + [(n, [m for m in ms if m["market"] == k]) for k, n in (("ethusdc", "ETH/USDC"), ("ethwbtc", "ETH/WBTC"), ("wbtcusdc", "WBTC/USDC"))]
    rows = [(name, best(k)) for k, name in SCORES] + [("A curator picked at random", lambda c: list(c)), ("Always the widest range", lambda c: ["4"])]
    res = {name: {g: score(x, f) for g, x in groups} for name, f in rows}
    var = {name: score(ms, best(k)) for k, name in VARIANTS}
    order = {name: agreement(ms, k) for k, name in SCORES}
    reckless = sum(best("fees")(m["curators"]) == ["3"] for m in ms)
    common.write_json(common.DATA / "results" / "skill.json", {"months": ms, "scores": res, "agreement": order, "variants": var, "fee_income_puts_reckless_first": reckless})
    num = lambda s: f"{s['hits']:g} of {s['months']} ({s['cost'] * 100:.2f})"
    out = ["| Names the truly best of five curators (what its pick gives up, points) | " + " | ".join(f"{g}, {len(x)} months" for g, x in groups) + " | Order of all five, 1 is right and −1 is backwards |",
           "|---|" + "---|" * (len(groups) + 1)]
    out += [f"| {name} | " + " | ".join(num(r[g]) for g, _ in groups) + f" | {f'{order[name]:.2f}'.replace('-', '−') if name in order else '·'} |" for name, r in res.items()]
    print("\n".join(out), f"\nfee income ranks Reckless first in {reckless} of {len(ms)}; largest rebuild error {max(m['error'] for m in ms):.1e}")
    print("\n".join(f"{name}: {num(s)}" for name, s in var.items()))
    page = common.ROOT / "docs" / "skill.md"
    if page.exists():
        from pipeline.report import _fill
        body = _fill(page.read_text(), "scores", "\n".join(out))
        page.write_text(_fill(body, "variants", "\n".join(["| Variant | Names the best of 56 (cost) |", "|---|---|", *(f"| {n} | {num(s)} |" for n, s in var.items())])))
    return 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("command", choices=["run", "prices", "table"])
    ap.add_argument("--jobs", type=int, default=2)
    a = ap.parse_args(argv)
    return run(a.jobs) if a.command == "run" else {"prices": prices, "table": table}[a.command]()


if __name__ == "__main__":
    sys.exit(main())
