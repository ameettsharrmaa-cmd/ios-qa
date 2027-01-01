#!/bin/bash
# Full iOS QA: generate project, boot newest iPhone Pro sim, build-for-testing, run all tests,
# export screenshots to qa-screenshots/. Optional: ONLY=<test identifier> to filter.
set -uo pipefail
xcodebuild -version
# The ready-made XcodeGen from its own releases: Homebrew now compiles it from source on these Macs (about an hour).
if ! command -v xcodegen >/dev/null; then
  XG="${RUNNER_TEMP:-/tmp}/xcodegen"; mkdir -p "$XG"
  if curl -fsSL -o "$XG/xcodegen.zip" https://github.com/yonaskolb/XcodeGen/releases/latest/download/xcodegen.zip && unzip -qo "$XG/xcodegen.zip" -d "$XG" && [ -x "$XG/xcodegen/bin/xcodegen" ]; then
    export PATH="$XG/xcodegen/bin:$PATH"
  else brew install xcodegen; fi
fi
xcodegen generate || exit 1
PROJ=$(ls -d *.xcodeproj | head -n1); SCHEME=${PROJ%.xcodeproj}
# No video of the screen tests: on these Macs making it takes most of the processor, and the app then stands still
# for up to two minutes. Pictures are kept instead.
case "$SCHEME" in PDFEditor)
  sed -i '' 's/<TestAction/<TestAction preferredScreenCaptureFormat = "screenshots"/' "$PROJ/xcshareddata/xcschemes/$SCHEME.xcscheme" && grep -c 'preferredScreenCaptureFormat' "$PROJ/xcshareddata/xcschemes/$SCHEME.xcscheme";; esac
# Store screenshots: a file .qa-sim in the branch names the simulator to use, e.g. "Pro Max".
export SIMNAME="$(cat .qa-sim 2>/dev/null || true)"
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json,sys,re,os
want=os.environ.get("SIMNAME","").strip()
d=json.load(sys.stdin)["devices"]
ios=sorted([(k,v) for k,v in d.items() if "iOS" in k], key=lambda kv:[int(x) for x in re.findall(r"\d+", kv[0].split("iOS-")[-1])])
if want:
  for k,v in reversed(ios):
    for dev in v:
      if dev["name"].startswith("iPhone") and want in dev["name"] and dev.get("isAvailable",True): print(dev["udid"]); sys.exit()
for pro in (True,False):
  for k,v in reversed(ios):
    for dev in v:
      if dev["name"].startswith("iPhone") and dev.get("isAvailable",True) and (not pro or "Pro" in dev["name"]): print(dev["udid"]); sys.exit()
')
echo "Simulator: $UDID"; [ -n "$UDID" ] || { xcrun simctl list devices available; exit 1; }
# On these Macs the first start of the simulator sometimes never ends (75 minutes lost): give it 8 minutes, then
# restart the simulator service and start it again, three times at most.
started() {
  xcrun simctl boot "$UDID" || true
  xcrun simctl bootstatus "$UDID" -b & local pid=$! t=0
  while kill -0 $pid 2>/dev/null; do sleep 5; t=$((t + 5)); [ $t -ge 480 ] && { kill -9 $pid 2>/dev/null; wait $pid 2>/dev/null; return 1; }; done
  wait $pid
}
for try in 1 2 3; do
  started && break
  echo "Simulator did not start (try $try), restarting it"; xcrun simctl shutdown "$UDID" & sleep 20
  sudo killall -9 com.apple.CoreSimulator.CoreSimulatorService || true; sleep 5
done
xcrun simctl list devices | grep "$UDID" || true
# The keyboard's own introduction ("Speed up your typing...") covers the keys the first time.
xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true || true
# A tidy status bar for store screenshots.
if [ -n "$SIMNAME" ]; then xcrun simctl status_bar "$UDID" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true; fi
# Seed the photo library for apps that ship media generators (ClearSpace).
if [ -f tools/make-sample-photos.swift ]; then swift tools/make-sample-photos.swift sample-photos && xcrun simctl addmedia "$UDID" sample-photos/*.jpg; fi
if [ -f tools/make-large-video.swift ]; then swift tools/make-large-video.swift large-video.mp4 && xcrun simctl addmedia "$UDID" large-video.mp4; fi
build() {
  xcodebuild build-for-testing -project "$PROJ" -scheme "$SCHEME" -destination "id=$UDID" -derivedDataPath DerivedData \
    CODE_SIGNING_ALLOWED=NO > build.log 2>&1
}
build; BC=$?
# The simulator service sometimes loses its devices right after the first start: restart it and try once more.
if [ $BC -ne 0 ] && grep -q "Unable to find a device" build.log; then
  echo "Simulator lost, restarting it"; sudo killall -9 com.apple.CoreSimulator.CoreSimulatorService || true; sleep 5
  xcrun simctl boot "$UDID" || true; xcrun simctl bootstatus "$UDID" -b; build; BC=$?
fi
[ $BC -eq 0 ] || { echo "BUILD FAILED"; grep -E "error:" build.log | sort -u | head -n 80; tail -n 40 build.log; exit 1; }
echo "BUILD OK"
# ONLY can name several tests, with commas between them.
FILTER=(); IFS=, read -r -a NAMES <<< "${ONLY:-}"
for n in ${NAMES[@]+"${NAMES[@]}"}; do [ -n "$n" ] && FILTER+=(-only-testing:"$n"); done
# Runs the tests. On these Macs the tests sometimes never start (an hour of silence, then the job is cut off):
# if no test suite has started after 8 minutes, stop, and the caller starts the simulator again and tries once more.
run_tests() {
  xcodebuild test-without-building -project "$PROJ" -scheme "$SCHEME" -destination "id=$UDID" -derivedDataPath DerivedData \
    -resultBundlePath TestResults.xcresult -test-timeouts-enabled YES -default-test-execution-time-allowance 900 ${1+"$@"} CODE_SIGNING_ALLOWED=NO > test.log 2>&1 &
  local pid=$! t=0
  while kill -0 $pid 2>/dev/null; do
    sleep 15; t=$((t + 15))
    if [ $t -ge 480 ] && ! grep -aq "Test Suite" test.log; then
      kill -9 $pid 2>/dev/null; pkill -9 -f "xcodebuild test-without-building" 2>/dev/null; wait $pid 2>/dev/null; return 97
    fi
  done
  wait $pid
}
# Apps that have frozen in the screen tests write their own stack (launch argument -hangLog, /tmp/<app>-hang.txt).
# Here only: what the test Mac was busy with at that moment. Never `sample`: it holds the app still.
case "$SCHEME" in PDFEditor)
  ( seen=0; while sleep 5; do n=$(grep -ac "^HANG" /tmp/pdfeditor-hang.txt 2>/dev/null); [ "${n:-0}" -gt "$seen" ] || continue
      seen=$n; { echo "MAC $(date -u +%H:%M:%S) $(uptime)"; ps -Aro %cpu,%mem,comm | head -n 12; vm_stat | grep -E "free|Pageins|Pageouts|Swap|File-backed"; iostat -d -w 1 -c 2 | tail -n 3; } >> /tmp/mac-load.txt
    done ) &
  SAMPLER=$!;; esac
# The disk of these Macs can stand still for one or two minutes. An app that reads an icon or a font of iOS in that
# time freezes (recorded 29 Dec 2026: main thread 100 of 100 looks waiting for the disk, no processor time). So the
# files of iOS that the screens read are brought into memory first, 5 minutes at most.
case "$SCHEME" in PDFEditor)
  ROOT=$(ls -d /Library/Developer/CoreSimulator/Volumes/iOS_*/Library/Developer/CoreSimulator/Profiles/Runtimes/*.simruntime/Contents/Resources/RuntimeRoot 2>/dev/null | tail -n 1)
  echo "Reading ahead: $ROOT $(date -u +%H:%M:%S)"
  if [ -n "$ROOT" ]; then
    ( find "$ROOT/System/Library/CoreServices/CoreGlyphs.bundle" "$ROOT/System/Library/CoreServices/CoreGlyphsPrivate.bundle" \
        "$ROOT/System/Library/PrivateFrameworks/UIKitCore.framework" "$ROOT/System/Library/Frameworks/SwiftUI.framework" \
        "$ROOT/System/Library/Frameworks/SwiftUICore.framework" "$ROOT/System/Library/Frameworks/PDFKit.framework" \
        "$ROOT/System/Library/Fonts/Core" "$ROOT/System/Library/Fonts/CoreUI" "$ROOT/usr/share/hyphenation" "$ROOT/System/Library/LinguisticData" \
        "$ROOT/System/Library/PrivateFrameworks/CoreUI.framework" -type f -size -300M -print0 2>/dev/null | xargs -0 cat 2>/dev/null | wc -c ) & AHEAD=$!
    for i in $(seq 1 60); do kill -0 $AHEAD 2>/dev/null || break; sleep 5; done; kill $AHEAD 2>/dev/null
  fi
  echo "Read ahead done $(date -u +%H:%M:%S)";; esac
# The simulator keeps the Mac busy for some minutes after its first start: wait until that is over, 6 minutes at most.
case "$SCHEME" in PDFEditor)
  for i in $(seq 1 24); do l=$(sysctl -n vm.loadavg | tr -d '{}' | cut -d. -f1 | tr -d ' '); echo "Load $l"; [ "${l:-0}" -lt 25 ] && break; sleep 15; done;; esac
# A file .qa-video in the branch: film the simulator while the tests run.
if [ -f .qa-video ]; then
  xcrun simctl io "$UDID" recordVideo --codec h264 --force flow-raw.mp4 > film.log 2>&1 & FILM=$!
  for i in $(seq 1 300); do grep -q "Recording started" film.log && break; sleep 0.1; done; echo "FILM|$(python3 -c "import time;print(time.time())")"
fi
run_tests ${FILTER[@]+"${FILTER[@]}"}; RC=$?
if [ $RC -eq 97 ]; then
  echo "Tests did not start in 8 minutes: starting the simulator again and trying once more"
  xcrun simctl shutdown "$UDID" || true; sudo killall -9 com.apple.CoreSimulator.CoreSimulatorService || true; sleep 5
  xcrun simctl boot "$UDID" || true; xcrun simctl bootstatus "$UDID" -b
  mv test.log test-stuck.log; rm -rf TestResults.xcresult
  run_tests ${FILTER[@]+"${FILTER[@]}"}; RC=$?
fi
# A slow machine can miss the start of the screen tests. If that is the only problem, run just those again.
if [ $RC -ne 0 ] && grep -q "failed to initialize for UI testing" test.log && ! grep -qE "Test Case .* failed" test.log; then
  echo "Screen tests did not start, trying them once more"
  mv test.log test-first.log; mv TestResults.xcresult FirstResults.xcresult
  UI=(-only-testing:"${SCHEME}UITests"); [ -n "${ONLY:-}" ] && UI=("${FILTER[@]}")
  xcodebuild test-without-building -project "$PROJ" -scheme "$SCHEME" -destination "id=$UDID" -derivedDataPath DerivedData \
    -resultBundlePath TestResults.xcresult -test-timeouts-enabled YES -default-test-execution-time-allowance 900 "${UI[@]}" CODE_SIGNING_ALLOWED=NO > test.log 2>&1; RC=$?
  cat test-first.log >> test.log
  mkdir -p qa-screenshots/first; xcrun xcresulttool export attachments --path FirstResults.xcresult --output-path qa-screenshots/first || true
fi
if [ -n "${FILM:-}" ]; then
  kill -INT $FILM; wait $FILM; ls -l flow-raw.mp4; mkdir -p qa-screenshots
  avconvert -s flow-raw.mp4 -o qa-screenshots/flow.mp4 -p PresetHEVC1920x1080 --replace || avconvert -s flow-raw.mp4 -o qa-screenshots/flow.mp4 -p Preset1280x720 --replace
  ls -l qa-screenshots/flow.mp4
fi
[ -n "${SAMPLER:-}" ] && kill $SAMPLER 2>/dev/null
for f in /tmp/pdfeditor-hang.txt /tmp/mac-load.txt; do [ -f "$f" ] && { echo "=== $f"; head -c 60000 "$f"; mkdir -p qa-screenshots; cat "$f" >> qa-screenshots/hang.log; }; done
grep -E "error:|Test Case .* failed|Executed [0-9]+ tests" test.log | sort -u | head -n 80
grep -a "^CRAWL|" test.log | cut -c1-300 | head -n 1500 || true
mkdir -p qa-screenshots; xcrun xcresulttool export attachments --path TestResults.xcresult --output-path qa-screenshots || true
exit $RC
