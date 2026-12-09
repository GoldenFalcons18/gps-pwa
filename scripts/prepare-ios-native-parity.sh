#!/usr/bin/env bash
# CI only: simulate fresh installation and seed two synthetic waypoints.
set -euo pipefail
cd "$(dirname "$0")/../ios"
APP=com.goldenfalcons.sailinggps
DEVICE=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; d=json.load(sys.stdin); print(next(x["udid"] for k,a in d["devices"].items() if "iOS-" in k for x in a if x["name"].startswith("iPhone")))')
xcrun simctl boot "$DEVICE" || true
xcrun simctl bootstatus "$DEVICE" -b
xcrun simctl install "$DEVICE" build/Build/Products/Debug-iphonesimulator/SailingGPS.app
CONTAINER=$(xcrun simctl get_app_container "$DEVICE" "$APP" data)
case "$CONTAINER" in */CoreSimulator/Devices/"$DEVICE"/data/Containers/Data/Application/*) ;; *) exit 1 ;; esac
mkdir -p "$CONTAINER/Documents"
python3 - "$CONTAINER/Documents/waypoints.json" <<'PY'
import json
import sys
from pathlib import Path

rows = [
    dict(id="00000000-0000-0000-0000-000000000001", name="TEST A", latitude=0.001, longitude=0.001,
         colorName="#12ABCD", markSymbol="marine.lighthouse"),
    dict(id="00000000-0000-0000-0000-000000000002", name="TEST B", latitude=0.002, longitude=0.003),
]
Path(sys.argv[1]).write_text(json.dumps(rows), encoding="utf-8")
PY
