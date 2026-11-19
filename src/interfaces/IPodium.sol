// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title Podium shared types, events and errors (spec §6.3, §6.12, §6.13)
interface IPodium {
    enum Status {
        Empty,
        Active,
        Retiring,
        Exited,
        Demoted
    }

    /// @notice Immutable configuration, fixed in the constructor. No setters exist.
    struct Config {
        uint32 epochLength; // seconds between settlements
        uint32 twapWindow; // oracle window, seconds
        int24 maxDeviationTicks; // spot-to-TWAP gate for settle()
        int24 passiveLower;
        int24 passiveUpper;
        int24 minWidthTicks;
        int24 maxCentreDistanceTicks;
        int24 maxShiftPerEpochTicks;
        uint32 moveCooldown;
        uint256 etaWad; // learning rate
        uint256 clampXWad; // clamp on per-epoch log excess
        uint256 passiveFloorWad;
        uint256 curatorCapWad;
        uint256 entryPriorWad;
        uint256 minStakeShares;
        uint16 slashBps;
        uint256 demoteThresholdWad;
        uint16 perfFeeBps;
        uint32 unstakeDelayEpochs;
        uint16 rebalanceBandBps;
    }

    struct Sleeve {
        address curator; // zero for the passive sleeve
        Status status;
        int24 tickLower;
        int24 tickUpper;
        int24 epochStartCentre;
        uint32 moves;
        uint32 epochsScored;
        uint64 lastMoveAt;
        uint64 unlockEpoch;
        uint128 liquidity; // mirrors the PoolManager exactly
        uint256 idle0; // ERC-6909 claims attributed to this sleeve
        uint256 idle1;
        uint256 baseline; // NAV per share at the start of the epoch, WAD; 0 = not scored this epoch
        int256 score; // clamped both ways; drives weights
        int256 record; // upside clamped only; drives fees, demotion, and what depositors see
        int256 peakRecord; // high-water mark
        int256 maxDrawdown;
        uint256 growthIndex; // product of per-epoch growth factors, WAD
        uint256 prior; // weight multiplier relative to passive, WAD
        uint256 stake; // vault shares held by the hook for this curator
        uint256 unvested;
        uint256 claimable;
    }

    event Deposit(address indexed sender, address indexed to, uint256 shares, uint256 amount0, uint256 amount1);
    event Withdraw(address indexed owner, address indexed to, uint256 shares, uint256 amount0, uint256 amount1);
    event CuratorRegistered(uint8 indexed sleeve, address indexed curator, int24 lower, int24 upper, uint256 stake);
    event RangeSet(
        uint8 indexed sleeve, int24 lower, int24 upper, uint128 liquidity, uint256 idle0, uint256 idle1, int24 twapTick
    );
    event EpochSettled(uint256 indexed epoch, int24 twapTick, int24 spotTick, uint256 totalNav, uint256 shareSupply);
    event SleeveSettled(
        uint256 indexed epoch,
        uint8 indexed sleeve,
        uint256 nav,
        uint256 growthWad,
        int256 excessWad,
        int256 scoreWad,
        int256 recordWad,
        uint256 weightWad
    );
    event FeeAccrued(uint256 indexed epoch, uint8 indexed sleeve, uint256 feeShares);
    event Demoted(uint256 indexed epoch, uint8 indexed sleeve, uint256 slashedShares, uint256 burnedUnvested);
    event Retired(uint8 indexed sleeve);
    event StakeWithdrawn(uint8 indexed sleeve, address indexed curator, uint256 shares);

    error OnlyHookLiquidity();
    error DonationsDisabled();
    error InvalidPool();
    error NotInitializer();
    error NotCurator();
    error SleeveNotActive();
    error NoFreeSleeve();
    error StakeTooLow();
    error StakeLocked();
    error MandateViolation(uint8 code);
    error EpochNotOver();
    error PriceDeviation(int24 spotTick, int24 twapTick);
    error OracleNotReady();
    error Slippage();
    error DeadlineExpired();
    error InvalidRecipient();
    error ZeroShares();
    error SameBlockExit();
    error ShortSettlement();
    error NoPendingOperation();
}
