"""Tests for the two-market test: the registered windows, the change of units and the counting."""
import json
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from pipeline import common, markets, study
from pipeline.derive import pack_record, unpack_record


class WindowsTest(unittest.TestCase):
    def test_the_studys_windows_plus_the_headline_month(self):
        w = markets.windows()
        self.assertEqual(len(w), 21)
        self.assertEqual(w[:20], study.windows())
        self.assertEqual(w[20], (26_198_000, 26_413_999))
        self.assertEqual(len(set(markets.all_ids())), 42)


class RescaleTest(unittest.TestCase):
    """WBTC counted with 18 decimals instead of 8: prices keep their ratios and the other token keeps its amounts."""

    def rescaled(self, market: str) -> tuple[list, list]:
        rows = [(100, 1_000, 5 * 2**96, 7 * 10**15, 12_345), (101, 1_012, 6 * 2**96, 7 * 10**15, 54_321)]
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp) / "replay"
            d.mkdir()
            (d / "tape.bin").write_bytes(b"".join(pack_record(*r) for r in rows))
            (d / "fixture.json").write_text(json.dumps({"tape_bin_sha256": "old", "head": [], "tail": [], "fee_growth": {}}))
            with mock.patch.object(common, "derived_dir", lambda ds: Path(tmp)):
                for _ in range(2):  # the second call must change nothing
                    markets.rescale(f"mainnet-{market}500-1-2")
            blob = (d / "tape.bin").read_bytes()
            self.assertEqual(json.loads((d / "fixture.json").read_text())["tape_bin_sha256"], common.sha256_file(d / "tape.bin"))
        return rows, [unpack_record(blob[i:i + 64]) for i in range(0, len(blob), 64)]

    def test_wbtc_as_the_second_token(self):
        before, after = self.rescaled("ethwbtc")
        for b, a in zip(before, after):
            self.assertEqual(a, (b[0], b[1], b[2] * 10**5, b[3] * 10**5, b[4] * 10**10))

    def test_wbtc_as_the_first_token(self):
        before, after = self.rescaled("wbtcusdc")
        for b, a in zip(before, after):
            self.assertEqual(a, (b[0], b[1], b[2] // 10**5, b[3] * 10**5, b[4]))


class BehindTest(unittest.TestCase):
    def test_counts_months_past_five_and_ten_points(self):
        b = markets.behind([0.01, -0.051, -0.2, -0.10])
        self.assertEqual((b["n"], b["ahead"], b["over_5"], b["over_10"]), (4, 1, 3, 1))
        self.assertAlmostEqual(b["worst"], -0.2)


if __name__ == "__main__":
    unittest.main()
