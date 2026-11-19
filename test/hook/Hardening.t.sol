// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/console2.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {PodiumHook} from "../../src/PodiumHook.sol";
import {IPodium} from "../../src/interfaces/IPodium.sol";
import {PodiumTestBase} from "../utils/PodiumTestBase.sol";
import {HostileToken} from "../utils/HostileToken.sol";

contract HardeningTest is PodiumTestBase {
    function setUp() public {
        setUpPodium();
        fund(alice, 1e30, 1e24);
    }

    /// A token that calls back into the hook from transferFrom meets the reentrancy guard.
    function test_hostileTokenCannotReenter() public {
        address hostile = address(0x3000000000000000000000000000000000000003);
        deployCodeTo("HostileToken.sol:HostileToken", abi.encode(uint8(6)), hostile);
        PodiumHook h = deployHook(Currency.wrap(WETH_ADDR), Currency.wrap(hostile), address(this), defaultConfig());
        manager.initialize(h.poolKey(), START_PRICE);
        HostileToken(hostile).mint(address(this), 1e24);
        HostileToken(hostile).approve(address(h), type(uint256).max);
        weth.approve(address(h), type(uint256).max);
        h.deposit(seedShares, type(uint256).max, type(uint256).max, address(this), block.timestamp);
        nextBlock(12);
        // Every entrypoint the token might try, from inside the hook's own transfer.
        bytes[3] memory attempts = [
            abi.encodeCall(PodiumHook.withdraw, (1e6, 0, 0, address(this), block.timestamp)),
            abi.encodeCall(
                PodiumHook.deposit, (1e6, type(uint256).max, type(uint256).max, address(this), block.timestamp)
            ),
            abi.encodeCall(PodiumHook.settle, ())
        ];
        for (uint256 i; i < 3; ++i) {
            HostileToken(hostile).setCallback(address(h), attempts[i]);
            h.deposit(1e9, type(uint256).max, type(uint256).max, address(this), block.timestamp);
            assertTrue(HostileToken(hostile).attempted());
            assertEq(HostileToken(hostile).lastError(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
            nextBlock(12);
        }
    }

    /// Gas figures for the README (spec §6.16): reported, not asserted. Written to data/results/gas.json.
    function test_gasReport() public {
        int24 c = spotTick() / 10 * 10;
        // A plain pool with the same liquidity, to isolate afterSwap's overhead.
        PoolKey memory plain = PoolKey(Currency.wrap(WETH_ADDR), Currency.wrap(USDC_ADDR), 500, 10, IHooks(address(0)));
        manager.initialize(plain, START_PRICE);
        weth.approve(address(modifyLiquidityRouter), type(uint256).max);
        usdc.approve(address(modifyLiquidityRouter), type(uint256).max);
        modifyLiquidityRouter.modifyLiquidity(
            plain, ModifyLiquidityParams(-887_270, 887_270, int256(seedShares), 0), ""
        );
        uint256 g = gasleft();
        _swapIn(plain, c - 50);
        uint256 plainSwap = g - gasleft();
        g = gasleft();
        _swapIn(pkey, c - 50);
        uint256 hookSwap = g - gasleft();

        address[5] memory cur = [alice, bob, carol, makeAddr("dan"), makeAddr("eve")];
        for (uint256 i; i < 5; ++i) {
            if (i > 0) fund(cur[i], 1e30, 1e24);
            depositAs(cur[i], seedShares / 10);
        }
        nextBlock(900);
        for (uint256 i; i < 3; ++i) {
            vm.prank(cur[i]);
            hook.register(c - 300 - int24(int256(i)) * 100, c + 300 + int24(int256(i)) * 100, seedShares / 100);
        }
        nextBlock(14_400);
        swapToTick(c + 1);
        nextBlock(1);
        hook.settle(); // funds the three curators
        churn(c, 100, 5);
        nextBlock(14_400);
        swapToTick(c + 2);
        nextBlock(1);
        g = gasleft();
        hook.settle();
        uint256 settle4 = g - gasleft();

        nextBlock(12);
        g = gasleft();
        depositAs(alice, seedShares / 10);
        uint256 dep4 = g - gasleft();
        nextBlock(12);
        g = gasleft();
        withdrawAs(alice, seedShares / 10);
        uint256 wd4 = g - gasleft();
        nextBlock(3600);
        vm.prank(alice);
        g = gasleft();
        hook.setRange(1, c - 200, c + 200);
        uint256 setRange = g - gasleft();

        for (uint256 i = 3; i < 5; ++i) {
            vm.prank(cur[i]);
            hook.register(c - 400, c + 400, seedShares / 100);
        }
        nextBlock(14_400);
        swapToTick(c + 3);
        nextBlock(1);
        hook.settle(); // funds the two new curators
        churn(c, 100, 5);
        nextBlock(14_400);
        swapToTick(c + 4);
        nextBlock(1);
        g = gasleft();
        hook.settle();
        uint256 settle6 = g - gasleft();

        console2.log("afterSwap overhead", hookSwap - plainSwap);
        console2.log("deposit at 4 sleeves", dep4);
        console2.log("withdraw at 4 sleeves", wd4);
        console2.log("setRange", setRange);
        console2.log("settle at 4 sleeves", settle4);
        console2.log("settle at 6 sleeves", settle6);
        string memory o = "gas";
        vm.serializeUint(o, "after_swap_overhead", hookSwap - plainSwap);
        vm.serializeUint(o, "deposit_4_sleeves", dep4);
        vm.serializeUint(o, "withdraw_4_sleeves", wd4);
        vm.serializeUint(o, "set_range", setRange);
        vm.serializeUint(o, "settle_4_sleeves", settle4);
        string memory out = vm.serializeUint(o, "settle_6_sleeves", settle6);
        vm.writeJson(out, "data/results/gas.json");
        assertLt(settle6, 5_000_000, "settle() at six sleeves stays far inside a block");
    }

    function _swapIn(PoolKey memory k, int24 tick) internal {
        swapRouter.swap(
            k,
            SwapParams({
                zeroForOne: true, amountSpecified: -int256(1e36), sqrtPriceLimitX96: TickMath.getSqrtPriceAtTick(tick)
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
    }
}
