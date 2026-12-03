"""The CI shard plan runs every test exactly once per device and keeps the shards balanced."""
import json
import re
import tempfile
import unittest
from pathlib import Path

import ci_shards
import ci_test_timings


class ShardPlanTests(unittest.TestCase):
    def test_finds_every_ui_test_in_the_repo(self):
        tests = ci_shards.find_tests()
        self.assertGreater(len(tests), 40)
        self.assertEqual(len(tests), len(set(tests)))
        self.assertIn("HomeScreenUITests/testPointBuyAndClassPreset", tests)

    def test_reads_classes_and_methods_but_not_helpers(self):
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "A.swift").write_text(
                "final class AUITests: XCTestCase {\n"
                "    func testOne() {}\n"
                "    @MainActor func testTwo() throws {\n"   # throws is still a test
                "    private func helper() {}\n"
                "    func testWithArgument(_ x: Int) {}\n"
                "}\n"
                "class BUITests: XCTestCase {\n    func testThree() {}\n}\n")
            Path(folder, "Helpers.swift").write_text("extension XCUIApplication {\n    func testLike() {}\n}\n")
            self.assertEqual(ci_shards.find_tests(Path(folder)),
                             ["AUITests/testOne", "AUITests/testTwo", "BUITests/testThree"])

    def test_each_test_is_in_exactly_one_shard_and_unit_tests_once(self):
        tests = [f"C/test{i}" for i in range(20)]
        seconds = {t: i * 10 for i, t in enumerate(tests)}
        shards = ci_shards.plan(tests, seconds, 3)
        ids = [i for _, group in shards for i in group]
        self.assertEqual(sorted(ids), sorted(tests + [ci_shards.UNIT_TESTS]))

    def test_shards_are_balanced(self):
        tests = [f"C/test{i}" for i in range(30)]
        seconds = {t: 30 + (i * 37) % 300 for i, t in enumerate(tests)}
        totals = [s for s, _ in ci_shards.plan(tests, seconds, 4)]
        self.assertLess(max(totals) - min(totals), max(seconds.values()))

    def test_unknown_tests_get_the_default_time(self):
        (secs, ids), = ci_shards.plan(["New/testBrandNew"], {}, 1)
        self.assertEqual(secs, ci_shards.DEFAULT_SECONDS + ci_shards.UNIT_TEST_SECONDS)

    def test_matrix_has_one_entry_per_shard_with_only_testing_arguments(self):
        result = ci_shards.matrix([("iPhone 18 Pro", 2), ("iPhone Duo", 3)],
                                  tests=["A/testA", "B/testB", "C/testC"], timings={})
        include = result["include"]
        self.assertEqual([(e["device"], e["shard"]) for e in include],
                         [("iPhone 18 Pro", "1 of 2"), ("iPhone 18 Pro", "2 of 2"),
                          ("iPhone Duo", "1 of 3"), ("iPhone Duo", "2 of 3"), ("iPhone Duo", "3 of 3")])
        for device in ("iPhone 18 Pro", "iPhone Duo"):
            args = " ".join(e["only_testing"] for e in include if e["device"] == device).split()
            self.assertEqual(sorted(args), sorted(["-only-testing:CrusadersTests",
                                                   "-only-testing:CrusadersUITests/A/testA",
                                                   "-only-testing:CrusadersUITests/B/testB",
                                                   "-only-testing:CrusadersUITests/C/testC"]))

    def test_no_shard_is_empty_in_the_real_plan(self):
        # An empty -only-testing list would make xcodebuild run everything in that shard.
        result = ci_shards.matrix([("iPhone 18 Pro", 2), ("iPhone Duo", 3)])
        for entry in result["include"]:
            self.assertIn("-only-testing:", entry["only_testing"])

    def test_timings_file_matches_the_tests(self):
        timings = json.loads(ci_shards.TIMINGS.read_text())
        tests = set(ci_shards.find_tests())
        for device, seconds in timings.items():
            stale = set(seconds) - tests
            self.assertFalse(stale, f"{device}: timings for tests that no longer exist: {sorted(stale)}")

    def test_device_arguments(self):
        self.assertEqual(ci_shards.parse_devices(["iPhone Duo=3"]), [("iPhone Duo", 3)])
        with self.assertRaises(SystemExit):
            ci_shards.parse_devices(["iPhone Duo"])
        with self.assertRaises(SystemExit):
            ci_shards.parse_devices(["iPhone Duo=0"])


class UITestLaunchTests(unittest.TestCase):
    def test_every_ui_test_launches_the_app_with_animations_off(self):
        # A plain XCUIApplication() brings back the minute-long waits on animations in CI.
        for path in sorted(ci_shards.UI_TESTS.glob("*.swift")):
            if path.name == "XCUIApplication+Bars.swift":
                continue
            self.assertNotIn("XCUIApplication()", path.read_text(),
                             f"{path.name}: use XCUIApplication.forTesting()")

    def test_no_for_where_loops_in_ui_tests(self):
        # `for _ in 0..<20 where !element.isHittable` doesn't stop once the condition holds: it asks the
        # simulator 20 times anyway, a second or more each. Use a `guard ... else { break }` inside the loop.
        loop = re.compile(r"^\s*for .+ where ", re.M)
        for path in sorted(ci_shards.UI_TESTS.glob("*.swift")):
            self.assertIsNone(loop.search(path.read_text()), f"{path.name}: for ... where loop")


class TimingLogTests(unittest.TestCase):
    LOG = (
        "Test Case '-[CrusadersUITests.BattleUITests testFight]' started (Iteration 1 of 2).\n"
        "Test Case '-[CrusadersUITests.BattleUITests testFight]' failed (12.5 seconds).\n"
        "Test Case '-[CrusadersUITests.BattleUITests testFight]' passed (10.0 seconds).\n"
        "Test Case '-[CrusadersUITests.ItemsUITests testList]' passed (3.25 seconds).\n"
        "Test Case '-[CrusadersTests.AppModelTests testUnit]' passed (0.01 seconds).\n")

    def test_reads_ui_test_times_and_adds_up_retries(self):
        self.assertEqual(ci_test_timings.parse(self.LOG),
                         {"BattleUITests/testFight": 22.5, "ItemsUITests/testList": 3.2})

    def test_update_keeps_other_tests_and_devices(self):
        timings = {"iPhone Duo": {"Old/testOld": 5.0, "BattleUITests/testFight": 99.0}, "Other": {"X/testX": 1.0}}
        ci_test_timings.update(timings, "iPhone Duo", {"BattleUITests/testFight": 22.5})
        self.assertEqual(timings["iPhone Duo"], {"BattleUITests/testFight": 22.5, "Old/testOld": 5.0})
        self.assertEqual(timings["Other"], {"X/testX": 1.0})


if __name__ == "__main__":
    unittest.main()
