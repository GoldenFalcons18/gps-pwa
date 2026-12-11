#!/usr/bin/env bash
# Run on an isolated iOS CI simulator with synthetic data.
set -euo pipefail
cd "$(dirname "$0")/../ios"
# Keep an unrelated live release alert from hiding the CI screenshot fixtures.
# simctl forwards SIMCTL_CHILD_ variables only to the launched test application.
export SIMCTL_CHILD_SAILING_PARITY_ISOLATE_RELEASE_FEED=1
DEVICE=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; d=json.load(sys.stdin); print(next(x["udid"] for a in d["devices"].values() for x in a if x["name"].startswith("iPhone")))')
xcrun simctl boot "$DEVICE" || true
xcrun simctl bootstatus "$DEVICE" -b
xcrun simctl status_bar "$DEVICE" override --time 17:59 --dataNetwork wifi --wifiMode active --wifiBars 3 --batteryState charged --batteryLevel 100
xcrun simctl install "$DEVICE" build/Build/Products/Debug-iphonesimulator/SailingGPS.app
xcrun simctl privacy "$DEVICE" grant location com.goldenfalcons.sailinggps
# Synthetic open-water coordinates, independent of developer/user locations.
read -r FIX_A FIX_B < <(python3 -c 'print("0,0", ",".join([str(3/1000),str(4/1000)]))')
xcrun simctl location "$DEVICE" set "$FIX_A"
CONTAINER=$(xcrun simctl get_app_container "$DEVICE" com.goldenfalcons.sailinggps data)
mkdir -p "$CONTAINER/Documents"
python3 - "$CONTAINER/Documents/waypoints.json" <<'PYTHON'
import json, sys
rows = [
    dict(id="00000000-0000-0000-0000-000000000001", name="TEST A", latitude=1/1000, longitude=1/1000,
         colorName="#12ABCD", markSymbol="marine.lighthouse"),
    dict(id="00000000-0000-0000-0000-000000000002", name="TEST B", latitude=2/1000, longitude=3/1000)
]
with open(sys.argv[1], "w") as output:
    json.dump(rows, output)
PYTHON
mkdir -p screenshots
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps -displayMode 0 --preview-speed-value 12.3
sleep 2
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-speed-12.3.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps --preview-focus
sleep 2
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-focus.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps --preview-focus -instrumentMagnetic YES
sleep 2
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-focus-magnetic.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps --preview-settings
sleep 2
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-settings.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps -displayMode 0
sleep 5
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-speed.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps --preview-signal-video-a
sleep 3
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-signal-video-a.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps --preview-signal-video-b
sleep 3
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-signal-video-b.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps -displayMode 3
sleep 3
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-start-timer.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps -displayMode 1
# Simulated movement supplies COG so heading-up and course marks can be inspected.
xcrun simctl location "$DEVICE" start --speed=5 --interval=1 --distance=5 "$FIX_A" "$FIX_B"
sleep 8
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-map.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps -displayMode 1 --preview-menu
sleep 3
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-menu.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps --preview-waypoint
sleep 3
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-waypoint-editor.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps -displayMode 1 --target-none
sleep 3
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-target-none.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps -displayMode 1 --preview-map-operations
sleep 3
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-map-operations.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps -displayMode 1 --preview-navigation-options
sleep 3
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-navigation-options.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps -displayMode 1 --preview-library-overlays
sleep 3
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-library-overlays.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
# Give the line a clear stretch below the pins so the visual check can distinguish it.
python3 - "$CONTAINER/Documents/map-library-v2.json" <<'PYTHON'
import json, sys
from pathlib import Path
f = Path(sys.argv[1])
fixture = json.loads(f.read_text())
origin = fixture["waypoints"][0]
latitude, longitude = origin["latitude"], origin["longitude"]
line = next(shape for shape in fixture["library"]["features"] if shape["kind"] == "line")
line["waypointIDs"] = []
line["coordinates"] = [
    {"latitude": latitude - 2.3/1000, "longitude": longitude - 2.5/1000},
    {"latitude": latitude - 3.0/1000, "longitude": longitude + 0.2/1000},
    {"latitude": latitude - 2.1/1000, "longitude": longitude + 3.5/1000},
]
f.write_text(json.dumps(fixture))
PYTHON
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps -displayMode 1 -mapProvider openfreemap
sleep 5
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-library-overlays-openfreemap.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps --preview-library
sleep 3
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-map-library.png
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps --preview-circle-editor
sleep 4
xcrun simctl io "$DEVICE" screenshot screenshots/iPhone-circle-editor.png
for SCREEN in mode-picker wind-mark-log wind-tab waypoint-list track-list; do
  xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
  xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps -displayMode 0 "--preview-$SCREEN"
  sleep 3
  xcrun simctl io "$DEVICE" screenshot "screenshots/iPhone-$SCREEN.png"
done
xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
for SPEED in 1.9 99.9 100.0; do
  xcrun simctl launch "$DEVICE" com.goldenfalcons.sailinggps -displayMode 0 --preview-speed-value "$SPEED"
  sleep 2
  xcrun simctl io "$DEVICE" screenshot "screenshots/iPhone-speed-$SPEED.png"
  xcrun simctl terminate "$DEVICE" com.goldenfalcons.sailinggps || true
done
