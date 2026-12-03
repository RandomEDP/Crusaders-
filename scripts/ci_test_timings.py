#!/usr/bin/env python3
"""Updates scripts/ui-test-timings.json from xcodebuild test logs, so the CI shards stay balanced.

    python3 scripts/ci_test_timings.py "iPhone Duo" duo.log [more.log ...]

Reads lines like
    Test Case '-[CrusadersUITests.BattleUITests testX]' passed (101.259 seconds).
and stores the seconds of each test for that device (a retried test counts both goes, because the
shard pays for both). Tests not in the logs keep their old time.
"""
import json
import re
import sys
from pathlib import Path

TIMINGS = Path(__file__).resolve().parent / "ui-test-timings.json"
LINE = re.compile(r"Test Case '-\[CrusadersUITests\.(\w+) (\w+)\]' (?:passed|failed) \(([0-9.]+) seconds\)")


def parse(text):
    """{"Class/testMethod": seconds} from an xcodebuild log, summing repeated runs of a test."""
    seconds = {}
    for cls, method, secs in LINE.findall(text):
        key = f"{cls}/{method}"
        seconds[key] = round(seconds.get(key, 0) + float(secs), 1)
    return seconds


def update(timings, device, seconds):
    merged = dict(timings.get(device, {}))
    merged.update(seconds)
    timings[device] = dict(sorted(merged.items()))
    return timings


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    device, logs = argv[1], argv[2:]
    seconds = {}
    for log in logs:
        seconds.update(parse(Path(log).read_text(errors="replace")))
    timings = json.loads(TIMINGS.read_text()) if TIMINGS.exists() else {}
    TIMINGS.write_text(json.dumps(update(timings, device, seconds), indent=2) + "\n")
    print(f"{device}: {len(seconds)} tests, {sum(seconds.values()) / 60:.0f} min")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
