#!/bin/bash
# A fresh, compact-size simulator with no device data or signing identity.
set -euo pipefail
mkdir -p "$RUNNER_TEMP/Small"
if [[ "$1" == build ]]; then
  xcodebuild -version
  runtime=$(xcrun simctl list runtimes --json | python3 -c 'import json,sys
print(max((s for s in json.load(sys.stdin)["runtimes"] if s["isAvailable"] and ".iOS-" in s["identifier"]),key=lambda s: tuple(int(i) for i in s["version"].split(".")))["identifier"])')
  device=$(xcrun simctl create "Meter SE" "com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation" "$runtime" ||
           xcrun simctl create "Meter 16e" "com.apple.CoreSimulator.SimDeviceType.iPhone-16e" "$runtime")
  xcrun simctl list devices | grep "$device"
  echo "$device" > "$RUNNER_TEMP/selected-simulator"
  xcodebuild -quiet -project Multimeter.xcodeproj -scheme Multimeter -configuration Debug \
    -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$RUNNER_TEMP/SmallBuild" ONLY_ACTIVE_ARCH=YES build
  echo "Simulator application built."
  exit
fi
device=$(cat "$RUNNER_TEMP/selected-simulator")
xcrun simctl boot "$device"
xcrun simctl install "$device" "$RUNNER_TEMP/SmallBuild/Build/Products/Debug-iphonesimulator/Multimeter.app"
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
xcrun simctl launch "$device" io.github.wangnanot.multimeter -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN -leftDemo NO -demoCount 4
for variant in light dark large; do
  if [ "$variant" = large ]; then
    xcrun simctl ui "$device" content_size accessibility-large
    xcrun simctl ui "$device" appearance light
  else
    xcrun simctl ui "$device" appearance "$variant"
  fi
  # Slow hosts can still be displaying the launch screen after the process starts.
  file="$RUNNER_TEMP/Small/compact-$variant.png"
  for attempt in {1..12}; do
    sleep 6
    xcrun simctl io "$device" screenshot "$file"
    if [[ $(stat -f%z "$file") -gt 50000 ]]; then break; fi
  done
  [[ $(stat -f%z "$file") -gt 50000 ]] || exit 1
done
