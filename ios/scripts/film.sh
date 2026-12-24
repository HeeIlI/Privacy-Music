#!/usr/bin/env bash
# One short recording: film.sh testName. The test is stopped after 4 minutes so that the video is always closed.
set -uo pipefail
NAME="$1"
UDID=$(grep -Eo '[A-F0-9-]{36}' build/logs/simulator.txt | head -1)
mkdir -p build/film
for attempt in 1 2; do
  xcrun simctl bootstatus "$UDID" -b >/dev/null 2>&1 || true
  xcrun simctl io "$UDID" recordVideo --codec h264 --force "build/film/$NAME.mp4" &
  RECORDER=$!
  xcodebuild test-without-building -project PrivacyMusic.xcodeproj -scheme PrivacyMusic \
    -destination "id=$UDID" -derivedDataPath build/DerivedData-test \
    "-only-testing:PrivacyMusicUITests/AnimationFilmTests/$NAME" -parallel-testing-enabled NO \
    CODE_SIGNING_ALLOWED=NO > "build/logs/film-$NAME.log" 2>&1 &
  TEST=$!
  for _ in $(seq 240); do kill -0 "$TEST" 2>/dev/null || break; sleep 1; done
  kill "$TEST" 2>/dev/null && echo "$NAME: stopped after 240 s"
  wait "$TEST"
  kill -INT "$RECORDER"
  for _ in $(seq 20); do kill -0 "$RECORDER" 2>/dev/null || break; sleep 1; done
  kill -9 "$RECORDER" 2>/dev/null
  grep -E "Test Case .*(passed|failed)|error: -\[" "build/logs/film-$NAME.log" | tail -5
  grep -q "TEST EXECUTE SUCCEEDED" "build/logs/film-$NAME.log" && exit 0
  xcrun simctl shutdown "$UDID" || true
  xcrun simctl boot "$UDID" || true
done
