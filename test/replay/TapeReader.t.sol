// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {TapeReader} from "../utils/TapeReader.sol";

/// The packer (pipeline/derive.py) and this reader agree on the 64-byte layout (spec §10.5, MUST).
contract TapeReaderTest is Test {
    using stdJson for string;

    string constant DIR = "data/derived/mainnet-ethusdc500-26198000-26414000/replay/";

    function test_readerMatchesFixture() public view {
        bytes memory tape = vm.readFileBinary(string.concat(DIR, "tape.bin"));
        string memory fx = vm.readFile(string.concat(DIR, "fixture.json"));
        assertEq(tape.length / 64, fx.readUint(".records"));
        assertEq(sha256(tape), fx.readBytes32(string.concat(".tape_bin_sha256")));
        for (uint256 k; k < 3; ++k) {
            check(tape, fx, string.concat(".head[", vm.toString(k), "]"));
            check(tape, fx, string.concat(".tail[", vm.toString(k), "]"));
        }
    }

    function check(bytes memory tape, string memory fx, string memory key) internal pure {
        uint256 i = fx.readUint(string.concat(key, ".index"));
        TapeReader.Row memory r = TapeReader.row(tape, i);
        assertEq(r.blockNumber, fx.readUint(string.concat(key, ".block")));
        assertEq(r.timestamp, fx.readUint(string.concat(key, ".timestamp")));
        assertEq(r.sqrtPriceX96, vm.parseUint(fx.readString(string.concat(key, ".sqrt_price_x96"))));
        assertEq(r.liquidity, vm.parseUint(fx.readString(string.concat(key, ".liquidity"))));
        assertEq(r.absAmount1, vm.parseUint(fx.readString(string.concat(key, ".abs_amount1"))));
    }
}
