#!/bin/sh
# Builds the FlickSwift scheme for iOS, tvOS and macOS, unsigned. Stops at the first failure.
set -e
cd "$(dirname "$0")/.."
for dest in "generic/platform=iOS Simulator" "generic/platform=tvOS Simulator" "platform=macOS"; do
  echo "==> $dest"
  xcodebuild build -project FlickSwift.xcodeproj -scheme FlickSwift \
    -destination "$dest" CODE_SIGNING_ALLOWED=NO
done
