#!/usr/bin/env bash
# Fails if app code makes layout decisions from the device, screen or orientation.
# iPhone Duo resizes the app while it runs (fold/unfold) and its inner display ignores supported
# orientations, so layout must come from size classes and the container's own size.
set -euo pipefail
cd "$(dirname "$0")/.."
pattern='UIScreen\.main|UIScreen\.screens|\.userInterfaceIdiom|UIDevice\.current\.orientation|interfaceOrientation|UIWindowScene.*\.screen\.bounds'
if hits=$(grep -rnE "$pattern" Crusaders CrusadersKit/Sources --include='*.swift'); then
  echo "::error title=Device-based layout::Use size classes or the container's size instead:"
  echo "$hits"
  exit 1
fi
echo "No device, screen or orientation checks in app code."
