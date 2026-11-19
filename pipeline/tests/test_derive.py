"""Tests for the derive stage: packing, LP statistics, fee-growth closed forms, determinism."""
import tempfile
import unittest
from fractions import Fraction
from pathlib import Path

from pipeline import derive

DATASET = "mainnet-ethusdc500-26198000-26414000"


class PackTest(unittest.TestCase):
    def test_pack_unpack_round_trip(self):
        rec = (26198002, 1792068371, 2**159 + 7, 2**127 + 3, 2**120 + 9)
        blob = derive.pack_record(*rec)
        self.assertEqual(len(blob), 64)
        self.assertEqual(blob[29:32], b"\0\0\0")
        self.assertEqual(derive.unpack_record(blob), rec)

    def test_pack_rejects_out_of_range(self):
        with self.assertRaises(ValueError):
            derive.pack_record(2**32, 0, 1, 1, 1)
        with self.assertRaises(ValueError):
            derive.pack_record(1, 0, 2**160, 1, 1)


class FeeGrowthTest(unittest.TestCase):
    def test_up_move_matches_appendix_c1(self):
        sa, sb = 2**96, 2**96 + 10**20
        g0, g1 = derive.fee_growth_exact([sa, sb], 500)
        self.assertEqual(g0, 0)
        self.assertEqual(g1, Fraction(sb - sa) * Fraction(500, 10**6 - 500) * 2**32)

    def test_down_move_matches_appendix_c1(self):
        sa, sb = 2**96 + 10**20, 2**96
        g0, g1 = derive.fee_growth_exact([sa, sb], 500)
        self.assertEqual(g1, 0)
        exact = Fraction(sa - sb, sa * sb) * Fraction(500, 10**6 - 500) * 2**224
        self.assertLess(abs(g0 - exact), Fraction(1, 2**80))  # fixed-point term error, far below 1 X128 unit


class DatasetTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.out = Path(cls.tmp.name) / "a"
        derive.derive(DATASET, cls.out)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def test_lp_widths_match_spec(self):
        import json
        lp = json.loads((self.out / "lp_behaviour.json").read_text())
        self.assertEqual(lp["added_width_ticks"]["p10"], 60)
        self.assertEqual(lp["added_width_ticks"]["p50"], 1220)
        self.assertEqual(lp["added_width_ticks"]["p90"], 5110)
        self.assertEqual(lp["added_width_ticks"]["n"], 232)
        self.assertEqual(lp["positions_touched"], 302)
        self.assertEqual(lp["liquidity_transactions"], 377)
        self.assertEqual(lp["same_tx_remove_and_add"], 7)
        self.assertEqual(lp["bot_widths"], {"steady": 1220, "drifter": 1220, "reckless": 60})

    def test_tape_bin_size_and_first_record(self):
        blob = (self.out / "replay" / "tape.bin").read_bytes()
        self.assertEqual(len(blob), 47256 * 64)
        bn, ts, sp, liq, amt = derive.unpack_record(blob[:64])
        self.assertEqual((bn, ts), (26198002, 1792068371))

    def test_derive_is_deterministic(self):
        out2 = Path(self.tmp.name) / "b"
        derive.derive(DATASET, out2)
        for p in sorted(self.out.rglob("*")):
            if p.is_file():
                self.assertEqual(p.read_bytes(), (out2 / p.relative_to(self.out)).read_bytes(), p.name)


class FreshWindowTest(unittest.TestCase):
    def test_derive_works_for_a_dataset_after_the_split(self):
        import json
        with tempfile.TemporaryDirectory() as d:
            out = Path(d)
            derive.derive("mainnet-ethusdc500-26414001-26452000", out)
            fx = json.loads((out / "replay" / "fixture.json").read_text())
            self.assertIsNone(fx["split"]["dev_last_index"])
            self.assertEqual(fx["records"], 9429)


if __name__ == "__main__":
    unittest.main()
