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

    def run_counts(self, result):
        """{device: sorted list of every -only-testing argument for it, over all jobs}"""
        runs = {}
        for entry in result["include"]:
            for part in json.loads(entry["parts"]):
                runs.setdefault(part["device"], []).extend(part["only_testing"].split())
        return {d: sorted(a) for d, a in runs.items()}

    def test_every_test_runs_once_per_device(self):
        tests = [f"C/test{i}" for i in range(20)]
        timings = {"A": {t: i * 10 for i, t in enumerate(tests)}, "B": {t: 30 for t in tests}}
        result = ci_shards.matrix(["A", "B"], 5, tests=tests, timings=timings)
        expected = sorted(["-only-testing:CrusadersTests"] + [f"-only-testing:CrusadersUITests/{t}" for t in tests])
        self.assertEqual(self.run_counts(result), {"A": expected, "B": expected})

    def test_jobs_are_balanced(self):
        tests = [f"C/test{i}" for i in range(30)]
        seconds = {t: 30 + (i * 37) % 300 for i, t in enumerate(tests)}
        jobs = ci_shards.plan(["A", "B"], {"A": seconds, "B": seconds}, 5, tests)
        totals = [j.seconds for j in jobs]
        self.assertLess(max(totals) - min(totals), max(seconds.values()))

    def test_a_job_takes_a_second_device_only_when_it_helps(self):
        tests = [f"C/test{i}" for i in range(12)]
        seconds = {t: 100 for t in tests}
        # 2 jobs per device fit exactly: nobody needs a second simulator.
        jobs = ci_shards.plan(["A", "B"], {"A": seconds, "B": seconds}, 4, tests)
        self.assertTrue(all(len(j.parts) == 1 for j in jobs))
        # 5 jobs for 2 equal devices: some job has to share.
        jobs = ci_shards.plan(["A", "B"], {"A": seconds, "B": seconds}, 5, tests)
        self.assertTrue(any(len(j.parts) == 2 for j in jobs))

    def test_the_first_job_runs_the_package_tests_and_gets_less_test_work(self):
        tests = [f"C/test{i}" for i in range(30)]
        seconds = {t: 60 for t in tests}
        result = ci_shards.matrix(["A"], 3, tests=tests, timings={"A": seconds})
        flags = [e["package_tests"] for e in result["include"]]
        self.assertEqual(flags, [True, False, False])
        counts = [e["tests"] for e in result["include"]]
        self.assertLess(counts[0], min(counts[1:]))

    def test_unknown_tests_get_the_default_time(self):
        jobs = ci_shards.plan(["A"], {}, 1, ["New/testBrandNew"])
        self.assertEqual(jobs[0].seconds,
                         ci_shards.PACKAGE_TEST_SECONDS + ci_shards.DEFAULT_SECONDS + ci_shards.UNIT_TEST_SECONDS)

    def test_needs_a_job_per_device(self):
        with self.assertRaises(SystemExit):
            ci_shards.plan(["A", "B"], {}, 1, ["C/testX"])

    def test_no_job_is_empty_in_the_real_plan(self):
        # An empty -only-testing list would make xcodebuild run everything in that job.
        result = ci_shards.matrix(["iPhone 18 Pro", "iPhone Duo"], 5)
        for entry in result["include"]:
            parts = json.loads(entry["parts"])
            self.assertTrue(parts)
            for part in parts:
                self.assertIn("-only-testing:", part["only_testing"])

    def test_timings_file_matches_the_tests(self):
        timings = json.loads(ci_shards.TIMINGS.read_text())
        tests = set(ci_shards.find_tests())
        for device, seconds in timings.items():
            stale = set(seconds) - tests
            self.assertFalse(stale, f"{device}: timings for tests that no longer exist: {sorted(stale)}")

    def test_arguments(self):
        self.assertEqual(ci_shards.parse_args(["--jobs", "5", "iPhone Duo"]), (["iPhone Duo"], 5))
        with self.assertRaises(SystemExit):
            ci_shards.parse_args(["iPhone Duo"])
        with self.assertRaises(SystemExit):
            ci_shards.parse_args(["--jobs", "x", "iPhone Duo"])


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


class RerunListTests(unittest.TestCase):
    """scripts/ci-run-shard.sh turns xcodebuild's "Failing tests:" list into -only-testing ids."""

    def failed(self, log):
        import subprocess
        script = ci_shards.ROOT / "scripts" / "ci-run-shard.sh"
        with tempfile.NamedTemporaryFile("w", suffix=".log", delete=False) as f:
            f.write(log)
        func = re.search(r"^failed_tests\(\) \{.*?^\}", script.read_text(), re.S | re.M).group(0)
        out = subprocess.run(["bash", "-c", f'{func}\nfailed_tests "{f.name}"'], cwd=ci_shards.ROOT,
                             capture_output=True, text=True, check=True).stdout
        return out.split()

    def test_ui_and_unit_failures_get_their_target_once(self):
        log = ("Test Case passed\nFailing tests:\n\tBattleUITests.testFight()\n\tBattleUITests.testFight()\n"
               "\tThemeTests.testColours()\n\n** TEST EXECUTE FAILED **\n")
        self.assertEqual(self.failed(log), ["CrusadersUITests/BattleUITests/testFight",
                                            "CrusadersTests/ThemeTests/testColours"])

    def test_nothing_when_no_test_failed(self):
        self.assertEqual(self.failed("** TEST EXECUTE SUCCEEDED **\n"), [])


if __name__ == "__main__":
    unittest.main()
