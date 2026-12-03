#!/usr/bin/env bash
# Runs one CI test job's parts (see scripts/ci_shards.py). PARTS is the job's JSON list of
# {"device": ..., "only_testing": ...}; each part is one simulator.
#   scripts/ci-run-shard.sh boot   -> starts booting every simulator the job needs (doesn't wait)
#   scripts/ci-run-shard.sh test   -> waits for them, then runs each part with the shared build
# Writes the xcodebuild output to test.log, each device's test times to test-times-<device>.log
# (for scripts/ci_test_timings.py) and results to TestResults-<n>.xcresult.
set -euo pipefail
: "${PARTS:?set PARTS to the parts of this job, as JSON}"
count=$(jq length <<<"$PARTS")

udid_of() { scripts/pick-simulator.sh "$(jq -r ".[$1].device" <<<"$PARTS")"; }

case "${1:-}" in
  boot)
    for ((i = 0; i < count; i++)); do
      udid=$(udid_of "$i")
      echo "Booting $(jq -r ".[$i].device" <<<"$PARTS") ($udid)"
      # Returns once the boot has started; the simulator finishes booting while the job does other work.
      xcrun simctl boot "$udid" 2>&1 || true
    done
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
        echo "::error title=Tests failed on $device::see the log above"
        failed=1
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
