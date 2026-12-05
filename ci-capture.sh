#!/usr/bin/env bash
set -euo pipefail

src=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
profile=${2:-diagnosis}
case "$profile" in diagnosis|matrix) ;; *) echo "Invalid capture profile" >&2; exit 2;; esac
mkdir -p "$1"
out=$(CDPATH= cd -- "$1" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

# Keep the selected Xcode and compatible runtime explicit in the report.
if [[ -d /Applications/Xcode_27.2.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode_27.2.app/Contents/Developer
fi
xcodebuild -version | tee "$out/xcode.txt"
xcrun --sdk iphonesimulator --show-sdk-version | tee -a "$out/xcode.txt"
xcrun simctl list devices available --json > "$out/available-devices.json"
xcrun simctl list devicetypes --json > "$out/device-types.json"
python3 - "$out/available-devices.json" "$out/device-types.json" > "$out/device-plan.tsv" <<'PY'
import json,os,re,sys

devices = json.load(open(sys.argv[1]))["devices"]
type_by_name = {d["name"]: d["identifier"] for d in json.load(open(sys.argv[2]))["devicetypes"]}
families = {
  "small": ["iPhone 17e", "iPhone 16e", "iPhone 15", "iPhone 13 mini", "iPhone 16"],
  "medium": ["iPhone Air", "iPhone 18 Pro", "iPhone 17", "iPhone 17 Pro", "iPhone 16 Pro"],
  "large": ["iPhone 18 Pro Max", "iPhone 17 Pro Max", "iPhone 16 Pro Max", "iPhone 16 Plus"],
}
runtimes = []
for runtime, entries in devices.items():
    ver = re.search(r"\.iOS-(\d+)-(\d+)(?:-(\d+))?$", runtime)
    if not ver or int(ver[1]) != 27: continue
    required_minor = os.environ.get("PROBE_IOS_MINOR")
    if required_minor is not None and int(ver[2]) != int(required_minor): continue
    by_name = {v["name"]: v for v in entries if v.get("isAvailable") and v["name"].startswith("iPhone")}
    if by_name:
        runtimes.append((sum(any(n in by_name for n in names) for names in families.values()),
                         tuple(int(v or "0") for v in ver.groups()), runtime, by_name))
if not runtimes: raise SystemExit("No usable requested iOS 27 runtime found")
_, _, runtime, by_name = max(runtimes, key=lambda x: (x[0],x[1]))
planned = set()
for family, names in families.items():
    name = next((name for name in names if name in by_name and name not in planned), None)
    if name:
        d=by_name[name]; planned.add(name)
        print(f"{family}\t{name}\t{d.get('deviceTypeIdentifier') or type_by_name[name]}\t{runtime}")
for name,d in sorted(by_name.items()):
    if len(planned)>=3: break
    if name not in planned:
        planned.add(name)
        print(f"extra{len(planned)}\t{name}\t{d.get('deviceTypeIdentifier') or type_by_name[name]}\t{runtime}")
PY
cat "$out/device-plan.tsv"
if [[ "$profile" == diagnosis ]]; then
  awk -F $'\t' '$1 == "medium" { print; exit }' "$out/device-plan.tsv" > "$out/selected.tsv"
  test -s "$out/selected.tsv"
else
  test "$(wc -l < "$out/device-plan.tsv" | tr -d '[:space:]')" -eq 3
  cp "$out/device-plan.tsv" "$out/selected.tsv"
fi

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
  local id=$1 model=$2
  echo "STOCK_LAUNCH_START $model"
  if limited 30 xcrun simctl launch "$id" com.apple.Preferences; then
    echo "STOCK_LAUNCH_PASSED $model"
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
  limited 15 xcrun simctl get_app_container "$id" "$control_bundle" app >/dev/null || return 1
  if ! limited 30 xcrun simctl launch "$id" "$control_bundle"; then
    echo "CONTROL_LAUNCH_FAILED $model"
    return 1
  fi
  echo "CONTROL_LAUNCH_PASSED $model"
  limited 10 xcrun simctl terminate "$id" "$control_bundle" || :
}

capture() {
  local id=$1 theme=$2 mode=$3 name=$4 prefix="$out/$4-$2-$3" ready
  local marker="UIKIT_PROBE mode=$mode window=" max_wait=20
  xcrun simctl ui "$id" appearance "$theme" || return 1
  xcrun simctl terminate "$id" "$bundle" >/dev/null 2>&1 || :
  local args=("--$mode")
  if [[ "$mode" == diagnostic-paint ]]; then args=(--anchored --diagnostic-paint); fi
  xcrun simctl launch --stdout="$prefix.log" --stderr="$prefix.stderr.log" "$id" "$bundle" "${args[@]}" || return 1
  for ((ready=0; ready<max_wait; ready++)); do
    if grep -Fxq 'UIKIT_CAPTURE_READY' "$prefix.log" 2>/dev/null &&
       grep -Fq "$marker" "$prefix.log"; then break; fi
    sleep 1
  done
  # The geometry marker precedes the compositor screenshot; allow a committed frame.
  sleep 1
  xcrun simctl io "$id" screenshot "$prefix.png" || return 1
  if [[ "$ready" -eq "$max_wait" ]]; then
    echo "NO_SETTLED_CAPTURE $name $theme $mode" | tee -a "$out/capture.log"
    return 1
  fi
  grep -F "UIKIT_PROBE mode=$mode window=" "$prefix.log" | tail -n 1
}

fail=0
themes=(light)
if [[ "$profile" == matrix ]]; then themes=(light dark); fi
while IFS=$'\t' read -r size model device_type runtime; do
  echo "DEVICE $size $model $runtime"
  # Reuse the installed runtime, not the preconfigured device and its data.
  if ! id=$(limited 30 xcrun simctl create "UIKit Probe $size" "$device_type" "$runtime"); then
    echo "CREATE_FAILED $model" | tee -a "$out/capture.log"
    fail=1
    continue
  fi
  if [[ ! "$id" =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ ]]; then
    echo "INVALID_DEVICE_IDENTIFIER $model" | tee -a "$out/capture.log"
    fail=1
    continue
  fi
  boot_log="$out/$size-boot.log"
  if ! limited 150 xcrun simctl bootstatus "$id" -b > "$boot_log" 2>&1 ||
     grep -Fq "Data Migration Failed" "$boot_log"; then
    tail -n 40 "$boot_log"
    echo "BOOT_FAILED $model" | tee -a "$out/capture.log"
    fail=1
  elif ! test_install "$id" "$model"; then
    echo "CONTROL_FAILED $model" | tee -a "$out/capture.log"
    fail=1
  elif ! limited 110 xcrun simctl install "$id" "$app"; then
    echo "PROBE_INSTALL_FAILED $model" | tee -a "$out/capture.log"
    fail=1
  else
    echo "PROBE_INSTALL_PASSED $model"
    xcrun simctl status_bar "$id" override --time "9:41" || :
    for theme in "${themes[@]}"; do
      for mode in reference anchored diagnostic-paint; do
        if ! capture "$id" "$theme" "$mode" "$size"; then fail=1; fi
      done
    done
  fi
  # Only clean up the simulator created above.
  limited 20 xcrun simctl shutdown "$id" || :
  limited 20 xcrun simctl delete "$id" || :
done < "$out/selected.tsv"
exit "$fail"
