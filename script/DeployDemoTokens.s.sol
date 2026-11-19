// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {DemoToken} from "../src/demo/DemoToken.sol";

/// @notice Deploy mWETH (18 decimals) and mUSDC (6 decimals) with CREATE2 so that mWETH < mUSDC, which makes the
/// 18-decimal token currency0 as in the real ETH/USDC pool. Mints MINT0 / MINT1 to the deployer. Demo only.
contract DeployDemoTokens is Script {
    function run() external returns (DemoToken weth, DemoToken usdc) {
        bytes32 base = keccak256(abi.encode("podium.demo-tokens.v1", vm.envOr("TOKEN_SALT", uint256(0))));
        vm.startBroadcast();
        (, address deployer,) = vm.readCallers();
        weth = new DemoToken{salt: base}("Mock WETH", "mWETH", 18);
        for (uint256 i;; ++i) {
            bytes32 s = keccak256(abi.encode(base, i));
            bytes32 h =
                keccak256(abi.encodePacked(type(DemoToken).creationCode, abi.encode("Mock USDC", "mUSDC", uint8(6))));
            address at = address(
                uint160(
                    uint256(keccak256(abi.encodePacked(bytes1(0xff), 0x4e59b44847b379578588920cA78FbF26c0B4956C, s, h)))
                )
            );
            if (at > address(weth)) {
                usdc = new DemoToken{salt: s}("Mock USDC", "mUSDC", 6);
                break;
            }
        }
        weth.mint(deployer, vm.envOr("MINT0", uint256(1e30)));
        usdc.mint(deployer, vm.envOr("MINT1", uint256(1e24)));
        vm.stopBroadcast();
        console2.log(string.concat("TOKEN0=", vm.toString(address(weth))));
        console2.log(string.concat("TOKEN1=", vm.toString(address(usdc))));
    }
}
