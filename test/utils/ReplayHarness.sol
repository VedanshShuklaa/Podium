// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PodiumLens} from "../../src/PodiumLens.sol";
import {PodiumSkill} from "../../src/PodiumSkill.sol";
import {IPodium} from "../../src/interfaces/IPodium.sol";
import {DemoToken} from "../../src/demo/DemoToken.sol";
import {CuratorBot} from "../../src/demo/bots/CuratorBot.sol";
import {SteadyBot} from "../../src/demo/bots/SteadyBot.sol";
import {DrifterBot} from "../../src/demo/bots/DrifterBot.sol";
import {RecklessBot} from "../../src/demo/bots/RecklessBot.sol";
import {CautiousBot} from "../../src/demo/bots/CautiousBot.sol";
import {AdaptiveBot} from "../../src/demo/bots/AdaptiveBot.sol";
import {MyCurator} from "../../examples/MyCurator.sol";
import {PodiumTestBase} from "./PodiumTestBase.sol";
import {TapeReader} from "./TapeReader.sol";

/// @title Price-path replay of a real swap tape through the real hook (spec §10)
/// @notice For every tape row: set the real block time and number, then swap the vault's pool to that row's real
/// post-swap price. Bots are poked on the cooldown cadence; settle() is tried whenever an epoch is over. Writes
/// data/results/<dataset>/<run>/{epochs,sleeves,moves}.csv and run.json (spec §8.7).
abstract contract ReplayHarness is PodiumTestBase {
    using stdJson for string;
    using StateLibrary for IPoolManager;

    uint256 internal constant WAD = 1e18;
    uint256 internal constant Q96 = 2 ** 96;

    struct RunCfg {
        string dataset;
        string runId;
        uint256 rowFrom;
        uint256 rowTo; // inclusive
        uint256 etaMultBps; // 10_000 = the configured learning rate
        uint256 seedToken1; // seed value in raw token1 units (2,000 USDC = 2_000e6)
        string widthsDataset; // the curators' widths come from here: the frozen calibration (dataset A)
        uint8 curators; // 3 = the frozen set; 5 adds Cautious and Adaptive (replay log, 2026-12-03); 4 adds MyCurator
        bool noFiring; // never demote: what a depositor who stayed with one curator would have got
        uint256 stakeBps; // a curator's minimum stake, in bps of the seed shares (100 = frozen)
        uint256 entryPriorBps; // a new curator's prior weight, in bps of passive's (2,500 = frozen)
    }

    struct Mv {
        uint256 k;
        uint8 sleeve;
        uint8 curator;
        int24 lo;
        int24 hi;
        bool accepted;
        uint8 code;
        bool deliberate;
        uint256 gasUsed;
    }

    struct SleeveEvt {
        uint256 epoch;
        uint8 i;
        uint256 nav;
        uint256 growth;
        int256 excess;
        int256 score;
        int256 record;
        uint256 weight;
    }

    // ------------------------------------------------------------- run state (storage avoids stack limits)
    RunCfg internal rc;
    bytes32 internal tapeSha; // the tape itself stays in memory: 3 MB in storage would cost ~2B gas
    string internal outDir;
    CuratorBot[6] internal bots; // index = curator id (1 steady, 2 drifter, 3 reckless, 4 cautious, 5 adaptive)
    uint8[6] internal curatorOf; // sleeve -> curator id
    PodiumSkill internal skill; // only in the runs that never fire (docs/skill.md); it reads the vault and changes nothing
    bool internal botsRegistered;
    uint256 internal seedBlock;
    uint256 internal startTs;
    uint256 internal lastPokeTs;
    uint256 internal lastOomTs;
    uint8 internal oomKind;
    uint256 internal prevSharePrice;
    uint256[2] internal tokensBefore;
    uint256[2] internal tokensAfter;

    uint256 internal swapsReplayed;
    uint256 internal swapsSkipped;
    uint256 internal settlements;
    uint256 internal retriesDeviation;
    uint256 internal retriesOracle;
    uint256 internal longestSettleDelay;
    uint256 internal movesSubmitted;
    uint256 internal movesAccepted;
    uint256[6] internal refused; // by reason code, index 0 unused
    uint256 internal deliberateRefused;
    uint256 internal demotions;
    uint256 internal shareSum;
    uint256 internal shareMax;
    uint256 internal shareCount;
    uint256[] internal settleGas;
    uint256[] internal setRangeGas;

    address internal dave = address(0xDA7E);
    uint256 internal daveShares;
    uint256 internal daveBlock;
    uint256 internal daveIn0;
    uint256 internal daveIn1;

    // ------------------------------------------------------------- entry

    function runReplay(RunCfg memory c) internal {
        rc = c;
        string memory dDir = string.concat("data/derived/", c.dataset, "/");
        bytes memory tape = vm.readFileBinary(string.concat(dDir, "replay/tape.bin"));
        tapeSha = sha256(tape);
        string memory fx = vm.readFile(string.concat(dDir, "replay/fixture.json"));
        // The replay refuses to run on a tape whose checksum differs (spec §5 rule 2).
        require(tapeSha == fx.readBytes32(".tape_bin_sha256"), "tape.bin checksum differs from fixture.json");
        require(c.rowTo < TapeReader.rows(tape) && c.rowFrom < c.rowTo, "row range");
        // Curator rules are frozen (docs/replay-log.md): widths come from the calibration dataset, not the tape.
        string memory lp = vm.readFile(string.concat("data/derived/", c.widthsDataset, "/lp_behaviour.json"));

        _prepareOutput();
        _setUp(lp, TapeReader.row(tape, c.rowFrom));
        for (uint256 k = c.rowFrom + 1; k <= c.rowTo; ++k) {
            // Solidity never frees memory, and a step allocates a few kB: reset the pointer, since nothing a step
            // allocates outlives it. Without this, 1.5 million rows exceed the profile's 512 MB.
            uint256 free;
            assembly {
                free := mload(0x40)
            }
            _step(k, TapeReader.row(tape, k));
            assembly {
                mstore(0x40, free)
            }
        }
        _writeRunJson(fx);
        assertLe(shareMax, WAD / 10, "vault liquidity exceeded 10% of the real pool: lower the seed (spec 10.1)");
    }

    // ------------------------------------------------------------- setup (spec §10.2)

    function _setUp(string memory lp, TapeReader.Row memory r) internal {
        vm.warp(r.timestamp);
        vm.roll(r.blockNumber);
        startTs = r.timestamp;
        seedBlock = r.blockNumber;
        deployFreshManagerAndRouters();
        deployCodeTo("DemoToken.sol:DemoToken", abi.encode("Mock WETH", "mWETH", uint8(18)), WETH_ADDR);
        deployCodeTo("DemoToken.sol:DemoToken", abi.encode("Mock USDC", "mUSDC", uint8(6)), USDC_ADDR);
        weth = DemoToken(WETH_ADDR);
        usdc = DemoToken(USDC_ADDR);

        // Full-range seed whose value is rc.seedToken1: L = V * 2^96 / (2 * sqrtP).
        seedShares = FullMath.mulDiv(rc.seedToken1, Q96, 2 * uint256(r.sqrtPriceX96));
        IPodium.Config memory cfg = defaultConfig(); // minStakeShares = 1% of seed shares
        cfg.etaWad = cfg.etaWad * rc.etaMultBps / 10_000;
        if (rc.noFiring) cfg.demoteThresholdWad = 1_000e18; // a log loss no record can reach
        cfg.minStakeShares = seedShares * rc.stakeBps / 10_000;
        cfg.entryPriorWad = rc.entryPriorBps * 1e14;
        hook = deployHook(Currency.wrap(WETH_ADDR), Currency.wrap(USDC_ADDR), address(this), cfg);
        lens = new PodiumLens(hook);
        pkey = hook.poolKey();
        manager.initialize(pkey, r.sqrtPriceX96);
        fund(address(this), 1e40, 1e40);
        fund(dave, 1e30, 1e24);
        hook.deposit(seedShares, type(uint256).max, type(uint256).max, address(this), block.timestamp);
        // Stakes come from a deposit made in an earlier block than the registrations (same-block rule).
        uint256 stakes = uint256(rc.curators) * cfg.minStakeShares;
        hook.deposit(stakes, type(uint256).max, type(uint256).max, address(this), block.timestamp);
        prevSharePrice = FullMath.mulDiv(lens.navAtSpot(), WAD, hook.totalSupply());

        bots[1] = new SteadyBot(hook, lens, int24(int256(lp.readUint(".bot_widths.steady"))));
        bots[2] = new DrifterBot(hook, lens, int24(int256(lp.readUint(".bot_widths.drifter"))));
        bots[3] = new RecklessBot(hook, lens, int24(int256(lp.readUint(".bot_widths.reckless"))));
        if (rc.curators == 5) {
            int24 wide = int24(int256(lp.readUint(".added_width_ticks.p90")));
            bots[4] = new CautiousBot(hook, lens, wide);
            bots[5] = new AdaptiveBot(hook, lens, int24(int256(lp.readUint(".bot_widths.steady"))), wide);
            if (rc.noFiring) skill = new PodiumSkill(lens, 1800);
        } else if (rc.curators == 4) {
            bots[4] = new MyCurator(hook, lens, address(this)); // the starter kit's "try" (docs/curate.md), never published
        } else {
            require(rc.curators == 3, "curators: 3, 4 or 5");
        }
    }

    function _registerBots() internal {
        uint256 stake = hook.getConfig().minStakeShares;
        for (uint8 b = 1; b <= rc.curators; ++b) {
            hook.transfer(address(bots[b]), stake);
            uint8 s = bots[b].register(stake);
            curatorOf[s] = b;
        }
        botsRegistered = true;
        lastPokeTs = block.timestamp;
        lastOomTs = block.timestamp;
    }

    // ------------------------------------------------------------- one tape row (spec §10.3)

    function _step(uint256 k, TapeReader.Row memory r) internal {
        vm.warp(r.timestamp);
        vm.roll(r.blockNumber);
        (uint160 p,,,) = manager.getSlot0(pkey.toId());
        if (p != r.sqrtPriceX96) {
            swapTo(r.sqrtPriceX96);
            ++swapsReplayed;
        } else {
            ++swapsSkipped; // a swap whose limit equals the price reverts in v4
        }
        uint256 share = FullMath.mulDiv(manager.getLiquidity(pkey.toId()), WAD, r.liquidity);
        shareSum += share;
        ++shareCount;
        if (share > shareMax) shareMax = share;

        uint256 ts = r.timestamp;
        if (!botsRegistered) {
            if (ts >= startTs + hook.getConfig().twapWindow / 2 && r.blockNumber > seedBlock) _registerBots();
        } else {
            if (ts >= lastPokeTs + hook.getConfig().moveCooldown) {
                lastPokeTs = ts;
                for (uint8 b = 1; b <= rc.curators; ++b) {
                    _poke(b, k);
                }
            }
            if (ts >= lastOomTs + 86_400) {
                lastOomTs = ts;
                _outOfMandate(k);
            }
        }
        if (address(skill) != address(0) && ts >= skill.lastMark() + 1800) try skill.mark() {} catch {}
        if (ts >= uint256(hook.epochStart()) + hook.getConfig().epochLength) _trySettle(k, r);
        _continuity(k, r);
    }

    function _poke(uint8 b, uint256 k) internal {
        CuratorBot bot = bots[b];
        if (hook.getSleeve(bot.sleeve()).status != IPodium.Status.Active) return;
        try bot.poke() returns (bool moved) {
            if (!moved) return;
            ++movesSubmitted;
            ++movesAccepted;
            IPodium.Sleeve memory s = hook.getSleeve(bot.sleeve());
            setRangeGas.push(bot.lastSetRangeGas());
            _moveRow(Mv(k, bot.sleeve(), b, s.tickLower, s.tickUpper, true, 0, false, bot.lastSetRangeGas()));
        } catch (bytes memory reason) {
            uint8 code = _mandateCode(reason);
            ++movesSubmitted;
            ++refused[code];
            _moveRow(Mv(k, bot.sleeve(), b, 0, 0, false, code, false, 0));
        }
    }

    function _outOfMandate(uint256 k) internal {
        RecklessBot rb = RecklessBot(address(bots[3]));
        // A demoted or exited sleeve can no longer move at all; there is nothing left to refuse.
        if (hook.getSleeve(rb.sleeve()).status != IPodium.Status.Active) return;
        uint8 code = rb.pokeOutOfMandate(oomKind);
        require(code != 0, "the mandate accepted a deliberately out-of-mandate move");
        ++movesSubmitted;
        ++refused[code];
        ++deliberateRefused;
        _moveRow(Mv(k, rb.sleeve(), 3, rb.lastOutOfMandateLower(), rb.lastOutOfMandateUpper(), false, code, true, 0));
        oomKind = 1 - oomKind;
    }

    function _mandateCode(bytes memory reason) internal pure returns (uint8 code) {
        if (reason.length == 36 && bytes4(reason) == IPodium.MandateViolation.selector) {
            assembly {
                code := mload(add(reason, 36))
            }
        } else {
            assembly {
                revert(add(reason, 32), mload(reason))
            }
        }
    }

    // ------------------------------------------------------------- settlement

    function _trySettle(uint256 k, TapeReader.Row memory r) internal {
        uint256[6] memory navBefore;
        for (uint8 i; i < 6; ++i) {
            if (hook.getSleeve(i).status != IPodium.Status.Empty) navBefore[i] = lens.sleeveNav(i);
        }
        uint256 due = uint256(hook.epochStart()) + hook.getConfig().epochLength;
        tokensBefore = _tokenTotals();
        vm.recordLogs();
        uint256 g = gasleft();
        try hook.settle() {
            uint256 used = g - gasleft();
            settleGas.push(used);
            tokensAfter = _tokenTotals();
            // I11: settlement moves tokens between sleeves; it creates or destroys none (one unit per operation).
            assertApproxEqAbs(tokensAfter[0], tokensBefore[0], 64, "token0 conserved across settle");
            assertApproxEqAbs(tokensAfter[1], tokensBefore[1], 64, "token1 conserved across settle");
            ++settlements;
            if (r.timestamp - due > longestSettleDelay) longestSettleDelay = r.timestamp - due;
            _recordSettlement(k, r, used, navBefore, vm.getRecordedLogs());
        } catch (bytes memory reason) {
            vm.getRecordedLogs();
            bytes4 sel = bytes4(reason);
            if (sel == IPodium.PriceDeviation.selector) ++retriesDeviation;
            else if (sel == IPodium.OracleNotReady.selector) ++retriesOracle;
            else assembly { revert(add(reason, 32), mload(reason)) }
        }
    }

    function _recordSettlement(
        uint256 k,
        TapeReader.Row memory r,
        uint256 gasUsed,
        uint256[6] memory navBefore,
        Vm.Log[] memory logs
    ) internal {
        uint256[6] memory feeShares;
        bytes32 tSleeve = keccak256("SleeveSettled(uint256,uint8,uint256,uint256,int256,int256,int256,uint256)");
        bytes32 tEpoch = keccak256("EpochSettled(uint256,int24,int24,uint256,uint256)");
        bytes32 tFee = keccak256("FeeAccrued(uint256,uint8,uint256)");
        bytes32 tDemoted = keccak256("Demoted(uint256,uint8,uint256,uint256)");
        for (uint256 j; j < logs.length; ++j) {
            if (logs[j].emitter != address(hook)) continue;
            bytes32 t0 = logs[j].topics[0];
            if (t0 == tFee) feeShares[uint8(uint256(logs[j].topics[2]))] = abi.decode(logs[j].data, (uint256));
            else if (t0 == tDemoted) ++demotions;
        }
        for (uint256 j; j < logs.length; ++j) {
            if (logs[j].emitter != address(hook)) continue;
            bytes32 t0 = logs[j].topics[0];
            if (t0 == tSleeve) {
                _sleeveRow(logs[j], navBefore, feeShares);
            } else if (t0 == tEpoch) {
                _epochRow(k, r, gasUsed, logs[j]);
            }
        }
    }

    // ------------------------------------------------------------- the second depositor (spec §10.3, SHOULD)

    function _continuity(uint256 k, TapeReader.Row memory r) internal {
        uint256 span = rc.rowTo - rc.rowFrom;
        if (daveShares == 0 && (k == rc.rowFrom + span / 3 || k == rc.rowFrom + 2 * span / 3)) {
            uint256 before = lens.sharePrice();
            daveShares = hook.totalSupply() / 100;
            vm.prank(dave);
            (daveIn0, daveIn1) = hook.deposit(daveShares, type(uint256).max, type(uint256).max, dave, block.timestamp);
            daveBlock = r.blockNumber;
            // Continuous up to rounding, which favours the vault (one raw unit per token per sleeve).
            assertGe(lens.sharePrice() + _valuationSlack(), before, "a deposit never lowers the share price");
            assertApproxEqRel(lens.sharePrice(), before, 1e10, "share price continuous across a deposit");
        } else if (daveShares > 0 && r.blockNumber > daveBlock) {
            uint256 before = lens.sharePrice();
            vm.prank(dave);
            (uint256 o0, uint256 o1) = hook.withdraw(daveShares, 0, 0, dave, block.timestamp);
            daveShares = 0;
            assertGe(lens.sharePrice() + _valuationSlack(), before, "a withdrawal never lowers the share price");
            assertApproxEqRel(lens.sharePrice(), before, 1e10, "share price continuous across a withdrawal");
            // The price moved between the two, so compare values: out is worth no more than in, at today's price.
            (uint160 p,,,) = manager.getSlot0(pkey.toId());
            uint256 vin = FullMath.mulDiv(FullMath.mulDiv(daveIn0, p, Q96), p, Q96) + daveIn1;
            uint256 vout = FullMath.mulDiv(FullMath.mulDiv(o0, p, Q96), p, Q96) + o1;
            assertLe(vout, vin + vin / 1000, "a short deposit-withdraw round trip did not extract value");
        }
    }

    function _tokenTotals() internal view returns (uint256[2] memory t) {
        for (uint8 i; i < 6; ++i) {
            (uint256 a0, uint256 a1) = lens.holdings(i);
            t[0] += a0;
            t[1] += a1;
        }
    }

    /// @dev The valuation rounds every position down, so moving liquidity can shift it by about one raw unit per
    /// token per sleeve even when no holder gains or loses: 2 token1 units x 6 sleeves, per share.
    function _valuationSlack() internal view returns (uint256) {
        return FullMath.mulDiv(12, WAD, hook.totalSupply()) + 1;
    }

    // ------------------------------------------------------------- output (spec §8.7)

    function _file(string memory name) internal view returns (string memory) {
        return string.concat(outDir, name);
    }

    function _prepareOutput() internal {
        outDir = string.concat("data/results/", rc.dataset, "/", rc.runId, "/");
        vm.createDir(outDir, true);
        string[4] memory names = ["epochs.csv", "sleeves.csv", "moves.csv", "run.json"];
        for (uint256 i; i < 4; ++i) {
            if (vm.exists(_file(names[i]))) vm.removeFile(_file(names[i]));
        }
        vm.writeLine(
            _file("epochs.csv"),
            "epoch,settle_swap_index,settle_block,settle_ts,twap_tick,spot_tick,total_nav,share_supply,share_price_wad,vault_growth_wad,gas_used,tokens0_before,tokens1_before,tokens0_after,tokens1_after"
        );
        vm.writeLine(
            _file("sleeves.csv"),
            "epoch,sleeve,curator_id,status,tick_lower,tick_upper,in_range,nav_before,nav_after,growth_wad,excess_wad,score_wad,record_wad,weight_wad,liquidity,idle0,idle1,fee_shares,stake_shares"
        );
        vm.writeLine(
            _file("moves.csv"),
            "after_swap_index,ts,sleeve,curator_id,tick_lower,tick_upper,accepted,reason_code,deliberate,gas_used"
        );
    }

    struct EpochEvt {
        uint256 epoch;
        int24 tw;
        int24 sp;
        uint256 nav;
        uint256 supply;
        uint256 price;
        uint256 growth;
    }

    function _epochRow(uint256 k, TapeReader.Row memory r, uint256 gasUsed, Vm.Log memory log) internal {
        EpochEvt memory e;
        e.epoch = uint256(log.topics[1]);
        (e.tw, e.sp, e.nav, e.supply) = abi.decode(log.data, (int24, int24, uint256, uint256));
        e.price = FullMath.mulDiv(e.nav, WAD, e.supply);
        e.growth = FullMath.mulDiv(e.price, WAD, prevSharePrice);
        prevSharePrice = e.price;
        vm.writeLine(_file("epochs.csv"), string.concat(_epochHead(e, k, r), _epochTail(e, gasUsed)));
    }

    function _epochHead(EpochEvt memory e, uint256 k, TapeReader.Row memory r) internal pure returns (string memory) {
        return string.concat(
            vm.toString(e.epoch),
            ",",
            vm.toString(k),
            ",",
            vm.toString(uint256(r.blockNumber)),
            ",",
            vm.toString(uint256(r.timestamp)),
            ",",
            vm.toString(int256(e.tw)),
            ",",
            vm.toString(int256(e.sp)),
            ","
        );
    }

    function _epochTail(EpochEvt memory e, uint256 gasUsed) internal view returns (string memory) {
        return string.concat(
            vm.toString(e.nav),
            ",",
            vm.toString(e.supply),
            ",",
            vm.toString(e.price),
            ",",
            vm.toString(e.growth),
            ",",
            vm.toString(gasUsed),
            ",",
            string.concat(
                vm.toString(tokensBefore[0]),
                ",",
                vm.toString(tokensBefore[1]),
                ",",
                vm.toString(tokensAfter[0]),
                ",",
                vm.toString(tokensAfter[1])
            )
        );
    }

    function _sleeveRow(Vm.Log memory log, uint256[6] memory navBefore, uint256[6] memory feeShares) internal {
        SleeveEvt memory e;
        e.epoch = uint256(log.topics[1]);
        e.i = uint8(uint256(log.topics[2]));
        (e.nav, e.growth, e.excess, e.score, e.record, e.weight) =
            abi.decode(log.data, (uint256, uint256, int256, int256, int256, uint256));
        vm.writeLine(
            _file("sleeves.csv"), string.concat(_sleeveHead(e, navBefore[e.i]), _sleeveTail(e, feeShares[e.i]))
        );
    }

    function _sleeveHead(SleeveEvt memory e, uint256 navBefore) internal view returns (string memory) {
        IPodium.Sleeve memory s = hook.getSleeve(e.i);
        (, int24 t,,) = manager.getSlot0(pkey.toId());
        bool inRange = t >= s.tickLower && t < s.tickUpper && s.liquidity > 0;
        string memory a = string.concat(
            vm.toString(e.epoch),
            ",",
            vm.toString(uint256(e.i)),
            ",",
            vm.toString(uint256(curatorOf[e.i])),
            ",",
            vm.toString(uint256(uint8(s.status))),
            ","
        );
        return string.concat(
            a,
            vm.toString(int256(s.tickLower)),
            ",",
            vm.toString(int256(s.tickUpper)),
            ",",
            inRange ? "1" : "0",
            ",",
            vm.toString(navBefore),
            ",",
            vm.toString(e.nav),
            ","
        );
    }

    function _sleeveTail(SleeveEvt memory e, uint256 fee) internal view returns (string memory) {
        IPodium.Sleeve memory s = hook.getSleeve(e.i);
        string memory a = string.concat(
            vm.toString(e.growth),
            ",",
            vm.toString(e.excess),
            ",",
            vm.toString(e.score),
            ",",
            vm.toString(e.record),
            ","
        );
        return string.concat(
            a,
            vm.toString(e.weight),
            ",",
            vm.toString(uint256(s.liquidity)),
            ",",
            vm.toString(s.idle0),
            ",",
            vm.toString(s.idle1),
            ",",
            vm.toString(fee),
            ",",
            vm.toString(s.stake)
        );
    }

    function _moveRow(Mv memory m) internal {
        string memory a = string.concat(
            vm.toString(m.k),
            ",",
            vm.toString(block.timestamp),
            ",",
            vm.toString(uint256(m.sleeve)),
            ",",
            vm.toString(uint256(m.curator)),
            ","
        );
        string memory b = string.concat(
            vm.toString(int256(m.lo)),
            ",",
            vm.toString(int256(m.hi)),
            ",",
            m.accepted ? "1" : "0",
            ",",
            vm.toString(uint256(m.code)),
            ",",
            m.deliberate ? "1" : "0",
            ",",
            vm.toString(m.gasUsed)
        );
        vm.writeLine(_file("moves.csv"), string.concat(a, b));
    }

    function _stats(uint256[] storage xs) internal view returns (uint256 mn, uint256 med, uint256 mx) {
        uint256 n = xs.length;
        if (n == 0) return (0, 0, 0);
        uint256[] memory a = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            a[i] = xs[i];
        }
        for (uint256 i = 1; i < n; ++i) {
            uint256 v = a[i];
            uint256 j = i;
            while (j > 0 && a[j - 1] > v) {
                a[j] = a[j - 1];
                --j;
            }
            a[j] = v;
        }
        return (a[0], a[n / 2], a[n - 1]);
    }

    function _writeRunJson(string memory fx) internal {
        string memory o = "run";
        vm.serializeString(o, "run_id", rc.runId);
        vm.serializeString(o, "dataset", rc.dataset);
        vm.serializeString(o, "swaps_sha256", fx.readString(".swaps_sha256"));
        vm.serializeString(o, "tape_bin_sha256", vm.toString(tapeSha));
        vm.serializeUint(o, "row_from", rc.rowFrom);
        vm.serializeUint(o, "row_to", rc.rowTo);
        vm.serializeString(o, "git_commit", vm.envOr("GIT_COMMIT", string("unknown")));
        vm.serializeString(o, "forge_version", vm.envOr("FORGE_VERSION", string("unknown")));
        vm.serializeString(o, "config", _configJson());
        vm.serializeString(o, "seed", _seedJson());
        vm.serializeString(o, "curators", _curatorsJson());
        vm.serializeString(o, "counts", _countsJson());
        vm.serializeString(o, "liquidity_share", _shareJson());
        string memory out = vm.serializeString(o, "gas", _gasJson());
        vm.writeJson(out, _file("run.json"));
        if (address(skill) == address(0)) return;
        if (vm.exists(_file("skill.csv"))) vm.removeFile(_file("skill.csv"));
        vm.writeLine(_file("skill.csv"), "curator_id,skill_wad");
        for (uint8 b = 1; b <= rc.curators; ++b) {
            vm.writeLine(
                _file("skill.csv"),
                string.concat(vm.toString(uint256(b)), ",", vm.toString(skill.skill(bots[b].sleeve())))
            );
        }
    }

    function _configJson() internal returns (string memory) {
        IPodium.Config memory c = hook.getConfig();
        string memory o = "config";
        vm.serializeUint(o, "epochLength", c.epochLength);
        vm.serializeUint(o, "twapWindow", c.twapWindow);
        vm.serializeInt(o, "maxDeviationTicks", c.maxDeviationTicks);
        vm.serializeInt(o, "passiveLower", c.passiveLower);
        vm.serializeInt(o, "passiveUpper", c.passiveUpper);
        vm.serializeInt(o, "minWidthTicks", c.minWidthTicks);
        vm.serializeInt(o, "maxCentreDistanceTicks", c.maxCentreDistanceTicks);
        vm.serializeInt(o, "maxShiftPerEpochTicks", c.maxShiftPerEpochTicks);
        vm.serializeUint(o, "moveCooldown", c.moveCooldown);
        vm.serializeString(o, "etaWad", vm.toString(c.etaWad));
        vm.serializeString(o, "clampXWad", vm.toString(c.clampXWad));
        vm.serializeString(o, "passiveFloorWad", vm.toString(c.passiveFloorWad));
        vm.serializeString(o, "curatorCapWad", vm.toString(c.curatorCapWad));
        vm.serializeString(o, "entryPriorWad", vm.toString(c.entryPriorWad));
        vm.serializeString(o, "minStakeShares", vm.toString(c.minStakeShares));
        vm.serializeUint(o, "slashBps", c.slashBps);
        vm.serializeString(o, "demoteThresholdWad", vm.toString(c.demoteThresholdWad));
        vm.serializeUint(o, "perfFeeBps", c.perfFeeBps);
        vm.serializeUint(o, "unstakeDelayEpochs", c.unstakeDelayEpochs);
        return vm.serializeUint(o, "rebalanceBandBps", c.rebalanceBandBps);
    }

    function _seedJson() internal returns (string memory) {
        string memory o = "seed";
        vm.serializeString(o, "value_token1_raw", vm.toString(rc.seedToken1));
        return vm.serializeString(o, "shares", vm.toString(seedShares));
    }

    function _curatorsJson() internal returns (string memory out) {
        string memory o = "curators";
        for (uint8 b = 1; b <= rc.curators; ++b) {
            string memory k = string.concat("c", vm.toString(uint256(b)));
            vm.serializeUint(k, "curator_id", b);
            vm.serializeUint(k, "sleeve", bots[b].sleeve());
            vm.serializeInt(k, "width", bots[b].width());
            string memory one = vm.serializeString(k, "label", bots[b].label());
            out = vm.serializeString(o, vm.toString(uint256(b)), one);
        }
    }

    function _countsJson() internal returns (string memory) {
        string memory o = "counts";
        vm.serializeUint(o, "swaps_replayed", swapsReplayed);
        vm.serializeUint(o, "swaps_skipped_equal_price", swapsSkipped);
        vm.serializeUint(o, "settlements", settlements);
        vm.serializeUint(o, "settle_retries_price_deviation", retriesDeviation);
        vm.serializeUint(o, "settle_retries_oracle_not_ready", retriesOracle);
        vm.serializeUint(o, "longest_settle_delay_seconds", longestSettleDelay);
        vm.serializeUint(o, "moves_submitted", movesSubmitted);
        vm.serializeUint(o, "moves_accepted", movesAccepted);
        vm.serializeUint(o, "moves_refused_deliberate", deliberateRefused);
        for (uint256 i = 1; i <= 5; ++i) {
            vm.serializeUint(o, string.concat("moves_refused_code_", vm.toString(i)), refused[i]);
        }
        return vm.serializeUint(o, "demotions", demotions);
    }

    function _shareJson() internal returns (string memory) {
        string memory o = "share";
        vm.serializeString(o, "mean_wad", vm.toString(shareCount == 0 ? 0 : shareSum / shareCount));
        return vm.serializeString(o, "max_wad", vm.toString(shareMax));
    }

    function _gasJson() internal returns (string memory) {
        string memory o = "gas";
        (uint256 a, uint256 b, uint256 c) = _stats(settleGas);
        vm.serializeUint(o, "settle_min", a);
        vm.serializeUint(o, "settle_median", b);
        vm.serializeUint(o, "settle_max", c);
        (a, b, c) = _stats(setRangeGas);
        vm.serializeUint(o, "set_range_min", a);
        vm.serializeUint(o, "set_range_median", b);
        return vm.serializeUint(o, "set_range_max", c);
    }
}
