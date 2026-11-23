// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

// Unlock, ERC-6909 custody and the sync/settle/take pattern are ported from Harbor
// (github.com/VedanshShuklaa/harbor-hook, src/HarborHook.sol, commit c6def9ab2f1250d809f1507cf52f528ca94c65b3).

import {BaseHook} from "@openzeppelin/uniswap-hooks/src/base/BaseHook.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TransientStateLibrary} from "@uniswap/v4-core/src/libraries/TransientStateLibrary.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IPodium} from "./interfaces/IPodium.sol";
import {TwapOracle} from "./libraries/TwapOracle.sol";
import {Mandate} from "./libraries/Mandate.sol";
import {SettleLogic} from "./libraries/SettleLogic.sol";
import {SleeveOps} from "./libraries/SleeveOps.sol";

/// @title Podium: a pod shop for liquidity
/// @notice One Uniswap v4 hook that owns every position in its pool, split into a passive sleeve and up to five
/// curator sleeves, and is also the ERC-20 vault share. Depositors enter and leave in kind at any time.
/// @dev Unaudited hackathon code. No admin, no pause, no upgrade: any of them could block exits.
contract PodiumHook is BaseHook, ERC20, ReentrancyGuard, IUnlockCallback, IPodium {
    using SafeERC20 for IERC20;
    using StateLibrary for IPoolManager;
    using TransientStateLibrary for IPoolManager;
    using TwapOracle for TwapOracle.State;

    uint8 public constant MAX_SLEEVES = 6;
    uint256 public constant MIN_SHARES = 1000;
    address public constant DEAD = 0x000000000000000000000000000000000000dEaD;
    uint256 internal constant WAD = 1e18;

    uint8 internal constant ACTION_DEPOSIT = 1;
    uint8 internal constant ACTION_WITHDRAW = 2;
    uint8 internal constant ACTION_SET_RANGE = 3;
    uint8 internal constant ACTION_SETTLE = 4;

    Currency public immutable currency0;
    Currency public immutable currency1;
    uint24 public immutable fee;
    int24 public immutable tickSpacing;
    address public immutable initializer;
    PoolId public immutable poolId;

    Config internal _cfg;
    Sleeve[6] internal _sleeves;
    TwapOracle.State internal _oracle;
    uint256[6] internal _weights;
    uint64 public epoch;
    uint64 public epochStart;
    bool public initialized;
    bool private _hookUnlock;

    /// @notice Shares an address received from deposits in block `lockBlock` cannot leave in that block.
    mapping(address => uint256) public lockBlock;
    mapping(address => uint256) public lockedShares;

    constructor(
        IPoolManager manager,
        Currency c0,
        Currency c1,
        uint24 fee_,
        int24 tickSpacing_,
        address initializer_,
        Config memory cfg
    ) BaseHook(manager) ERC20("Podium Vault Share", "POD") {
        if (Currency.unwrap(c0) >= Currency.unwrap(c1) || Currency.unwrap(c0) == address(0)) {
            revert InvalidPool();
        }
        if (cfg.passiveLower % tickSpacing_ != 0 || cfg.passiveUpper % tickSpacing_ != 0) revert InvalidPool();
        // No setters: a config that could never seed, average or settle would brick the hook for good.
        if (
            cfg.passiveLower >= cfg.passiveUpper || cfg.passiveLower < TickMath.MIN_TICK
                || cfg.passiveUpper > TickMath.MAX_TICK || cfg.passiveFloorWad > WAD || cfg.curatorCapWad > WAD
                || cfg.twapWindow < 2
        ) revert InvalidPool();
        currency0 = c0;
        currency1 = c1;
        fee = fee_;
        tickSpacing = tickSpacing_;
        initializer = initializer_;
        _cfg = cfg;
        poolId = PoolKey(c0, c1, fee_, tickSpacing_, IHooks(address(this))).toId();
    }

    // ================================================================= views

    function poolKey() public view returns (PoolKey memory) {
        return PoolKey(currency0, currency1, fee, tickSpacing, IHooks(address(this)));
    }

    function getConfig() external view returns (Config memory) {
        return _cfg;
    }

    function getSleeve(uint8 i) external view returns (Sleeve memory) {
        return _sleeves[i];
    }

    /// @notice Capital weights set at the last settlement, WAD. Index 0 is the passive sleeve.
    function weights() external view returns (uint256[6] memory) {
        return _weights;
    }

    function twapTick() public view returns (int24) {
        return _oracle.twapTick(_cfg.twapWindow);
    }

    function getHookPermissions() public pure override returns (Hooks.Permissions memory p) {
        p.afterInitialize = true;
        p.beforeAddLiquidity = true;
        p.afterSwap = true;
        p.beforeDonate = true;
    }

    // ================================================================= hook callbacks

    function _afterInitialize(address sender, PoolKey calldata key, uint160, int24 tick)
        internal
        override
        returns (bytes4)
    {
        if (sender != initializer) revert NotInitializer();
        if (initialized || PoolId.unwrap(key.toId()) != PoolId.unwrap(poolId)) revert InvalidPool();
        initialized = true;
        _oracle.init(tick);
        epochStart = uint64(block.timestamp);
        Sleeve storage p = _sleeves[0];
        p.status = Status.Active;
        p.tickLower = _cfg.passiveLower;
        p.tickUpper = _cfg.passiveUpper;
        p.epochStartCentre = _centre(_cfg.passiveLower, _cfg.passiveUpper);
        p.growthIndex = WAD;
        p.prior = WAD;
        _weights[0] = WAD;
        return BaseHook.afterInitialize.selector;
    }

    /// @dev The hook's own modifyLiquidity calls skip this (Hooks.noSelfCall), so it can revert unconditionally.
    function _beforeAddLiquidity(address, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        internal
        pure
        override
        returns (bytes4)
    {
        revert OnlyHookLiquidity();
    }

    /// @dev A donation inflates feesAccrued for in-range positions: it would let a curator buy a score.
    function _beforeDonate(address, PoolKey calldata, uint256, uint256, bytes calldata)
        internal
        pure
        override
        returns (bytes4)
    {
        revert DonationsDisabled();
    }

    function _afterSwap(address, PoolKey calldata, SwapParams calldata, BalanceDelta, bytes calldata)
        internal
        override
        returns (bytes4, int128)
    {
        _oracle.touch(_cfg.twapWindow);
        (, int24 tick,,) = poolManager.getSlot0(poolId);
        _oracle.lastTick = tick;
        return (BaseHook.afterSwap.selector, 0);
    }

    // ================================================================= depositors

    /// @notice Buy `shares` by supplying whatever mix of tokens the sleeves hold now, rounded up. No price input.
    function deposit(uint256 shares, uint256 max0, uint256 max1, address to, uint256 deadline)
        external
        nonReentrant
        returns (uint256 amount0, uint256 amount1)
    {
        _checkRequest(to, deadline);
        if (shares == 0) revert ZeroShares();
        if (!initialized) revert InvalidPool();
        _oracle.touch(_cfg.twapWindow);
        bytes memory ret = _unlock(abi.encode(ACTION_DEPOSIT, abi.encode(msg.sender, to, shares, max0, max1)));
        (amount0, amount1) = abi.decode(ret, (uint256, uint256));
        emit Deposit(msg.sender, to, shares, amount0, amount1);
    }

    /// @notice Burn `shares` for a pro-rata slice of every sleeve, in kind. No curator can block this.
    function withdraw(uint256 shares, uint256 min0, uint256 min1, address to, uint256 deadline)
        external
        nonReentrant
        returns (uint256 amount0, uint256 amount1)
    {
        _checkRequest(to, deadline);
        if (shares == 0) revert ZeroShares();
        _oracle.touch(_cfg.twapWindow);
        bytes memory ret = _unlock(abi.encode(ACTION_WITHDRAW, abi.encode(msg.sender, to, shares, min0, min1)));
        (amount0, amount1) = abi.decode(ret, (uint256, uint256));
        emit Withdraw(msg.sender, to, shares, amount0, amount1);
    }

    // ================================================================= curators

    /// @notice Open a curator sleeve. Permissionless; needs a stake of vault shares and a range inside rules 1-3.
    function register(int24 lower, int24 upper, uint256 stakeShares) external nonReentrant returns (uint8 id) {
        if (!initialized) revert InvalidPool();
        _oracle.touch(_cfg.twapWindow);
        if (stakeShares < _cfg.minStakeShares) revert StakeTooLow();
        for (id = 1; id < MAX_SLEEVES; ++id) {
            if (_sleeves[id].status == Status.Empty) break;
        }
        if (id == MAX_SLEEVES) revert NoFreeSleeve();
        uint8 code = Mandate.check(lower, upper, _rules(), Mandate.State(twapTick(), 0, 0), false);
        if (code != 0) revert MandateViolation(code);
        _transfer(msg.sender, address(this), stakeShares);
        Sleeve storage s = _sleeves[id];
        s.curator = msg.sender;
        s.status = Status.Active;
        s.tickLower = lower;
        s.tickUpper = upper;
        s.epochStartCentre = _centre(lower, upper);
        s.growthIndex = WAD;
        s.prior = _cfg.entryPriorWad;
        s.stake = stakeShares;
        emit CuratorRegistered(id, msg.sender, lower, upper, stakeShares);
    }

    /// @notice Move the sleeve's range. Removes the position into idle, then adds back the largest liquidity
    /// that fits at the spot price. Never swaps.
    function setRange(uint8 id, int24 lower, int24 upper) external nonReentrant {
        _oracle.touch(_cfg.twapWindow);
        Sleeve storage s = _curatorSleeve(id);
        if (s.status != Status.Active) revert SleeveNotActive();
        int24 tw = twapTick();
        uint8 code = Mandate.check(lower, upper, _rules(), Mandate.State(tw, s.epochStartCentre, s.lastMoveAt), true);
        if (code != 0) revert MandateViolation(code);
        _unlock(abi.encode(ACTION_SET_RANGE, abi.encode(id, lower, upper)));
        s.lastMoveAt = uint64(block.timestamp);
        s.moves += 1;
        emit RangeSet(id, lower, upper, s.liquidity, s.idle0, s.idle1, tw);
    }

    /// @notice Leave at the next settlement: the sleeve is scored once more, emptied, and becomes Exited.
    function retire(uint8 id) external nonReentrant {
        _oracle.touch(_cfg.twapWindow);
        Sleeve storage s = _curatorSleeve(id);
        if (s.status != Status.Active) revert SleeveNotActive();
        s.status = Status.Retiring;
        emit Retired(id);
    }

    /// @notice After exit or demotion and the unlock delay: return the stake and any fee shares, free the slot.
    function withdrawStake(uint8 id) external nonReentrant {
        _oracle.touch(_cfg.twapWindow);
        Sleeve storage s = _curatorSleeve(id);
        if ((s.status != Status.Exited && s.status != Status.Demoted) || epoch < s.unlockEpoch) revert StakeLocked();
        uint256 amount = s.stake + s.unvested + s.claimable;
        // An emptied sleeve holds nothing; any rounding dust left in idle goes to the passive sleeve.
        _sleeves[0].idle0 += s.idle0;
        _sleeves[0].idle1 += s.idle1;
        delete _sleeves[id];
        if (amount > 0) _transfer(address(this), msg.sender, amount);
        emit StakeWithdrawn(id, msg.sender, amount);
    }

    /// @notice Transfer vested performance-fee shares to the curator.
    function claimFees(uint8 id) external nonReentrant {
        _oracle.touch(_cfg.twapWindow);
        Sleeve storage s = _curatorSleeve(id);
        uint256 amount = s.claimable;
        s.claimable = 0;
        if (amount > 0) _transfer(address(this), msg.sender, amount);
    }

    function _curatorSleeve(uint8 id) internal view returns (Sleeve storage s) {
        if (id == 0 || id >= MAX_SLEEVES) revert NotCurator();
        s = _sleeves[id];
        if (s.curator != msg.sender) revert NotCurator();
    }

    function _rules() internal view returns (Mandate.Rules memory) {
        return Mandate.Rules(
            tickSpacing, _cfg.minWidthTicks, _cfg.maxCentreDistanceTicks, _cfg.maxShiftPerEpochTicks, _cfg.moveCooldown
        );
    }

    function _doSetRange(bytes memory p) internal returns (bytes memory) {
        (uint8 id, int24 lower, int24 upper) = abi.decode(p, (uint8, int24, int24));
        SleeveOps.setRange(poolManager, poolKey(), _sleeves[id], id, lower, upper);
        return "";
    }

    // ================================================================= settlement

    /// @notice Close the epoch: collect fees, value every sleeve, score against passive, update weights, move
    /// capital in kind, compound, set new baselines. Permissionless.
    function settle() external nonReentrant {
        if (!initialized) revert InvalidPool();
        _oracle.touch(_cfg.twapWindow);
        if (block.timestamp < uint256(epochStart) + _cfg.epochLength) revert EpochNotOver();
        int24 tw = twapTick();
        (, int24 spot,,) = poolManager.getSlot0(poolId);
        int256 dev = int256(spot) - int256(tw);
        if (dev > _cfg.maxDeviationTicks || -dev > _cfg.maxDeviationTicks) revert PriceDeviation(spot, tw);
        _unlock(abi.encode(ACTION_SETTLE, abi.encode(tw, spot)));
    }

    function _doSettle(bytes memory p) internal returns (bytes memory) {
        (int24 tw, int24 spot) = abi.decode(p, (int24, int24));
        // 1. Collect: poke every position with liquidity; fees go to that sleeve's idle balance.
        for (uint8 i; i < MAX_SLEEVES; ++i) {
            if (_sleeves[i].liquidity > 0) _modify(i, 0);
        }
        // 2. Value: quantities at spot, token0 priced at the TWAP.
        (uint160 sp,,,) = poolManager.getSlot0(poolId);
        uint160 st = SleeveOps.sqrtPriceAt(tw);
        SettleLogic.Row[6] memory rows;
        uint256[6] memory navs;
        for (uint8 i; i < MAX_SLEEVES; ++i) {
            navs[i] = SleeveOps.nav(_sleeves[i], sp, st);
            rows[i] = _row(i, navs[i]);
        }
        // 3-8. Score, vest, fee, demote, weights, targets.
        SettleLogic.Out memory o = SettleLogic.run(rows, _params());
        _apply(o);
        _weights = o.weights;
        if (o.move) SleeveOps.reallocate(poolManager, poolKey(), _sleeves, navs, o.targets);
        // 9-10. Compound every participating sleeve; baselines from the supply after fee mints and burns.
        SleeveOps.compoundAndBaseline(
            poolManager, poolKey(), _sleeves, epoch, totalSupply(), st, o.growth, o.excess, o.weights
        );
        emit EpochSettled(epoch, tw, spot, o.totalNav, totalSupply());
        epoch += 1;
        epochStart = uint64(block.timestamp);
        return "";
    }

    function _row(uint8 i, uint256 nav) internal view returns (SettleLogic.Row memory r) {
        Sleeve storage s = _sleeves[i];
        r = SettleLogic.Row(
            s.status,
            nav,
            s.baseline,
            s.score,
            s.record,
            s.peakRecord,
            s.maxDrawdown,
            s.growthIndex,
            s.prior,
            s.stake,
            s.unvested,
            s.claimable
        );
    }

    function _params() internal view returns (SettleLogic.Params memory) {
        return SettleLogic.Params(
            totalSupply(),
            _cfg.etaWad,
            _cfg.clampXWad,
            _cfg.passiveFloorWad,
            _cfg.curatorCapWad,
            _cfg.demoteThresholdWad,
            _cfg.perfFeeBps,
            _cfg.slashBps,
            _cfg.rebalanceBandBps
        );
    }

    /// @dev Write the new records back; mint fee shares to the hook, burn slashed stake and clawed-back fees.
    function _apply(SettleLogic.Out memory o) internal {
        uint256 minted;
        uint256 burned;
        uint64 unlockAt = epoch + 1 + _cfg.unstakeDelayEpochs;
        for (uint8 i; i < MAX_SLEEVES; ++i) {
            Sleeve storage s = _sleeves[i];
            SettleLogic.Row memory r = o.rows[i];
            Status old = s.status;
            s.status = r.status;
            s.score = r.score;
            s.record = r.record;
            s.peakRecord = r.peakRecord;
            s.maxDrawdown = r.maxDrawdown;
            s.growthIndex = r.growthIndex;
            s.stake = r.stake;
            s.unvested = r.unvested;
            s.claimable = r.claimable;
            if (o.scored[i]) s.epochsScored += 1;
            if (o.feeShares[i] > 0) {
                minted += o.feeShares[i];
                emit FeeAccrued(epoch, i, o.feeShares[i]);
            }
            if (r.status != old && (r.status == Status.Demoted || r.status == Status.Exited)) {
                s.unlockEpoch = unlockAt;
                if (r.status == Status.Demoted) {
                    burned += o.slashed[i] + o.burnedUnvested[i];
                    emit Demoted(epoch, i, o.slashed[i], o.burnedUnvested[i]);
                }
            }
        }
        if (minted > 0) _mint(address(this), minted);
        if (burned > 0) _burn(address(this), burned);
    }

    // ================================================================= unlock plumbing

    function _unlock(bytes memory data) internal returns (bytes memory ret) {
        _hookUnlock = true;
        ret = poolManager.unlock(data);
        _hookUnlock = false;
    }

    function unlockCallback(bytes calldata data) external override onlyPoolManager returns (bytes memory ret) {
        if (!_hookUnlock) revert NoPendingOperation();
        (uint8 action, bytes memory p) = abi.decode(data, (uint8, bytes));
        if (action == ACTION_DEPOSIT) ret = _doDeposit(p);
        else if (action == ACTION_WITHDRAW) ret = _doWithdraw(p);
        else if (action == ACTION_SET_RANGE) ret = _doSetRange(p);
        else if (action == ACTION_SETTLE) ret = _doSettle(p);
        else revert NoPendingOperation();
        _sweep();
    }

    /// @dev Turn the hook's net delta into ERC-6909 claims (positive) or pay it from claims (negative).
    /// The sleeves' idle balances are the ledger; this keeps the claims equal to their sum.
    function _sweep() internal {
        _sweepOne(currency0);
        _sweepOne(currency1);
    }

    function _sweepOne(Currency c) internal {
        int256 d = poolManager.currencyDelta(address(this), c);
        if (d > 0) poolManager.mint(address(this), c.toId(), uint256(d));
        else if (d < 0) poolManager.burn(address(this), c.toId(), uint256(-d));
    }

    function _doDeposit(bytes memory p) internal returns (bytes memory) {
        (address payer, address to, uint256 shares, uint256 max0, uint256 max1) =
            abi.decode(p, (address, address, uint256, uint256, uint256));
        uint256 s = totalSupply();
        uint256 owe0;
        uint256 owe1;
        if (s == 0) {
            if (shares <= MIN_SHARES || shares > type(uint128).max) revert ZeroShares();
            // Seed: `shares` is the liquidity added to the passive range.
            (int256 p0, int256 p1) = _modify(0, int256(shares));
            owe0 = uint256(-p0);
            owe1 = uint256(-p1);
            _mint(DEAD, MIN_SHARES);
            _mint(to, shares - MIN_SHARES);
            _lock(to, shares - MIN_SHARES);
        } else {
            for (uint8 i; i < MAX_SLEEVES; ++i) {
                uint128 l = _sleeves[i].liquidity;
                if (l == 0) continue;
                (int256 p0, int256 p1) = _modify(i, int256(FullMath.mulDivRoundingUp(l, shares, s)));
                owe0 += uint256(-p0);
                owe1 += uint256(-p1);
            }
            // Idle top-ups, computed after the fees collected above were credited.
            for (uint8 i; i < MAX_SLEEVES; ++i) {
                Sleeve storage sl = _sleeves[i];
                if (sl.idle0 > 0) {
                    uint256 t = FullMath.mulDivRoundingUp(sl.idle0, shares, s);
                    sl.idle0 += t;
                    owe0 += t;
                }
                if (sl.idle1 > 0) {
                    uint256 t = FullMath.mulDivRoundingUp(sl.idle1, shares, s);
                    sl.idle1 += t;
                    owe1 += t;
                }
            }
            _mint(to, shares);
            _lock(to, shares);
        }
        if (owe0 > max0 || owe1 > max1) revert Slippage();
        _pay(currency0, payer, owe0);
        _pay(currency1, payer, owe1);
        return abi.encode(owe0, owe1);
    }

    function _doWithdraw(bytes memory p) internal returns (bytes memory) {
        (address owner, address to, uint256 shares, uint256 min0, uint256 min1) =
            abi.decode(p, (address, address, uint256, uint256, uint256));
        uint256 s = totalSupply(); // read BEFORE the burn: every pro-rata amount uses it
        _burn(owner, shares);
        uint256 out0;
        uint256 out1;
        for (uint8 i; i < MAX_SLEEVES; ++i) {
            Sleeve storage sl = _sleeves[i];
            uint128 l = sl.liquidity;
            // Zero-liquidity positions are never touched: v4 reverts CannotUpdateEmptyPosition.
            if (l > 0) {
                (int256 p0, int256 p1) = _modify(i, -int256(FullMath.mulDiv(l, shares, s)));
                out0 += uint256(p0);
                out1 += uint256(p1);
            }
            uint256 i0 = FullMath.mulDiv(sl.idle0, shares, s);
            uint256 i1 = FullMath.mulDiv(sl.idle1, shares, s);
            sl.idle0 -= i0;
            sl.idle1 -= i1;
            out0 += i0;
            out1 += i1;
        }
        if (out0 < min0 || out1 < min1) revert Slippage();
        if (out0 > 0) poolManager.take(currency0, to, out0);
        if (out1 > 0) poolManager.take(currency1, to, out1);
        return abi.encode(out0, out1);
    }

    /// @dev Change sleeve `i`'s liquidity by `delta`; fees collected are credited to its idle balance first.
    function _modify(uint8 i, int256 delta) internal returns (int256 p0, int256 p1) {
        return SleeveOps.modify(poolManager, poolKey(), _sleeves[i], i, delta);
    }

    function _pay(Currency c, address payer, uint256 amount) internal {
        if (amount == 0) return;
        poolManager.sync(c);
        IERC20(Currency.unwrap(c)).safeTransferFrom(payer, address(poolManager), amount);
        if (poolManager.settle() != amount) revert ShortSettlement();
    }

    // ================================================================= shares

    function _lock(address to, uint256 shares) internal {
        if (lockBlock[to] != block.number) {
            lockBlock[to] = block.number;
            lockedShares[to] = shares;
        } else {
            lockedShares[to] += shares;
        }
    }

    /// @dev Same-block rule: shares received from a deposit cannot leave their address in that block.
    /// Only the newly received shares are locked; transfers to the hook (staking) are exempt and count
    /// against the fresh shares first, so staking them never freezes the address's earlier balance.
    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && lockBlock[from] == block.number) {
            uint256 locked = lockedShares[from];
            if (to == address(this)) lockedShares[from] = value < locked ? locked - value : 0;
            else if (balanceOf(from) < value + locked) revert SameBlockExit();
        }
        super._update(from, to, value);
    }

    // ================================================================= helpers

    function _checkRequest(address to, uint256 deadline) internal view {
        if (block.timestamp > deadline) revert DeadlineExpired();
        if (to == address(0) || to == address(this) || to == address(poolManager)) revert InvalidRecipient();
    }

    function _centre(int24 lo, int24 hi) internal pure returns (int24) {
        return int24((int256(lo) + int256(hi)) / 2);
    }
}
