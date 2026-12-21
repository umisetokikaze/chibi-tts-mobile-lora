#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
device=
cleanup() {
    if [[ -n "$device" ]]; then
        xcrun simctl shutdown "$device" || true
        xcrun simctl delete "$device" || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT
xcrun simctl list devices available -j > "$work/devices.json"
python3 - "$work/devices.json" > "$work/choice" <<'PY'
import json, sys
from pathlib import Path

devices = json.loads(Path(sys.argv[1]).read_text())["devices"]
for runtime in sorted((r for r in devices if ".iOS-" in r),
                      key=lambda r: tuple(map(int, r.split("iOS-")[1].split("-"))), reverse=True):
    phones = [d for d in devices[runtime] if d["name"].startswith("iPhone")]
    if phones:
        print(runtime, phones[0]["deviceTypeIdentifier"])
        break
else:
    sys.exit("No available iPhone simulator")
PY
read -r runtime model < "$work/choice"
device=$(xcrun simctl create ChibiTest "$model" "$runtime")
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcodebuild -quiet -project mobile/ios/ChibiVoice.xcodeproj -scheme ChibiVoice \
    -configuration Release -destination "platform=iOS Simulator,id=$device" \
    -derivedDataPath "$work/build" build
app="$work/build/Build/Products/Release-iphonesimulator/ChibiVoice.app"
test -x "$app/PlugIns/ChibiShare.appex/ChibiShare"
bundle=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")
xcrun simctl install "$device" "$app"
data=$(xcrun simctl get_app_container "$device" "$bundle" data)
mkdir -p "$data/Documents"
cp Samples/mio-free.wav "$data/Documents/"
xcrun simctl launch "$device" "$bundle" --chibi-smoke
status="$data/Documents/smoke.txt"
for ((i=0; i<180; i++)); do
    [[ ! -s "$status" ]] || break
    sleep 1
done
if [[ ! -s "$status" ]]; then
    echo 'Simulator timed out' >&2
    xcrun simctl spawn "$device" log show --last 3m --predicate 'process == "ChibiVoice"' | tail -100
    exit 1
fi
cat "$status"
test "$(cat "$status")" = OK
python3 mobile/ios/tests/check_simulator.py "$data/Library/Application Support/ChibiVoice" simulator-results
