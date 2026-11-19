"""Independent checks of a replay run against its own committed results (spec §10.5).

    python3 -m sim.reference --dataset <id> --run <run>

Writes data/results/<dataset>/<run>/checks.json and exits non-zero if a MUST check fails.
Chain integers stay Python ints; the allocation rule is recomputed with 60-digit decimals.
"""
from __future__ import annotations

import csv
import json
import math
from decimal import Decimal
from pathlib import Path

from pipeline import common
from sim.reference import WAD, weights

Q96 = 1 << 96
Q128 = 1 << 128
PASSIVE = (-887270, 887270)


# ---------------------------------------------------------------- exact v4 maths (ported from v4-core, MIT)

def sqrt_at_tick(tick: int) -> int:
    """TickMath.getSqrtPriceAtTick."""
    a = abs(tick)
    r = 0xfffcb933bd6fad37aa2d162d1a594001 if a & 0x1 else 0x100000000000000000000000000000000
    for bit, m in ((0x2, 0xfff97272373d413259a46990580e213a), (0x4, 0xfff2e50f5f656932ef12357cf3c7fdcc),
                   (0x8, 0xffe5caca7e10e4e61c3624eaa0941cd0), (0x10, 0xffcb9843d60f6159c9db58835c926644),
                   (0x20, 0xff973b41fa98c081472e6896dfb254c0), (0x40, 0xff2ea16466c96a3843ec78b326b52861),
                   (0x80, 0xfe5dee046a99a2a811c461f1969c3053), (0x100, 0xfcbe86c7900a88aedcffc83b479aa3a4),
                   (0x200, 0xf987a7253ac413176f2b074cf7815e54), (0x400, 0xf3392b0822b70005940c7a398e4b70f3),
                   (0x800, 0xe7159475a2c29b7443b29c7fa6e889d9), (0x1000, 0xd097f3bdfd2022b8845ad8f792aa5825),
                   (0x2000, 0xa9f746462d870fdf8a65dc1f90e061e5), (0x4000, 0x70d869a156d2a1b890bb3df62baf32f7),
                   (0x8000, 0x31be135f97d08fd981231505542fcfa6), (0x10000, 0x9aa508b5b7a84e1c677de54f3e99bc9),
                   (0x20000, 0x5d6af8dedb81196699c329225ee604), (0x40000, 0x2216e584f5fa1ea926041bedfe98),
                   (0x80000, 0x48a170391f7dc42444e8fa2)):
        if a & bit:
            r = (r * m) >> 128
    if tick > 0:
        r = ((1 << 256) - 1) // r
    return (r >> 32) + (1 if r % (1 << 32) else 0)


def amounts(sp: int, lo: int, hi: int, liq: int) -> tuple[int, int]:
    """Position amounts at sqrt price sp, rounded down (SqrtPriceMath, roundUp = false)."""
    if liq == 0:
        return 0, 0
    sa, sb = sqrt_at_tick(lo), sqrt_at_tick(hi)

    def a0(x, y):
        return ((liq << 96) * (y - x) // y) // x

    def a1(x, y):
        return liq * (y - x) // Q96

    if sp <= sa:
        return a0(sa, sb), 0
    if sp < sb:
        return a0(sp, sb), a1(sa, sp)
    return 0, a1(sa, sb)


def value1(x: int, st: int) -> int:
    return (x * st // Q96) * st // Q96


def nav(sp: int, st: int, lo: int, hi: int, liq: int, idle0: int, idle1: int) -> int:
    x, y = amounts(sp, lo, hi, liq)
    return value1(x + idle0, st) + y + idle1


def max_liquidity_full_range(sp: int, b0: int, b1: int) -> int:
    sa, sb = sqrt_at_tick(PASSIVE[0]), sqrt_at_tick(PASSIVE[1])
    l0 = b0 * (sp * sb // Q96) // (sb - sp) if b0 else 0
    l1 = b1 * Q96 // (sp - sa) if b1 else 0
    return min(l0, l1)


def fee_growth_per_liquidity(path: list[int], fee: int = 500) -> tuple[Decimal, Decimal]:
    """Fees per unit of liquidity over a price path (Appendix C.1), in token units (not X128)."""
    r = Decimal(fee) / Decimal(10**6 - fee)
    g0 = Decimal(0)
    g1 = Decimal(0)
    for a, b in zip(path, path[1:]):
        if b > a:
            g1 += Decimal(b - a) * r / Q96
        elif b < a:
            g0 += Decimal(a - b) * Q96 * r / (Decimal(a) * Decimal(b))
    return g0, g1


# ---------------------------------------------------------------- loading

def _rows(path: Path) -> list[dict]:
    with open(path) as f:
        return list(csv.DictReader(f))


def load(dataset: str, run: str):
    d = common.results_dir(dataset, run)
    run_json = json.loads((d / "run.json").read_text())
    epochs = _rows(d / "epochs.csv")
    sleeves = _rows(d / "sleeves.csv")
    tape = [int(r["sqrt_price_x96"]) for r in common.read_csv(common.tape_dir(dataset) / "swaps.csv.gz")]
    return d, run_json, epochs, sleeves, tape


# ---------------------------------------------------------------- checks

def check_tick_math(tape_rows: list[dict]) -> dict:
    bad = 0
    for r in tape_rows:
        t, sp = int(r["tick"]), int(r["sqrt_price_x96"])
        # A swap that ends exactly on a tick boundary moving down records tick = boundary - 1 (v4 convention),
        # so sqrt_at_tick(tick + 1) itself is a valid price for its row.
        if not sqrt_at_tick(t) <= sp <= sqrt_at_tick(t + 1):
            bad += 1
    return {"rows": len(tape_rows), "inconsistent": bad, "ok": bad == 0 and sqrt_at_tick(0) == Q96}


def check_weights(run_json: dict, sleeves: list[dict]) -> dict:
    cfg = run_json["config"]
    eta = Decimal(cfg["etaWad"]) / WAD
    floor = Decimal(cfg["passiveFloorWad"]) / WAD
    cap = Decimal(cfg["curatorCapWad"]) / WAD
    prior = Decimal(cfg["entryPriorWad"]) / WAD
    clamp = int(cfg["clampXWad"])
    by_epoch: dict[int, dict[int, dict]] = {}
    for r in sleeves:
        by_epoch.setdefault(int(r["epoch"]), {})[int(r["sleeve"])] = r
    worst = 0
    recurrence_bad = 0
    prev: dict[int, tuple[int, int]] = {}
    for e in sorted(by_epoch):
        rows = by_epoch[e]
        scores = [Decimal(0)] * 6
        priors = [Decimal(1)] + [prior] * 5
        part = [True] + [False] * 5
        for i, r in rows.items():
            if i and int(r["status"]) == 1:
                part[i] = True
                scores[i] = Decimal(int(r["score_wad"])) / WAD
        w = weights(scores, priors, part, eta, floor, cap)
        for i in range(6):
            got = int(rows[i]["weight_wad"]) if i in rows else 0
            worst = max(worst, abs(int((w[i] * WAD).to_integral_value()) - got))
        # score += clamp(x, -c, c); record += min(x, c) — whenever the sleeve was scored (growth > 0)
        for i, r in rows.items():
            if i == 0:
                continue
            s, rec, x, g = int(r["score_wad"]), int(r["record_wad"]), int(r["excess_wad"]), int(r["growth_wad"])
            ps, pr = prev.get(i, (0, 0))
            if g > 0:
                if s != ps + max(-clamp, min(clamp, x)) or rec != pr + min(clamp, x):
                    recurrence_bad += 1
            elif (s, rec) != (ps, pr) and int(r["status"]) != 4:
                recurrence_bad += 1
            prev[i] = (s, rec)
    return {"epochs": len(by_epoch), "max_abs_error_wad": worst, "score_record_recurrence_errors": recurrence_bad,
            "ok": worst <= 10**9 and recurrence_bad == 0}


def check_conservation(epochs: list[dict]) -> dict:
    worst = 0
    for e in epochs:
        worst = max(worst, abs(int(e["tokens0_after"]) - int(e["tokens0_before"])),
                    abs(int(e["tokens1_after"]) - int(e["tokens1_before"])))
    return {"settlements": len(epochs), "max_abs_unit_difference": worst, "ok": worst <= 64}


def passive_model(epochs: list[dict], sleeves: list[dict], tape: list[int]) -> dict:
    """Recompute the passive sleeve's per-epoch growth from its post-settlement holdings and the tape."""
    passive = {int(r["epoch"]): r for r in sleeves if r["sleeve"] == "0"}
    worst = Decimal(0)
    n = 0
    for a, b in zip(epochs, epochs[1:]):
        ea, eb = int(a["epoch"]), int(b["epoch"])
        pa, pb = passive[ea], passive[eb]
        ka, kb = int(a["settle_swap_index"]), int(b["settle_swap_index"])
        liq, i0, i1 = int(pa["liquidity"]), int(pa["idle0"]), int(pa["idle1"])
        sa, sb = tape[ka], tape[kb]
        ta, tb = sqrt_at_tick(int(a["twap_tick"])), sqrt_at_tick(int(b["twap_tick"]))
        g0, g1 = fee_growth_per_liquidity(tape[ka:kb + 1])
        f0, f1 = int(g0 * liq), int(g1 * liq)
        v_a = nav(sa, ta, *PASSIVE, liq, i0, i1)
        v_b = nav(sb, tb, *PASSIVE, liq, i0 + f0, i1 + f1)
        model = Decimal(v_b) / Decimal(v_a)
        chain = Decimal(int(pb["growth_wad"])) / WAD
        worst = max(worst, abs(model / chain - 1))
        n += 1
    return {"epochs_compared": n, "max_relative_error": float(worst), "ok": worst <= Decimal("1e-6")}


def standalone_lp(run_json: dict, epochs: list[dict], tape: list[int]) -> dict:
    """A full-range LP with the seed's capital that compounds at the same settlement rows and is never sent
    anyone else's tokens: the true 'just LP passively' benchmark (spec §10.5)."""
    # The comparison window is the one every sleeve is measured over: first settlement to last settlement.
    first = epochs[0]
    k0 = int(first["settle_swap_index"])
    liq = int(run_json["seed"]["shares"])
    i0 = i1 = 0
    v0 = nav(tape[k0], sqrt_at_tick(int(first["twap_tick"])), *PASSIVE, liq, 0, 0)
    last = k0
    for e in epochs[1:]:
        k = int(e["settle_swap_index"])
        g0, g1 = fee_growth_per_liquidity(tape[last:k + 1])
        i0 += int(g0 * liq)
        i1 += int(g1 * liq)
        add = max_liquidity_full_range(tape[k], i0, i1)
        if add:
            sa, sb = sqrt_at_tick(PASSIVE[0]), sqrt_at_tick(PASSIVE[1])
            n0 = -(-((add << 96) * (sb - tape[k]) // sb) // tape[k])  # round up, as the pool charges
            n1 = -(-(add * (tape[k] - sa)) // Q96)
            if n0 <= i0 and n1 <= i1:
                liq += add
                i0 -= n0
                i1 -= n1
        last = k
    final = epochs[-1]
    v1 = nav(tape[int(final["settle_swap_index"])], sqrt_at_tick(int(final["twap_tick"])), *PASSIVE, liq, i0, i1)
    return {"initial_value_token1_raw": str(v0), "final_value_token1_raw": str(v1),
            "return": float(Decimal(v1) / Decimal(v0) - 1), "ok": True}


def run(dataset: str, run_id: str) -> int:
    d, run_json, epochs, sleeves, tape = load(dataset, run_id)
    tape_rows = common.read_csv(common.tape_dir(dataset) / "swaps.csv.gz")
    out = {
        "dataset": dataset,
        "run": run_id,
        "tick_math": check_tick_math(tape_rows),
        "weights": check_weights(run_json, sleeves),
        "conservation": check_conservation(epochs),
        "passive_model": passive_model(epochs, sleeves, tape),
        "standalone_passive_lp": standalone_lp(run_json, epochs, tape),
    }
    must = ("tick_math", "weights", "conservation")
    out["must_pass"] = all(out[k]["ok"] for k in must)
    common.write_json(d / "checks.json", out)
    for k in ("tick_math", "weights", "conservation", "passive_model", "standalone_passive_lp"):
        print(f"{k}: {json.dumps(out[k])}")
    print("MUST checks:", "PASS" if out["must_pass"] else "FAIL")
    return 0 if out["must_pass"] else 1
