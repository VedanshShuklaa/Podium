// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {Deployers} from "@uniswap/v4-core/test/utils/Deployers.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {PodiumHook} from "../../src/PodiumHook.sol";
import {PodiumLens} from "../../src/PodiumLens.sol";
import {IPodium} from "../../src/interfaces/IPodium.sol";
import {DemoToken} from "../../src/demo/DemoToken.sol";

/// @notice Shared setup: a fresh PoolManager, mWETH (18 dp) < mUSDC (6 dp), the hook at a flag-valid address.
abstract contract PodiumTestBase is Test, Deployers {
    using StateLibrary for IPoolManager;

    // Real ETH/USDC sqrt price at the first tape row (about 2,354.59 USDC per ETH, tick -198,710).
    uint160 internal constant START_PRICE = 3844473380358301063055715;
    uint160 internal constant HOOK_FLAGS = uint160(
        Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.AFTER_SWAP_FLAG
            | Hooks.BEFORE_DONATE_FLAG
    );
    address internal constant WETH_ADDR = address(0x1000000000000000000000000000000000000001);
    address internal constant USDC_ADDR = address(0x2000000000000000000000000000000000000002);
    address internal constant DEAD = 0x000000000000000000000000000000000000dEaD;

    PodiumHook internal hook;
    PodiumLens internal lens;
    DemoToken internal weth;
    DemoToken internal usdc;
    PoolKey internal pkey;

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal carol = makeAddr("carol");

    uint256 internal seedShares = 1e16; // full-range liquidity; about 485k USDC of value at START_PRICE

    function defaultConfig() internal view returns (IPodium.Config memory c) {
        c.epochLength = 14_400;
        c.twapWindow = 1_800;
        c.maxDeviationTicks = 150;
        c.passiveLower = -887_270;
        c.passiveUpper = 887_270;
        c.minWidthTicks = 60;
        c.maxCentreDistanceTicks = 1_000;
        c.maxShiftPerEpochTicks = 1_500;
        c.moveCooldown = 3_600;
        c.etaWad = 2.4822e18;
        c.clampXWad = 0.05e18;
        c.passiveFloorWad = 0.2e18;
        c.curatorCapWad = 0.5e18;
        c.entryPriorWad = 0.25e18;
        c.minStakeShares = seedShares / 100;
        c.slashBps = 5_000;
        c.demoteThresholdWad = 0.1e18;
        c.perfFeeBps = 1_000;
        c.unstakeDelayEpochs = 2;
        c.rebalanceBandBps = 50;
    }

    function setUpPodium() internal {
        setUpPodium(defaultConfig());
    }

    function setUpPodium(IPodium.Config memory cfg) internal {
        vm.warp(1_792_068_371);
        vm.roll(26_198_002);
        deployFreshManagerAndRouters();
        deployCodeTo("DemoToken.sol:DemoToken", abi.encode("Mock WETH", "mWETH", uint8(18)), WETH_ADDR);
        deployCodeTo("DemoToken.sol:DemoToken", abi.encode("Mock USDC", "mUSDC", uint8(6)), USDC_ADDR);
        weth = DemoToken(WETH_ADDR);
        usdc = DemoToken(USDC_ADDR);
        hook = deployHook(Currency.wrap(WETH_ADDR), Currency.wrap(USDC_ADDR), address(this), cfg);
        lens = new PodiumLens(hook);
        pkey = hook.poolKey();
        manager.initialize(pkey, START_PRICE);
        fund(address(this), 1e30, 1e24);
        hook.deposit(seedShares, type(uint256).max, type(uint256).max, address(this), block.timestamp);
    }

    function deployHook(Currency c0, Currency c1, address initializer_, IPodium.Config memory cfg)
        internal
        returns (PodiumHook h)
    {
        bytes memory args = abi.encode(manager, c0, c1, uint24(500), int24(10), initializer_, cfg);
        bytes32 initHash = keccak256(abi.encodePacked(type(PodiumHook).creationCode, args));
        bytes32 salt;
        for (uint256 i;; ++i) {
            salt = bytes32(i);
            address predicted =
                address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), address(this), salt, initHash)))));
            if (uint160(predicted) & Hooks.ALL_HOOK_MASK == HOOK_FLAGS && predicted.code.length == 0) break;
        }
        h = new PodiumHook{salt: salt}(manager, c0, c1, 500, 10, initializer_, cfg);
        require(uint160(address(h)) & Hooks.ALL_HOOK_MASK == HOOK_FLAGS, "flags");
    }

    function fund(address who, uint256 a0, uint256 a1) internal {
        weth.mint(who, a0);
        usdc.mint(who, a1);
        vm.startPrank(who);
        weth.approve(address(hook), type(uint256).max);
        usdc.approve(address(hook), type(uint256).max);
        weth.approve(address(swapRouter), type(uint256).max);
        usdc.approve(address(swapRouter), type(uint256).max);
        vm.stopPrank();
    }

    function depositAs(address who, uint256 shares) internal returns (uint256 a0, uint256 a1) {
        vm.prank(who);
        (a0, a1) = hook.deposit(shares, type(uint256).max, type(uint256).max, who, block.timestamp);
    }

    function withdrawAs(address who, uint256 shares) internal returns (uint256 a0, uint256 a1) {
        vm.prank(who);
        (a0, a1) = hook.withdraw(shares, 0, 0, who, block.timestamp);
    }

    /// @notice Swap the pool to exactly `target` (the replay's method, spec §10.1).
    function swapTo(uint160 target) internal {
        (uint160 p,,,) = manager.getSlot0(pkey.toId());
        if (p == target) return;
        bool zeroForOne = target < p;
        swapRouter.swap(
            pkey,
            SwapParams({zeroForOne: zeroForOne, amountSpecified: -int256(1e36), sqrtPriceLimitX96: target}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
    }

    function swapToTick(int24 tick) internal {
        swapTo(TickMath.getSqrtPriceAtTick(tick));
    }

    function spotTick() internal view returns (int24 t) {
        (, t,,) = manager.getSlot0(pkey.toId());
    }

    function nextBlock(uint256 dt) internal {
        vm.warp(block.timestamp + dt);
        vm.roll(block.number + 1);
    }

    /// @notice Oscillate the price around `centre` to generate fees, ending at the start price.
    function churn(int24 centre, int24 amplitude, uint256 rounds) internal {
        for (uint256 i; i < rounds; ++i) {
            swapToTick(centre + amplitude);
            swapToTick(centre - amplitude);
        }
        swapToTick(centre);
    }
}
