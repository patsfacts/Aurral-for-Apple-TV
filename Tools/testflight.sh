#!/bin/zsh
# Makes a build for TestFlight. It uploads nothing: Xcode opens on it, and
# Distribute App there does that.
#
# The build number is how many commits there are, so each one is higher than the
# last and says which code it was made from.
set -eu
cd ${0:A:h}/..
[ -d "${DEVELOPER_DIR:-$(xcode-select -p)}/Platforms/AppleTVOS.platform" ] || export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
# In full, as Git matches a * against whole paths, and Packages/*/Sources finds nothing.
[ -z "$(git status --porcelain -- App Shared TopShelf Packages/{AurralKit,PlaybackKit}/{Sources,Package.swift} project.yml Config.xcconfig)" ] || [ "${1:-}" = --anyway ] \
  || { echo "The app has changes that aren't committed, so its build number would be misleading. Commit them, or use --anyway for a trial."; exit 1; }
BUILD=$(git rev-list --count HEAD)
OUT=build/testflight; mkdir -p $OUT
xcodegen generate > /dev/null
echo "Archiving build ${BUILD}…"
xcodebuild archive -project AurralTV.xcodeproj -scheme AurralTV -configuration Release -destination 'generic/platform=tvOS' -derivedDataPath $OUT/work \
  -archivePath $OUT/AurralTV-$BUILD.xcarchive -allowProvisioningUpdates CURRENT_PROJECT_VERSION=$BUILD ROBOT_HOST= > $OUT/build.log 2>&1 \
  || { grep -E "error:" $OUT/build.log | sort -u; exit 1; }
echo "$OUT/AurralTV-$BUILD.xcarchive"
[ "${1:-}" = --anyway ] || open $OUT/AurralTV-$BUILD.xcarchive
