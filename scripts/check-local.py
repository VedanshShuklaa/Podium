#!/usr/bin/env python3
"""End-to-end check of the deploy scripts and the hook on anvil (spec §13.2). Runs in CI.

    python3 scripts/check-local.py

The local demo on the first 500 tape rows, plus a second depositor, with assertions: at least one settlement,
weights summing to one, at least one refused move, and a deposit and a full withdrawal by someone else succeeding.
"""
from __future__ import annotations

import importlib.util
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("demo_local", HERE / "demo-local.py")
demo = importlib.util.module_from_spec(spec)
spec.loader.exec_module(demo)


class Args:
    rows = 500
    rows_per_second = 0
    port = 8546
    keep = False


def main() -> int:
    tape = demo.read_tape(Args.rows)
    d = demo.Demo(Args)
    c = d.c
    state = {"deposited": False, "withdrew": False, "deposit_block": None, "oom": False}

    def on_block(dm, gi, registered):
        a = dm.a
        if registered and not state["oom"]:
            state["oom"] = dm.out_of_mandate(0) != 0  # one deliberate refusal straight away
        if gi == 100 and not state["deposited"]:
            # a second depositor, from anvil's account #1
            c.send(a["TOKEN0"], "mint(address,uint256)", demo.w_addr(demo.USER), demo.w_uint(10**24))
            c.send(a["TOKEN1"], "mint(address,uint256)", demo.w_addr(demo.USER), demo.w_uint(10**18))
            for t in ("TOKEN0", "TOKEN1"):
                c.send(a[t], "approve(address,uint256)", demo.w_addr(a["HOOK"]), demo.w_uint(2**256 - 1), frm=demo.USER)
            supply = demo.words(c.call(a["HOOK"], "totalSupply()"))[0]
            c.send(a["HOOK"], "deposit(uint256,uint256,uint256,address,uint256)", demo.w_uint(supply // 100),
                   demo.w_uint(2**256 - 1), demo.w_uint(2**256 - 1), demo.w_addr(demo.USER), demo.w_uint(2**64),
                   frm=demo.USER)
            state["deposited"] = True
        if gi == 300 and state["deposited"] and not state["withdrew"]:
            bal = demo.words(c.call(a["HOOK"], "balanceOf(address)", demo.w_addr(demo.USER)))[0]
            c.send(a["HOOK"], "withdraw(uint256,uint256,uint256,address,uint256)", demo.w_uint(bal), demo.w_uint(0),
                   demo.w_uint(0), demo.w_addr(demo.USER), demo.w_uint(2**64), frm=demo.USER)
            state["withdrew"] = demo.words(c.call(a["HOOK"], "balanceOf(address)", demo.w_addr(demo.USER)))[0] == 0

    try:
        d.start(tape)
        stats = d.run(tape, on_block)
        weights = demo.words(c.call(d.a["HOOK"], "weights()"))
    finally:
        d.stop()
    checks = {
        "at least one settlement": stats["settlements"] >= 1,
        "weights sum to one": sum(weights) == 10**18,
        "at least one refused move": stats["refusals"] >= 1,
        "a second depositor deposited": state["deposited"],
        "and withdrew in full": state["withdrew"],
    }
    print(stats)
    for k, v in checks.items():
        print(f"  {'PASS' if v else 'FAIL'}  {k}")
    ok = all(checks.values())
    print("check-local:", "PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
