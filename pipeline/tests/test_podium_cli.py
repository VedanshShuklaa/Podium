"""Tests for scripts/podium.py: the rule checks, the bytecode comparison and the plain-words explanation."""
import copy
import importlib.util
import unittest
from decimal import Decimal
from pathlib import Path

from sim.reference import WAD, weights

ROOT = Path(__file__).resolve().parent.parent.parent
_spec = importlib.util.spec_from_file_location("podium_cli", ROOT / "scripts" / "podium.py")
podium = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(podium)

CFG = {"eta": 2_482_200_000_000_000_000, "clamp": 5 * 10**16, "floor": 2 * 10**17, "cap": 5 * 10**17,
       "prior": 25 * 10**16, "threshold": 10**17}
W = 10**18


def settlement(epoch, rows, fired=(), fees=()):
    """rows: {sleeve: (excess, score, record)} for curators, all in WAD. Weights come from the 60-digit model."""
    scores = [Decimal(0)] * 6
    part = [True] + [False] * 5
    for i, (_, score, _) in rows.items():
        scores[i], part[i] = Decimal(score) / WAD, i not in fired
    w = weights(scores, [Decimal(1)] + [Decimal(CFG["prior"]) / WAD] * 5, part, Decimal(CFG["eta"]) / WAD,
                Decimal(CFG["floor"]) / WAD, Decimal(CFG["cap"]) / WAD)
    wad = [int((x * WAD).to_integral_value()) for x in w]
    wad[0] = W - sum(wad[i] for i in rows)
    sleeves = {0: {"nav": 10**9, "growth": W, "excess": 0, "score": 0, "record": 0, "weight": wad[0], "fee": 0,
                   "slashed": 0, "burned": 0}}
    for i, (x, score, record) in rows.items():
        sleeves[i] = {"nav": 10**8, "growth": W, "excess": x, "score": score, "record": record,
                      "weight": 0 if i in fired else wad[i], "fee": 5 if i in fees else 0,
                      "slashed": 7 if i in fired else 0, "burned": 0}
    return {"epoch": epoch, "ts": 1_796_000_000 + 120 * epoch, "block": 100 + epoch, "twap_tick": -200_000,
            "spot_tick": -200_000, "total_nav": 2 * 10**9, "supply": 2 * 10**14, "sleeves": sleeves}


def history():
    up, down = 2 * 10**16, -6 * 10**16
    return [
        settlement(0, {1: (0, 0, 0), 2: (0, 0, 0)}),
        settlement(1, {1: (up, up, up), 2: (down, -5 * 10**16, down)}, fees=(1,)),
        settlement(2, {1: (up, 2 * up, 2 * up), 2: (down, -10**17, 2 * down)}, fired=(2,), fees=(1,)),
    ]


class RulesTest(unittest.TestCase):
    def problems(self, h):
        return podium.check_history(h, {1: 0, 2: 0}, CFG)["problems"]

    def test_a_history_that_follows_the_rules_passes(self):
        r = podium.check_history(history(), {1: 0, 2: 0}, CFG)
        self.assertEqual(r["problems"], [])
        self.assertEqual((r["settlements"], r["firings"], r["fees"]), (3, 1, 2))
        self.assertLessEqual(r["worst_weight_error"], 2)

    def tampered(self, epoch, sleeve, field, value):
        h = copy.deepcopy(history())
        h[epoch]["sleeves"][sleeve][field] = value
        return self.problems(h)

    def test_a_wrong_weight_is_caught(self):
        h = copy.deepcopy(history())
        h[1]["sleeves"][1]["weight"] += 10**12
        h[1]["sleeves"][0]["weight"] -= 10**12
        self.assertTrue(any("weight" in p for p in self.problems(h)))

    def test_a_wrong_score_or_record_is_caught(self):
        self.assertTrue(any("score" in p for p in self.tampered(1, 1, "score", 1)))
        self.assertTrue(any("record" in p for p in self.tampered(1, 2, "record", 0)))

    def test_a_firing_above_the_line_and_a_missed_firing_are_caught(self):
        self.assertTrue(any("fired" in p for p in self.tampered(1, 2, "slashed", 7)))
        self.assertTrue(any("not fired" in p for p in self.tampered(2, 2, "slashed", 0)))

    def test_a_fee_without_a_new_high_is_caught(self):
        self.assertTrue(any("fee" in p for p in self.tampered(1, 2, "fee", 5)))

    def test_a_missing_epoch_is_caught(self):
        h = history()
        del h[1]
        self.assertTrue(any("epoch" in p for p in self.problems(h)))


class CodeTest(unittest.TestCase):
    def test_immutables_and_library_addresses_are_ignored_and_nothing_else(self):
        art = {"object": "0x6001" + "__$" + "a" * 34 + "$__" + "00" * 4 + "6002a264",
               "immutableReferences": {"7": [{"start": 22, "length": 4}]}}
        ok = "6001" + "11" * 20 + "deadbeef" + "6002a264"
        self.assertTrue(podium.same_code(art, ok, library=False))
        self.assertFalse(podium.same_code(art, "6003" + ok[4:], library=False))
        self.assertFalse(podium.same_code(art, ok + "00", library=False))


class ScanTest(unittest.TestCase):
    def test_block_windows_cover_every_block_once(self):
        w = podium.block_windows(100, 2_350)
        self.assertEqual(w, [(100, 1_099), (1_100, 2_099), (2_100, 2_350)])
        self.assertEqual(podium.block_windows(5, 4), [])


class CoverageTest(unittest.TestCase):
    """The log reader keeps one continuous block range and extends it backwards only as far as it must."""

    @staticmethod
    def ev(block, epoch):
        return {"blockNumber": hex(block), "logIndex": "0x1", "data": "0x", "topics": [podium.T_EPOCH, hex(epoch)]}

    def chain(self, blocks):
        logs = [self.ev(b, e) for e, b in enumerate(blocks)]
        return lambda a, z: [x for x in logs if a <= int(x["blockNumber"], 16) <= z]

    def test_it_walks_back_until_it_has_enough(self):
        start = podium.DEPLOY_BLOCK
        read = self.chain([start + 100, start + 5_000, start + 60_000, start + 60_100])
        cover, logs = podium.extend_back(None, start + 60_200, lambda found: len(found) >= 2, read)
        self.assertEqual([int(x["topics"][1], 16) for x in logs], [2, 3])
        self.assertGreater(cover[0], start + 10_000)

    def test_asking_for_everything_reaches_the_deployment(self):
        start = podium.DEPLOY_BLOCK
        read = self.chain([start + 100, start + 5_000, start + 60_000])
        cover, logs = podium.extend_back(None, start + 60_200, lambda found: False, read)
        self.assertEqual(len(logs), 3)
        self.assertEqual(cover[0], start)


class PartialHistoryTest(unittest.TestCase):
    def test_a_history_that_starts_in_the_middle_is_still_checked(self):
        part = history()[1:]
        r = podium.check_history(part, {}, CFG, complete=False)
        self.assertEqual(r["problems"], [])
        part[1]["sleeves"][1]["score"] += 1
        self.assertTrue(podium.check_history(part, {}, CFG, complete=False)["problems"])


class BatchTest(unittest.TestCase):
    def test_only_the_calls_that_failed_are_asked_again(self):
        asked = []

        def fake(url, body):
            asked.append([b["id"] for b in body])
            # The endpoint answers the first two calls of a batch and refuses the rest, as a rate limit does.
            return [{"id": b["id"], "result": b["params"][0] * 2} if n < 2 else {"id": b["id"], "error": "slow down"}
                    for n, b in enumerate(body)]

        real, podium.http, pause, podium.time.sleep = podium.http, fake, podium.time.sleep, lambda s: None
        try:
            out = podium.rpc_batch("x", [("m", [k]) for k in range(5)])
        finally:
            podium.http, podium.time.sleep = real, pause
        self.assertEqual(out, [0, 2, 4, 6, 8])
        self.assertEqual(asked, [[0, 1, 2, 3, 4], [2, 3, 4], [4]])


class ExplainTest(unittest.TestCase):
    def test_the_settlement_that_fired_reckless_is_told_in_words(self):
        h, names, _ = podium.replay_history("mainnet-ethusdc500-26198000-26414000", "full")
        text = podium.explain(h, 125, names)
        self.assertIn("Reckless", text)
        self.assertIn("fired", text)
        self.assertIn("−11.6%", text)
        self.assertIn("epoch 125", text.lower())

    def test_an_unknown_epoch_is_refused(self):
        h, names, _ = podium.replay_history("mainnet-ethusdc500-26198000-26414000", "full")
        with self.assertRaises(SystemExit):
            podium.explain(h, 9_999, names)


if __name__ == "__main__":
    unittest.main()
