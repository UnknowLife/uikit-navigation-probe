#!/usr/bin/env bash
set -euo pipefail

src=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
profile=${2:-diagnosis}
[[ "$profile" == diagnosis ]] || { echo "This branch runs only the focused iOS 27.0 diagnosis" >&2; exit 2; }
mkdir -p "$1"
out=$(CDPATH= cd -- "$1" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

# Fail closed: do not fall back to another Xcode, runtime or simulator.
export DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
probe_python="${PROBE_PYTHON:-python3}"
[[ -d "$DEVELOPER_DIR" ]] || { echo "XCODE_27_1_UNAVAILABLE"; exit 1; }
xcodebuild -version | tee "$out/xcode.txt"
grep -Fxq 'Xcode 27.1' "$out/xcode.txt" || { echo "UNEXPECTED_XCODE_VERSION"; exit 1; }
sdk_version=$(xcrun --sdk iphonesimulator --show-sdk-version)
printf '%s\n' "$sdk_version" | tee -a "$out/xcode.txt"
[[ "$sdk_version" == 27.1 ]] || { echo "UNEXPECTED_SIMULATOR_SDK"; exit 1; }
xcrun simctl list devices available --json > "$out/available-devices.json"
python3 - "$out/available-devices.json" > "$out/selected.tsv" <<'PY'
import json
import sys

runtime = "com.apple.CoreSimulator.SimRuntime.iOS-27-0"
with open(sys.argv[1]) as f:
    inventory = json.load(f)["devices"]
devices = inventory.get(runtime, [])
# Only accept conventional single-display phone models.
def classical(device):
    return device.get("isAvailable") and device["name"].startswith("iPhone") and "duo" not in device["name"].lower()

print("CLASSIC_INVENTORY: " + json.dumps({
    version: [d["name"] for d in entries if classical(d)]
    for version, entries in inventory.items()
    if any(classical(d) for d in entries)
}, sort_keys=True), file=sys.stderr)
medium = ("iPhone Air",)
phones = [device for device in devices if classical(device) and device["name"] in medium]
if not phones:
    raise SystemExit("NO_PRECONFIGURED_MEDIUM_CLASSIC_IPHONE_IOS_27_0")
device = min(phones, key=lambda d: (medium.index(d["name"]), d["state"] != "Booted", d["udid"]))
# Keep the capture key expected by the existing focused screenshot reporter.
print("medium", device["name"], device["udid"], runtime, sep="\t")
PY
cat "$out/selected.tsv"

app="$tmp/NavigationProbe.app"
mkdir "$app"
cp "$src/Info.plist" "$app/Info.plist"
# Flush the public layout log without changing the source or its UI.
python3 - "$src/NavigationProbe.swift" "$tmp/NavigationProbe.swift" <<'PY'
from pathlib import Path
import sys
src,dst=map(Path,sys.argv[1:])
s=src.read_text()
needles = ('print("UIKIT_PROBE \\(info)")', 'print("UIKIT_DIAGNOSTIC \\(trace)")', 'print("UIKIT_CAPTURE_READY")')
for needle, expected in zip(needles, (1, 1, 1)):
    assert s.count(needle) == expected
    s = s.replace(needle, needle+'\n            fflush(nil)')
dst.write_text('import Darwin\n'+s)
PY
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator swiftc -parse-as-library -sdk "$sdk" \
  -target "$(uname -m)-apple-ios27.0-simulator" -framework UIKit \
  "$tmp/NavigationProbe.swift" -o "$app/NavigationProbe" 2>&1 | tee "$out/compile.log"
/usr/bin/codesign --force --sign - "$app" 2>&1 | tee "$out/codesign.log"

limited() { /usr/bin/perl -e 'alarm shift @ARGV; exec @ARGV or die $!' "$@"; }
bundle=org.example.uikit-navigation-probe
control_bundle=org.example.uikit-install-control
control="$tmp/InstallControl.app"
mkdir "$control"
python3 - "$src/Info.plist" "$control/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    data = plistlib.load(f)
data.update(CFBundleExecutable="InstallControl", CFBundleName="Install Control",
            CFBundleIdentifier="org.example.uikit-install-control")
with open(sys.argv[2], "wb") as f:
    plistlib.dump(data, f)
PY
xcrun --sdk iphonesimulator swiftc -parse-as-library -sdk "$sdk" \
  -target "$(uname -m)-apple-ios27.0-simulator" -framework UIKit \
  "$src/InstallControl.swift" -o "$control/InstallControl" 2>&1 | tee "$out/control-compile.log"
/usr/bin/codesign --force --sign - "$control" 2>&1 | tee "$out/control-codesign.log"
/usr/bin/codesign --verify --strict "$app"
/usr/bin/codesign --verify --strict "$control"


test_install() {
  local id=$1 model=$2 stock_ok=0 shot="$out/install-control.png"
  echo "STOCK_LAUNCH_START $model"
  if limited 30 xcrun simctl launch "$id" com.apple.Preferences; then
    stock_ok=1
    echo "STOCK_LAUNCH_PASSED $model"
    if limited 15 xcrun simctl io "$id" screenshot "$out/stock-settings.png"; then
      "$probe_python" -c 'from PIL import Image; import sys; print("STOCK_SCREENSHOT_RGB", Image.open(sys.argv[1]).convert("RGB").getextrema())' "$out/stock-settings.png" || :
    fi
    limited 10 xcrun simctl terminate "$id" com.apple.Preferences || :
  else
    echo "STOCK_LAUNCH_FAILED $model"
  fi
  echo "CONTROL_INSTALL_START $model"
  if ! limited 110 xcrun simctl install "$id" "$control"; then
    echo "CONTROL_INSTALL_FAILED $model"
    return 1
  fi
  echo "CONTROL_INSTALL_PASSED $model"
  if ! limited 30 xcrun simctl get_app_container "$id" "$control_bundle" app >/dev/null; then
    echo "CONTROL_CONTAINER_FAILED $model"
    return 1
  fi
  if ! limited 30 xcrun simctl launch --stdout="$out/install-control.log" --stderr="$out/install-control.stderr.log" "$id" "$control_bundle"; then
    echo "CONTROL_LAUNCH_FAILED $model"
    return 1
  fi
  echo "CONTROL_LAUNCH_PASSED $model"
  local i
  for ((i=0; i<30; i++)); do
    if grep -Fxq 'CONTROL_VIEW_DID_APPEAR' "$out/install-control.log" 2>/dev/null; then break; fi
    sleep 1
  done
  if [[ "$i" -eq 30 ]]; then
    echo "CONTROL_VIEW_DID_NOT_APPEAR $model"
    return 1
  fi
  echo "CONTROL_VIEW_DID_APPEAR $model"
  for i in 1 2 3 4; do
    sleep 2
    if ! limited 15 xcrun simctl io "$id" screenshot "$shot"; then
      echo "CONTROL_SCREENSHOT_FAILED $model attempt=$i"
      continue
    fi
    if "$probe_python" - "$shot" <<'PY'
import sys
from PIL import Image

with Image.open(sys.argv[1]) as screenshot:
    pixels = screenshot.convert("RGB")
    w, h = pixels.size
    samples = [pixels.getpixel((round(w*x), round(h*y)))
               for x in (0.4, 0.5, 0.6) for y in (0.4, 0.5, 0.6)]
    print(f"CONTROL_PIXELS {w}x{h}: {samples}")
    if not all(r >= 135 and b >= 135 and r > g + 55 and b > g + 55
               for r, g, b in samples):
        raise SystemExit("Control app is not visibly rendered")
PY
    then
      echo "CONTROL_SCREENSHOT_PASSED $model attempt=$i"
      limited 10 xcrun simctl terminate "$id" "$control_bundle" || :
      [[ "$stock_ok" -eq 1 ]]
      return
    fi
  done
  echo "CONTROL_PIXELS_FAILED $model"
  return 1
}

capture() {
  local id=$1 theme=$2 mode=$3 name=$4 prefix="$out/$4-$2-$3" ready
  local marker="UIKIT_PROBE mode=$mode window=" max_wait=20 readiness=UIKIT_CAPTURE_READY capture_hierarchy=0
  xcrun simctl ui "$id" appearance "$theme" || return 1
  xcrun simctl terminate "$id" "$bundle" >/dev/null 2>&1 || :
  local args=("--$mode")
  if [[ "$mode" == diagnostic-paint || "$mode" == diagnostic-scene ]]; then args=(--anchored "--$mode"); fi
  if [[ "$mode" == anchored ]]; then args+=(--trace-legacy); fi
  if [[ "$mode" == anchored || "$mode" == render-compare ]]; then
    readiness=UIKIT_SAMPLE_READY
    capture_hierarchy=1
    local container
    container=$(xcrun simctl get_app_container "$id" "$bundle" data) || return 1
    rm -f "$container/Documents/hierarchy.png"
  fi
  xcrun simctl launch --stdout="$prefix.log" --stderr="$prefix.stderr.log" "$id" "$bundle" "${args[@]}" --mark-capture || return 1
  for ((ready=0; ready<max_wait; ready++)); do
    if grep -Fxq "$readiness" "$prefix.log" 2>/dev/null &&
       grep -Fq "$marker" "$prefix.log"; then break; fi
    sleep 1
  done
  # The geometry marker precedes the compositor screenshot; allow a committed frame.
  sleep 1
  limited 20 xcrun simctl io "$id" screenshot "$prefix.png" || return 1
  if [[ "$ready" -eq "$max_wait" ]]; then
    echo "NO_SETTLED_CAPTURE $name $theme $mode" | tee -a "$out/capture.log"
    return 1
  fi
  if [[ "$capture_hierarchy" -eq 1 ]]; then
    if [[ -s "$container/Documents/hierarchy.png" ]]; then
      cp "$container/Documents/hierarchy.png" "$prefix-hierarchy.png"
    fi
    "$probe_python" "$src/render-evidence.py" "$prefix" "$mode" | tee "$prefix-samples.txt" || return 1
  fi
  grep -F "UIKIT_PROBE mode=$mode window=" "$prefix.log" | tail -n 1
}

IFS=$'\t' read -r size model id runtime < "$out/selected.tsv"
echo "DEVICE $size $model $runtime preconfigured"
if [[ ! "$id" =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ ]]; then
  echo "INVALID_DEVICE_IDENTIFIER $model"
  exit 1
fi
boot_log="$out/$size-boot.log"
# The M2 cold boot may still be migrating near 150 s; keep the outer build cap.
if ! limited 240 xcrun simctl bootstatus "$id" -b > "$boot_log" 2>&1 ||
   grep -Fq "Data Migration Failed" "$boot_log"; then
  tail -n 40 "$boot_log"
  echo "BOOT_FAILED $model"
  exit 1
fi
tail -n 20 "$boot_log"
echo "BOOT_PASSED $model"
if ! test_install "$id" "$model"; then
  echo "CONTROL_FAILED $model"
  exit 1
fi
if ! limited 110 xcrun simctl install "$id" "$app"; then
  echo "PROBE_INSTALL_FAILED $model"
  exit 1
fi
echo "PROBE_INSTALL_PASSED $model"
xcrun simctl status_bar "$id" override --time "9:41" || :
fail=0
for theme in light dark; do
  for mode in reference anchored; do
    if ! capture "$id" "$theme" "$mode" "$size"; then fail=1; fi
  done
  if [[ "$fail" -eq 0 ]]; then
    "$probe_python" "$src/render-evidence.py" "$out/$size-$theme-anchored" anchored --verify \
      | tee -a "$out/$size-$theme-verification-samples.txt" || fail=1
  fi
done
exit "$fail"
