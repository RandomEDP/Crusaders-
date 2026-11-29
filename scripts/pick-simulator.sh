#!/usr/bin/env bash
# Prints the UDID of an available simulator.
#   scripts/pick-simulator.sh                -> an iPhone on the newest installed iOS runtime
#   scripts/pick-simulator.sh "iPhone Duo"   -> that exact device; fails if it isn't installed
set -euo pipefail
name="${1:-}"
udid=$(xcrun simctl list devices available -j | jq -r --arg name "$name" '
  [.devices | to_entries[]
    | select(.key | contains("SimRuntime.iOS"))
    | .key as $runtime
    | .value[]
    | select(if $name == "" then (.name | startswith("iPhone")) else .name == $name end)
    | {runtime: $runtime, udid: .udid}]
  # Runtime ids look like "...SimRuntime.iOS-27-1" or, for iPhone Duo, "...SimRuntime.iOS-27-1-iPhone19-...":
  # sort by the numeric version parts only.
  | sort_by(.runtime | split("iOS-")[1] | split("-") | map(select(test("^[0-9]+$")) | tonumber))
  | last
  | .udid // empty')
if [ -z "$udid" ]; then
  echo "::error title=Simulator missing::No available simulator named '${name:-iPhone*}'" >&2
  exit 1
fi
echo "$udid"
