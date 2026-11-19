// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title Reader for data/derived/<dataset>/replay/tape.bin (spec §8.6)
/// @dev 64 bytes per swap, big-endian: block uint32 | timestamp uint40 | sqrtPriceX96 uint160 | 3 zero bytes |
/// real active liquidity uint128 | abs(amount1) uint128.
library TapeReader {
    struct Row {
        uint32 blockNumber;
        uint40 timestamp;
        uint160 sqrtPriceX96;
        uint128 liquidity;
        uint128 absAmount1;
    }

    function rows(bytes memory tape) internal pure returns (uint256) {
        return tape.length / 64;
    }

    function row(bytes memory tape, uint256 i) internal pure returns (Row memory r) {
        uint256 w0;
        uint256 w1;
        assembly {
            let p := add(add(tape, 32), mul(i, 64))
            w0 := mload(p)
            w1 := mload(add(p, 32))
        }
        r.blockNumber = uint32(w0 >> 224);
        r.timestamp = uint40(w0 >> 184);
        r.sqrtPriceX96 = uint160(w0 >> 24);
        r.liquidity = uint128(w1 >> 128);
        r.absAmount1 = uint128(w1);
    }
}
