#!/bin/zsh
# Works the app with the remote, in simulators of its own and against the mock server only.
#
#   Tools/robot.sh                 every page opens, and music plays from each kind
#   Tools/robot.sh all             the same, and every button on every page
#   Tools/robot.sh WalkTests/testAlbum PlayTests ...
#
# Problems are listed at the end, with a picture of each in build/robot.
# ROBOTS=2 uses two simulators at once instead of three.
set -u
cd ${0:A:h}/..
[ -d "${DEVELOPER_DIR:-$(xcode-select -p)}/Platforms/AppleTVSimulator.platform" ] || export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
OUT=$PWD/build/robot; rm -rf $OUT; mkdir -p $OUT
QUICK=(OpenTests/testOpensEveryPage OpenTests/testTheMenuReachesEveryPage PlayTests/testPlaysFromEachPage PlayTests/testWorksThePlayer PlayTests/testSearchesAndOpensAResult SignInTests/testExplainsAWrongPassword PlaylistTests/testEditsAPlaylist)
case ${1:-quick} in
  quick) TESTS=($QUICK);;
  all) TESTS=($QUICK $(grep -o 'func test[A-Za-z]*' Robot/WalkTests.swift | sed 's/func /WalkTests\//'));;
  *) TESTS=($@);;
esac
N=${ROBOTS:-3}; (( N > ${#TESTS} )) && N=${#TESTS}

xcodegen generate > /dev/null || exit 1
xcodebuild build-for-testing -project AurralTV.xcodeproj -scheme Robot -destination 'generic/platform=tvOS Simulator' -derivedDataPath build ARCHS=arm64 > $OUT/build.log 2>&1 \
  || { grep -E "error:" $OUT/build.log | sort -u; exit 1; }
PLAN=$(ls -t build/Build/Products/Robot*.xctestrun | head -1)
RUNTIME=$(xcrun simctl list runtimes | grep -o 'com.apple.*tvOS[^ ]*' | tail -1)

RUNS=(); STARTED=(); trap 'kill $STARTED 2>/dev/null' EXIT INT TERM
for i in {1..$N}; do
  NAME="Aurral Robot $i"
  ID=$(xcrun simctl list devices | grep -F "    $NAME (" | grep -oE '[0-9A-F-]{36}' | head -1)
  [ -n "$ID" ] || ID=$(xcrun simctl create "$NAME" com.apple.CoreSimulator.SimDeviceType.Apple-TV-4K-3rd-generation-1080p $RUNTIME) || exit 1
  PORT=$((3920 + i))
  lsof -nP -iTCP:$PORT -sTCP:LISTEN > /dev/null && { echo "Port $PORT is in use"; exit 1; }
  python3 Tools/mock_server.py $PORT > $OUT/server-$i.log 2>&1 & STARTED+=($!)
  MINE=(); for ((t = i; t <= ${#TESTS}; t += N)); do MINE+=(-only-testing:Robot/${TESTS[$t]}); done
  (
    TEST_RUNNER_PORT=$PORT TEST_RUNNER_OUT=$OUT xcodebuild test-without-building -xctestrun $PLAN -destination "id=$ID" $MINE > $OUT/run-$i.log 2>&1
    xcrun simctl shutdown $ID 2> /dev/null
  ) & RUNS+=($!)
done
wait $RUNS
echo; grep -hoE "^ROBOT .*" $OUT/run-*.log | sort -u
grep -hE "^Test Case .*(passed|failed)" $OUT/run-*.log | sed -E "s/Test Case '-\[Robot\.([A-Za-z]+) ([A-Za-z]+)\]'/\1\/\2/" | sort
[ $(grep -hcE "^Test Case .* (passed|failed)" $OUT/run-*.log | paste -sd+ - | bc) -ge ${#TESTS} ] || echo "Some tests never finished. See build/robot/run-*.log"
! grep -qE "^Test Case .*failed" $OUT/run-*.log
