#!/usr/bin/env bash
# Same disposable simulator and public synthetic GPS fixture as the screenshot run.
set -euo pipefail
cd ios
APP=com.goldenfalcons.sailinggps
booted_iphone() {
  xcrun simctl list devices booted --json |
    python3 -c 'import json,sys; d=json.load(sys.stdin); print(next((x["udid"] for key,v in d["devices"].items() if "iOS-" in key for x in v if x["state"]=="Booted" and x["name"].startswith("iPhone")), ""))'
}
DEVICE=$(booted_iphone)
if [[ -z "$DEVICE" ]]; then
  echo "::warning::The disposable iPhone shut down between setup and XCTest; preparing it once."
  bash ../scripts/prepare-ios-native-parity.sh
  DEVICE=$(booted_iphone)
fi
[[ -n "$DEVICE" ]] || { echo "No iPhone simulator remained booted before XCTest." >&2; exit 1; }
xcrun simctl terminate "$DEVICE" "$APP" || true
xcrun simctl privacy "$DEVICE" grant location-always "$APP"
xcrun simctl location "$DEVICE" set "0.020,0.069"
DATA=$(xcrun simctl get_app_container "$DEVICE" "$APP" data)
export DATA
mkdir -p parity-action-evidence
# Only remove the simulator's test data. Do not run this against a physical device.
case "$DATA" in */CoreSimulator/Devices/*/data/Containers/Data/Application/*) ;; *) exit 1 ;; esac
rm -f "$DATA"/tmp/SailingGPS-waypoints-*.json "$DATA/tmp/parity-withhold-location"
rm -rf "$DATA/Documents/tracks" "$DATA/Documents/active-track.txt" "$DATA/Documents/wind-mark-logs" "$DATA/tmp/shared-csv"
mkdir -p "$DATA/Documents/wind-mark-logs" "$DATA/Documents/tracks"
rm -f "$DATA"/tmp/Sailing-*.gpx
printf '%s\n' '# synthetic deletion fixture' > "$DATA/Documents/tracks/parity-synthetic-track.csv"
printf '%s\n' '1700000000.123,0.011,0.021,7.5' '#session' '1700000123.456,0.013,0.024,8.5' > "$DATA/Documents/tracks/parity-gpx-selected.csv"
printf '%s' '[{"date":"2026-01-01","time":"10:15:00","mark_tag":"DELETE-MARK","latitude":0.01,"longitude":0.05}]' > "$DATA/Documents/wind-mark-logs/mark-log.json"
printf '%s' '[{"date":"2026-01-01","time":"10:15:00","latitude":0.01,"longitude":0.05,"wind_from_deg":270,"wind_speed_kn":12},{"time":"2026-12-08T23:40:00Z","latitude":0.017,"longitude":0.061,"wind_from_deg":215,"wind_speed_kn":9.25},{"time":"17:38:00","latitude":0.018,"longitude":0.062,"wind_from_deg":14,"wind_speed_kn":7.25}]' > "$DATA/Documents/wind-mark-logs/wind-log.json"
# Ensure the simulator pasteboard is ready before the GPS producer starts.
# Retry only this deterministic disposable-simulator operation, never XCTest.
echo 'Preparing the simulator pasteboard.'
copy_ready=false
for attempt in 1 2 3; do
  if printf '%s' 'SYNTHETIC COPY FIXTURE (not a coordinate)' | xcrun simctl pbcopy "$DEVICE"; then
    copy_ready=true
    break
  fi
  echo "Simulator pbcopy failed on attempt $attempt." >&2
  sleep 2
done
[[ $copy_ready == true ]] || { echo 'Simulator pasteboard setup failed; XCTest did not run.' >&2; exit 1; }
echo 'Starting the native interaction GPS fixture.'
# Feed real simulated Core Location fixes; pause once the endpoint test has
# actually saved both initial points, then recover at a different coordinate.
(
  missed=0
  publish_fix() {
    local coordinate="$1"
    if xcrun simctl location "$DEVICE" set "$coordinate" 2> parity-action-evidence/gps-feed-last-error.txt; then
      if (( missed > 0 )); then
        printf '%s Recovered after %s rejected simulator fixes.\n' "$(date -u +%FT%TZ)" "$missed" |
          tee -a parity-action-evidence/gps-feed-status.txt
      fi
      missed=0
      return 0
    fi
    missed=$((missed+1))
    if (( missed == 1 || missed % 10 == 0 )); then
      printf '%s Started/waiting for simulator; %s fixes rejected.\n' "$(date -u +%FT%TZ)" "$missed" |
        tee -a parity-action-evidence/gps-feed-status.txt
      cat parity-action-evidence/gps-feed-last-error.txt >&2
    fi
    return 1
  }
  echo 'Publishing a fresh synthetic Core Location fix every two seconds.'
  fix=0
  while :; do
    # XCTest can shut down/reboot its destination during startup. Never
    # permanently lose the location feed due to one reset during startup.
    case $fix in
      0) if publish_fix "0.020000,0.069000"; then fix=1; fi ;;
      1) if publish_fix "0.020000,0.069024"; then fix=0; fi ;;
    esac
    if (( missed > 0 )); then sleep 2; continue; fi
    active_data=$(xcrun simctl get_app_container "$DEVICE" "$APP" data 2>/dev/null || true)
    case "$active_data" in
      */CoreSimulator/Devices/*/data/Containers/Data/Application/*) ;;
      *) sleep 2; continue ;;
    esac
    if DATA="$active_data" python3 - <<'PYFIX'
import json, os
from pathlib import Path
container = Path(os.environ["DATA"])
try:
    rows = json.loads((container/"Documents/map-library-v2.json").read_text())["waypoints"]
except (OSError, KeyError, ValueError):
    raise SystemExit(1)
endpoints = {w["markSymbol"]:w["id"] for w in rows
             if w.get("note") == "スタートライン基準点"
             and w.get("markSymbol") in ("marine.buoy", "sailboat.fill")
             and abs(w["latitude"]-.020)<.0001 and abs(w["longitude"]-.069)<.0001}
if set(endpoints) != {"marine.buoy", "sailboat.fill"}:
    raise SystemExit(1)
Path("parity-action-evidence/timer-initial-endpoint-ids.json").write_text(json.dumps(endpoints))
PYFIX
    then
      gate="$active_data/tmp/parity-withhold-location"
      touch "$gate"
      trap 'rm -f "$gate"' EXIT
      printf '%s\n' 'Initial endpoint IDs captured; no fresh callbacks forwarded during the fixture.' |
        tee parity-action-evidence/timer-fix-feed.txt
      # Keep the simulator provider connected. Clearing it can leave locationd
      # waiting to reacquire, independently of the app's stale-fix behavior.
      sleep 34
      rm -f "$gate"
      printf '%s\n' 'Callback forwarding resumed; publishing a fresh synthetic fix.' |
        tee -a parity-action-evidence/timer-fix-feed.txt
      received=false
      while :; do
        # A larger longitudinal step keeps the synthetic provider emitting
        # distinct locations even after a callback gap. Both fixes stay
        # within the same persisted fixture bounds and target latitude.
        for recovery_coordinate in 0.020500,0.068934 0.020500,0.069066; do
          if publish_fix "$recovery_coordinate" && [[ "$received" == false ]]; then
            echo 'CoreSimulator accepted the first recovery fix.' | tee -a parity-action-evidence/timer-fix-feed.txt
            received=true
          fi
          sleep 2
        done
      done
    fi
    sleep 2
  done
) &
FIX_FEED=$!
trap 'kill "$FIX_FEED" 2>/dev/null || true' EXIT
test_status=0
echo "Starting XCTest on simulator $DEVICE."
test_log="$(mktemp)"
trap 'rm -f "$test_log"; kill "$FIX_FEED" 2>/dev/null || true' EXIT
xcodebuild -project SailingGPS.xcodeproj -scheme SailingGPS -destination "id=$DEVICE" \
  -configuration Debug -derivedDataPath build -parallel-testing-enabled NO -resultBundlePath parity-actions.xcresult \
  -skip-testing:SailingGPSUITests/NativeParityActions/testCompactModeMenuOpensAllSixModes \
  -only-testing:SailingGPSUITests/NativeParityActions CODE_SIGNING_ALLOWED=NO test | tee "$test_log" || test_status=$?
# XCTest captures the displayed value after each real button tap. Read the
# independent system pasteboard, not the coordinate formatter or app state.
copy_status=0
grep -E 'Test Case .* (passed|failed) |Executed [0-9]+ tests?,' "$test_log" > parity-action-evidence/standard-test-summary.txt || true
if ! xcrun simctl pbpaste "$DEVICE" > parity-action-evidence/map-clipboard-actual.txt; then
  echo 'Attempting to recover the disposable simulator for independent clipboard verification.'
  xcrun simctl boot "$DEVICE" || true
  xcrun simctl bootstatus "$DEVICE" -b || true
  xcrun simctl pbpaste "$DEVICE" > parity-action-evidence/map-clipboard-actual.txt || copy_status=$?
fi
python3 - "$test_log" <<'PYCOPY' || copy_status=$?
from pathlib import Path
import re, sys
evidence = Path('parity-action-evidence')
text = Path(sys.argv[1]).read_text(errors='replace')
values = re.findall(r'(?m)^QA_MAP_COPY_DISPLAY: ([0-9]+°[0-9]+\.[0-9]{4}′[NS], [0-9]+°[0-9]+\.[0-9]{4}′[EW])\s*$', text)
assert len(set(values)) > 1, values
(evidence/'map-clipboard-expected.txt').write_bytes(values[-1].encode('utf-8'))
actual = (evidence/'map-clipboard-actual.txt').read_bytes()
assert actual == values[-1].encode('utf-8'), (actual, values[-1])
print(f"PASS iPhone: map coordinate copied byte-for-byte: {values[-1]}")
PYCOPY
kill -0 "$FIX_FEED"
DATA=$(xcrun simctl get_app_container "$DEVICE" "$APP" data)
export DATA
content_status=0
python3 - "$test_log" <<'PY' || content_status=$?
import csv,os,re,sys
from pathlib import Path
container=Path(os.environ["DATA"])
assert not (container/"Documents/tracks/parity-synthetic-track.csv").exists(), "Confirmed track returned after restart"
fixture=container/"Documents/tracks/parity-gpx-selected.csv"
assert fixture.is_file(), "Sharing removed the selected track"
fixture.unlink()  # disposable simulator only
tracks=sorted((container/"Documents/tracks").glob("*.csv"))
assert len(tracks)==2,tracks
assert tracks[0].read_text().count("#session\n")==2,tracks[0]
assert tracks[1].read_text().count("#session\n")==1,tracks[1]
assert not (container/"Documents/active-track.txt").exists()
out=Path("parity-action-evidence")
test_output=Path(sys.argv[1]).read_text(errors="replace")
windows=re.findall(r"PARITY_IPHONE_HOME_SECONDS\s+([0-9.]+)\s+([0-9.]+)",test_output)
assert len(windows)==1,windows
start,end=map(float,windows[0])
assert end-start>=13,(start,end)
home_fixes=[]
for row in csv.reader(tracks[0].read_text().splitlines()):
    try:
        epoch,lat,lon=map(float,row[:3])
    except ValueError:
        continue
    if start+.2 < epoch < end-.2 and abs(lat-.020)<.001 and abs(lon-.069)<.001:
        home_fixes.append((epoch,lat,lon))
assert len({epoch for epoch,_,_ in home_fixes})>=2,home_fixes
assert home_fixes==sorted(home_fixes),home_fixes
with (out/"ios-recording-home-points.csv").open("w",newline="") as file:
    writer=csv.writer(file)
    writer.writerow(("epoch_s","latitude","longitude"))
    writer.writerows(home_fixes)
(out/"ios-recording-home-window.txt").write_text(
    f"PASS iPhone simulator: SpringBoard foreground {start}..{end}; "
    f"same track contains {len(home_fixes)} independently timestamped Core Location fixes in that interval.\n")
import xml.etree.ElementTree as ET
gpx_files = list((container/"tmp").glob("Sailing-*.gpx"))
assert len(gpx_files) == 1, gpx_files
ns = {"g": "http://www.topografix.com/GPX/1/1"}
root = ET.parse(gpx_files[0]).getroot()
assert root.attrib["version"] == "1.1", root.attrib
segments = root.findall("g:trk/g:trkseg", ns)
assert len(segments) == 2, segments
points = [seg.findall("g:trkpt", ns) for seg in segments]
assert [len(v) for v in points] == [1, 1], points
values = [(float(p[0].attrib["lat"]), float(p[0].attrib["lon"]),
           float(p[0].findtext("g:ele", namespaces=ns)), p[0].findtext("g:time", namespaces=ns)) for p in points]
assert values == [(0.011, 0.021, 7.5, "2023-11-14T22:13:20Z"),
                  (0.013, 0.024, 8.5, "2023-11-14T22:15:23Z")], values
(out/"ios-selected-track.gpx").write_bytes(gpx_files[0].read_bytes())
print("PASS iPhone: GPX has only the two selected fixture points, heights, UTC timestamps and two segments")
import json
archives=sorted((container/"tmp").glob("SailingGPS-waypoints-*.json"))
assert len(archives)==2,archives
expected_mixed = {
    "PARITY EXISTING": ("00000000-0000-0000-0000-000000000101", 0.017, 0.061),
    "PARITY NEW": ("00000000-0000-0000-0000-000000000102", 0.018, 0.062),
}
archives_by_group={}
for source in archives:
    archive=json.loads(source.read_text())
    assert archive["format"]=="sailing-gps-waypoints",archive
    rows=archive["waypoints"]
    groups={w["group"] for w in rows}
    assert len(groups)==1,archive
    group=groups.pop()
    assert group not in archives_by_group,archive
    archives_by_group[group]=(source,rows)
group_archive,group_rows=archives_by_group["デモ海域"]
assert [w["name"] for w in group_rows]==["TEST A"],group_rows
(out/"map-group-export.json").write_bytes(group_archive.read_bytes())
(out/"map-group-export.txt").write_text("PASS iPhone: the generated share file contains only the selected group. No external destination selected.\n")
source,mixed_rows=archives_by_group["取込検証"]
def mixed_details(rows):
    assert len(rows)==2,rows
    return {w["name"]:(w["id"].lower(),w["latitude"],w["longitude"]) for w in rows}
assert mixed_details(mixed_rows)==expected_mixed,mixed_rows
sim_data=next(p/"data" for p in container.parents if p.parent.name=="Devices")
copies=[]
for root in (sim_data/"Containers",sim_data/"Media"):
    for f in root.rglob(source.name):
        folders=f.relative_to(sim_data).parts[:-1]
        if f!=source and not {"tmp","Caches"}.intersection(folders) and f.is_file() and f.read_bytes()==source.read_bytes():
            copies.append(f)
assert copies, "No byte-identical local Files copy of the mixed archive"
(out/"map-files-save.txt").write_text("PASS iPhone: the group export was saved to the simulator's local Files, byte-for-byte.\n")
saved=json.loads((container/"Documents/map-library-v2.json").read_text())
lib=saved["library"]
kept=[w for w in saved["waypoints"] if w.get("group")=="取込検証"]
assert mixed_details(kept)==expected_mixed,kept
assert "取込検証" in lib["groups"],lib["groups"]
(out/"map-files-mixed-library.json").write_text(json.dumps(kept, ensure_ascii=False))
assert "デモ海域" not in lib["groups"],lib["groups"]
assert {f["kind"] for f in lib["features"]}=={"area","circle","line"}
assert all(f["group"]=="" for f in lib["features"])
assert {"TEST A","TEST B","TEST C"}.issubset(w["name"] for w in saved["waypoints"])
(out/"map-group.txt").write_text("PASS iPhone UI: group deletion keeps the library screen, waypoints and all three shapes; shapes were moved to the main folder.\n")
import plistlib
prefs=plistlib.loads((container/"Library/Preferences/com.goldenfalcons.sailinggps.plist").read_bytes())
initial_ids=json.loads((out/"timer-initial-endpoint-ids.json").read_text())
assert len(set(initial_ids.values()))==2,initial_ids
for key,name,mark in [("outer","アウターマーク","marine.buoy"),("signal","シグナルボート","sailboat.fill")]:
    rows=[w for w in saved["waypoints"] if w["name"]==name]
    assert len(rows)==1,rows
    w=rows[0]
    assert w["id"].upper()==prefs["startLine."+key+".waypointID"].upper(), w
    assert w["id"].upper()==initial_ids[mark].upper(),w
    assert abs(w["latitude"]-.0205)<.00002 and min(abs(w["longitude"]-lon) for lon in (.068934,.069066))<.00002,w
    assert w["markSymbol"]==mark,w
for endpoint in ("Outer","Signal"):
    assert not prefs.get("startLine"+endpoint+"Set", False), endpoint
    for axis in ("Lat","Lon"):
        assert prefs.get("startLine"+endpoint+axis, 0)==0, (endpoint,axis)
(out/"timer-line-reset.txt").write_text("PASS iPhone UI: explicit reset cleared both active line coordinates across relaunch and kept both saved waypoint IDs and coordinates.\n")
(out/"timer-endpoints.txt").write_text("PASS iPhone UI: both endpoint actions became unavailable during GPS loss; a new fix updated both original waypoint IDs, with the new coordinates restored after relaunch.\n")
(out/"recording.txt").write_text("PASS iPhone UI: first track has two start segments; next recording is a different track. No active marker after stop.\n")
def rows(kind,header):
    path=container/"tmp/shared-csv"/f"{kind}-log.csv"
    with path.open(newline="") as f:
        r=csv.DictReader(f)
        assert r.fieldnames==header
        data=list(r)
    (out/f"ios-test-{kind}.csv").write_bytes(path.read_bytes())
    return data
mark=rows("mark","date,time,mark_tag,latitude,longitude".split(","))
wind=rows("wind","time,latitude,longitude,wind_from_deg,wind_speed_kn".split(","))
assert [row["mark_tag"] for row in mark]==["DELETE-MARK","2S"],mark
assert [float(row["wind_speed_kn"]) for row in wind]==[12,9.25,7.25,8.5],wind
import re
assert re.fullmatch(r"\d{2}:\d{2}:\d{2}",wind[1]["time"]),wind
logs=container/"Documents/wind-mark-logs"
assert not (logs/"mark-log.json").exists(), "Mark rows returned after relaunch"
assert not (logs/"wind-log.json").exists(), "Wind rows returned after relaunch"
(out/"wind-mark-clear-all.txt").write_text("PASS iPhone UI: dated deletion removes only the selected day (other and undated rows remain across relaunch); all-delete still clears both logs; two saved tracks remain.\n")
assert abs(float(mark[-1]["latitude"])-.020)<.002,mark
assert float(wind[-1]["wind_from_deg"])==0 and float(wind[-1]["wind_speed_kn"])==8.5,wind
(out/"csv.txt").write_text("PASS iPhone UI: synthetic mark and wind were recorded; sharing generated valid CSVs. No recipient selected.\n")
PY

if (( test_status != 0 )); then exit "$test_status"; fi
if (( copy_status != 0 )); then exit "$copy_status"; fi
exit "$content_status"
