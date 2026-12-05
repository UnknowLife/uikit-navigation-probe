#!/usr/bin/env bash
set -euo pipefail

src=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
profile=${2:-diagnosis}
[[ "$profile" == diagnosis || "$profile" == matrix ]] || { echo "Unknown profile: $profile" >&2; exit 2; }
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
python3 - "$out/available-devices.json" "$profile" > "$out/selected.tsv" <<'PY'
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
models = {"iphone-13-mini": "iPhone 13 mini", "iphone-17e": "iPhone 17e",
          "iphone-17": "iPhone 17", "iphone-17-pro": "iPhone 17 Pro",
          "iphone-17-pro-max": "iPhone 17 Pro Max", "iphone-18-pro": "iPhone 18 Pro",
          "iphone-18-pro-max": "iPhone 18 Pro Max"}
# The Air is already measured; matrix covers the remaining classic models.
if sys.argv[2] == "diagnosis":
    models = {"medium": "iPhone Air"}
for key, model in models.items():
    matches = [d for d in devices if classical(d) and d["name"] == model]
    if matches:
        choice = min(matches, key=lambda d: (d["state"] != "Booted", d["udid"]))
        print(key, model, choice["udid"], runtime, sep="\t")
    else:
        print(key, model, "unavailable", runtime, sep="\t")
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
  # The first post-migration launch can take longer than the old 30-second limit.
  if limited 75 xcrun simctl launch "$id" com.apple.Preferences; then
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
      if [[ "$stock_ok" -eq 0 ]]; then
        echo "STOCK_LAUNCH_RETRY_AFTER_VISIBLE_CONTROL $model"
        if ! limited 60 xcrun simctl launch "$id" com.apple.Preferences; then
          echo "STOCK_LAUNCH_RETRY_FAILED $model"
          return 1
        fi
        limited 10 xcrun simctl terminate "$id" com.apple.Preferences || :
      fi
      return 0
    fi
  done
  echo "CONTROL_PIXELS_FAILED $model"
  return 1
}

capture_marker_visible() {
  "$probe_python" - "$1" "$2" <<'PY'
import sys
from PIL import Image

target = {
    "reference": (31, 143, 219), "anchored": (173, 38, 209),
    "diagnostic-paint": (219, 56, 31), "diagnostic-scene": (31, 194, 92),
    "render-compare": (31, 194, 92),
    "selection-fill": (240, 105, 20), "selection-ink": (18, 173, 168),
}[sys.argv[2]]
with Image.open(sys.argv[1]) as image:
    pixels = image.convert("RGB")
    pixels.thumbnail((210, 460))
    matches = sum(all(abs(a-b) <= 23 for a, b in zip(pixel, target))
                  for pixel in pixels.get_flattened_data())
    sys.exit(0 if matches >= 30 else 1)
PY
}

capture() {
  local id=$1 theme=$2 mode=$3 name=$4 variant=${5:-} prefix="$out/$4-$2-$3" ready attempt image_ready=0
  local marker="UIKIT_PROBE mode=$mode window=" max_wait=20 readiness=UIKIT_CAPTURE_READY capture_hierarchy=0
  limited 45 xcrun simctl ui "$id" appearance "$theme" || return 1
  limited 20 xcrun simctl terminate "$id" "$bundle" >/dev/null 2>&1 || :
  local args=("--$mode")
  if [[ "$mode" == diagnostic-paint || "$mode" == diagnostic-scene ]]; then args=(--anchored "--$mode"); fi
  if [[ "$mode" == anchored ]]; then args+=(--trace-legacy); fi
  if [[ -n "$variant" ]]; then args+=("--$variant"); fi
  if [[ "$mode" == anchored || "$mode" == render-compare ]]; then
    readiness=UIKIT_SAMPLE_READY
    capture_hierarchy=1
    local container
    container=$(limited 20 xcrun simctl get_app_container "$id" "$bundle" data) || return 1
    rm -f "$container/Documents/hierarchy.png"
  fi
  limited 55 xcrun simctl launch --stdout="$prefix.log" --stderr="$prefix.stderr.log" "$id" "$bundle" "${args[@]}" --mark-capture || return 1
  for ((ready=0; ready<max_wait; ready++)); do
    if grep -Fxq "$readiness" "$prefix.log" 2>/dev/null &&
       grep -Fq "$marker" "$prefix.log"; then break; fi
    sleep 1
  done
  if [[ "$ready" -eq "$max_wait" ]]; then
    echo "NO_SETTLED_CAPTURE $name $theme $mode" | tee -a "$out/capture.log"
    return 1
  fi
  # The app can log readiness before the simulator's display contains its frame.
  # Retry only the screenshot, not the app launch, and never accept a blank/reference mismatch.
  for attempt in 1 2 3 4; do
    sleep 2
    if limited 20 xcrun simctl io "$id" screenshot "$prefix.png" &&
       capture_marker_visible "$prefix.png" "${variant:-$mode}"; then
      image_ready=1
      break
    fi
    echo "CAPTURE_MARKER_NOT_VISIBLE $name $theme $mode attempt=$attempt" | tee -a "$out/capture.log"
  done
  if [[ "$image_ready" -eq 0 ]]; then return 1; fi
  if [[ "$capture_hierarchy" -eq 1 ]]; then
    if [[ -s "$container/Documents/hierarchy.png" ]]; then
      cp "$container/Documents/hierarchy.png" "$prefix-hierarchy.png"
    fi
    if [[ "$mode" != anchored ]]; then
      "$probe_python" "$src/render-evidence.py" "$prefix" "$mode" | tee "$prefix-samples.txt" || return 1
    fi
  fi
  grep -F "UIKIT_PROBE mode=$mode window=" "$prefix.log" | tail -n 1
}


run_case() {
  local size=$1 model=$2 id=$3 runtime=$4 theme mode variant fail=0
  local boot_log="$out/$size-boot.log"
  echo "DEVICE $size $model $runtime"
  if [[ ! "$id" =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ ]]; then
    echo "NO_COMPATIBLE_DEVICE $model"
    return 3
  fi
  if ! limited 300 xcrun simctl bootstatus "$id" -b > "$boot_log" 2>&1 ||
     grep -Fq "Data Migration Failed" "$boot_log"; then
    tail -n 40 "$boot_log"
    echo "BOOT_FAILED $model"
    return 1
  fi
  tail -n 10 "$boot_log"
  if [[ "$profile" == diagnosis ]] && ! test_install "$id" "$model"; then
    echo "CONTROL_FAILED $model"
    return 1
  fi
  if ! limited 90 xcrun simctl install "$id" "$app"; then
    echo "PROBE_INSTALL_FAILED $model"
    return 1
  fi
  xcrun simctl status_bar "$id" override --time "9:41" || :
  for theme in light dark; do
    local ready=1
    for mode in reference anchored; do
      if ! capture "$id" "$theme" "$mode" "$size"; then ready=0; fail=1; fi
    done
    if [[ "$ready" -eq 1 ]]; then
      "$probe_python" "$src/render-evidence.py" "$out/$size-$theme-anchored" anchored --verify \
        | tee "$out/$size-$theme-verification-samples.txt" || fail=1
    fi
    if [[ "${PROBE_SELECTION_PILL:-0}" == 1 ]]; then
      for variant in selection-ink selection-fill; do
        if ! capture "$id" "$theme" anchored "$size-$variant" "$variant"; then fail=1; fi
      done
    fi
  done
  return "$fail"
}

failed=0
while IFS=$'\t' read -r size model id runtime; do
  created=0
  if [[ "$size" == iphone-13-mini && "$id" == unavailable ]]; then
    # Prefer actual Mini geometry. A larger phone is not a Mini substitute.
    if candidate=$(limited 30 xcrun simctl create "UIKit Probe iPhone 13 mini" \
        com.apple.CoreSimulator.SimDeviceType.iPhone-13-mini "$runtime" 2>"$out/$size-create.log"); then
      id=$candidate
      created=1
    fi
  fi
  if run_case "$size" "$model" "$id" "$runtime"; then
    echo "VISUAL_MATRIX_PASS $model $runtime" | tee -a "$out/visual-matrix.log"
  else
    rc=$?
    failed=1
    if [[ "$rc" -eq 3 ]]; then
      echo "VISUAL_MATRIX_UNAVAILABLE $model $runtime" | tee -a "$out/visual-matrix.log"
    else
      echo "VISUAL_MATRIX_FAILED $model $runtime" | tee -a "$out/visual-matrix.log"
    fi
  fi
  if [[ "$id" != unavailable ]]; then limited 30 xcrun simctl shutdown "$id" >/dev/null 2>&1 || :; fi
  if [[ "$created" -eq 1 ]]; then limited 30 xcrun simctl delete "$id" >/dev/null 2>&1 || :; fi
done < "$out/selected.tsv"
exit "$failed"
