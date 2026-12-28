#!/bin/zsh
# Builds the test copy for a real Apple TV, and says which address of this Mac it may talk to.
#
# It's an app of its own, "Aurral Test", with its own settings and sign-in, so
# the app somebody uses isn't touched. It refuses every server but this Mac.
set -u
cd ${0:A:h}/..
HOST=$(ipconfig getifaddr $(route -n get default | awk '/interface:/ {print $2}'))
[ -n "$HOST" ] || { echo "This Mac has no address on the home network" >&2; exit 1; }
mkdir -p build/tv
APP_ID=$(cat Config.xcconfig Local.xcconfig 2>/dev/null | sed -n 's/^APP_IDENTIFIER = //p' | tail -1)
xcodegen generate > /dev/null || exit 1
xcodebuild build-for-testing -project AurralTV.xcodeproj -scheme Robot -destination 'generic/platform=tvOS' -derivedDataPath build/tv -allowProvisioningUpdates \
  APP_IDENTIFIER=$APP_ID.test APP_DISPLAY_NAME="Aurral Test" APP_LINK_SCHEME=aurral-tv-test ROBOT_HOST=$HOST > build/tv/build.log 2>&1 \
  || { grep -E "error:" build/tv/build.log | sort -u >&2; exit 1; }
echo $HOST
