#!/bin/zsh
# Works the app with the remote, in simulators of its own and against the mock server only.
#
#   Tools/robot.sh                 every page opens, and music plays from each kind
#   Tools/robot.sh all             the same, and every button on every page
#   Tools/robot.sh WalkTests/testAlbum PlayTests ...
#
# Problems are listed at the end, with a picture of each in build/robot or build/robot-tv.
# ROBOTS=2 uses two simulators at once instead of three. FIRST=4 starts with the fourth, for when the others are busy.
# TV="Living Room" uses that real Apple TV instead, with a test copy of the app. See tv_copy.sh.
set -u
cd ${0:A:h}/..
[ -d "${DEVELOPER_DIR:-$(xcode-select -p)}/Platforms/AppleTVSimulator.platform" ] || export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
OUT=$PWD/build/robot${TV:+-tv}; FIRST=${FIRST:-1}
QUICK=(OpenTests/testOpensEveryPage OpenTests/testTheMenuReachesEveryPage OpenTests/testExplainsAnOldServer PlayTests/testPlaysFromEachPage PlayTests/testWorksThePlayer PlayTests/testKeepsAPlayTheServerPutsOff PlayTests/testSearchesAndOpensAResult SignInTests/testExplainsAWrongPassword SignInTests/testSaysWhenAnAddressLeadsElsewhere PlaylistTests/testEditsAPlaylist QueueTests/testChangesUpNext QueueTests/testChangesAnotherDevicesQueue QueueTests/testClearedJustBeforeTheEnd QueueTests/testAddsWhileChoosingTheTimer LibraryTests/testLettersAndFilters LibraryTests/testFindsALetterSlowly QueueTests/testKeepsTheSelection QueueTests/testGoesOnAfterAnOutage QueueTests/testStaysQuietAfterAnOutage QueueTests/testLeavesItToPlayAfterAnOutage QueueTests/testPlaysOnWithoutTheServer PeopleTests/testSwitchesAndComesBack PeopleTests/testOpensAnAlbumForSomebody PeopleTests/testAsksAfterAWhile PeopleTests/testASessionThatEnded PeopleTests/testAddsAndRemoves ScrollTests/testScrollingOutrunsNothing MenuTests/testTheOpenSectionStartsOver MenuTests/testBackLeavesTheApp MenuTests/testHoldingAnAlbum MenuTests/testLeavesNowPlayingForTheAlbumAndArtist PreviewTests/testDownloadsWhatAFlowIsMissing PreviewTests/testSaysWhyAFlowCannotDownload PreviewTests/testSkipsPreviews PreviewTests/testMarksPreviewsEverywhere PreviewTests/testLeadsFromALibraryArtistToTheirCatalog PreviewTests/testShowsAnArtistWithNothingDownloaded TasteTests/testExcludesATrack TasteTests/testExcludesAPlaylistAndSaysWhatPlaysFromIt TasteTests/testASyncedCopyIsTheSamePlaylist TasteTests/testWhenTheServerCannot)
case ${1:-quick} in
  quick) TESTS=($QUICK);;
  all) TESTS=($QUICK $(grep -o 'func test[A-Za-z]*' Robot/WalkTests.swift | sed 's/func /WalkTests\//'));;
  *) TESTS=($@);;
esac
# It sends the app to localhost, which on a real Apple TV is the TV itself.
[ -n "${TV:-}" ] && TESTS=(${TESTS:#SignInTests/testSaysWhenAnAddressLeadsElsewhere})
N=${ROBOTS:-3}; (( N > ${#TESTS} )) && N=${#TESTS}
# Before anything is deleted or built, as another run may be using it.
[ -n "${TV:-}" ] && PORTS=(3920) || PORTS=({$((3920 + FIRST))..$((3919 + FIRST + N))})
for PORT in $PORTS; do lsof -nP -iTCP:$PORT -sTCP:LISTEN > /dev/null && { echo "Port $PORT is in use. Is the robot already running?"; exit 1; }; done
rm -rf $OUT; mkdir -p $OUT

report() {
  echo; grep -hoE "^ROBOT .*" $OUT/run-*.log | sort -u
  grep -hE "^Test Case .*(passed|failed)" $OUT/run-*.log | sed -E "s/Test Case '-\[Robot\.([A-Za-z]+) ([A-Za-z]+)\]'/\1\/\2/" | sort
  [ $(grep -hcE "^Test Case .* (passed|failed)" $OUT/run-*.log | paste -sd+ - | bc) -ge ${#TESTS} ] || { echo "Some tests never finished. See ${OUT:t}/run-*.log"; return 1; }
  ! grep -qE "^Test Case .*failed" $OUT/run-*.log
}

if [ -n "${TV:-}" ]; then
  HOST=$(Tools/tv_copy.sh) || exit 1
  PORT=3920
  HOST=$HOST python3 Tools/mock_server.py $PORT > $OUT/server-1.log 2>&1 & SERVER=$!
  trap 'kill $SERVER 2>/dev/null' EXIT INT TERM
  xcrun devicectl device info displays --device "$TV" 2>/dev/null | grep -q "backlight is on" || export TEST_RUNNER_ASLEEP=1
  TEST_RUNNER_HOST=$HOST TEST_RUNNER_PORT=$PORT caffeinate -is xcodebuild test-without-building -xctestrun $(ls -t build/tv/Build/Products/Robot*.xctestrun | head -1) \
    -destination "platform=tvOS,name=$TV" -resultBundlePath $OUT/result.xcresult -only-testing:Robot/${^TESTS} > $OUT/run-1.log 2>&1
  xcrun xcresulttool export attachments --path $OUT/result.xcresult --output-path $OUT/pictures > /dev/null 2>&1
  report; exit
fi

xcodegen generate > /dev/null || exit 1
xcodebuild build-for-testing -project AurralTV.xcodeproj -scheme Robot -destination 'generic/platform=tvOS Simulator' -derivedDataPath build ARCHS=arm64 > $OUT/build.log 2>&1 \
  || { grep -E "error:" $OUT/build.log | sort -u; exit 1; }
PLAN=$(ls -t build/Build/Products/Robot*.xctestrun | head -1)
RUNTIME=$(xcrun simctl list runtimes | grep -o 'com.apple.*tvOS[^ ]*' | tail -1)

RUNS=(); STARTED=(); trap 'kill $STARTED 2>/dev/null' EXIT INT TERM
for i in {1..$N}; do
  NAME="Aurral Robot $((FIRST + i - 1))"
  ID=$(xcrun simctl list devices | grep -F "    $NAME (" | grep -oE '[0-9A-F-]{36}' | head -1)
  [ -n "$ID" ] || ID=$(xcrun simctl create "$NAME" com.apple.CoreSimulator.SimDeviceType.Apple-TV-4K-3rd-generation-1080p $RUNTIME) || exit 1
  PORT=$((3919 + FIRST + i))
  python3 Tools/mock_server.py $PORT > $OUT/server-$i.log 2>&1 & STARTED+=($!)
  MINE=(); for ((t = i; t <= ${#TESTS}; t += N)); do MINE+=(-only-testing:Robot/${TESTS[$t]}); done
  (
    TEST_RUNNER_PORT=$PORT TEST_RUNNER_OUT=$OUT xcodebuild test-without-building -xctestrun $PLAN -destination "id=$ID" $MINE > $OUT/run-$i.log 2>&1
    xcrun simctl shutdown $ID 2> /dev/null
  ) & RUNS+=($!)
done
wait $RUNS
report
