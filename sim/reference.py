"""High-precision reference model of Podium's allocation rule and result checks (spec §6.10, §10.5).

    python3 -m sim.reference --vectors                      # write test/vectors/weights.json
    python3 -m sim.reference --dataset <id> --run <run>     # check a replay's results against the rule

Uses decimal arithmetic at 60 digits; never floats for chain values.
"""
from __future__ import annotations

import argparse
import json
import random
import sys
from decimal import Decimal, getcontext
from pathlib import Path

getcontext().prec = 60
WAD = Decimal(10) ** 18
ROOT = Path(__file__).resolve().parent.parent


def weights(scores, priors, participating, eta, floor, cap):
    """Exponential weights with a passive floor and a curator cap. All arguments are Decimals in natural units
    (not WAD) except `participating` (bools). Index 0 is the passive sleeve and always participates."""
    n = len(scores)
    idx = [i for i in range(n) if participating[i] or i == 0]
    emax = max(scores[i] for i in idx)
    s = [Decimal(0)] * n
    for i in idx:
        s[i] = priors[i] * (eta * (scores[i] - emax)).exp()
    tot = sum(s[i] for i in idx)
    w = [s[i] / tot if i in idx else Decimal(0) for i in range(n)]
    fixed: set[int] = set()
    for _ in range(n):
        over = [i for i in idx if i != 0 and i not in fixed and w[i] > cap]
        if not over:
            break
        for i in over:
            fixed.add(i)
            w[i] = cap
        rest = [i for i in idx if i not in fixed]
        rest_tot = sum(w[i] for i in rest)
        target = 1 - cap * len(fixed)
        for i in rest:
            w[i] = w[i] * target / rest_tot
    if w[0] < floor:
        cur = sum(w[i] for i in idx if i != 0)
        for i in idx:
            if i != 0:
                w[i] = w[i] * (1 - floor) / cur
        w[0] = floor
    w[0] = 1 - sum(w[i] for i in range(1, n))
    return w


def _wad(x: Decimal) -> str:
    return str(int((x * WAD).to_integral_value()))


def make_vectors(path: Path, cases: int = 256, seed: int = 20261120) -> None:
    rng = random.Random(seed)
    out = []
    for k in range(cases):
        part = [True] + [rng.random() < 0.7 for _ in range(5)]
        scores = [Decimal(0)] + [Decimal(rng.randint(-600, 600)) / 1000 for _ in range(5)]
        priors = [Decimal(1)] + [Decimal(rng.choice([250, 250, 500, 1000, 100])) / 1000 for _ in range(5)]
        eta = Decimal(rng.choice(["2.4822", "0", "1.2411", "4.9644", "9.9288", "19.8576"]))
        floor = Decimal(rng.choice(["0.2", "0.1", "0.5"]))
        cap = Decimal(rng.choice(["0.5", "0.35", "0.9"]))
        if k % 17 == 0:  # an extreme case: one dominant curator
            scores[1] = Decimal(3)
            part[1] = True
        w = weights(scores, priors, part, eta, floor, cap)
        out.append({"scores": [_wad(x) for x in scores], "priors": [_wad(x) for x in priors],
                    "participating": part, "eta": _wad(eta), "floor": _wad(floor), "cap": _wad(cap),
                    "weights": [_wad(x) for x in w]})
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps({"cases": out}, indent=1) + "\n")
    print(f"wrote {len(out)} cases to {path.relative_to(ROOT)}")


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--vectors", action="store_true")
    ap.add_argument("--dataset")
    ap.add_argument("--run")
    a = ap.parse_args(argv)
    if a.vectors:
        make_vectors(ROOT / "test" / "vectors" / "weights.json")
        return 0
    from sim import checks  # result checks live beside the model (added with the replay)
    return checks.run(a.dataset, a.run)


if __name__ == "__main__":
    sys.exit(main())
