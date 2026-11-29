#!/bin/zsh
# Sends a new build of Flick to TestFlight: iOS, tvOS and macOS, in one go.
#   scripts/release.sh 7          -> version unchanged (e.g. 0.1.0), build 7
#   scripts/release.sh 7 0.1.1    -> version 0.1.1, build 7
# On the Mac only. It needs (all already set up on this Mac, never in git):
#   - AppleDev/upload.env : API_KEY_ID=<key id> and API_KEY_FILE=AppleDev/<key>.p8
#   - the "Apple Distribution" certificate in the keychain, the three App Store profiles installed
# Steps: checks -> sets the numbers and commits -> archives -> exports -> asks -> uploads -> tags and pushes.
# Never 1.0 without the author's decision (HANDOFF).
set -e
cd "$(dirname "$0")/.."
say() { print -P "%B==> $*%b"; }
fail() { print -P "%F{red}%BSTOP: $*%b%f" >&2; exit 1; }

build=$1; version=$2
[[ "$build" == <-> ]] || fail "usage: scripts/release.sh <build number> [version], e.g. scripts/release.sh 7"
[ -f AppleDev/upload.env ] || fail "AppleDev/upload.env is missing (API_KEY_ID=..., API_KEY_FILE=...)"
API_KEY_ID=$(sed -n 's/^API_KEY_ID=//p' AppleDev/upload.env)
API_KEY_FILE=$(sed -n 's/^API_KEY_FILE=//p' AppleDev/upload.env)
[ -n "$API_KEY_ID" ] && [ -f "$API_KEY_FILE" ] || fail "AppleDev/upload.env: key id or .p8 file not found"
[ "$(git branch --show-current)" = main ] || fail "switch to main first (git switch main)"
git diff --quiet && git diff --cached --quiet || fail "uncommitted changes: commit or stash them first"
free=$(df -g / | awk 'NR==2 {print $4}')
[ "$free" -ge 8 ] || fail "only ${free} GB free on the disk, 8 needed (see docs/GUIDE.md, 'Faire de la place')"

settings=$(xcodebuild -project FlickSwift.xcodeproj -scheme FlickSwift -showBuildSettings -destination 'generic/platform=iOS' 2>/dev/null)
old_build=$(print -r -- "$settings" | awk '$1 == "CURRENT_PROJECT_VERSION" {print $3; exit}')
old_version=$(print -r -- "$settings" | awk '$1 == "MARKETING_VERSION" {print $3; exit}')
version=${version:-$old_version}
[ "$build" -gt "$old_build" ] || fail "the build number must be greater than the last one ($old_build)"
[[ "$version" == 1.* || "$version" == [2-9]* ]] && fail "version $version: no 1.0 without the author's decision"
say "Flick $old_version ($old_build) -> $version ($build)"

# Only the app's numbers (the UI test target has its own, left alone).
sed -i '' "s/CURRENT_PROJECT_VERSION = $old_build;/CURRENT_PROJECT_VERSION = $build;/g" FlickSwift.xcodeproj/project.pbxproj
[ "$version" = "$old_version" ] || sed -i '' "s/MARKETING_VERSION = $old_version;/MARKETING_VERSION = $version;/g" FlickSwift.xcodeproj/project.pbxproj
git commit -qam "build: $version ($build)"
say "committed: $(git log --oneline -1)"

# The same build folder as scripts/run.sh: one set of caches on a small disk.
dd="$HOME/Library/Developer/Xcode/DerivedData/FlickSwift-run"
out="$HOME/Library/Developer/Xcode/Archives/Flick-$version-$build"
mkdir -p "$out"
for os in ios tvos macos; do
  case $os in ios) plat=iOS ;; tvos) plat=tvOS ;; macos) plat=macOS ;; esac
  say "archive $os (a few minutes)"
  xcodebuild archive -project FlickSwift.xcodeproj -scheme FlickSwift -configuration Release \
    -destination "generic/platform=$plat" -archivePath "$out/Flick-$os.xcarchive" -derivedDataPath "$dd" \
    > "$out/archive-$os.log" 2>&1 || { grep -E "error:" "$out/archive-$os.log" | sort -u | head; fail "archive $os failed: $out/archive-$os.log"; }
  say "export $os"
  xcodebuild -exportArchive -archivePath "$out/Flick-$os.xcarchive" -exportPath "$out/$os" \
    -exportOptionsPlist "scripts/ExportOptions-$os.plist" > "$out/export-$os.log" 2>&1 \
    || { grep -iE "error" "$out/export-$os.log" | head; fail "export $os failed: $out/export-$os.log"; }
done

print -n "Send Flick $version ($build) to TestFlight now? [y/N] "
read -r answer
[[ "$answer" == [yYoO]* ]] || fail "not sent. The commit 'build: $version ($build)' is local: git reset --hard HEAD~1 to undo it"

issuer=$(uuidgen)   # ignored for an individual key, but altool wants one
for os in ios tvos macos; do
  case $os in ios) t=ios; f="$out/ios/Flick.ipa" ;; tvos) t=appletvos; f="$out/tvos/Flick.ipa" ;; macos) t=macos; f="$out/macos/Flick.pkg" ;; esac
  say "upload $os"
  xcrun altool --upload-app -f "$f" -t $t --api-key "$API_KEY_ID" --api-key-subject user --api-issuer "$issuer" \
    --p8-file-path "$API_KEY_FILE" > "$out/upload-$os.log" 2>&1 \
    || { tail -20 "$out/upload-$os.log"; fail "upload $os failed: $out/upload-$os.log"; }
  grep -q "UPLOAD SUCCEEDED" "$out/upload-$os.log" || { tail -20 "$out/upload-$os.log"; fail "upload $os: no success line"; }
done

tag="v$version-b$build"
git tag -a "$tag" -m "TestFlight $version ($build)"
git push -q origin main
git push -q origin "$tag"
say "done: $version ($build) sent, tag $tag pushed. Apple emails when the builds are ready (10-30 min)."
say "archives and logs: $out (delete the older ones to free space)"
