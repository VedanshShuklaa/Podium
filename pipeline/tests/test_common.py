"""Unit tests for the canonical tape format and log decoding (stdlib unittest)."""
import gzip
import hashlib
import io
import tempfile
import unittest
from pathlib import Path

from pipeline import common


class CanonicalCsvTest(unittest.TestCase):
    def test_writer_produces_canonical_text(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "x.csv.gz"
            sha, n = common.write_canonical_csv(path, ["a", "b", "c"], [(1, -2, "0xAB"), (30, 0, "0xcd")])
            raw = gzip.decompress(path.read_bytes())
            self.assertEqual(raw, b"a,b,c\n1,-2,0xab\n30,0,0xcd\n")
            self.assertEqual(sha, hashlib.sha256(raw).hexdigest())
            self.assertEqual(n, 2)

    def test_gzip_bytes_are_stable(self):
        with tempfile.TemporaryDirectory() as d:
            p1, p2 = Path(d) / "1.gz", Path(d) / "2.gz"
            common.write_canonical_csv(p1, ["a"], [(1,), (2,)])
            common.write_canonical_csv(p2, ["a"], [(1,), (2,)])
            self.assertEqual(p1.read_bytes(), p2.read_bytes())

    def test_reader_round_trips_integers_exactly(self):
        big = 2**159 + 12345
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / "x.csv.gz"
            common.write_canonical_csv(p, ["v", "h"], [(big, "0x01"), (-big, "0x02")])
            rows = common.read_csv(p)
            self.assertEqual(int(rows[0]["v"]), big)
            self.assertEqual(int(rows[1]["v"]), -big)
            self.assertEqual(rows[1]["h"], "0x02")

    def test_rows_must_be_lowercase_hex(self):
        self.assertEqual(common.canon("0xABCDEF"), "0xabcdef")
        self.assertEqual(common.canon(-5), "-5")


class DecodeTest(unittest.TestCase):
    def word(self, v):
        return format(v % (1 << 256), "064x")

    def test_signed_word(self):
        self.assertEqual(common.signed("0x" + "f" * 64), -1)
        self.assertEqual(common.signed("0x" + "0" * 63 + "5"), 5)

    def test_decode_swap_log(self):
        data = "0x" + "".join(self.word(v) for v in (-1000, 2000, 2**100, 10**18, -198000, 625))
        log = {
            "blockNumber": hex(26198002), "logIndex": hex(40), "transactionHash": "0xABC",
            "blockTimestamp": hex(1792068371),
            "topics": [common.TOPIC_SWAP, "0x" + "11" * 32, "0x" + "0" * 24 + "AA" * 20],
            "data": data,
        }
        row = common.decode_swap(log)
        self.assertEqual(row, (26198002, 40, "0xabc", 1792068371, "0x" + "aa" * 20, -1000, 2000, 2**100, 10**18, -198000, 625))

    def test_decode_modify_log(self):
        data = "0x" + "".join(self.word(v) for v in (-198010, -197000, -(10**15))) + "ab" * 32
        log = {
            "blockNumber": hex(5), "logIndex": hex(1), "transactionHash": "0xDEF", "blockTimestamp": hex(99),
            "topics": [common.TOPIC_MODIFY, "0x" + "11" * 32, "0x" + "0" * 24 + "BB" * 20],
            "data": data,
        }
        self.assertEqual(common.decode_modify(log), (5, 1, "0xdef", 99, "0x" + "bb" * 20, -198010, -197000, -(10**15), "0x" + "ab" * 32))

    def test_host_only_never_full_url(self):
        self.assertEqual(common.host_of("https://user:key@example.org/path?apikey=1"), "example.org")


class RegistryTest(unittest.TestCase):
    def test_dataset_a_is_registered_and_pinned(self):
        ds = common.load_dataset("mainnet-ethusdc500-26198000-26414000")
        self.assertEqual(ds["from_block"], 26198000)
        self.assertEqual(ds["to_block"], 26414000)
        self.assertEqual(ds["swaps_sha256"], "a9a8a605a2876206584d296c9b092bd81cc172e8a57ee9ef48f9eccb0d1a30d6")


if __name__ == "__main__":
    unittest.main()
