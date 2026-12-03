#!/usr/bin/env python3
"""Splits the app tests into CI shards that run at the same time.

    python3 scripts/ci_shards.py "iPhone 18 Pro=2" "iPhone Duo=3"

Prints the GitHub Actions matrix as JSON: one entry per shard, with the xcodebuild -only-testing
arguments for it. Every UI test found in CrusadersUITests/*.swift goes into exactly one shard per
device, so a new test is always run (it gets DEFAULT_SECONDS until scripts/ui-test-timings.json
knows its real time). The unit tests (CrusadersTests, about a minute) go into the shortest shard.
Shards are balanced by the slowest-first rule: each test, longest first, joins the shard with the
least work so far.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
UI_TESTS = ROOT / "CrusadersUITests"
TIMINGS = Path(__file__).resolve().parent / "ui-test-timings.json"
DEFAULT_SECONDS = 90.0
UNIT_TESTS = "CrusadersTests"
UNIT_TEST_SECONDS = 60.0

CLASS = re.compile(r"^\s*(?:final\s+)?class\s+(\w+)\s*:\s*XCTestCase\b")
TEST = re.compile(r"^\s*(?:@MainActor\s+)?func\s+(test\w*)\s*\(\s*\)")


def find_tests(folder=UI_TESTS):
    """["Class/testMethod", ...] for every XCTest method in the UI test sources."""
    tests = []
    for path in sorted(folder.glob("*.swift")):
        cls = None
        for line in path.read_text().splitlines():
            if m := CLASS.match(line):
                cls = m.group(1)
            elif (m := TEST.match(line)) and cls:
                tests.append(f"{cls}/{m.group(1)}")
    return tests


def plan(tests, seconds, shards):
    """Balances tests over `shards` lists. Returns [(total seconds, [test ids])], longest first."""
    bins = [[0.0, []] for _ in range(shards)]
    for test in sorted(tests, key=lambda t: (-seconds.get(t, DEFAULT_SECONDS), t)):
        target = min(bins, key=lambda b: b[0])
        target[0] += seconds.get(test, DEFAULT_SECONDS)
        target[1].append(test)
    shortest = min(bins, key=lambda b: b[0])
    shortest[0] += UNIT_TEST_SECONDS
    shortest[1].insert(0, UNIT_TESTS)
    return sorted(((round(s, 1), sorted(t)) for s, t in bins), key=lambda b: -b[0])


def matrix(devices, tests=None, timings=None):
    tests = find_tests() if tests is None else tests
    timings = json.loads(TIMINGS.read_text()) if timings is None else timings
    include = []
    for device, shards in devices:
        for n, (secs, ids) in enumerate(plan(tests, timings.get(device, {}), shards), start=1):
            args = " ".join(
                f"-only-testing:{UNIT_TESTS}" if i == UNIT_TESTS else f"-only-testing:CrusadersUITests/{i}"
                for i in ids)
            include.append({"device": device, "shard": f"{n} of {shards}", "minutes": round(secs / 60),
                            "tests": len(ids), "only_testing": args})
    return {"include": include}


def parse_devices(args):
    devices = []
    for arg in args:
        name, _, count = arg.rpartition("=")
        if not name or not count.isdigit() or int(count) < 1:
            raise SystemExit(f"expected 'Device name=shards', got {arg!r}")
        devices.append((name, int(count)))
    return devices


if __name__ == "__main__":
    result = matrix(parse_devices(sys.argv[1:]))
    for entry in result["include"]:
        print(f"{entry['device']} shard {entry['shard']}: {entry['tests']} tests, ~{entry['minutes']} min",
              file=sys.stderr)
    print(json.dumps(result, separators=(",", ":")))
