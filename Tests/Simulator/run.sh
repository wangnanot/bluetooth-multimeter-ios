#!/bin/bash
set -euo pipefail
mkdir -p "$RUNNER_TEMP/Images"
xcrun simctl list devices available --json > "$RUNNER_TEMP/devices.json"
if [[ "$1" == build ]]; then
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
xcrun simctl boot "$phone" || true
echo "$phone" > "$RUNNER_TEMP/selected-simulator"
else
  phone=$(cat "$RUNNER_TEMP/selected-simulator")
fi
args=(-project Multimeter.xcodeproj -scheme Multimeter -configuration Debug -destination "platform=iOS Simulator,id=$phone" -derivedDataPath "$RUNNER_TEMP/Derived" -parallel-testing-enabled NO)
if [[ "$1" == build ]]; then
  xcodebuild -quiet "${args[@]}" build-for-testing
  exit
fi
xcrun simctl bootstatus "$phone" -b > /dev/null
xcrun simctl status_bar "$phone" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
out="$RUNNER_TEMP/UITests.xcresult"
code=0
xcodebuild -quiet "${args[@]}" -resultBundlePath "$out" test-without-building || code=$?
find "$HOME/Library/Developer/CoreSimulator/Devices/$phone/data/Containers/Data/Application" -name 'Native-*.png' -exec cp {} "$RUNNER_TEMP/Images/" \; || true
if [ -d "$out" ]; then
  xcrun xcresulttool get test-results summary --path "$out" > "$RUNNER_TEMP/Images/tests.json" || true
  if ! [ -f "$RUNNER_TEMP/Images/Native-01-meter.png" ]; then
    xcrun xcresulttool export attachments --path "$out" --output-path "$RUNNER_TEMP/Images/Attachments" || true
  fi
fi
ls "$RUNNER_TEMP/Images"
exit "$code"
