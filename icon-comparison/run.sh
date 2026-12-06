#!/usr/bin/env bash
# Simulator-only; free provider must be selected by the operator.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
out="${1:-"$PWD/icon-results"}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
xcodebuild -version > "$out/xcode.txt"
xcrun simctl list -j > "$out/simulators.json"
selection="$(python3 - "$out/simulators.json" "${IOS_RUNTIME:-27.0}" <<'PY'
import json,sys
data=json.load(open(sys.argv[1]))
runtime=next((x for x in data["runtimes"] if x.get("isAvailable") and x["name"]=="iOS "+sys.argv[2]),None)
device=next((x for x in data["devicetypes"] if x["name"]=="iPhone Air"),None)
assert runtime and device, "Requested iPhone Air / iOS runtime not installed"
print(runtime["identifier"],device["identifier"])
PY
)"
read -r runtime devtype <<< "$selection"
udid="$(xcrun simctl create "Icon Comparison" "$devtype" "$runtime")"
trap 'xcrun simctl shutdown "$udid" || true; xcrun simctl delete "$udid" || true' EXIT
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b
status=0
for variant in composer catalog; do
    target="$out/$variant"
    project="$target/IconComparison.xcodeproj"
    mkdir -p "$target"
    python3 "$src/make-assets.py" "$target/assets" "$variant"
    python3 "$src/make-project.py" "$src" "$project" "$variant"
    common=(-project "$project" -scheme IconComparison -destination "id=$udid" -derivedDataPath "$target/derived" -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO)
    if ! xcodebuild "${common[@]}" build-for-testing 2>&1 | tee "$target/build.log"; then
        status=1
        continue
    fi
    app="$target/derived/Build/Products/Debug-iphonesimulator/IconComparison.app"
    plutil -convert json -o "$target/bundle-info.json" "$app/Info.plist"
    xcrun assetutil --info "$app/Assets.car" > "$target/asset-info.json"
    if ! python3 - "$target/bundle-info.json" <<'PY'
import json,sys
icons=json.load(open(sys.argv[1]))["CFBundleIcons"]
assert list(icons["CFBundleAlternateIcons"])==["ProbeAlternate"], icons
assert icons["CFBundlePrimaryIcon"], icons
PY
    then status=1; continue; fi
    if ! xcodebuild "${common[@]}" -resultBundlePath "$target/Native.xcresult" test-without-building 2>&1 | tee "$target/test.log"; then
        status=1
    fi
    if [[ -d "$target/Native.xcresult" ]]; then
        xcrun xcresulttool export attachments --path "$target/Native.xcresult" --output-path "$target/screenshots" || status=1
    fi
done
exit "$status"
