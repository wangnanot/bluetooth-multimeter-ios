#!/bin/bash
set -euo pipefail
mkdir -p "$RUNNER_TEMP/Images"
if [[ "$1" == build ]]; then
  xcrun simctl list devices available --json > "$RUNNER_TEMP/devices.json"
  phone=$(python3 - "$RUNNER_TEMP/devices.json" <<'PY'
import json,sys
devices=json.load(open(sys.argv[1]))['devices']
for runtime,phones in reversed(sorted(devices.items())):
    if '.iOS-' not in runtime: continue
    for name in ('iPhone 17 Pro','iPhone 17','iPhone 16 Pro','iPhone 16e','iPhone 16'):
        result=next((d for d in phones if d['name']==name and d['isAvailable']),None)
        if result:
            print(result['udid'])
            print(runtime,name,file=sys.stderr)
            sys.exit()
sys.exit('No matching iPhone runtime')
PY
  )
  echo "$phone" > "$RUNNER_TEMP/selected-simulator"
else
  phone=$(cat "$RUNNER_TEMP/selected-simulator")
fi
args=(-project Multimeter.xcodeproj -scheme Multimeter -configuration Debug -destination "platform=iOS Simulator,id=$phone" -derivedDataPath "$RUNNER_TEMP/Derived" -parallel-testing-enabled NO)
if [[ "$1" == build ]]; then
  xcodebuild -quiet "${args[@]}" ONLY_ACTIVE_ARCH=YES build-for-testing
  exit
fi
if [[ "$1" == launch ]]; then
  mkdir -p "$RUNNER_TEMP/Launch"
  xcrun simctl boot "$phone"
  xcrun simctl install "$phone" "$RUNNER_TEMP/Derived/Build/Products/Debug-iphonesimulator/Multimeter.app"
  xcrun simctl status_bar "$phone" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
  xcrun simctl launch "$phone" io.github.wangnanot.multimeter -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN -leftDemo NO -demoCount 4
  sleep 12
  xcrun simctl io "$phone" screenshot "$RUNNER_TEMP/Launch/Meter.png"
  xcrun simctl ui "$phone" appearance dark
  sleep 3
  xcrun simctl io "$phone" screenshot "$RUNNER_TEMP/Launch/Dark.png"
  xcrun simctl ui "$phone" appearance light
  xcrun simctl terminate "$phone" io.github.wangnanot.multimeter
  exit
fi
suite=UITests
flag=-skip-testing
if [[ "$1" == multi ]]; then
  suite=Multi
  flag=-only-testing
fi
out="$RUNNER_TEMP/$suite.xcresult"
code=0
xcodebuild -quiet "${args[@]}" -resultBundlePath "$out" \
  "$flag:MeterUITests/MeterUITests/testFourMeters" \
  "$flag:MeterUITests/MeterUITests/testGroupRecording" \
  "$flag:MeterUITests/MeterUITests/testMonitorDark" test-without-building || code=$?
find "$HOME/Library/Developer/CoreSimulator/Devices/$phone/data/Containers/Data/Application" -name 'Native-*.png' -exec cp {} "$RUNNER_TEMP/Images/" \; || true
if [ -d "$out" ]; then
  xcrun xcresulttool get test-results summary --path "$out" > "$RUNNER_TEMP/Images/$suite.json" || true
  expected=Native-01-meter.png
  if [[ "$1" == multi ]]; then expected=Native-19-four.png; fi
  if [[ "$code" != 0 || ! -f "$RUNNER_TEMP/Images/$expected" ]]; then
    xcrun xcresulttool export attachments --path "$out" --output-path "$RUNNER_TEMP/Images/$suite-Attachments" || true
  fi
fi
ls "$RUNNER_TEMP/Images"
exit "$code"
