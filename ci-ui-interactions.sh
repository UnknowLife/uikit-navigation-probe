#!/usr/bin/env bash
set -euo pipefail

src=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
mkdir -p "$1"
out=$(CDPATH= cd -- "$1" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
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
limited 300 xcrun simctl bootstatus "$id" -b > "$out/boot.log" 2>&1 || { tail -35 "$out/boot.log"; exit 1; }
if grep -Fq 'Data Migration Failed' "$out/boot.log"; then tail -35 "$out/boot.log"; exit 1; fi
limited 35 xcrun simctl ui "$id" appearance light
limited 25 xcrun simctl status_bar "$id" override --time '9:41' || :
project="$tmp/NavigationProbe.xcodeproj"
python3 "$src/make-ui-test-project.py" "$src" "$project"
xcodebuild -list -project "$project" | tee "$out/project.log"
status=0
limited 650 xcodebuild test -project "$project" -scheme NavigationProbe \
  -derivedDataPath "$tmp/derived" -destination "platform=iOS Simulator,id=$id" \
  -parallel-testing-enabled NO -maximum-concurrent-test-simulator-destinations 1 \
  -resultBundlePath "$out/NavigationProbe.xcresult" 2>&1 | tee "$out/uitest.log" || status=$?
if [[ -d "$out/NavigationProbe.xcresult" ]]; then
  xcrun xcresulttool get test-results summary --path "$out/NavigationProbe.xcresult" > "$out/test-summary.json" || :
  xcrun xcresulttool export attachments --path "$out/NavigationProbe.xcresult" --output-path "$out/screenshots" || :
fi
exit "$status"
