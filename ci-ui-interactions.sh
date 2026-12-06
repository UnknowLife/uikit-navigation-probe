#!/usr/bin/env bash
set -euo pipefail

src=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
mkdir -p "$1"
out=$(CDPATH= cd -- "$1" && pwd)
tmp=$(mktemp -d)
record_pid=
created_simulator=
stop_recording() {
    if [[ -n "$record_pid" ]]; then
        kill -INT "$record_pid" 2>/dev/null || :
        wait "$record_pid" || :
        record_pid=
    fi
}
trap 'stop_recording; if [[ -n "$created_simulator" ]]; then xcrun simctl delete "$created_simulator" >/dev/null 2>&1 || :; fi; rm -rf -- "$tmp"' EXIT
limited() { /usr/bin/perl -e 'alarm shift @ARGV; exec @ARGV or die $!' "$@"; }

xcodebuild -version | tee "$out/xcode.log"
grep -Fxq 'Xcode 27.1' "$out/xcode.log"
[[ $(xcrun --sdk iphonesimulator --show-sdk-version) == 27.1 ]]
xcrun simctl list devices available --json > "$out/devices.json"
id=$(python3 - "$out/devices.json" <<'PY'
import json,sys
with open(sys.argv[1]) as f:
    devices=json.load(f)["devices"].get("com.apple.CoreSimulator.SimRuntime.iOS-27-0", [])
found = [d for d in devices if d.get("isAvailable") and d["name"]=="iPhone Air"]
if not found:
    raise SystemExit("iPhone Air on iOS 27.0 unavailable")
print(min(found,key=lambda d:(d["state"]!="Booted",d["udid"]))["udid"])
PY
)
[[ "$id" =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ ]]
if [[ "${PROBE_PLUS_PRESS:-0}" == 1 ]]; then
  device_type=$(python3 - "$out/devices.json" "$id" <<'PYTYPE'
import json,sys
data=json.load(open(sys.argv[1]))["devices"]["com.apple.CoreSimulator.SimRuntime.iOS-27-0"]
print(next(d["deviceTypeIdentifier"] for d in data if d["udid"]==sys.argv[2]))
PYTYPE
)
  [[ "$device_type" == com.apple.CoreSimulator.SimDeviceType.* ]]
  created_simulator=$(limited 40 xcrun simctl create "UIKit Plus Fresh iPhone Air" "$device_type" com.apple.CoreSimulator.SimRuntime.iOS-27-0 2>"$out/create-simulator.log")
  [[ "$created_simulator" =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ ]]
  id="$created_simulator"
fi
limited 300 xcrun simctl bootstatus "$id" -b > "$out/boot.log" 2>&1 || { tail -35 "$out/boot.log"; exit 1; }
if grep -Fq 'Data Migration Failed' "$out/boot.log"; then tail -35 "$out/boot.log"; exit 1; fi
limited 35 xcrun simctl ui "$id" appearance light
limited 25 xcrun simctl status_bar "$id" override --time '9:41' || :
project="$tmp/NavigationProbe.xcodeproj"
python3 "$src/make-ui-test-project.py" "$src" "$project"
xcodebuild -list -project "$project" | tee "$out/project.log"
status=0
args=(-project "$project" -scheme NavigationProbe -derivedDataPath "$tmp/derived"
  -destination "platform=iOS Simulator,id=$id" -parallel-testing-enabled NO
  -maximum-concurrent-test-simulator-destinations 1)
if [[ "${PROBE_PLUS_PRESS:-0}" == 1 ]]; then
  limited 460 xcodebuild build-for-testing "${args[@]}" \
    -only-testing:NavigationProbeUITests/NavigationProbeUITests/testRecordsNativePlusPress \
    2>&1 | tee "$out/build-for-testing.log"
  xcrun simctl io "$id" recordVideo --codec=h264 "$out/plus-press.mp4" > "$out/recording.log" 2>&1 &
  record_pid=$!
  limited 390 xcodebuild test-without-building "${args[@]}" \
    -only-testing:NavigationProbeUITests/NavigationProbeUITests/testRecordsNativePlusPress \
    -resultBundlePath "$out/NavigationProbe.xcresult" 2>&1 | tee "$out/uitest.log" || status=$?
  stop_recording
  if data=$(xcrun simctl get_app_container "$id" org.example.uikit-navigation-probe data) &&
     [[ -s "$data/Documents/press-geometry.log" ]]; then
    cp "$data/Documents/press-geometry.log" "$out/"
  else
    echo "Missing geometry trace" >&2
    status=1
  fi
  if [[ ! -s "$out/plus-press.mp4" ]]; then
    cat "$out/recording.log" >&2
    status=1
  fi
else
  limited 650 xcodebuild test "${args[@]}" \
    -resultBundlePath "$out/NavigationProbe.xcresult" 2>&1 | tee "$out/uitest.log" || status=$?
fi
if [[ -d "$out/NavigationProbe.xcresult" ]]; then
  xcrun xcresulttool get test-results summary --path "$out/NavigationProbe.xcresult" > "$out/test-summary.json" || :
  xcrun xcresulttool export attachments --path "$out/NavigationProbe.xcresult" --output-path "$out/screenshots" || :
fi
exit "$status"
