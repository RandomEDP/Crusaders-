#!/usr/bin/env python3
"""Splits the app tests over CI jobs that run at the same time.

    python3 scripts/ci_shards.py --jobs 5 "iPhone 18 Pro" "iPhone Duo"

Prints the GitHub Actions matrix as JSON: one entry per job. Each job runs one or more "parts", and
each part is one simulator with its xcodebuild -only-testing arguments. Every UI test found in
CrusadersUITests/*.swift runs exactly once on every device, so a new test is always run (it gets
DEFAULT_SECONDS until scripts/ui-test-timings.json knows its real time). The unit tests
(CrusadersTests, about a minute) run once per device too.

Job 1 also builds the app for every job and runs the CrusadersKit tests, while the other jobs boot
their simulators; it starts with BUILDER_SECONDS of work, so it gets fewer tests.

Balancing: each test, longest first, goes to the least busy job that runs its device. Every way of
giving jobs one device or several is tried, and the one that finishes first wins. A second device in a
job costs SECOND_DEVICE_SECONDS (another xcodebuild start), so jobs only share when that evens them
out, e.g. 5 jobs for 2 devices with the same amount of work.
"""
import itertools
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
# Building takes about as long as booting a simulator; the package tests come on top (about 2 minutes).
BUILDER_SECONDS = 150.0
SECOND_DEVICE_SECONDS = 150.0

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


class Job:
    def __init__(self, devices, head_start=0.0):
        self.devices = devices  # the simulators this job may use
        self.seconds = head_start + SECOND_DEVICE_SECONDS * (len(devices) - 1)
        self.parts = {}  # device -> [test ids]

    def add(self, device, test, secs):
        self.seconds += secs
        self.parts.setdefault(device, []).append(test)


def _fill(layout, devices, timings, tests):
    """Longest-first over jobs whose device sets are given by `layout`."""
    jobs = [Job(allowed, BUILDER_SECONDS if i == 0 else 0.0) for i, allowed in enumerate(layout)]
    work = [(timings.get(d, {}).get(t, DEFAULT_SECONDS), d, t) for d in devices for t in tests]
    work.sort(key=lambda w: (-w[0], w[1], w[2]))
    for secs, device, test in work:
        min((j for j in jobs if device in j.devices), key=lambda j: (j.seconds, jobs.index(j))).add(device, test, secs)
    for device in devices:
        # Unit tests ride along with the least busy job that runs this device.
        min((j for j in jobs if device in j.devices), key=lambda j: (j.seconds, jobs.index(j))).add(
            device, UNIT_TESTS, UNIT_TEST_SECONDS)
    return jobs


def plan(devices, timings, jobs, tests):
    """Balances (device, test) over `jobs` jobs. Returns the jobs, job 0 being the builder.

    Tries every way of giving each job one device or several (job 1 apart, the jobs are alike, so
    their order doesn't matter) and keeps the one that finishes first, then the one with fewer shared jobs."""
    if jobs < len(devices) or jobs < 1:
        raise SystemExit(f"need at least one job per device, got {jobs} jobs for {len(devices)} devices")
    choices = [tuple(c) for r in range(1, len(devices) + 1) for c in itertools.combinations(devices, r)]
    best, best_key = None, None
    for first in choices:
        for rest in itertools.combinations_with_replacement(choices, jobs - 1):
            layout = (first,) + rest
            if any(all(d not in allowed for allowed in layout) for d in devices):
                continue
            result = _fill(layout, devices, timings, tests)
            # Drop a device from a job that got none of its tests (it would only cost the job time).
            if any(set(j.devices) != set(j.parts) for j in result):
                continue
            key = (round(max(j.seconds for j in result)), sum(len(j.devices) for j in result))
            if best_key is None or key < best_key:
                best, best_key = result, key
    return best


def only_testing(ids):
    return " ".join(f"-only-testing:{UNIT_TESTS}" if i == UNIT_TESTS else f"-only-testing:CrusadersUITests/{i}"
                    for i in sorted(ids))


def matrix(devices, jobs, tests=None, timings=None):
    tests = find_tests() if tests is None else tests
    timings = json.loads(TIMINGS.read_text()) if timings is None else timings
    include = []
    for n, job in enumerate(plan(devices, timings, jobs, tests), start=1):
        parts = [{"device": d, "tests": len(job.parts[d]), "only_testing": only_testing(job.parts[d])}
                 for d in devices if d in job.parts]
        include.append({
            "job": f"{n} of {jobs}",
            "devices": " + ".join(p["device"] for p in parts),
            "builds": n == 1,
            "minutes": round(job.seconds / 60),
            "tests": sum(p["tests"] for p in parts),
            # A string, so the job's shell can read it from one environment variable.
            "parts": json.dumps(parts),
        })
    return {"include": include}


def parse_args(args):
    jobs = None
    if "--jobs" in args:
        i = args.index("--jobs")
        if i + 1 >= len(args) or not args[i + 1].isdigit():
            raise SystemExit("--jobs needs a number")
        jobs = int(args[i + 1])
        args = args[:i] + args[i + 2:]
    if jobs is None or not args:
        raise SystemExit('usage: ci_shards.py --jobs N "Device" ["Device" ...]')
    return args, jobs


if __name__ == "__main__":
    devices, jobs = parse_args(sys.argv[1:])
    result = matrix(devices, jobs)
    for entry in result["include"]:
        print(f"job {entry['job']}{' (builds)' if entry['builds'] else ''}: {entry['devices']}, "
              f"{entry['tests']} tests, ~{entry['minutes']} min", file=sys.stderr)
    print(json.dumps(result, separators=(",", ":")))
