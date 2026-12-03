"""Tests for the 30-day window study: the registered window rule, the fee check and the summary arithmetic."""
import unittest

from pipeline import study, validate


class WindowRuleTest(unittest.TestCase):
    def test_twenty_contiguous_windows_ending_where_dataset_a_starts(self):
        w = study.windows()
        self.assertEqual(len(w), 20)
        self.assertEqual(w[0][0], 21_878_000)
        self.assertEqual(w[-1][1], 26_197_999)
        for (a0, a1), (b0, _) in zip(w, w[1:]):
            self.assertEqual(a1 + 1, b0)
        self.assertTrue(all(b1 - b0 + 1 == 216_000 for b0, b1 in w))

    def test_every_window_starts_after_the_pool_was_initialised(self):
        self.assertTrue(all(b0 > study.POOL_INITIALISED for b0, _ in study.windows()))
        oldest = study.windows()[0][0]
        self.assertLess(oldest - study.STEP, study.POOL_INITIALISED, "a 21st complete window would not fit")

    def test_registry_text_round_trips(self):
        import tomllib
        text = study.registry_text(study.windows()[0], "study window 01")
        ds = tomllib.loads(text)["mainnet-ethusdc500-21878000-22093999"]
        self.assertEqual((ds["from_block"], ds["to_block"]), (21_878_000, 22_093_999))
        self.assertEqual(ds["fee_values"], [500, 625])
        self.assertEqual(ds["pool_id"], "0x21c67e77068de97969ba93d4aab21826d33ca12bb9f565d8496e8fda8a82ca27")


class FeeCheckTest(unittest.TestCase):
    @staticmethod
    def swap(log_index, fee):
        sqrt_price = 3844473380358301063055715
        tick = round(validate.tick_at_sqrt_price(sqrt_price))
        return (100, log_index, "0xaa", 1_000, "0xbb", 5, -7, sqrt_price, 10**18, tick, fee)

    def test_two_fee_values_fail_without_a_list(self):
        checks, fees = validate.check_rows([self.swap(1, 500), self.swap(2, 625)], [], [])
        self.assertEqual(fees, [500, 625])
        self.assertFalse(checks["single_fee_value"])

    def test_listed_fee_values_pass_and_unlisted_ones_fail(self):
        rows = [self.swap(1, 500), self.swap(2, 625)]
        self.assertTrue(validate.check_rows(rows, [], [], allowed_fees=[500, 625])[0]["fee_values_listed"])
        rows.append(self.swap(3, 3000))
        self.assertFalse(validate.check_rows(rows, [], [], allowed_fees=[500, 625])[0]["fee_values_listed"])


class AmountSignTest(unittest.TestCase):
    @staticmethod
    def swap(amount0, amount1):
        s = list(FeeCheckTest.swap(1, 500))
        s[5], s[6] = amount0, amount1
        return tuple(s)

    def ok(self, amount0, amount1):
        return validate.check_rows([self.swap(amount0, amount1)], [], [])[0]["amount_signs"]

    def test_opposite_signs_pass_and_equal_signs_fail(self):
        self.assertTrue(self.ok(5, -7))
        self.assertFalse(self.ok(5, 7))
        self.assertFalse(self.ok(-5, -7))

    def test_a_dust_swap_whose_other_side_rounds_to_zero_passes(self):
        self.assertTrue(self.ok(-115, 0))  # block 22,391,210 of the real pool
        self.assertFalse(self.ok(0, 0))


class TickTest(unittest.TestCase):
    @staticmethod
    def ok(tick):
        s = list(FeeCheckTest.swap(1, 500))
        # block 22,798,473 of the real WBTC/USDC pool: the swap ended exactly on tick 69,770 and the pool stored 69,769
        s[7], s[9] = 2593224625772011454236288047850, tick
        return validate.check_rows([tuple(s)], [], [])[0]["tick_consistent"]

    def test_a_swap_that_ends_exactly_on_a_tick_passes_and_a_wrong_tick_fails(self):
        self.assertTrue(self.ok(69_769))
        self.assertTrue(self.ok(69_770))
        self.assertFalse(self.ok(69_768))


class FollowUpTest(unittest.TestCase):
    def test_each_run_gets_its_registered_settings(self):
        frozen = study.env_for("five-flat")
        self.assertEqual((frozen["CURATORS"], frozen["ETA_MULT_BPS"], frozen["NO_FIRING"]), ("5", "0", "false"))
        self.assertEqual((frozen["STAKE_BPS"], frozen["ENTRY_PRIOR_BPS"]), ("100", "2500"))
        stake = study.env_for("three-stake3")
        self.assertEqual((stake["CURATORS"], stake["STAKE_BPS"], stake["ENTRY_PRIOR_BPS"]), ("3", "300", "2500"))
        entry = study.env_for("five-entry5")
        self.assertEqual((entry["CURATORS"], entry["STAKE_BPS"], entry["ENTRY_PRIOR_BPS"]), ("5", "100", "600"))
        self.assertEqual((entry["ETA_MULT_BPS"], entry["NO_FIRING"]), ("10000", "false"))


class FollowAnswersTest(unittest.TestCase):
    def test_each_setting_is_compared_with_passive_and_with_the_frozen_design(self):
        ws = [{"passive_lp": 0.01, "vault": {"three": -0.01, "five": 0.0},
               "follow": {r: {"vault": v, "demoted": ["3"]} for r, v in
                          {"three-stake3": 0.02, "three-entry5": 0.0, "five-stake3": 0.01, "five-entry5": -0.02}.items()}}]
        a = study.follow_answers(ws)
        self.assertEqual(a["three-stake3"]["vs_passive_lp"]["wins"], 1)
        self.assertEqual(a["three-entry5"]["vs_passive_lp"]["wins"], 0)
        self.assertAlmostEqual(a["three-stake3"]["vs_frozen"]["mean"], 0.03)
        self.assertAlmostEqual(a["five-entry5"]["vs_frozen"]["mean"], -0.02)
        self.assertEqual(a["five-stake3"]["demotions"], 1)


class SummaryTest(unittest.TestCase):
    def test_compare_counts_wins_and_reports_mean_and_median(self):
        c = study.compare([-0.01, 0.02, 0.03], [-0.02, 0.01, 0.05])
        self.assertEqual((c["wins"], c["n"]), (2, 3))
        self.assertAlmostEqual(c["mean"], 0.0)
        self.assertAlmostEqual(c["median"], 0.01)


if __name__ == "__main__":
    unittest.main()
