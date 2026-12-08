#!/usr/bin/env bash
# Run on a disposable Android emulator after capture-android.sh has installed the debug APK.
set -euo pipefail
APP=com.goldenfalcons.sailinggps
tap() {
  local label=$1 coords
  for attempt in {1..8}; do
    coords=$(adb logcat -d -s SailingUiBounds | python3 -c '
import re,sys
rows=re.findall(r"ACTION label="+re.escape(sys.argv[1])+r" bounds=(\d+),(\d+),(\d+),(\d+)",sys.stdin.read())
if rows:
    x1,y1,x2,y2=map(int,rows[-1])
    if x2>x1 and y2>y1: print((x1+x2)//2,(y1+y2)//2)
' "$label")
    if [[ -n $coords ]]; then
      # Coordinate pairs are generated above from integers.
      adb shell input tap $coords
      return
    fi
    sleep 1
  done
  echo "Visible control not found: $label" >&2
  return 1
}
has_log() {
  local label=$1
  for attempt in {1..12}; do
    if adb logcat -d -s SailingGpsLogger | grep -F "$label" > /dev/null; then return; fi
    sleep 1
  done
  echo "Recording transition missing: $label" >&2
  return 1
}
active_session() { adb shell run-as "$APP" cat files/active_track.txt | tr -d '\r\n'; }
adb shell am force-stop "$APP"
adb shell pm grant "$APP" android.permission.ACCESS_BACKGROUND_LOCATION
printf '%s' '<map><int name="displayMode" value="0"/></map>' | adb shell run-as "$APP" sh -c "'cat > shared_prefs/display.xml'"
adb logcat -c
adb shell am start -W -n "$APP/.MainActivity" >/dev/null
tap record-start
has_log 'GPS logging started'
FIRST=$(active_session)
test -n "$FIRST"
adb emu geo fix 0.067 0.018
sleep 2
tap record-pause
has_log 'GPS logging paused'
test "$(active_session)" = "$FIRST"
BEFORE=$(adb shell run-as "$APP" stat -c %s "files/tracks/$FIRST")
adb emu geo fix 0.068 0.019
sleep 2
test "$(adb shell run-as "$APP" stat -c %s "files/tracks/$FIRST")" = "$BEFORE"
tap record-resume
for attempt in {1..6}; do
  adb emu geo fix 0.069 0.020
  sleep 1
  AFTER=$(adb shell run-as "$APP" stat -c %s "files/tracks/$FIRST")
  if (( AFTER > BEFORE )); then break; fi
done
(( AFTER > BEFORE ))
test "$(active_session)" = "$FIRST"
tap record-stop
has_log 'GPS logging stopped'
adb shell run-as "$APP" test ! -e files/active_track.txt
tap record-start
for attempt in {1..8}; do
  SECOND=$(active_session 2>/dev/null || true)
  if [[ -n $SECOND && $SECOND != "$FIRST" ]]; then break; fi
  sleep 1
done
test -n "$SECOND"
test "$SECOND" != "$FIRST"
adb shell run-as "$APP" test -e "files/tracks/$FIRST"
tap record-stop
printf '%s\n' 'PASS Android UI: start, pause (no writes), resume same track, stop, new track retained separately.' > screenshots/android-recording-actions.txt

# Use actual inputs and share buttons, then verify the emitted private CSV before any external receiver is chosen.
for TAB in mark wind; do
  adb shell am force-stop "$APP"
  adb logcat -c
  EXTRA=()
  if [[ $TAB = wind ]]; then EXTRA=(--ez previewWindTab true); fi
  adb shell am start -W -n "$APP/.MainActivity" --ez previewWindMarkLog true "${EXTRA[@]}" >/dev/null
  adb emu geo fix 0.069 0.020
  sleep 2
  if [[ $TAB = mark ]]; then
    tap mark-tag
    adb shell input text 2S
    adb shell input keyevent 4
    tap record-mark
    tap share-marks
  else
    tap wind-direction
    adb shell input text 360
    adb shell input keyevent 4
    tap wind-speed
    adb shell input text 8.5
    adb shell input keyevent 4
    tap record-wind
    tap share-wind
  fi
  for attempt in {1..8}; do
    FILE=$(adb shell run-as "$APP" find cache/shared-csv -name "$TAB-log.csv" 2>/dev/null | tr -d '\r' | tail -n1 || true)
    if [[ -n $FILE ]]; then break; fi
    sleep 1
  done
  test -n "$FILE"
  adb exec-out run-as "$APP" cat "$FILE" > "screenshots/android-test-$TAB.csv"
  adb exec-out screencap -p > "screenshots/Android-$TAB-share.png"
  adb shell input keyevent 4
done
python3 - <<'PY'
import csv
from pathlib import Path
def read(kind, expected):
    with open(f"screenshots/android-test-{kind}.csv", newline="") as f:
        rows = csv.DictReader(f)
        assert rows.fieldnames == expected, rows.fieldnames
        return list(rows)
mark = read("mark", "date,time,mark_tag,latitude,longitude".split(","))
wind = read("wind", "time,latitude,longitude,wind_from_deg,wind_speed_kn".split(","))
assert mark[-1]["mark_tag"] == "2S", mark
assert abs(float(mark[-1]["latitude"]) - .020) < .002, mark
assert float(wind[-1]["wind_from_deg"]) == 0 and float(wind[-1]["wind_speed_kn"]) == 8.5, wind
Path("screenshots/android-csv-actions.txt").write_text("PASS Android UI: record synthetic mark and 360° wind, share each, verify CSV headers and values. No recipient selected.\n")
PY

# Verify a real child-settings switch is usable without another sheet and persists.
adb shell am force-stop "$APP"
printf '%s' '<map><int name="displayMode" value="0"/></map>' | adb shell run-as "$APP" sh -c "'cat > shared_prefs/display.xml'"
adb logcat -c
adb shell am start -W -n "$APP/.MainActivity" --ez previewSettings true >/dev/null
tap '速度・座標・時刻'
sleep 1
adb exec-out screencap -p > screenshots/Android-detailed-settings.png
tap '12時間表示'
sleep 1
adb shell am force-stop "$APP"
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/native-settings.xml
python3 - <<'PY'
import xml.etree.ElementTree as ET
prefs = ET.parse('/tmp/native-settings.xml').getroot()
assert any(n.get('name') == 'twelveHourClock' and n.get('value') == 'true' for n in prefs)
PY

# In signal mode the same date/time form can be cancelled, or schedule a future exact minute.
printf '%s' '<map><int name="displayMode" value="4"/><boolean name="signalHornEnabled" value="false"/></map>' | adb shell run-as "$APP" sh -c "'cat > shared_prefs/display.xml'"
adb logcat -c
adb shell am start -W -n "$APP/.MainActivity" >/dev/null
tap signal-clock
sleep 1
adb exec-out screencap -p > screenshots/Android-signal-schedule.png
adb shell input keyevent 4
sleep 1
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/before-native-schedule.xml
BOOK_BEFORE=$(adb logcat -d -s SailingUiBounds | grep -Fc 'ACTION label=schedule-book' || true)
tap signal-clock
for _ in {1..12}; do
  BOOK_NOW=$(adb logcat -d -s SailingUiBounds | grep -Fc 'ACTION label=schedule-book' || true)
  if (( BOOK_NOW > BOOK_BEFORE )); then break; fi
  sleep 1
done
(( BOOK_NOW > BOOK_BEFORE ))
tap schedule-book
for _ in {1..8}; do
  adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/after-native-schedule.xml
  grep -Fq 'signalElapsedStartAt' /tmp/after-native-schedule.xml && break
  sleep 1
done
adb exec-out screencap -p > screenshots/Android-signal-schedule-after.png
DEVICE_EPOCH=$(adb shell date +%s | tr -d '\r')
export DEVICE_EPOCH
python3 - <<'PY'
import os
import xml.etree.ElementTree as ET
def start(file):
    nodes = ET.parse(file).getroot()
    return next((int(n.get('value')) for n in nodes if n.get('name') == 'signalElapsedStartAt'), None)
assert start('/tmp/before-native-schedule.xml') is None
value = start('/tmp/after-native-schedule.xml')
assert value is not None and value % 60000 == 0 and value > int(os.environ["DEVICE_EPOCH"])*1000, value
PY
printf '%s\n' 'PASS Android UI: inline detailed-settings switch persisted, cancelling did not schedule, confirming scheduled an exact future minute.' > screenshots/android-settings-signal-actions.txt

# Timer controls are a separate app mode; exercise the displayed buttons.
adb shell am force-stop "$APP"
printf '%s' '<map><int name="displayMode" value="3"/></map>' | adb shell run-as "$APP" sh -c "'cat > shared_prefs/display.xml'"
adb logcat -c
adb shell am start -W -n "$APP/.MainActivity" >/dev/null
for minute in 1 3 5 10 1; do tap "timer-preset-$minute"; done
tap timer-toggle
sleep 1
tap timer-align
sleep 1
tap timer-toggle
sleep 1
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/native-timer-paused.xml
tap timer-toggle
sleep 1
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/native-timer-resumed.xml
tap timer-reset
sleep 1
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/native-timer-reset.xml
python3 - <<'PY'
import xml.etree.ElementTree as ET
def data(state):
    return {node.get('name'): node.get('value') for node in ET.parse('/tmp/native-timer-'+state+'.xml').getroot()}
paused, resumed, reset = (data(state) for state in ('paused', 'resumed', 'reset'))
assert paused['startTimerPreset'] == '0', paused
assert 'startTimerEndAt' not in paused and 1 <= int(paused['startTimerPausedSeconds']) <= 60, paused
assert 'startTimerEndAt' in resumed and 'startTimerPausedSeconds' not in resumed, resumed
assert 'startTimerEndAt' not in reset and 'startTimerPausedSeconds' not in reset, reset
PY
printf '%s\n' 'PASS Android UI: all timer presets, align, pause, resume and reset.' > screenshots/android-timer-actions.txt
