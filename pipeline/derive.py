"""Derive deterministic files from a pinned tape (spec §8.6). Offline.

    python3 -m pipeline.derive --dataset <id>

Writes data/derived/<id>/: lp_behaviour.json, periods.csv, replay/tape.bin, replay/fixture.json.
Running it twice gives identical bytes (CI checks `git diff --exit-code data/derived`).
"""
from __future__ import annotations

import argparse
import json
import math
import sys
from fractions import Fraction
from pathlib import Path

from pipeline import common

LAYOUT_VERSION = 1
REPLAY_LP_FEE = 500          # the replay pool's fee: LP fee only, no protocol fee (spec §10.1)
SAMPLE_ROWS = 2000           # the default-profile replay (spec §10.3)
PERIOD_SECONDS = 4 * 3600


# ---------------------------------------------------------------- packing (64 bytes per swap, big-endian)

def pack_record(block: int, ts: int, sqrt_price: int, liquidity: int, abs_amount1: int) -> bytes:
    for v, bits, name in ((block, 32, "block"), (ts, 40, "timestamp"), (sqrt_price, 160, "sqrtPriceX96"),
                          (liquidity, 128, "liquidity"), (abs_amount1, 128, "abs(amount1)")):
        if not 0 <= v < 1 << bits:
            raise ValueError(f"{name} {v} does not fit in {bits} bits")
    return (block.to_bytes(4, "big") + ts.to_bytes(5, "big") + sqrt_price.to_bytes(20, "big") + b"\0\0\0"
            + liquidity.to_bytes(16, "big") + abs_amount1.to_bytes(16, "big"))


def unpack_record(b: bytes) -> tuple[int, int, int, int, int]:
    return (int.from_bytes(b[0:4], "big"), int.from_bytes(b[4:9], "big"), int.from_bytes(b[9:29], "big"),
            int.from_bytes(b[32:48], "big"), int.from_bytes(b[48:64], "big"))


# ---------------------------------------------------------------- Appendix C.1

def fee_growth_exact(sqrt_prices: list[int], fee: int) -> tuple[Fraction, Fraction]:
    """Closed-form fee growth (X128) over a price path, independent of liquidity (spec Appendix C.1)."""
    # g1 is exact: a sum of integers. g0 sums (sa - sb) / (sa * sb); exact rationals are far too slow over
    # 47k rows, so each term is floored at 2^-96 below one X128 unit. The total error is below n * 2^-96
    # units, far under the integer floor applied to the result.
    up = 0
    down_scaled = 0
    for sa, sb in zip(sqrt_prices, sqrt_prices[1:]):
        if sb > sa:
            up += sb - sa
        elif sb < sa:
            down_scaled += ((sa - sb) << (224 + 96)) // (sa * sb)
    r = Fraction(fee, 10**6 - fee)
    return Fraction(down_scaled, 2**96) * r, up * r * 2**32


# ---------------------------------------------------------------- statistics

def q(xs: list, p: float):
    """Element at index floor(n * p) of the ascending list (spec §7.6)."""
    return xs[min(len(xs) - 1, int(len(xs) * p))]


def _round_to_spacing(w: int, spacing: int) -> int:
    return max(spacing, (w + spacing // 2) // spacing * spacing)


def lp_behaviour(swaps: list[dict], mods: list[dict], blocks: list[dict], spacing: int) -> dict:
    adds = sorted(int(m["tick_upper"]) - int(m["tick_lower"]) for m in mods if int(m["liquidity_delta"]) > 0)
    by_tx: dict[str, list[int]] = {}
    for m in mods:
        by_tx.setdefault(m["tx_hash"], []).append(int(m["liquidity_delta"]))
    same_tx = sum(1 for ds in by_tx.values() if any(d < 0 for d in ds) and any(d > 0 for d in ds))
    ts0, ts1 = int(swaps[0]["block_timestamp"]), int(swaps[-1]["block_timestamp"])
    vol = sum(abs(int(s["amount1"])) for s in swaps)

    # Largest one-hour move: log change between the last price of consecutive clock hours.
    last_by_hour: dict[int, int] = {}
    for s in swaps:
        last_by_hour[int(s["block_timestamp"]) // 3600] = int(s["sqrt_price_x96"])
    hours = sorted(last_by_hour)
    moves = [(2 * (math.log(last_by_hour[b]) - math.log(last_by_hour[a])), b) for a, b in zip(hours, hours[1:])]
    worst, worst_hour = min(moves)
    fees = sorted(int(b["base_fee_per_gas"]) for b in blocks)
    prices = sorted(int(s["sqrt_price_x96"]) for s in swaps)
    p50 = q(adds, 0.5)
    p10 = q(adds, 0.1)
    return {
        "definitions": {
            "swaps": "rows of swaps.csv",
            "volume_token1_raw": "sum of abs(amount1) in raw token1 units",
            "span_seconds": "last minus first swap timestamp",
            "positions_touched": "distinct (sender, salt) in liquidity_events.csv",
            "liquidity_transactions": "distinct tx_hash in liquidity_events.csv",
            "same_tx_remove_and_add": "transactions with at least one negative and one positive liquidity_delta",
            "added_width_ticks": "tick_upper - tick_lower over rows with liquidity_delta > 0, ascending, "
                                 "element at index floor(n * p)",
            "largest_hourly_log_move": "2 * ln(sqrtP_b / sqrtP_a) between the last price of consecutive clock hours",
            "base_fee_wei": "baseFeePerGas of blocks.csv, quantiles as above",
            "median_sqrt_price_x96": "median post-swap sqrtPriceX96 over the tape (for pricing gas in token1)",
            "bot_widths": "steady and drifter use p50, reckless uses p10, rounded to the tick spacing",
        },
        "swaps": len(swaps),
        "volume_token1_raw": str(vol),
        "span_seconds": ts1 - ts0,
        "positions_touched": len({(m["sender"], m["salt"]) for m in mods}),
        "liquidity_transactions": len(by_tx),
        "liquidity_events": len(mods),
        "same_tx_remove_and_add": same_tx,
        "added_width_ticks": {"n": len(adds), "p10": p10, "p50": p50, "p90": q(adds, 0.9)},
        "largest_hourly_log_move": round(worst, 6),
        "largest_hourly_move_hour_start": worst_hour * 3600 - 3600,
        "base_fee_wei": {"p10": str(q(fees, 0.1)), "p50": str(q(fees, 0.5)), "p90": str(q(fees, 0.9)),
                         "max": str(fees[-1])},
        "median_sqrt_price_x96": str(q(prices, 0.5)),
        "bot_widths": {"steady": _round_to_spacing(p50, spacing), "drifter": _round_to_spacing(p50, spacing),
                       "reckless": _round_to_spacing(p10, spacing)},
    }


def periods(swaps: list[dict]) -> list[tuple]:
    rows, cur, prev_close = [], None, None
    for i, s in enumerate(swaps):
        b = int(s["block_timestamp"]) // PERIOD_SECONDS * PERIOD_SECONDS
        sp, tick, a1 = int(s["sqrt_price_x96"]), int(s["tick"]), abs(int(s["amount1"]))
        if cur is None or cur["start"] != b:
            if cur is not None:
                rows.append(cur)
            cur = {"start": b, "first": i, "last": i, "open": sp, "close": sp, "lo": tick, "hi": tick, "n": 0,
                   "vol": 0, "ref": prev_close if prev_close is not None else sp}
        cur.update(last=i, close=sp, lo=min(cur["lo"], tick), hi=max(cur["hi"], tick), n=cur["n"] + 1,
                   vol=cur["vol"] + a1)
        prev_close = sp
    rows.append(cur)
    return [(r["start"], r["first"], r["last"], r["open"], r["close"], r["lo"], r["hi"], r["n"], r["vol"],
             f"{2 * (math.log(r['close']) - math.log(r['ref'])):.9f}") for r in rows]


# ---------------------------------------------------------------- main

def _fx(v: Fraction) -> str:
    return str(v.numerator // v.denominator)


def derive(dataset: str, out: Path) -> None:
    ds = common.load_dataset(dataset)
    td = common.tape_dir(dataset)
    swaps = common.read_csv(td / "swaps.csv.gz")
    mods = common.read_csv(td / "liquidity_events.csv.gz")
    blocks = common.read_csv(td / "blocks.csv.gz")

    common.write_json(out / "lp_behaviour.json", lp_behaviour(swaps, mods, blocks, ds["tick_spacing"]))

    header = ["bucket_start", "first_swap_index", "last_swap_index", "open_sqrt_price_x96", "close_sqrt_price_x96",
              "low_tick", "high_tick", "swaps", "volume_token1", "log_return"]
    raw = common.canonical_text(header, periods(swaps))
    (out / "periods.csv").write_bytes(raw)

    recs = [(int(s["block_number"]), int(s["block_timestamp"]), int(s["sqrt_price_x96"]), int(s["liquidity"]),
             abs(int(s["amount1"]))) for s in swaps]
    blob = b"".join(pack_record(*r) for r in recs)
    (out / "replay").mkdir(parents=True, exist_ok=True)
    (out / "replay" / "tape.bin").write_bytes(blob)

    path = [r[2] for r in recs]
    g_all = fee_growth_exact(path, REPLAY_LP_FEE)
    g_sample = fee_growth_exact(path[:SAMPLE_ROWS], REPLAY_LP_FEE)
    dec = lambda i: {"index": i, "block": recs[i][0], "timestamp": recs[i][1], "sqrt_price_x96": str(recs[i][2]),
                     "liquidity": str(recs[i][3]), "abs_amount1": str(recs[i][4])}
    n = len(recs)
    fixture = {
        "dataset": dataset,
        "layout_version": LAYOUT_VERSION,
        "record_bytes": 64,
        "records": n,
        "tape_bin_sha256": common.sha256_file(out / "replay" / "tape.bin"),
        "swaps_sha256": common.sha256_uncompressed(td / "swaps.csv.gz"),
        "head": [dec(i) for i in range(3)],
        "tail": [dec(i) for i in range(n - 3, n)],
        "fee_growth": {
            "definition": "Appendix C.1 closed form at fee 500, summed over transitions between consecutive rows "
                          "(the pool starts at row 0's price), floored to an integer; X128 units",
            "lp_fee": REPLAY_LP_FEE,
            "all_rows": {"rows": n, "fee_growth_global0_x128": _fx(g_all[0]), "fee_growth_global1_x128": _fx(g_all[1])},
            "sample_rows": {"rows": SAMPLE_ROWS, "fee_growth_global0_x128": _fx(g_sample[0]),
                            "fee_growth_global1_x128": _fx(g_sample[1])},
        },
        # The dev/holdout split (spec §10.6) lies inside dataset A; a dataset wholly after it has no dev rows.
        "split": {"holdout_from_timestamp": 1793750400,
                  "dev_last_index": max((i for i, r in enumerate(recs) if r[1] < 1793750400), default=None)},
    }
    common.write_json(out / "replay" / "fixture.json", fixture)


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dataset", required=True)
    a = ap.parse_args(argv)
    out = common.derived_dir(a.dataset)
    derive(a.dataset, out)
    print(f"derived files written to {out.relative_to(common.ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
