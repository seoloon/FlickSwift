#!/bin/sh
# Builds the FlickSwift scheme for iOS, tvOS and macOS, unsigned. Stops at the first failure.
# DERIVED_DATA / SPM_DIR, when set, redirect DerivedData and the cloned packages
# (e.g. into a scratch folder when the system disk is short on space).
# CONFIGURATION (default Debug) is the build configuration; use Release to catch
# errors only whole-module optimisation reveals.
set -e
cd "$(dirname "$0")/.."
for dest in "generic/platform=iOS Simulator" "generic/platform=tvOS Simulator" "platform=macOS"; do
  echo "==> $dest"
  set -- build -project FlickSwift.xcodeproj -scheme FlickSwift -configuration "${CONFIGURATION:-Debug}" -destination "$dest"
  if [ -n "$DERIVED_DATA" ]; then set -- "$@" -derivedDataPath "$DERIVED_DATA"; fi
  if [ -n "$SPM_DIR" ]; then set -- "$@" -clonedSourcePackagesDirPath "$SPM_DIR"; fi
  xcodebuild "$@" CODE_SIGNING_ALLOWED=NO
done
