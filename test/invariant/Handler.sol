// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {PoolClaimsTest} from "@uniswap/v4-core/src/test/PoolClaimsTest.sol";
import {PodiumHook} from "../../src/PodiumHook.sol";
import {PodiumLens} from "../../src/PodiumLens.sol";
import {IPodium} from "../../src/interfaces/IPodium.sol";
import {DemoToken} from "../../src/demo/DemoToken.sol";

/// @notice Drives the vault with three depositors, three curators, a swapper and a keeper (spec §11).
/// Checks that need a before-and-after view record a violation here; the invariant functions assert there is none
/// (with fail_on_revert = false a failing assert inside a handler would be silently discarded).
contract Handler is Test {
    using StateLibrary for IPoolManager;

    PodiumHook public hook;
    PodiumLens public lens;
    IPoolManager public manager;
    PoolSwapTest public swapRouter;
    PoolClaimsTest public claimsRouter;
    DemoToken public weth;
    DemoToken public usdc;
    PoolKey internal key;

    address[3] public depositors;
    address[3] public curators;
    uint8[3] public curatorSleeve;
    uint256 public stake;

    uint256 public giftedClaims0;
    uint256 public giftedClaims1;
    string public violation;
    uint256 public calls;
    uint256 public settlements;
    uint256 public movesAccepted;

    int24[] internal tickLog;
    uint256[] internal tickTs;
    int24 public startTick;

    constructor(
        PodiumHook hook_,
        PodiumLens lens_,
        PoolSwapTest swapRouter_,
        PoolClaimsTest claimsRouter_,
        address[3] memory deps,
        address[3] memory curs,
        uint8[3] memory sleeves_,
        uint256 stake_
    ) {
        hook = hook_;
        lens = lens_;
        manager = hook_.poolManager();
        swapRouter = swapRouter_;
        claimsRouter = claimsRouter_;
        key = hook_.poolKey();
        weth = DemoToken(Currency.unwrap(key.currency0));
        usdc = DemoToken(Currency.unwrap(key.currency1));
        depositors = deps;
        curators = curs;
        curatorSleeve = sleeves_;
        stake = stake_;
        (, startTick,,) = manager.getSlot0(key.toId());
        _logTick();
        weth.mint(address(this), 1e32);
        usdc.mint(address(this), 1e26);
        weth.approve(address(swapRouter), type(uint256).max);
        usdc.approve(address(swapRouter), type(uint256).max);
        weth.approve(address(claimsRouter), type(uint256).max);
        usdc.approve(address(claimsRouter), type(uint256).max);
    }

    // ------------------------------------------------------------- helpers

    function _flag(string memory what) internal {
        if (bytes(violation).length == 0) violation = what;
    }

    function _spot() internal view returns (uint160 p, int24 t) {
        (p, t,,) = manager.getSlot0(key.toId());
    }

    function _logTick() internal {
        (, int24 t) = _spot();
        tickLog.push(t);
        tickTs.push(block.timestamp);
    }

    /// @notice Min and max tick in effect at any time since `since` (the tick at `since` included).
    function tickRangeSince(uint256 since) external view returns (int24 lo, int24 hi) {
        uint256 n = tickLog.length;
        uint256 first = 0;
        for (uint256 i = n; i > 0; --i) {
            if (tickTs[i - 1] <= since) {
                first = i - 1;
                break;
            }
        }
        lo = type(int24).max;
        hi = type(int24).min;
        for (uint256 i = first; i < n; ++i) {
            if (tickLog[i] < lo) lo = tickLog[i];
            if (tickLog[i] > hi) hi = tickLog[i];
        }
    }

    function _swapToTick(int24 t) internal {
        uint160 target = TickMath.getSqrtPriceAtTick(t);
        (uint160 p,) = _spot();
        if (p == target) return;
        swapRouter.swap(
            key,
            SwapParams({zeroForOne: target < p, amountSpecified: -int256(1e36), sqrtPriceLimitX96: target}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
        _logTick();
    }

    function _totals() internal view returns (uint256 t0, uint256 t1) {
        for (uint8 i; i < 6; ++i) {
            (uint256 a0, uint256 a1) = lens.holdings(i);
            t0 += a0;
            t1 += a1;
        }
    }

    // ------------------------------------------------------------- depositors

    function deposit(uint256 who, uint256 shares) external {
        ++calls;
        address a = depositors[who % 3];
        shares = bound(shares, 1e3, hook.totalSupply());
        uint256 navB = lens.navAtSpot();
        uint256 supB = hook.totalSupply();
        vm.prank(a);
        try hook.deposit(shares, type(uint256).max, type(uint256).max, a, block.timestamp) {
            // I6: a deposit never lowers the NAV per share of the others, up to the valuation's own rounding
            // (positions are valued rounded down: about one raw unit per token per sleeve, 12 in all)
            if (lens.navAtSpot() * supB + 12 * hook.totalSupply() < navB * hook.totalSupply()) {
                _flag("I6: deposit lowered NAV per share");
            }
        } catch {}
    }

    function withdraw(uint256 who, uint256 frac) external {
        ++calls;
        address a = depositors[who % 3];
        uint256 bal = hook.balanceOf(a);
        if (bal == 0) return;
        uint256 shares = bound(frac, 1, bal);
        vm.prank(a);
        try hook.withdraw(shares, 0, 0, a, block.timestamp) {}
        catch (bytes memory r) {
            // The only legitimate refusal is the same-block rule.
            if (bytes4(r) != IPodium.SameBlockExit.selector) _flag("I4: a withdrawal reverted");
        }
    }

    /// I5: a deposit followed by a withdrawal of the same shares returns at most what was paid in.
    function roundTrip(uint256 who, uint256 shares) external {
        ++calls;
        address a = depositors[who % 3];
        shares = bound(shares, 1e3, hook.totalSupply());
        vm.prank(a);
        try hook.deposit(shares, type(uint256).max, type(uint256).max, a, block.timestamp) returns (
            uint256 in0, uint256 in1
        ) {
            vm.roll(block.number + 1);
            vm.prank(a);
            (uint256 o0, uint256 o1) = hook.withdraw(shares, 0, 0, a, block.timestamp);
            if (o0 > in0 || o1 > in1) _flag("I5: round trip returned more than paid");
        } catch {}
    }

    // ------------------------------------------------------------- swapper and keeper

    function swap(bool up, uint256 move) external {
        ++calls;
        (, int24 t) = _spot();
        int24 d = int24(int256(bound(move, 1, 400)));
        int24 target = up ? t + d : t - d;
        // keep the walk within a few thousand ticks of the start so curators can follow it
        if (target > startTick + 3000) target = startTick + 3000;
        if (target < startTick - 3000) target = startTick - 3000;
        _swapToTick(target);
    }

    function warp(uint256 dt) external {
        ++calls;
        vm.warp(block.timestamp + bound(dt, 1, 7200));
        vm.roll(block.number + 1);
        (, int24 t) = _spot();
        _swapToTick(t + 1); // touch the oracle so its window never exceeds twapWindow + 7200 s
    }

    /// The keeper waits for the epoch to end (touching the oracle as it goes), then settles.
    function settle() external {
        ++calls;
        // Like a real keeper, wait until the epoch is due and the TWAP has caught up with the price (a keeper
        // that tries right after a large swap is refused by the deviation gate and simply tries again later).
        uint256 due = uint256(hook.epochStart()) + hook.getConfig().epochLength;
        uint256 at = (block.timestamp > due ? block.timestamp : due) + hook.getConfig().twapWindow;
        vm.warp(at);
        vm.roll(block.number + 1);
        (, int24 t) = _spot();
        _swapToTick(t + 1);
        (uint256 b0, uint256 b1) = _totals();
        try hook.settle() {
            ++settlements;
            (uint256 a0, uint256 a1) = _totals();
            // I11: total token0 and token1 held for the vault are unchanged up to one unit per operation
            if (_diff(a0, b0) > 64 || _diff(a1, b1) > 64) _flag("I11: settlement changed token totals");
        } catch (bytes memory r) {
            bytes4 s = bytes4(r);
            if (
                s != IPodium.EpochNotOver.selector && s != IPodium.PriceDeviation.selector
                    && s != IPodium.OracleNotReady.selector
            ) _flag("settle reverted unexpectedly");
        }
    }

    function _diff(uint256 a, uint256 b) internal pure returns (uint256) {
        return a > b ? a - b : b - a;
    }

    // ------------------------------------------------------------- curators

    // snapshot for I10 (storage keeps setRange under the stack limit)
    uint128[6] internal snapL;
    uint256[6] internal snapI0;
    uint256[6] internal snapI1;
    uint256 internal snapPm0;
    uint256 internal snapPm1;
    uint256 internal snapSup;

    function _snapshot() internal {
        for (uint8 j; j < 6; ++j) {
            IPodium.Sleeve memory s = hook.getSleeve(j);
            (snapL[j], snapI0[j], snapI1[j]) = (s.liquidity, s.idle0, s.idle1);
        }
        snapPm0 = weth.balanceOf(address(manager));
        snapPm1 = usdc.balanceOf(address(manager));
        snapSup = hook.totalSupply();
    }

    /// I10: no other sleeve changed; no token left the PoolManager; no shares minted.
    function _checkReach(uint8 id) internal {
        for (uint8 j; j < 6; ++j) {
            if (j == id) continue;
            IPodium.Sleeve memory s = hook.getSleeve(j);
            if (s.liquidity != snapL[j] || s.idle0 != snapI0[j] || s.idle1 != snapI1[j]) {
                _flag("I10: a curator changed another sleeve");
            }
        }
        if (weth.balanceOf(address(manager)) != snapPm0 || usdc.balanceOf(address(manager)) != snapPm1) {
            _flag("I10: a curator moved tokens out of the PoolManager");
        }
        if (hook.totalSupply() != snapSup) _flag("I10: a curator call changed the share supply");
    }

    function _candidate(int256 offset, uint256 width) internal view returns (bool ok, int24 lo, int24 hi) {
        try hook.twapTick() returns (int24 tw) {
            // mostly plausible ranges (so moves are accepted), sometimes far or narrow (so rules 2-5 bite)
            lo = int24((int256(tw) + bound(offset, -1300, 1100)) / 10 * 10);
            hi = lo + int24(int256(bound(width, 4, 240))) * 10;
            ok = true;
        } catch {}
    }

    function setRange(uint256 c, int256 offset, uint256 width) external {
        ++calls;
        uint8 id = curatorSleeve[c % 3];
        if (hook.getSleeve(id).curator != curators[c % 3]) return;
        (bool ok, int24 lo, int24 hi) = _candidate(offset, width);
        if (!ok) return;
        uint8 pre = lens.checkRange(id, lo, hi);
        _snapshot();
        vm.prank(curators[c % 3]);
        try hook.setRange(id, lo, hi) {
            ++movesAccepted;
            // I9: a successful move satisfied rules 1-5 as evaluated in that block
            if (pre != 0) _flag("I9: setRange accepted an out-of-mandate range");
            _checkReach(id);
        } catch (bytes memory r) {
            if (pre == 0 && bytes4(r) == IPodium.MandateViolation.selector) _flag("lens and hook disagree");
        }
    }

    function retire(uint256 c) external {
        ++calls;
        vm.prank(curators[c % 3]);
        try hook.retire(curatorSleeve[c % 3]) {} catch {}
    }

    function withdrawStake(uint256 c) external {
        ++calls;
        vm.prank(curators[c % 3]);
        try hook.withdrawStake(curatorSleeve[c % 3]) {} catch {}
    }

    function claimFees(uint256 c) external {
        ++calls;
        vm.prank(curators[c % 3]);
        try hook.claimFees(curatorSleeve[c % 3]) {} catch {}
    }

    /// A curator whose slot was freed registers again.
    function register(uint256 c) external {
        ++calls;
        address a = curators[c % 3];
        if (hook.getSleeve(curatorSleeve[c % 3]).curator == a || hook.balanceOf(a) < stake) return;
        int24 tw;
        try hook.twapTick() returns (int24 x) {
            tw = x;
        } catch {
            return;
        }
        int24 lo = tw / 10 * 10 - 300;
        vm.prank(a);
        try hook.register(lo, lo + 600, stake) returns (uint8 id) {
            curatorSleeve[c % 3] = id;
        } catch {}
    }

    // ------------------------------------------------------------- gifts (must change nothing)

    function giftTokens(uint256 a0, uint256 a1) external {
        ++calls;
        weth.mint(address(hook), bound(a0, 0, 1e20));
        usdc.mint(address(hook), bound(a1, 0, 1e10));
    }

    /// Mint ERC-6909 claims straight to the hook, paid by this handler (the claims router pays from the recipient).
    function giftClaims(uint256 a0, uint256 a1) external {
        ++calls;
        a0 = bound(a0, 1, 1e18);
        a1 = bound(a1, 1, 1e8);
        manager.unlock(abi.encode(a0, a1));
        giftedClaims0 += a0;
        giftedClaims1 += a1;
    }

    function unlockCallback(bytes calldata d) external returns (bytes memory) {
        require(msg.sender == address(manager), "only manager");
        (uint256 a0, uint256 a1) = abi.decode(d, (uint256, uint256));
        _giftOne(key.currency0, a0);
        _giftOne(key.currency1, a1);
        return "";
    }

    function _giftOne(Currency c, uint256 a) internal {
        manager.sync(c);
        DemoToken(Currency.unwrap(c)).transfer(address(manager), a);
        manager.settle();
        manager.mint(address(hook), c.toId(), a);
    }
}
