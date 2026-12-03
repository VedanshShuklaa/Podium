#!/usr/bin/env python3
"""Do the tests notice a bug? Plants one at a time and runs the whole suite against it.

    python3 test/mutation/run.py            # every planted bug, a few at once; writes test/mutation/results.md
    python3 test/mutation/run.py slash      # only the bugs whose description contains "slash"

Each bug is one small edit of a contract, the kind a tired developer makes: a missing check, a rounding the wrong way, an
off-by-one. It is made in a throwaway copy of the repository, never in the working tree. A bug that no test fails on is a
gap in the tests and is listed as missed.
"""
from __future__ import annotations

import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from queue import Queue

ROOT = Path(__file__).resolve().parent.parent.parent
WORKERS = 3
H, S, W, M, X, O, T = ("src/PodiumHook.sol", "src/libraries/SettleLogic.sol", "src/libraries/WeightMath.sol",
                       "src/libraries/Mandate.sol", "src/libraries/SleeveMath.sol", "src/libraries/SleeveOps.sol",
                       "src/libraries/TwapOracle.sol")

# The first run had 46 bugs. One was dropped because it cannot change anything: giving a sleeve that has left a baseline.
# Only Active and Retiring sleeves are scored, and withdrawStake() wipes the sleeve before its slot can be used again.
HISTORY = ("The first run, on 2026-12-03, caught 38 of 46. Seven of the eight misses were real gaps in the tests, and each "
           "got one: four in `test/hook/Gaps.t.sol`, and one each in `TwapOracle.t.sol`, `SettleLogic.t.sol` and "
           "`Mandate.t.sol`. The eighth bug could not change anything and was dropped (see the comment in `run.py`). None of "
           "the eight was a bug in the contracts, which did not change.")

# (file, code as it is, code with the bug, what the bug is)
BUGS = [
    (H, "if (sender != initializer) revert NotInitializer();", "", "anyone may initialise the pool"),
    (H, "revert OnlyHookLiquidity();", "return BaseHook.beforeAddLiquidity.selector;", "outsiders may add liquidity"),
    (H, "revert DonationsDisabled();", "return BaseHook.beforeDonate.selector;", "donations are allowed"),
    (H, "_oracle.lastTick = tick;", "tick;", "a swap does not update the oracle's tick"),
    (H, "int256(FullMath.mulDivRoundingUp(l, shares, s))", "int256(FullMath.mulDiv(l, shares, s))",
     "a deposit's liquidity rounds down, in the depositor's favour"),
    (H, "uint256 t = FullMath.mulDivRoundingUp(sl.idle0, shares, s);", "uint256 t = FullMath.mulDiv(sl.idle0, shares, s);",
     "a deposit's idle top-up rounds down"),
    (H, "if (owe0 > max0 || owe1 > max1) revert Slippage();", "", "a deposit ignores the buyer's maximum"),
    (H, "uint256 s = totalSupply(); // read BEFORE the burn: every pro-rata amount uses it\n        _burn(owner, shares);",
     "_burn(owner, shares);\n        uint256 s = totalSupply();", "a withdrawal reads the supply after burning"),
    (H, "if (out0 < min0 || out1 < min1) revert Slippage();", "", "a withdrawal ignores the seller's minimum"),
    (H, "else if (balanceOf(from) < value + locked) revert SameBlockExit();", "", "deposited shares may leave in the same block"),
    (H, "if (block.timestamp < uint256(epochStart) + _cfg.epochLength) revert EpochNotOver();", "",
     "settle() works before the epoch is over"),
    (H, "if (dev > _cfg.maxDeviationTicks || -dev > _cfg.maxDeviationTicks) revert PriceDeviation(spot, tw);", "dev;",
     "settle() ignores a spot price far from the average"),
    (H, "if (code != 0) revert MandateViolation(code);\n        _unlock(", "code;\n        _unlock(",
     "setRange ignores the mandate"),
    (H, "s.lastMoveAt = uint64(block.timestamp);", "", "setRange does not record the time, so the cooldown never bites"),
    (H, "if (stakeShares < _cfg.minStakeShares) revert StakeTooLow();", "", "a curator may register without a stake"),
    (H, "if (s.curator != msg.sender) revert NotCurator();", "", "anyone may act for a curator"),
    (H, " || epoch < s.unlockEpoch", "", "a stake can be withdrawn before the delay"),
    (H, "s.claimable = 0;\n        if (amount > 0)", "if (amount > 0)", "fees can be claimed twice"),
    (H, "if (poolManager.settle() != amount) revert ShortSettlement();", "poolManager.settle();",
     "a token that pays short is accepted"),
    (H, "if (block.timestamp > deadline) revert DeadlineExpired();", "", "an expired request still runs"),
    (H, "burned += o.slashed[i] + o.burnedUnvested[i];", "burned += o.slashed[i];", "a fired curator's unvested fees stay"),
    (S, "r.score += x > cx ? cx : (x < -cx ? -cx : x);", "r.score += x;", "the score is not clamped"),
    (S, "r.record += x > cx ? cx : x; // a loss counts in full", "r.record += x > cx ? cx : (x < -cx ? -cx : x);",
     "a large loss is clamped in the record"),
    (S, "r.peakRecord = r.record;\n", "\n", "the high-water mark never moves, so the same gain is paid again"),
    (S, "rows[i].unvested / 4", "rows[i].unvested / 2", "fees vest twice as fast"),
    (S, "uint256 slash = r.stake * p.slashBps / 10_000;", "uint256 slash = 0;", "firing burns no stake"),
    (S, "bool scored = r.status == IPodium.Status.Active || r.status == IPodium.Status.Retiring;",
     "bool scored = r.status == IPodium.Status.Active;", "retiring dodges the firing test"),
    (S, "r.record <= -int256(p.demoteThresholdWad)", "r.record < -int256(p.demoteThresholdWad)",
     "a record of exactly the threshold is not fired"),
    (S, "o.move = leaving || turnover2 / 2 >= o.totalNav * p.rebalanceBandBps / 10_000;", "o.move = true;",
     "money moves even inside the 0.5% band"),
    (W, "if (rest[i] && w[i] > capWad) {", "if (false && rest[i] && w[i] > capWad) {", "no curator cap"),
    (W, "if (w[0] < floorWad) {", "if (false && w[0] < floorWad) {", "no passive floor"),
    (W, "(int256(etaWad) * (scores[i] - emax))", "(int256(etaWad / 2) * (scores[i] - emax))", "learning at half the rate"),
    (M, "if (int256(hi) - int256(lo) < int256(r.minWidth)) return 2;",
     "if (int256(hi) - int256(lo) <= int256(r.minWidth)) return 2;", "the narrowest allowed range is refused"),
    (M, "> int256(r.maxCentreDistance)) return 3;", ">= int256(r.maxCentreDistance)) return 3;",
     "a range exactly at the allowed distance is refused"),
    (M, "> int256(r.maxShift)) return 4;", ">= int256(r.maxShift)) return 4;", "a shift of exactly the limit is refused"),
    (M, "if (block.timestamp < uint256(s.lastMoveAt) + r.cooldown) return 5;",
     "if (block.timestamp <= uint256(s.lastMoveAt) + r.cooldown) return 5;", "a move exactly at the end of the cooldown is refused"),
    (X, "l = x < y ? x : y;", "l = x < y ? y : x;", "liquidity is sized by the larger balance"),
    (X, "return FullMath.mulDiv(FullMath.mulDiv(x, p, Q96), p, Q96);", "return FullMath.mulDiv(x, p, Q96);",
     "token0 is valued at the square root of the price"),
    (O, "s.idle0 += f0;", "", "collected token0 fees are not credited to the sleeve"),
    (O, "return SleeveMath.value1(a0 + s.idle0, st) + a1 + s.idle1;", "return SleeveMath.value1(a0 + s.idle0, sp) + a1 + s.idle1;",
     "sleeves are valued at the spot price instead of the average"),
    (O, "sleeves[0].idle0 += left0;", "", "rounding dust disappears in a reallocation"),
    (O, "s.epochStartCentre = int24((int256(s.tickLower) + int256(s.tickUpper)) / 2);", "",
     "the per-epoch shift limit is never reset"),
    (T, "if (t - s.newTs >= window / 2) {", "if (t - s.newTs >= window) {", "the oracle's checkpoints rotate half as often"),
    (T, "if (delta < 0 && delta % d != 0) q -= 1;", "", "the average tick rounds toward zero"),
    (T, "if (elapsed < window / 2 || elapsed == 0)", "if (elapsed == 0)", "the oracle answers before it has enough history"),
]


def make_copy(where: Path) -> None:
    """What `forge test` needs, with the libraries linked and the compiled output copied so only the change is rebuilt."""
    for name in ("src", "test", "script", "foundry.toml", "out", "cache"):
        src = ROOT / name
        if src.is_dir():
            shutil.copytree(src, where / name, ignore=shutil.ignore_patterns("keeper-live*", "podium-logs.json"))
        else:
            shutil.copy2(src, where / name)
    (where / "lib").symlink_to(ROOT / "lib")
    shutil.copytree(ROOT / "data" / "derived" / "mainnet-ethusdc500-26198000-26414000",
                    where / "data" / "derived" / "mainnet-ethusdc500-26198000-26414000")
    (where / "data" / "results").mkdir(parents=True)


def run_suite(where: Path) -> tuple[bool, str]:
    """True if every test passed, otherwise False and the first test that failed."""
    p = subprocess.run(["forge", "test", "--fail-fast"], cwd=where, capture_output=True, text=True, timeout=1200,
                       env=dict(os.environ, FOUNDRY_DISABLE_NIGHTLY_WARNING="1"))
    if p.returncode == 0:
        return True, ""
    out = p.stdout + p.stderr
    if "Compilation failed" in out or "Compiler run failed" in out:
        return False, "DOES NOT COMPILE"
    # A unit test names itself on the [FAIL line; an invariant names itself after the sequence of calls that broke it.
    m = re.search(r"^\[FAIL.*\] (test\w+)\(", out, re.M) or re.search(r"(invariant_\w+)\(\) \(runs", out)
    return False, m.group(1) if m else "a test failed"


def main() -> int:
    want = " ".join(sys.argv[1:]).lower()
    bugs = [b for b in BUGS if want in b[3].lower()]
    for f, old, _, what in bugs:
        n = (ROOT / f).read_text().count(old)
        if n != 1:
            raise SystemExit(f"{f}: the code for “{what}” appears {n} times, so the list is out of date")
    t0 = time.time()
    with tempfile.TemporaryDirectory(prefix="podium-mutation-") as tmp:
        free: Queue = Queue()
        for k in range(min(WORKERS, len(bugs))):
            d = Path(tmp) / str(k)
            d.mkdir()
            make_copy(d)
            free.put(d)
        clean, why = run_suite(Path(tmp) / "0")
        if not clean:
            raise SystemExit(f"the suite already fails without a planted bug: {why}")
        print(f"the suite passes without a bug ({time.time() - t0:.0f}s); planting {len(bugs)}", flush=True)

        def plant(bug) -> tuple:
            f, old, new, what = bug
            d = free.get()
            path = d / f
            before = path.read_text()
            try:
                path.write_text(before.replace(old, new))
                passed, by = run_suite(d)
            finally:
                path.write_text(before)
                free.put(d)
            print(("MISSED  " if passed else "caught  ") + f"{what}" + (f"  [{by}]" if by else ""), flush=True)
            return f, what, not passed, by

        with ThreadPoolExecutor(WORKERS) as pool:
            results = list(pool.map(plant, bugs))
    broken = [r for r in results if r[3] == "DOES NOT COMPILE"]
    caught = sum(r[2] for r in results if r not in broken)
    total = len(results) - len(broken)
    print(f"{caught} of {total} caught in {(time.time() - t0) / 60:.0f} minutes" + (f"; {len(broken)} did not compile" if broken else ""))
    if not want:
        rows = [f"| `{f.split('/')[-1]}` | {what} | {'caught' if ok else '**missed**'} | {f'`{by}`' if by else ''} |"
                for f, what, ok, by in results]
        (Path(__file__).parent / "results.md").write_text("\n".join([
            "# Planted bugs", "",
            f"**{caught} of {total} caught.** {time.strftime('%Y-%m-%d')}. Each row is one small bug, planted on its own in a copy "
            "of the repository, with the whole suite run against it (`python3 test/mutation/run.py`). The last column is the "
            "first test that failed.", "", HISTORY, "",
            "| File | Planted bug | Result | First failing test |", "|---|---|---|---|", *rows, ""]))
    return 0 if caught == total and not broken else 1


if __name__ == "__main__":
    sys.exit(main())
