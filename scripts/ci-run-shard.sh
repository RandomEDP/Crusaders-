#!/usr/bin/env bash
# Runs one CI test job's parts (see scripts/ci_shards.py). PARTS is the job's JSON list of
# {"device": ..., "only_testing": ...}; each part is one simulator.
#   scripts/ci-run-shard.sh boot   -> starts booting the first part's simulator (doesn't wait)
#   scripts/ci-run-shard.sh test   -> runs each part with the job's build, booting each simulator in turn
# Only one simulator runs at a time: two booting at once starved a runner until it lost contact.
# Writes the xcodebuild output to test.log, each device's test times to test-times-<device>.log
# (for scripts/ci_test_timings.py) and results to TestResults-<n>.xcresult.
set -euo pipefail
: "${PARTS:?set PARTS to the parts of this job, as JSON}"
count=$(jq length <<<"$PARTS")

# The "Failing tests:" list of an xcodebuild log as -only-testing ids (Target/Class/method).
failed_tests() {
  sed -n '/^Failing tests:/,/^$/p' "$1" | sed -nE 's/^[[:space:]]+([A-Za-z0-9_]+)\.([A-Za-z0-9_]+)\(\)$/\1 \2/p' | sort -u |
    while read -r cls method; do
      if grep -qE "class[[:space:]]+$cls\b" CrusadersUITests/*.swift; then echo "CrusadersUITests/$cls/$method"
      else echo "CrusadersTests/$cls/$method"; fi
    done | tr '\n' ' '
}

udid_of() { scripts/pick-simulator.sh "$(jq -r ".[$1].device" <<<"$PARTS")"; }

case "${1:-}" in
  boot)
    udid=$(udid_of 0)
    echo "Booting $(jq -r ".[0].device" <<<"$PARTS") ($udid)"
    # Returns once the boot has started; the test step waits for it to finish.
    xcrun simctl boot "$udid" 2>&1 || true
    ;;
  test)
    xctestrun=$(ls Products/*.xctestrun | head -1)
    failed=0
    for ((i = 0; i < count; i++)); do
      device=$(jq -r ".[$i].device" <<<"$PARTS")
      udid=$(udid_of "$i")
      xcrun simctl bootstatus "$udid" -b
      echo "::group::$device: $(jq -r ".[$i].tests" <<<"$PARTS") tests"
      # shellcheck disable=SC2046 # one word per -only-testing argument
      # A test that fails gets one more go (the hosted simulators sometimes time out launching the
      # app or reading the screen). A real bug fails both times, and the log shows every first failure.
      # Code coverage is off: nothing reads it, and processing it took up to 5 minutes after the last test.
      if ! xcodebuild test-without-building \
          -xctestrun "$xctestrun" \
          -destination "id=$udid" \
          -resultBundlePath "TestResults-$((i + 1)).xcresult" \
          -retry-tests-on-failure -test-iterations 2 \
          -enableCodeCoverage NO \
          $(jq -r ".[$i].only_testing" <<<"$PARTS") 2>&1 | tee "part-$i.log"; then
        # The hosted simulator sometimes wedges (the app can't be terminated or launched), and then
        # the in-run retry fails too. Run just the failed tests again on a freshly booted simulator.
        # A real bug fails this time as well.
        rerun=$(failed_tests "part-$i.log")
        if [ -n "$rerun" ]; then
          echo "::warning title=Re-running failed tests on $device::$rerun"
          xcrun simctl shutdown "$udid" 2>/dev/null || true
          xcrun simctl bootstatus "$udid" -b
          # shellcheck disable=SC2046
          if xcodebuild test-without-building \
              -xctestrun "$xctestrun" \
              -destination "id=$udid" \
              -resultBundlePath "TestResults-$((i + 1))-rerun.xcresult" \
              -retry-tests-on-failure -test-iterations 2 \
              -enableCodeCoverage NO \
              $(for t in $rerun; do echo "-only-testing:$t"; done) 2>&1 | tee "part-$i-rerun.log"; then
            echo "::warning title=Flaky on $device::passed when run again: $rerun"
          else
            echo "::error title=Tests failed on $device::see the log above"
            failed=1
          fi
        else
          echo "::error title=Tests failed on $device::see the log above"
          failed=1
        fi
      fi
      echo "::endgroup::"
      grep -E "^Test Case .*(passed|failed) \(" "part-$i.log" > "test-times-${device// /-}.log" || true
      # A second simulator would compete with the next part for the runner's few cores.
      xcrun simctl shutdown "$udid" 2>/dev/null || true
    done
    cat part-*.log > test.log
    exit "$failed"
    ;;
  *)
    echo "usage: PARTS=... $0 boot|test" >&2
    exit 2
    ;;
esac
