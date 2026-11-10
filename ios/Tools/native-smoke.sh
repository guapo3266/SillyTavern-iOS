#!/usr/bin/env bash
set -euo pipefail

mkdir -p build
xcrun simctl list devices available --json > build/simulator-devices.json
device=$(python3 - <<'PY'
import json

with open('build/simulator-devices.json') as file:
    available = json.load(file)['devices']
candidates = []
for runtime, devices in available.items():
    if '.iOS-' not in runtime:
        continue
    version = tuple(int(part) for part in runtime.split('.iOS-')[1].split('-'))
    if version[0] < 26:
        continue
    for device in devices:
        if device['isAvailable'] and device['name'].startswith('iPhone'):
            candidates.append((version, device['state'] == 'Booted', device['name'], device['udid']))
if not candidates:
    raise SystemExit('No hay un simulador de iPhone con iOS 26 o posterior.')
print(max(candidates)[-1])
PY
)
xcrun simctl bootstatus "$device" -b

log=build/native-smoke.log
if xcodebuild test \
    -project ios/SillyTavern.xcodeproj \
    -scheme SillyTavern \
    -configuration RuntimeTests \
    -destination "platform=iOS Simulator,id=$device" \
    -parallel-testing-enabled NO \
    -derivedDataPath build/Simulator \
    -resultBundlePath build/NativeSmoke.xcresult \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    > "$log" 2>&1; then
    grep -E 'Test Case .*passed|Executed .*tests|TEST SUCCEEDED' "$log" | tail -n 12
else
    grep -E 'error:|failed|Test Case ' "$log" | tail -n 60 || true
    tail -n 60 "$log"
    xcrun simctl spawn "$device" log show --last 5m --style compact \
        --predicate 'process == "SillyTavern"' > build/native-smoke-app.log 2>&1 || true
    for report in "$HOME"/Library/Logs/DiagnosticReports/SillyTavern-*.ips; do
        if [ -f "$report" ]; then cp "$report" build/; fi
    done
    exit 1
fi
