#!/bin/sh
# Builds Flick unsigned (Debug) and launches it, without an Apple account:
#   scripts/run.sh mac      the Mac app (runs outside the App Sandbox, unsigned)
#   scripts/run.sh iphone   the "iPhone 17" simulator
#   scripts/run.sh ipad     the "iPad Pro 13-inch (M5)" simulator
#   scripts/run.sh tv       the "Apple TV 4K (3rd generation)" simulator
# Xcode's Run button signs with the team set in the project (Automatic
# signing), so it fails on a Mac with no signing certificate; this script
# does not sign (CODE_SIGNING_ALLOWED=NO; the linker's ad hoc stamp is enough
# for the Mac and the simulators). Real iPhones and Apple TVs need a signed
# build from Xcode.
# DERIVED_DATA / SPM_DIR, when set, redirect the build and package caches.
set -e
cd "$(dirname "$0")/.."

target=${1:-mac}
case "$target" in
  mac) dest="platform=macOS"; products=Debug ;;
  iphone) dest="generic/platform=iOS Simulator"; products=Debug-iphonesimulator; sim="iPhone 17" ;;
  ipad) dest="generic/platform=iOS Simulator"; products=Debug-iphonesimulator; sim="iPad Pro 13-inch (M5)" ;;
  tv) dest="generic/platform=tvOS Simulator"; products=Debug-appletvsimulator; sim="Apple TV 4K (3rd generation)" ;;
  *) echo "usage: scripts/run.sh [mac|iphone|ipad|tv]" >&2; exit 64 ;;
esac

dd=${DERIVED_DATA:-"$HOME/Library/Developer/Xcode/DerivedData/FlickSwift-run"}
set -- build -project FlickSwift.xcodeproj -scheme FlickSwift -configuration Debug -destination "$dest" -derivedDataPath "$dd"
if [ -n "$SPM_DIR" ]; then set -- "$@" -clonedSourcePackagesDirPath "$SPM_DIR"; fi
echo "==> building for $target (log: $dd/run-$target.log)"
mkdir -p "$dd"
if ! xcodebuild "$@" CODE_SIGNING_ALLOWED=NO > "$dd/run-$target.log" 2>&1; then
  grep -E "error:" "$dd/run-$target.log" | sort -u | head -20
  echo "build failed: see $dd/run-$target.log" >&2
  exit 1
fi

app="$dd/Build/Products/$products/Flick.app"
if [ "$target" = mac ]; then
  echo "==> launching $app"
  open "$app"
  exit 0
fi

echo "==> launching on the \"$sim\" simulator"
xcrun simctl boot "$sim" 2>/dev/null || true
# The simulator window: Simulator.app up to Xcode 26, DeviceHub.app in Xcode 27.
apps="$(xcode-select -p)/../Applications"
open -a Simulator 2>/dev/null || open "$apps/DeviceHub.app" 2>/dev/null ||
  echo "(no simulator window app found: the app still runs in the booted simulator)"
xcrun simctl install "$sim" "$app"
xcrun simctl launch "$sim" com.seoloon.flick
