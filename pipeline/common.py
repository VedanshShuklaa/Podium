"""Shared helpers for the Podium data pipeline. Python 3.12 standard library only.

Data flows one way: raw -> tape -> derived -> results -> report (spec §5, §8.2).
Integers stay Python ints end to end; nothing here passes a chain value through a float.
"""
from __future__ import annotations

import csv
import gzip
import hashlib
import io
import json
import os
import time
import tomllib
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / "data"

TOPIC_SWAP = "0x40e9cecb9f5f1f1c5b9c97dec2917b7ee92e57ba5563708daca94dd84ad7112f"
TOPIC_MODIFY = "0xf208f4912782fd25c7f114ca3723a2d5dd6f3bcc3ac8db5af63baa85f711d5ec"

SWAP_HEADER = ["block_number", "log_index", "tx_hash", "block_timestamp", "sender", "amount0", "amount1",
               "sqrt_price_x96", "liquidity", "tick", "fee"]
MODIFY_HEADER = ["block_number", "log_index", "tx_hash", "block_timestamp", "sender", "tick_lower", "tick_upper",
                 "liquidity_delta", "salt"]
BLOCK_HEADER = ["block_number", "timestamp", "base_fee_per_gas"]

# Keyless endpoints verified 2026-11-14 (spec §7.3). Primary, cross-check, fallback.
DEFAULT_RPCS = ["https://gateway.tenderly.co/public/mainnet", "https://rpc.mevblocker.io", "https://rpc.flashbots.net"]
USER_AGENT = "podium-pipeline"


# ---------------------------------------------------------------- registry and paths

def load_registry() -> dict:
    with open(DATA / "datasets.toml", "rb") as f:
        return tomllib.load(f)


def load_dataset(dataset: str) -> dict:
    reg = load_registry()
    if dataset not in reg:
        raise SystemExit(f"unknown dataset {dataset!r}; known: {', '.join(reg)}")
    ds = dict(reg[dataset])
    ds["id"] = dataset
    return ds


def tape_dir(dataset: str) -> Path:
    return DATA / "tape" / dataset


def derived_dir(dataset: str) -> Path:
    return DATA / "derived" / dataset


def results_dir(dataset: str, run: str) -> Path:
    return DATA / "results" / dataset / run


# ---------------------------------------------------------------- canonical CSV

def canon(v) -> str:
    """Canonical text of one field: base-10 integers, lowercase hex strings."""
    if isinstance(v, bool):
        raise TypeError("booleans are not tape values")
    if isinstance(v, int):
        return str(v)
    s = str(v)
    return s.lower() if s.startswith(("0x", "0X")) else s


def canonical_text(header: list[str], rows) -> bytes:
    out = [",".join(header) + "\n"]
    out += [",".join(canon(x) for x in r) + "\n" for r in rows]
    return "".join(out).encode()


def gzip_bytes(raw: bytes) -> bytes:
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode="wb", mtime=0, filename="") as f:
        f.write(raw)
    return buf.getvalue()


def write_canonical_csv(path: Path, header: list[str], rows) -> tuple[str, int]:
    """Write rows as canonical CSV, gzip with mtime 0. Returns (sha256 of uncompressed bytes, row count)."""
    rows = list(rows)
    raw = canonical_text(header, rows)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(gzip_bytes(raw))
    return hashlib.sha256(raw).hexdigest(), len(rows)


def read_csv(path: Path) -> list[dict]:
    raw = path.read_bytes()
    if path.suffix == ".gz":
        raw = gzip.decompress(raw)
    return list(csv.DictReader(io.StringIO(raw.decode())))


def sha256_uncompressed(path: Path) -> str:
    raw = path.read_bytes()
    if path.suffix == ".gz":
        raw = gzip.decompress(raw)
    return hashlib.sha256(raw).hexdigest()


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write_json(path: Path, obj) -> None:
    """Deterministic JSON: sorted keys, two-space indent, trailing newline."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(obj, indent=2, sort_keys=True) + "\n")


# ---------------------------------------------------------------- decoding

def signed(word: str, bits: int = 256) -> int:
    v = int(word, 16)
    return v - (1 << bits) if v >> (bits - 1) else v


def words(data: str) -> list[str]:
    d = data[2:] if data.startswith("0x") else data
    return [d[i:i + 64] for i in range(0, len(d), 64)]


def _topic_address(topic: str) -> str:
    return "0x" + topic[-40:].lower()


def decode_swap(log: dict) -> tuple:
    w = words(log["data"])
    return (int(log["blockNumber"], 16), int(log["logIndex"], 16), log["transactionHash"].lower(),
            int(log["blockTimestamp"], 16), _topic_address(log["topics"][2]),
            signed(w[0]), signed(w[1]), int(w[2], 16), int(w[3], 16), signed(w[4]), int(w[5], 16))


def decode_modify(log: dict) -> tuple:
    w = words(log["data"])
    return (int(log["blockNumber"], 16), int(log["logIndex"], 16), log["transactionHash"].lower(),
            int(log["blockTimestamp"], 16), _topic_address(log["topics"][2]),
            signed(w[0]), signed(w[1]), signed(w[2]), "0x" + w[3].lower())


# ---------------------------------------------------------------- JSON-RPC

def host_of(url: str) -> str:
    """Hostname only. Never record a full URL: a user-supplied one may carry a key (spec §7.3)."""
    return urllib.parse.urlsplit(url).hostname or "unknown"


def rpc_urls() -> list[str]:
    env = os.environ.get("PODIUM_RPC_URLS", "").strip()
    return [u.strip() for u in env.split(",") if u.strip()] if env else list(DEFAULT_RPCS)


class RpcError(RuntimeError):
    pass


class Rpc:
    """One endpoint, polite: one request at a time, a pause between requests, backoff on 429/5xx."""

    def __init__(self, url: str, pause: float = 0.25, tries: int = 6):
        self.url, self.pause, self.tries = url, pause, tries
        self.host = host_of(url)
        self.requests = 0

    def call(self, method: str, params: list):
        body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
        req = urllib.request.Request(self.url, data=body,
                                     headers={"content-type": "application/json", "user-agent": USER_AGENT})
        last: Exception | None = None
        for attempt in range(self.tries):
            time.sleep(self.pause)
            try:
                self.requests += 1
                with urllib.request.urlopen(req, timeout=120) as r:
                    j = json.loads(r.read())
            except urllib.error.HTTPError as e:
                last = e
                if e.code == 413:
                    raise RpcError(f"range too large (HTTP 413) at {self.host}") from e
                if e.code in (429, 500, 502, 503, 504, 520, 522, 524, 529):
                    time.sleep(float(e.headers.get("retry-after") or 2 * 2 ** attempt))
                    continue
                raise RpcError(f"HTTP {e.code} at {self.host}") from e
            except (urllib.error.URLError, TimeoutError, ConnectionError) as e:
                last = e
                time.sleep(2 * 2 ** attempt)
                continue
            if "error" in j:
                msg = str(j["error"])
                last = RpcError(msg)
                low = msg.lower()
                if any(k in low for k in ("limit", "range", "too many", "exceed", "query returned more")):
                    raise RpcError(f"limit: {msg}")
                if "temporarily" in low or "timeout" in low or "unavailable" in low:
                    time.sleep(2 * 2 ** attempt)
                    continue
                raise RpcError(msg)
            return j["result"]
        raise RpcError(f"{self.host} kept failing: {last}")


def raw_cache_path(dataset: str, host: str, event: str, b0: int, b1: int) -> Path:
    return DATA / "raw" / dataset / host / event / f"logs_{b0}_{b1}.json.gz"


def get_logs(rpc: Rpc, dataset: str, event: str, address: str, topics: list, b0: int, b1: int,
             start_chunk: int = 40_000, min_chunk: int = 500) -> list[dict]:
    """eth_getLogs over [b0, b1] with adaptive chunking and a resumable raw cache (spec §9)."""
    out: list[dict] = []
    chunk, b = start_chunk, b0
    while b <= b1:
        e = min(b + chunk - 1, b1)
        cache = raw_cache_path(dataset, rpc.host, event, b, e)
        if cache.exists():
            logs = json.loads(gzip.decompress(cache.read_bytes()))
        else:
            try:
                logs = rpc.call("eth_getLogs", [{"address": address, "fromBlock": hex(b), "toBlock": hex(e),
                                                 "topics": topics}])
            except RpcError as err:
                if chunk > min_chunk:
                    chunk = max(min_chunk, chunk // 2)
                    continue
                raise RpcError(f"chunk {b}-{e} failed at minimum size: {err}") from err
            cache.parent.mkdir(parents=True, exist_ok=True)
            cache.write_bytes(gzip_bytes(json.dumps(logs, sort_keys=True).encode()))
        out += logs
        b = e + 1
    out.sort(key=lambda l: (int(l["blockNumber"], 16), int(l["logIndex"], 16)))
    return out
