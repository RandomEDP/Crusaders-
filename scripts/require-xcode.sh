#!/usr/bin/env bash
# Selects Xcode 27.1 and fails the job if the runner doesn't have it.
# Apps built with Xcode 26 or earlier run in compatibility mode on iPhone Duo (centred, with empty
# space around them), and 27.0 doesn't go edge to edge either, so never fall back to another Xcode.
set -euo pipefail
required="${REQUIRED_XCODE:-27.1}"
app="/Applications/Xcode_${required}.app"
if [ ! -d "$app" ]; then
  echo "::error title=Xcode ${required} missing::${app} isn't on this runner. Installed: $(ls -d /Applications/Xcode*.app 2>/dev/null | tr '\n' ' ')"
  exit 1
fi
sudo xcode-select -s "$app/Contents/Developer"
version=$(xcodebuild -version | awk 'NR==1 {print $2}')
case "$version" in
  "$required"|"$required".*) ;;
  *) echo "::error title=Wrong Xcode::Selected Xcode reports $version, need $required"; exit 1 ;;
esac
sdk=$(xcrun --sdk iphoneos --show-sdk-version)
case "$sdk" in
  "$required"|"$required".*) ;;
  *) echo "::error title=Wrong iOS SDK::iOS SDK is $sdk, need $required"; exit 1 ;;
esac
echo "Using Xcode $version with iOS SDK $sdk"
