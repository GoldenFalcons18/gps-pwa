#!/usr/bin/env bash
# Run on a disposable Android emulator after capture-android.sh has installed the debug APK.
set -Eeuo pipefail
APP=com.goldenfalcons.sailinggps
# Keep precise diagnostics when a shell assertion fails without its own output.
trap 'rc=$?; printf "Android parity action failed at line %s (exit %s)\\n" "$LINENO" "$rc" >&2' ERR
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

# Separate this virtual screen-off smoke test from real-device battery/lock acceptance.
# Use the same running track, sample from the real GPS service, and read it before wake.
case "$(adb get-serialno)" in emulator-*) ;; *) exit 1 ;; esac
python3 - "$APP" "$FIRST" <<'PYOFPARITY'
import csv
from pathlib import Path
import re
import subprocess
import sys
import time

app, track = sys.argv[1:]
assert re.fullmatch(r"[A-Za-z0-9_.-]+\.csv", track), track
output = Path("screenshots")

def adb(*args):
    return subprocess.check_output(("adb", *args), timeout=18).decode().replace("\r", "")

def display_status(phase):
    power = adb("shell", "dumpsys", "power")
    display = adb("shell", "dumpsys", "display")
    primary = [line.strip() for line in display.splitlines()
               if "DisplayInfo{" in line and re.search(r"\bdisplayId\s*[= ]\s*0\b", line)]
    power_hints = [line.strip() for line in power.splitlines()
                   if "Display Power:" in line or "mWakefulness=" in line]
    (output / f"android-recording-display-{phase}.txt").write_text(
        "\n".join(power_hints + primary) + "\n")
    if phase == "before":
        (output / "android-recording-display-baseline-dump.txt").write_text(power + "\n" + display)
    committed = [re.search(r"\bcommittedState\s*[= ]\s*(OFF|ON|DOZE\w*)\b", line)
                 for line in primary]
    committed_states = {m.group(1) for m in committed if m}
    if committed_states:
        return committed_states == {"OFF"}
    return any(re.search(r"Display Power:\s+state=OFF\b", line) for line in power_hints)

def launcher_is_foreground():
    windows = adb("shell", "dumpsys", "activity", "activities")
    resumed = [line.strip() for line in windows.splitlines()
               if re.search(r"\b(topResumedActivity|mResumedActivity|ResumedActivity)\b", line)]
    (output / "android-recording-home-foreground.txt").write_text("\n".join(resumed) + "\n")
    return bool(resumed) and all(app not in line for line in resumed) and any(
        f" {home_package}/" in line for line in resumed)

def read_track():
    return adb("exec-out", "run-as", app, "cat", f"files/tracks/{track}")

def find_point(contents, lat, lon):
    for row in csv.reader(contents.splitlines()):
        try:
            stamp, a, b = int(row[0]), float(row[1]), float(row[2])
        except (IndexError, ValueError):
            continue
        if abs(a-lat) <= .000005 and abs(b-lon) <= .000005:
            return stamp, a, b
    return None

samples = [(0.021, 0.073), (0.022, 0.074)]
deadline = time.monotonic() + 16
while True:
    try:
        before = read_track()
    except subprocess.CalledProcessError:
        before = ""
    if find_point(before, 0.018, 0.067) is not None:
        break
    assert time.monotonic() < deadline, "Foreground baseline fix was not written"
    adb("emu", "geo", "fix", "0.067", "0.018")
    time.sleep(1)
assert all(find_point(before, *point) is None for point in samples), "Synthetic screen-off points already present"
records = []
mode = "home"
try:
    baseline_off = display_status("before")
    adb("shell", "input", "keyevent", "KEYCODE_SLEEP")
    deadline = time.monotonic() + 12
    while not baseline_off and time.monotonic() < deadline:
        if display_status("off-attempt"):
            mode = "display-off"
            break
        time.sleep(.5)
    if mode == "home":
        # If this runner cannot prove its display is off, prove the launcher
        # really came to the foreground instead. Do not claim screen-off coverage.
        (output / "android-recording-display-off-unverified.txt").write_text(
            adb("shell", "dumpsys", "power") + "\n" + adb("shell", "dumpsys", "display"))
        adb("shell", "input", "keyevent", "KEYCODE_WAKEUP")
        adb("shell", "wm", "dismiss-keyguard")
        home = adb("shell", "cmd", "package", "resolve-activity", "--brief",
                   "-a", "android.intent.action.MAIN", "-c", "android.intent.category.HOME").strip().splitlines()
        assert home and "/" in home[-1], home
        home_package = home[-1].split("/", 1)[0]
        adb("shell", "input", "keyevent", "KEYCODE_HOME")
        deadline = time.monotonic() + 15
        while not launcher_is_foreground():
            assert time.monotonic() < deadline, "Could not confirm launcher foreground"
            time.sleep(.5)
    for lat, lon in samples:
        found = None
        deadline = time.monotonic() + 22
        while time.monotonic() < deadline:
            adb("emu", "geo", "fix", f"{lon:.6f}", f"{lat:.6f}")
            time.sleep(1.25)
            snapshot = read_track()
            found = find_point(snapshot, lat, lon)
            if found is not None:
                valid = display_status("off-point") if mode == "display-off" else launcher_is_foreground()
                assert valid, f"Recording app unexpectedly returned to foreground: {mode}"
                records.append(found)
                break
        assert found is not None, f"Track received no synthetic point during {mode}: {lat},{lon}"
    assert records[0][0] < records[1][0], records
    (output / f"android-recording-{mode}-points.csv").write_text(
        "epoch_ms,latitude,longitude\n" + "".join(f"{t},{lat},{lon}\n" for t,lat,lon in records))
    print(f"PASS Android: two dated points saved in the same track during {mode}.")
finally:
    adb("shell", "input", "keyevent", "KEYCODE_WAKEUP")
    adb("shell", "wm", "dismiss-keyguard")
PYOFPARITY
adb shell am start -W -n "$APP/.MainActivity" >/dev/null
test "$(active_session)" = "$FIRST"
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
    python3 - "$APP" <<'PYMARKFORM'
import re, subprocess, sys, time, xml.etree.ElementTree as E
from pathlib import Path

app = sys.argv[1]
remote = "/sdcard/parity-mark-form.xml"
screens = Path("screenshots")

def adb(*args, timeout=13):
    return subprocess.check_output(["adb", *args], timeout=timeout)

def named(nodes, text, enabled=True):
    return next((n for n in nodes if n.get("text") == text
                 and n.get("enabled") == str(enabled).lower()), None)

def field(nodes, value):
    return next((n for n in nodes if n.get("class") == "android.widget.EditText"
                 and n.get("text", "").startswith(value)), None)

def fresh(nodes):
    return next((n for n in nodes if re.fullmatch(
        r"現在地: -?[0-9]+\.[0-9]+, -?[0-9]+\.[0-9]+", n.get("text", ""))), None)

def wait(stage, accept, feed=False):
    deadline = time.monotonic() + 34
    while time.monotonic() < deadline:
        if feed:
            adb("emu", "geo", "fix", "0.069", "0.020")
        try:
            adb("shell", "rm", "-f", remote)
            adb("shell", "uiautomator", "dump", remote)
            data = adb("exec-out", "cat", remote)
            (screens / f"android-mark-{stage}.xml").write_bytes(data)
            nodes = [n for n in E.fromstring(data).iter("node") if n.get("package") == app]
            result = accept(nodes)
            if result is not None:
                return result
        except (subprocess.SubprocessError, E.ParseError):
            pass
        time.sleep(.5)
    (screens / f"Android-mark-{stage}-failed.png").write_bytes(adb("exec-out", "screencap", "-p"))
    raise AssertionError("Mark screen did not reach " + stage)

def touch(node):
    bounds = tuple(map(int, re.findall(r"\d+", node.get("bounds", ""))))
    x1, y1, x2, y2 = bounds
    assert x2 > x1 and y2 > y1, node.attrib
    adb("shell", "input", "tap", str((x1 + x2) // 2), str((y1 + y2) // 2))

record = "現在地のマークを記録"
touch(wait("blank-with-fix", lambda ns: field(ns, "マーク名") if
    fresh(ns) is not None and named(ns, record, False) is not None else None, feed=True))
adb("shell", "input", "text", "2S")
wait("typed", lambda ns: field(ns, "2S"))
adb("shell", "input", "keyevent", "KEYCODE_BACK")
touch(wait("ready", lambda ns: named(ns, record) if
    fresh(ns) is not None and field(ns, "2S") is not None else None, feed=True))
touch(wait("saved", lambda ns: named(ns, "マークCSVを共有") if
    named(ns, "マーク位置を保存しました") is not None
    and named(ns, "記録済み: 1件") is not None else None))
adb("shell", "rm", "-f", remote)
PYMARKFORM
  else
    # Blank speed must not create a row, even with a valid direction and fix.
    tap wind-direction
    adb shell input text 360
    adb shell input keyevent 4
    tap record-wind
    adb shell rm -f /sdcard/wind-empty-speed.xml
    adb shell uiautomator dump /sdcard/wind-empty-speed.xml >/dev/null
    adb exec-out cat /sdcard/wind-empty-speed.xml > screenshots/android-wind-empty-speed.xml
    grep -Fq '風向は0〜360°、風速は0以上の数値を入力してください' screenshots/android-wind-empty-speed.xml
    grep -Fq '記録済み: 0件' screenshots/android-wind-empty-speed.xml
    adb shell run-as "$APP" test ! -e files/wind-mark-logs/wind-log.json
    adb shell am force-stop "$APP"
    adb logcat -c
    adb shell am start -W -n "$APP/.MainActivity" --ez previewWindMarkLog true --ez previewWindTab true >/dev/null
    adb emu geo fix 0.069 0.020
    sleep 2
    tap wind-direction
    adb shell input text 361
    adb shell input keyevent 4
    tap wind-speed
    adb shell input text 8.5
    adb shell input keyevent 4
    tap record-wind
    adb shell rm -f /sdcard/wind-invalid.xml
    adb shell uiautomator dump /sdcard/wind-invalid.xml >/dev/null
    adb exec-out cat /sdcard/wind-invalid.xml > screenshots/android-wind-invalid.xml
    grep -Fq '風向は0〜360°、風速は0以上の数値を入力してください' screenshots/android-wind-invalid.xml
    adb shell run-as "$APP" test ! -e files/wind-mark-logs/wind-log.json
    tap wind-direction
    adb shell input keyevent KEYCODE_MOVE_END
    adb shell input keyevent KEYCODE_DEL
    adb shell input text 0
    adb shell input keyevent 4
    tap record-wind
    tap share-wind
  fi
  for attempt in {1..8}; do
    FILE=$(adb shell run-as "$APP" find cache/shared-csv -name "$TAB-log.csv" 2>/dev/null | tr -d '\r' | tail -n1 || true)
    if [[ -n $FILE ]]; then break; fi
    sleep 1
  done
  if [[ -z $FILE ]]; then
    adb exec-out screencap -p > "screenshots/Android-$TAB-share-missing.png"
    printf '%s CSV was not created after the real share action\n' "$TAB" >&2
    exit 1
  fi
  adb exec-out run-as "$APP" cat "$FILE" > "screenshots/android-test-$TAB.csv"
  adb exec-out screencap -p > "screenshots/Android-$TAB-share.png"
  adb shell input keyevent 4
done
adb shell am force-stop "$APP"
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
assert len(mark)==1 and mark[0]["mark_tag"] == "2S", mark
assert len(wind)==1,wind
assert abs(float(mark[-1]["latitude"]) - .020) < .002, mark
assert float(wind[-1]["wind_from_deg"]) == 0 and float(wind[-1]["wind_speed_kn"]) == 8.5, wind
Path("screenshots/android-csv-actions.txt").write_text("PASS Android UI: record synthetic mark and 360° wind, share each, verify CSV headers and values. No recipient selected.\n")
PY

# Verify the scope of the app-owned destructive action, using live controls.
clear_logs_ui() {
  local stage=$1 xy
  for _ in {1..8}; do
    adb shell rm -f /sdcard/parity-clear.xml
    adb shell uiautomator dump /sdcard/parity-clear.xml >/dev/null 2>&1 || continue
    adb exec-out cat /sdcard/parity-clear.xml > /tmp/parity-clear.xml
    if xy=$(python3 - "$stage" <<'PYCLEARUI'
import re,sys,xml.etree.ElementTree as ET
stage=sys.argv[1]
nodes=[n for n in ET.parse("/tmp/parity-clear.xml").iter("node")
       if n.get("package")=="com.goldenfalcons.sailinggps"]
title=any(n.get("text")=="風・マークの記録を全削除しますか？" for n in nodes)
day_title=any(n.get("text")=="選んだ日の記録を削除しますか？" for n in nodes)
if stage in {"empty","after-day"}:
    assert not title and not day_title
    assert any(n.get("text")==("記録済み: 0件" if stage=="empty" else "記録済み: 3件") for n in nodes)
    if stage=="empty": assert any(n.get("text")=="全削除" and n.get("enabled")=="false" for n in nodes)
    sys.exit(0)
if stage in {"open","cancel","confirm"}:
    assert title == (stage!="open") and not day_title
elif stage in {"day-open","day-cancel","day-confirm"}:
    assert not title and day_title == (stage!="day-open")
label={"cancel":"キャンセル","day-cancel":"キャンセル","date-open":"日付を選択",
       "date-select":"2026-01-01","day-open":"選んだ日を削除","day-confirm":"削除"}.get(stage,"全削除")
hits=[n for n in nodes if n.get("text")==label and n.get("enabled")=="true" and (n.get("clickable")=="true" or stage=="date-select")]
assert len(hits)==1,(stage,len(hits))
x1,y1,x2,y2=map(int,re.findall(r"\d+",hits[0].get("bounds","")))
assert x1<x2 and y1<y2
print((x1+x2)//2,(y1+y2)//2)
PYCLEARUI
    ); then
      if [[ -n "$xy" ]]; then adb shell input tap $xy; fi
      return
    fi
    if [[ "$stage" == date-open || "$stage" == open || "$stage" == empty || "$stage" == day-open ]]; then
      read -r clear_width clear_height < <(adb shell wm size | tr -d '\r' | tail -1 | grep -Eo '[0-9]+x[0-9]+' | tr x ' ')
      adb shell input swipe "$((clear_width/2))" "$((clear_height*4/5))" "$((clear_width/2))" "$((clear_height/2))" 300 </dev/null
    fi
    if [[ "$stage" == after-day ]]; then
      read -r clear_width clear_height < <(adb shell wm size | tr -d '\r' | tail -1 | grep -Eo '[0-9]+x[0-9]+' | tr x ' ')
      adb shell input swipe "$((clear_width/2))" "$((clear_height/2))" "$((clear_width/2))" "$((clear_height*4/5))" 300 </dev/null
    fi
  done
  cp /tmp/parity-clear.xml "screenshots/android-clear-$stage-failed.xml" || true
  adb exec-out screencap -p > "screenshots/Android-clear-$stage-failed.png"
  return 1
}
# Seed a past date in both logs, plus legacy dated and undated wind.
for TAB in mark wind; do
  adb exec-out run-as "$APP" cat "files/wind-mark-logs/$TAB-log.json" > "/tmp/day-original-$TAB.json"
done
python3 - <<'PYDAYSEED'
import json,re
from pathlib import Path
for kind in ("mark","wind"):
    saved=json.loads(Path(f"/tmp/day-original-{kind}.json").read_text())
    assert len(saved)==1 and re.fullmatch(r"\d{4}-\d{2}-\d{2}",saved[0]["date"]),saved
    extra=[dict(saved[0],date="2026-01-01",time="10:15:00")]
    if kind=="wind":
        legacy={k:v for k,v in saved[0].items() if k!="date"}
        extra.extend([dict(legacy,time="2026-12-08T23:40:00Z"),dict(legacy,time="17:38:00")])
    Path(f"/tmp/day-seed-{kind}.json").write_text(json.dumps(saved+extra))
    Path(f"/tmp/day-keepers-{kind}.json").write_text(json.dumps(saved+extra[1:]))
PYDAYSEED
for TAB in mark wind; do
  adb shell run-as "$APP" sh -c "'cat > files/wind-mark-logs/$TAB-log.json'" < "/tmp/day-seed-$TAB.json"
done
adb shell am start -W -n "$APP/.MainActivity" --ez previewWindMarkLog true --ez previewWindTab true >/dev/null
adb exec-out run-as "$APP" sha256sum "files/tracks/$FIRST" "files/tracks/$SECOND" > /tmp/tracks-before-clear.txt
clear_logs_ui date-open
clear_logs_ui date-select
clear_logs_ui day-open
clear_logs_ui day-cancel
for TAB in mark wind; do
  adb exec-out run-as "$APP" cat "files/wind-mark-logs/$TAB-log.json" > "/tmp/day-cancelled-$TAB.json"
  cmp "/tmp/day-seed-$TAB.json" "/tmp/day-cancelled-$TAB.json"
done
clear_logs_ui day-open
clear_logs_ui day-confirm
clear_logs_ui after-day
adb shell am force-stop "$APP"
adb shell am start -W -n "$APP/.MainActivity" --ez previewWindMarkLog true --ez previewWindTab true >/dev/null
clear_logs_ui after-day
for TAB in mark wind; do
  adb exec-out run-as "$APP" cat "files/wind-mark-logs/$TAB-log.json" > "screenshots/android-day-keepers-$TAB.json"
done
python3 - <<'PYDAYVERIFY'
import json
from pathlib import Path
for kind in ("mark","wind"):
    before=json.loads(Path(f"/tmp/day-keepers-{kind}.json").read_text())
    after=json.loads(Path(f"screenshots/android-day-keepers-{kind}.json").read_text())
    assert before==after,(kind,before,after)
PYDAYVERIFY
printf '%s\n' 'PASS Android UI: daily recording stores a date; cancel preserves both files; dated deletion retains other days and undated rows across restart.' > screenshots/android-wind-mark-day.txt

adb exec-out run-as "$APP" sha256sum files/wind-mark-logs/mark-log.json files/wind-mark-logs/wind-log.json > /tmp/logs-before-cancel.txt
clear_logs_ui open
clear_logs_ui cancel
adb exec-out run-as "$APP" sha256sum files/wind-mark-logs/mark-log.json files/wind-mark-logs/wind-log.json > /tmp/logs-after-cancel.txt
cmp /tmp/logs-before-cancel.txt /tmp/logs-after-cancel.txt
clear_logs_ui open
adb exec-out screencap -p > screenshots/Android-wind-mark-clear-all.png
clear_logs_ui confirm
clear_logs_ui empty
adb shell am force-stop "$APP"
adb shell am start -W -n "$APP/.MainActivity" --ez previewWindMarkLog true >/dev/null
clear_logs_ui empty
adb shell run-as "$APP" test ! -e files/wind-mark-logs/mark-log.json
adb shell run-as "$APP" test ! -e files/wind-mark-logs/wind-log.json
adb exec-out run-as "$APP" sha256sum "files/tracks/$FIRST" "files/tracks/$SECOND" > /tmp/tracks-after-clear.txt
cmp /tmp/tracks-before-clear.txt /tmp/tracks-after-clear.txt
printf '%s\n' 'PASS Android UI: cancellation kept both logs byte-identical; confirm cleared both across relaunch; both track files byte-identical.' > screenshots/android-wind-mark-clear-all.txt

# Verify a real child-settings switch is usable without another sheet and persists.
adb shell am force-stop "$APP"
printf '%s' '<map><int name="displayMode" value="0"/></map>' | adb shell run-as "$APP" sh -c "'cat > shared_prefs/display.xml'"
adb logcat -c
adb shell am start -W -n "$APP/.MainActivity" --ez previewSettings true >/dev/null
# Read controls from the active dialog, not stale layout coordinates.
tap_settings_control() {
  local title=$1 stage=$2 coords x y
  for _ in {1..7}; do
    adb shell rm -f /sdcard/gps-parity-settings.xml
    adb shell uiautomator dump /sdcard/gps-parity-settings.xml >/dev/null || true
    adb exec-out cat /sdcard/gps-parity-settings.xml > "screenshots/android-settings-$stage.xml" 2>/dev/null || true
    if coords=$(python3 - "$title" "screenshots/android-settings-$stage.xml" <<'PYSETTINGSUI'
import re, sys, xml.etree.ElementTree as E
title, path = sys.argv[1:]
try:
    root = E.parse(path).getroot()
except E.ParseError:
    sys.exit(1)
parents = {c:p for p in root.iter() for c in p}
for n in root.iter('node'):
    if n.get('package') != 'com.goldenfalcons.sailinggps' or title not in (n.get('text'), n.get('content-desc')):
        continue
    while n.tag == 'node' and n.get('package') == 'com.goldenfalcons.sailinggps':
        if n.get('clickable') == 'true' and n.get('enabled') == 'true':
            coords = re.findall(r'\d+', n.get('bounds', ''))
            if len(coords) == 4:
                x1, y1, x2, y2 = map(int, coords)
                if x2 > x1 and y2 > y1:
                    print((x1+x2)//2, (y1+y2)//2)
                    sys.exit(0)
        if n not in parents:
            break
        n = parents[n]
sys.exit(1)
PYSETTINGSUI
    ); then
      read -r x y <<< "$coords"
      adb shell input tap "$x" "$y"
      return
    fi
    sleep 1
  done
  adb exec-out screencap -p > "screenshots/Android-settings-$stage-failed.png"
  echo "Could not find a live settings control: $title" >&2
  return 1
}
tap_settings_control '速度・座標・時刻' section
tap_settings_control '12時間表示' twelve-hour
settings_saved=false
for _ in {1..10}; do
  adb exec-out run-as "$APP" cat shared_prefs/display.xml > screenshots/android-settings-before-restart.xml
  if grep -Eq 'name="twelveHourClock"[[:space:]]+value="true"' screenshots/android-settings-before-restart.xml; then
    settings_saved=true
    break
  fi
  sleep 1
done
adb exec-out screencap -p > screenshots/Android-detailed-settings.png
[[ $settings_saved == true ]] || { echo '12-hour switch did not persist before restarting' >&2; exit 1; }
adb shell am force-stop "$APP"
adb shell am start -W -n "$APP/.MainActivity" >/dev/null
adb exec-out run-as "$APP" cat shared_prefs/display.xml > screenshots/android-settings-after-restart.xml
python3 - <<'PY'
import xml.etree.ElementTree as ET
prefs = ET.parse('screenshots/android-settings-after-restart.xml').getroot()
assert any(n.get('name') == 'twelveHourClock' and n.get('value') == 'true' for n in prefs)
PY
adb shell am force-stop "$APP"
printf '%s\n' 'PASS Android settings: 12-hour switch saved and survived relaunch.' > screenshots/android-settings-actions.txt

# In signal mode the same date/time form can be cancelled, or schedule a future exact minute.
printf '%s' '<map><int name="displayMode" value="4"/><boolean name="signalHornEnabled" value="false"/></map>' | adb shell run-as "$APP" sh -c "'cat > shared_prefs/display.xml'"
adb logcat -c
adb shell am start -W -n "$APP/.MainActivity" >/dev/null
# Resolve from the active UI each time. Logged layout coordinates can refer
# to the previous dialog window and hit the underlying app menu instead.
signal_booking_control() {
  local stage=$1 attempt xy
  for attempt in {1..8}; do
    adb shell rm -f /sdcard/parity-booking.xml
    adb shell uiautomator dump /sdcard/parity-booking.xml >/dev/null 2>&1 || continue
    adb exec-out cat /sdcard/parity-booking.xml > "/tmp/android-booking-$stage.xml"
    if xy=$(python3 - "$stage" "/tmp/android-booking-$stage.xml" <<'PYBOOKUI'
import re,sys,xml.etree.ElementTree as ET
stage,path=sys.argv[1:]
nodes=[n for n in ET.parse(path).iter("node")
       if n.get("package")=="com.goldenfalcons.sailinggps"]
title=any(n.get("text")=="開始時刻を予約" for n in nodes)
if stage=="open":
    assert not title
    found=[n for n in nodes if n.get("resource-id","").endswith("/btnSignalReset")]
elif stage in {"cancel","confirm"}:
    assert title
    label={"cancel":"キャンセル","confirm":"予約"}[stage]
    found=[n for n in nodes if n.get("text")==label]
else:
    assert not title
    assert any(n.get("resource-id","").endswith("/btnSignalStart") and
               n.get("text")=="クラス旗待ち（取消）" for n in nodes)
    sys.exit(0)
found=[n for n in found if n.get("enabled")=="true" and n.get("clickable")=="true"]
assert len(found)==1,(stage,len(found))
x1,y1,x2,y2=map(int,re.findall(r"\d+",found[0].get("bounds","")))
assert x1<x2 and y1<y2
print((x1+x2)//2,(y1+y2)//2)
PYBOOKUI
    ); then
      printf '%s\n' "$xy"
      return
    fi
  done
  cp "/tmp/android-booking-$stage.xml" "screenshots/android-booking-$stage-failed.xml" || true
  adb exec-out screencap -p > "screenshots/Android-booking-$stage-failed.png"
  return 1
}
booking_xy=$(signal_booking_control open)
adb shell input tap $booking_xy
booking_xy=$(signal_booking_control cancel)
adb exec-out screencap -p > screenshots/Android-signal-schedule.png
adb shell input tap $booking_xy
booking_xy=$(signal_booking_control open)
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/before-native-schedule.xml
adb shell input tap $booking_xy
booking_xy=$(signal_booking_control confirm)
adb shell input tap $booking_xy
signal_booking_control closed >/dev/null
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

# Match iPhone horn setting order and ticks without making any audible signal.
adb shell am force-stop "$APP"
printf '%s' '<map><int name="displayMode" value="4"/><boolean name="signalHornEnabled" value="false"/><int name="signalHornVolume" value="83"/><int name="signalShortHornMs" value="3150"/><int name="signalHornMs" value="5150"/><int name="signalGapMs" value="1150"/></map>' |
  adb shell run-as "$APP" sh -c "'cat > shared_prefs/display.xml'"
read -r horn_width horn_height < <(adb shell wm size | tr -d '\r' | tail -1 | grep -Eo '[0-9]+x[0-9]+' | tr x ' ')
horn_dump() {
  adb shell rm -f /sdcard/horn-parity-ui.xml
  adb shell uiautomator dump /sdcard/horn-parity-ui.xml >/dev/null 2>&1 || true
  adb exec-out cat /sdcard/horn-parity-ui.xml > /tmp/horn-parity-ui.xml 2>/dev/null || true
}
horn_screen() {
  local target=$1
  for _ in {1..6}; do
    horn_dump
    if python3 - "$target" "$horn_height" <<'PYHORNUI'
import re, sys, xml.etree.ElementTree as ET
target, height = sys.argv[1], int(sys.argv[2])
try:
    all_nodes = list(ET.parse('/tmp/horn-parity-ui.xml').iter('node'))
    assert any(n.get('package') == 'com.goldenfalcons.sailinggps' for n in all_nodes), 'app not in foreground'
    nodes = {n.get('resource-id','').split('/')[-1]: n for n in all_nodes}
    def bounds(name):
        x1, y1, x2, y2 = map(int, re.findall(r'\d+', nodes[name].get('bounds','')))
        assert x2 > x1 and 0 < y1 < y2 < height, (name,y1,y2)
        return x1,y1,x2,y2
    if target == 'toggle':
        x1,y1,x2,y2 = bounds('btnSignalHornSettingsToggle')
        print((x1+x2)//2,(y1+y2)//2)
    else:
        order = ['signalVolume','signalShortHorn','signalHornLength','signalGap']
        boxes = [bounds(name) for name in order]
        assert all(a[3] <= b[1] for a,b in zip(boxes,boxes[1:])), boxes
        assert [nodes[name].get('content-desc') for name in order] == ['音量','短音','長音','連発間隔']
        assert nodes['signalHornEnabled'].get('checked') == 'false'
        labels = ['tvSignalVolume','tvSignalShortHorn','tvHornLength','tvSignalGap']
        assert all(nodes[name].get('text') for name in labels)
        if target == 'legacy':
            assert [nodes[name].get('text') for name in labels] == ['83%','3.15秒','5.15秒','1.15秒']
        # UIAutomator can report a slider underneath the emulator navigation bar.
        # Scroll its touch point clear of that strip before issuing any gesture.
        safe_bottom = height * 93 // 100
        for name, (x1,y1,x2,y2) in zip(order, boxes):
            assert (y1+y2)//2 < safe_bottom, ('scroll clear of navigation',name,y1,y2,safe_bottom)
        for x1,y1,x2,y2 in boxes:
            print(x1+(x2-x1)//4,(y1+y2)//2,x1+(x2-x1)*3//4)
except (AssertionError,ET.ParseError,KeyError,ValueError) as error:
    print(f'Horn screen not ready ({target}): {error}', file=sys.stderr)
    sys.exit(1)
PYHORNUI
    then return; fi
    if grep -Fq "package=\"$APP\"" /tmp/horn-parity-ui.xml; then
      # Start in the label column so a seek bar cannot capture vertical scrolling.
      adb shell input swipe "$((horn_width/10))" "$((horn_height*3/4))" "$((horn_width/10))" "$((horn_height/2))" 350 </dev/null
    fi
  done
  adb logcat -d -b crash > screenshots/android-horn-crash.log || true
  cp /tmp/horn-parity-ui.xml screenshots/android-horn-ui-failure.xml
  adb exec-out screencap -p > screenshots/Android-horn-settings-failure.png
  return 1
}
adb shell am start -W -n "$APP/.MainActivity" >/dev/null
horn_toggle=$(horn_screen toggle)
read -r horn_x horn_y <<< "$horn_toggle"
adb shell input tap "$horn_x" "$horn_y"
horn_screen legacy >/dev/null
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/horn-legacy.xml
# Resolve against the foreground after each edit. Never reuse stale screen
# coordinates or scroll the launcher if an earlier gesture left the app.
horn_keys=(signalHornVolume signalShortHornMs signalHornMs signalGapMs)
for horn_index in 0 1 2 3; do
  horn_coords=$(horn_screen display)
  mapfile -t horn_points <<< "$horn_coords"
  [[ ${#horn_points[@]} -eq 4 ]]
  read -r horn_x horn_y horn_end <<< "${horn_points[horn_index]}"
  echo "Moving ${horn_keys[horn_index]}: $horn_x,$horn_y to $horn_end,$horn_y"
  adb shell input swipe "$horn_x" "$horn_y" "$horn_end" "$horn_y" 300 </dev/null
  horn_screen display >/dev/null
  adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/horn-current.xml
  python3 - "${horn_keys[horn_index]}" <<'PYHORNSLIDER'
import sys, xml.etree.ElementTree as ET
key=sys.argv[1]
def value(kind):
    return next(int(n.get('value')) for n in ET.parse('/tmp/horn-'+kind+'.xml').getroot() if n.get('name')==key)
old,new=value('legacy'),value('current')
print(key, old, '->', new)
assert new!=old, (key,old,new)
PYHORNSLIDER
done
adb exec-out screencap -p > screenshots/Android-horn-settings.png
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/horn-edited.xml
adb shell am force-stop "$APP"
adb shell am start -W -n "$APP/.MainActivity" >/dev/null
echo 'Checking expanded horn settings after app restart'
horn_screen display >/dev/null
cp /tmp/horn-parity-ui.xml screenshots/android-horn-ui.xml
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/horn-reopened.xml
python3 - <<'PYHORNPREF'
import xml.etree.ElementTree as ET
def prefs(kind):
    return {n.get('name'):n.get('value') for n in ET.parse('/tmp/horn-'+kind+'.xml').getroot()}
legacy={'signalHornVolume':83,'signalShortHornMs':3150,'signalHornMs':5150,'signalGapMs':1150}
baseline,edited,reopened=[prefs(kind) for kind in ['legacy','edited','reopened']]
assert all(int(baseline[key]) == value for key,value in legacy.items()), baseline
for key,old in legacy.items():
    value=int(edited[key])
    low,high,step=(0,100,5) if key=='signalHornVolume' else (100,3000 if key=='signalGapMs' else 10000,100)
    assert low <= value <= high and (value-low)%step==0 and value!=old, (key,value)
    assert int(reopened[key]) == value, (key,reopened)
assert all(p['signalHornEnabled']=='false' for p in (baseline,edited,reopened))
PYHORNPREF
printf '%s\n' 'PASS Android UI: horn settings order and four slider steps; legacy values unchanged on open; edits persisted after restart; sound remained disabled.' > screenshots/android-horn-actions.txt

# Seed the same completed race for each flag scenario. SharedPreferences can
# restore a stale .bak after the previous process was force-stopped mid-write.
seed_completed_signal_race() {
  local now fixture scenario=$1 attempt
  adb shell am force-stop "$APP"
  now=$(adb shell date +%s | tr -d '\r')
  printf -v fixture '<map><int name="displayMode" value="4"/><boolean name="signalHornEnabled" value="false"/><long name="signalPausedAtMs" value="%s"/><long name="signalPausedElapsedMs" value="3600000"/></map>' "$((now*1000))"
  printf '%s' "$fixture" |
    adb shell run-as "$APP" sh -c "'cd shared_prefs && cat > display.xml.parity && mv display.xml.parity display.xml && rm -f display.xml.bak'"
  adb exec-out run-as "$APP" cat shared_prefs/display.xml > "/tmp/android-$scenario-seeded.xml"
  cmp -s <(printf '%s' "$fixture") "/tmp/android-$scenario-seeded.xml"
  adb shell am start -W -n "$APP/.MainActivity" >/dev/null
  for attempt in {1..6}; do
    if adb exec-out run-as "$APP" cat shared_prefs/display.xml > "screenshots/android-$scenario-launched.xml" &&
       grep -Eq 'name="signalPausedElapsedMs" value="3600000"' "screenshots/android-$scenario-launched.xml"; then
      return
    fi
    sleep 1
  done
  echo "Completed race fixture was not retained after launch: $scenario" >&2
  return 1
}
# Exercise N flag through native controls after a synthetic completed race.
seed_completed_signal_race n-flag
abandon_screen() {
  local stage=$1 coords row
  for _ in {1..6}; do
    horn_dump
    if coords=$(python3 - "$stage" "$horn_width" "$horn_height" <<'PYNFLAG'
import re, sys, xml.etree.ElementTree as ET
stage, width, height = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
try:
    nodes = {n.get('resource-id','').split('/')[-1]: n
             for n in ET.parse('/tmp/horn-parity-ui.xml').iter('node')
             if n.get('package') == 'com.goldenfalcons.sailinggps'}
    def label(key):
        return nodes[key].get('text','')
    def center(key):
        node=nodes[key]
        assert node.get('enabled') == 'true', key
        x1,y1,x2,y2=map(int,re.findall(r'\d+',node.get('bounds','')))
        assert 0<=x1<x2<=width and 0<=y1<y2<height*93//100, (key,node.get('bounds'))
        return ((x1+x2)//2,(y1+y2)//2)
    flag, stop, start = 'btnSignalNFlag','btnSignalStop','btnSignalStart'
    if stage=='ready':
        assert label(flag) == 'すべて中止 N旗', label(flag)
        print(*center(flag))
    elif stage=='raised':
        assert label(flag) == 'N旗 降下' and start not in nodes
        center(stop)
        print(*center(flag))
    elif stage=='lowered':
        assert flag not in nodes and start not in nodes
        title=label('tvSignalTitle')
        assert '再予告信号' in title, title
        clock=label('tvSignalCountdown')
        assert re.fullmatch(r'\d\d:\d\d',clock), clock
        minutes, seconds=map(int,clock.split(':'))
        assert 0 < minutes*60+seconds <= 121, clock
        print(*center(stop))
    elif stage=='stopped':
        assert flag not in nodes and stop not in nodes
        assert label(start)=='開始' and label('tvSignalCountdown')=='--:--'
        center(start)
except (AssertionError,ET.ParseError,KeyError,ValueError) as error:
    print(f'N flag screen not ready ({stage}): {error}',file=sys.stderr)
    sys.exit(1)
PYNFLAG
    ); then printf '%s\n' "$coords"; return; fi
    if [[ "$stage" == ready ]] && grep -Fq "package=\"$APP\"" /tmp/horn-parity-ui.xml; then
      # Scroll the flag row horizontally if N was outside its viewport.
      row=$(python3 -c 'import re,xml.etree.ElementTree as E; n=next(n for n in E.parse("/tmp/horn-parity-ui.xml").iter("node") if n.get("resource-id","").endswith("/signalManualControls")); _,a,_,b=map(int,re.findall(r"\d+",n.get("bounds"))); print((a+b)//2)' 2>/dev/null || true)
      if [[ -n "$row" ]] && ((row<horn_height*93/100)); then
        adb shell input swipe "$((horn_width*4/5))" "$row" "$((horn_width/5))" "$row" 300 </dev/null
      fi
    fi
  done
  cp /tmp/horn-parity-ui.xml "screenshots/android-n-flag-$stage-failed.xml"
  adb exec-out screencap -p > "screenshots/Android-n-flag-$stage-failed.png"
  return 1
}
abandon_xy=$(abandon_screen ready)
adb shell input tap $abandon_xy
abandon_xy=$(abandon_screen raised)
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/android-n-raised.xml
adb exec-out screencap -p > screenshots/Android-n-flag-raised.png
abandon_lowered=$(adb shell date +%s | tr -d '\r')
adb shell input tap $abandon_xy
abandon_xy=$(abandon_screen lowered)
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/android-n-lowered.xml
cp /tmp/horn-parity-ui.xml screenshots/android-n-flag-restart.xml
adb exec-out screencap -p > screenshots/Android-n-flag-restart.png
adb shell input tap $abandon_xy
abandon_screen stopped >/dev/null
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/android-n-stopped.xml
python3 - "$abandon_lowered" <<'PYNFLAGSAVE'
import sys, xml.etree.ElementTree as ET
def data(stage):
    return {n.get('name'):n.get('value') for n in ET.parse('/tmp/android-n-'+stage+'.xml').getroot()}
raised, lowered, stopped=(data(stage) for stage in ['raised','lowered','stopped'])
assert raised['signalAbandonFlagUp']=='true' and 'signalRestartAt' not in raised, raised
assert lowered['signalAbandonFlagUp']=='false' and lowered['signalRestartMode']=='true', lowered
restart, tap_time=int(lowered['signalRestartAt']),int(sys.argv[1])*1000
assert restart%60000==0 and 57000<=restart-tap_time<=123000, (tap_time,restart)
# Compare the display to the scheduled minute, including midnight wrap.
screen = {n.get('resource-id','').split('/')[-1]: n.get('text')
          for n in ET.parse('screenshots/android-n-flag-restart.xml').iter('node')}
def time_of_day(key):
    hour,minute,second=map(int,screen[key].split(':'))
    return hour*3600+minute*60+second
minutes, seconds=map(int,screen['tvSignalCountdown'].split(':'))
actual=minutes*60+seconds
# Standard restart sequence starts the race 300 seconds after the warning.
expected=(time_of_day('tvSignalStartAt')-300-time_of_day('tvSignalClock'))%86400
assert abs(actual-expected)<=1,(actual,expected,screen['tvSignalTitle'])
assert stopped['signalRestartMode']=='false' and 'signalRestartAt' not in stopped and 'signalPausedAtMs' not in stopped, stopped
assert all(x['signalHornEnabled']=='false' for x in (raised,lowered,stopped))
PYNFLAGSAVE
printf '%s\n' 'PASS Android UI: raise N, block direct restart, lower N, show scheduled warning, stop and reset; horn disabled.' > screenshots/android-n-flag-actions.txt

# Exercise AP cancellation on the emulator through the same real flag button,
# before the scheduled lowering time. Keep the horn disabled throughout.
ap_screen() {
  local stage=$1 coords
  for _ in {1..6}; do
    horn_dump
    if coords=$(python3 - "$stage" "$horn_width" "$horn_height" <<'PYAP'
import re, sys, xml.etree.ElementTree as ET
stage, width, height = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
try:
    nodes = {n.get('resource-id','').split('/')[-1]:n for n in
             ET.parse('/tmp/horn-parity-ui.xml').iter('node')
             if n.get('package')=='com.goldenfalcons.sailinggps'}
    def label(k):
        return nodes[k].get('text','')
    flag='btnSignalPostponement'
    expected={'ready':'AP 掲揚','raised':'AP降下手順を開始','scheduled':'AP降下予約中（取消）',
              'cancelled':'AP降下手順を開始','stop':'AP降下予約中（取消）'}
    assert label(flag)==expected[stage], label(flag)
    assert ('btnSignalStart' in nodes)==(stage=='ready')
    if stage in ('scheduled','stop'):
        assert label('tvSignalTitle').startswith('↓') and 'AP降下' in label('tvSignalTitle')
        assert re.fullmatch(r'\d\d:\d\d',label('tvSignalCountdown'))
    else:
        assert label('tvSignalCountdown')=='--:--'
    node=nodes['btnSignalStop' if stage=='stop' else flag]
    assert node.get('enabled')=='true'
    a,b,c,d=map(int,re.findall(r'\d+',node.get('bounds','')))
    assert 0<=a<c<=width and 0<=b<d<height*93//100
    print((a+c)//2,(b+d)//2)
except (AssertionError, ET.ParseError, KeyError, ValueError) as error:
    print(f'AP screen not ready ({stage}): {error}',file=sys.stderr)
    sys.exit(1)
PYAP
    ); then printf '%s\n' "$coords"; return; fi
  done
  cp /tmp/horn-parity-ui.xml "screenshots/android-ap-$stage-failed.xml"
  adb exec-out screencap -p > "screenshots/Android-ap-$stage-failed.png"
  return 1
}
ap_xy=$(ap_screen ready)
adb shell input tap $ap_xy
ap_xy=$(ap_screen raised)
adb shell input tap $ap_xy
ap_xy=$(ap_screen scheduled)
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/android-ap-scheduled.xml
adb exec-out screencap -p > screenshots/Android-ap-scheduled.png
adb shell input tap $ap_xy
ap_xy=$(ap_screen cancelled)
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/android-ap-cancelled.xml
adb shell input tap $ap_xy
ap_xy=$(ap_screen stop)
adb shell input tap $ap_xy
ap_screen ready >/dev/null
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/android-ap-stopped.xml
python3 - <<'PYAPSTATE'
import xml.etree.ElementTree as ET
def data(stage):
    return {n.get('name'):n.get('value') for n in ET.parse(f'/tmp/android-ap-{stage}.xml').getroot()}
s,c,r=(data(stage) for stage in ('scheduled','cancelled','stopped'))
assert s['signalPostponementFlagUp']=='true' and s['signalRestartMode']=='true',s
assert int(s['signalPostponementWarningAtMs'])-int(s['signalPostponementLowerAtMs'])==60000,s
assert s['signalPostponementWarningAtMs']==s['signalRestartAt'],s
assert c['signalPostponementFlagUp']=='true' and c['signalRestartMode']=='false',c
assert c['signalOrangeRaisedAtMs']==s['signalOrangeRaisedAtMs'],c
assert r['signalPostponementFlagUp']=='false',r
assert all(k not in x for x in (c,r) for k in ('signalPostponementWarningAtMs','signalPostponementLowerAtMs')), (c,r)
assert all(x['signalHornEnabled']=='false' for x in (s,c,r))
PYAPSTATE
printf '%s\n' 'PASS Android UI: raise AP, schedule lowering, cancel with AP still raised, schedule again and stop. Horn disabled.' > screenshots/android-ap-actions.txt

# Exercise both recall flags after the same synthetic completed race as the N test.
seed_completed_signal_race recall
recall_screen() {
  local stage=$1 coords
  for _ in {1..6}; do
    horn_dump
    if coords=$(python3 - "$stage" "$horn_width" "$horn_height" <<'PYRECALL'
import re,sys,xml.etree.ElementTree as ET
stage, width, height=sys.argv[1],int(sys.argv[2]),int(sys.argv[3])
try:
    nodes={n.get('resource-id','').split('/')[-1]:n for n in
           ET.parse('/tmp/horn-parity-ui.xml').iter('node')
           if n.get('package')=='com.goldenfalcons.sailinggps'}
    def label(k):
        return nodes[k].get('text','')
    x,g,start,stop='btnSignalIndividualRecall','btnSignalGeneralRecall','btnSignalStart','btnSignalStop'
    if stage=='x-ready':
        assert label(x)=='個別リコール X旗'
        key=x
    elif stage in ('x-down-button','general-ready'):
        assert label(x)=='X旗 降下' and label('tvSignalCountdown')=='--:--'
        assert label(g)=='ゼネラルリコール'
        key=x if stage=='x-down-button' else g
    elif stage=='general-down-button':
        assert label(g)=='第一代表旗 降下' and x not in nodes and start not in nodes
        key=g
    elif stage=='pending':
        assert g not in nodes and start not in nodes
        assert '再予告信号' in label('tvSignalTitle')
        assert re.fullmatch(r'\d\d:\d\d',label('tvSignalCountdown'))
        key=stop
    else:
        assert g not in nodes and x not in nodes and stop not in nodes
        assert label(start)=='開始' and label('tvSignalCountdown')=='--:--'
        key=start
    node=nodes[key]
    assert node.get('enabled')=='true'
    a,b,c,d=map(int,re.findall(r'\d+',node.get('bounds','')))
    assert 0<=a<c<=width and 0<=b<d<height*93//100
    print((a+c)//2,(b+d)//2)
except (AssertionError,ET.ParseError,KeyError,ValueError) as error:
    print(f'Recall screen not ready ({stage}): {error}',file=sys.stderr)
    sys.exit(1)
PYRECALL
    ); then printf '%s\n' "$coords"; return; fi
  done
  cp /tmp/horn-parity-ui.xml "screenshots/android-recall-$stage-failed.xml"
  adb exec-out screencap -p > "screenshots/Android-recall-$stage-failed.png"
  return 1
}
recall_xy=$(recall_screen x-ready)
adb shell input tap $recall_xy
recall_xy=$(recall_screen x-down-button)
adb exec-out screencap -p > screenshots/Android-individual-recall.png
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/android-recall-x.xml
adb shell input tap $recall_xy
recall_xy=$(recall_screen x-ready)
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/android-recall-x-lowered.xml
adb shell input tap $recall_xy
recall_xy=$(recall_screen general-ready)
adb shell input tap $recall_xy
recall_xy=$(recall_screen general-down-button)
adb exec-out screencap -p > screenshots/Android-general-recall.png
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/android-recall-general.xml
recall_lowered=$(adb shell date +%s | tr -d '\r')
adb shell input tap $recall_xy
recall_xy=$(recall_screen pending)
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/android-recall-pending.xml
adb shell input tap $recall_xy
recall_screen stopped >/dev/null
python3 - "$recall_lowered" <<'PYRECALLSTATE'
import sys,xml.etree.ElementTree as ET
def data(k):
    return {n.get('name'):n.get('value') for n in ET.parse(f'/tmp/android-recall-{k}.xml').getroot()}
x,d,g,p=(data(k) for k in ('x','x-lowered','general','pending'))
assert x['signalIndividualRecallFlagUp']=='true' and d['signalIndividualRecallFlagUp']=='false', (x,d)
assert int(d.get('signalRestartAt','0'))==0,d
assert g['signalGeneralRecallFlagUp']=='true' and g['signalIndividualRecallFlagUp']=='false',g
assert p['signalGeneralRecallFlagUp']=='false' and p['signalRestartMode']=='true',p
restart=int(p['signalRestartAt'])
assert restart%60000==0 and 57000<=restart-int(sys.argv[1])*1000<=123000,restart
assert all(s['signalHornEnabled']=='false' for s in (x,d,g,p))
PYRECALLSTATE
printf '%s\n' 'PASS Android UI: X raised/lowered, general recall clears X, lowering first substitute schedules the warning, and Stop cancels the restart. Horn disabled.' > screenshots/android-recall-actions.txt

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
tap timer-toggle
# Check that the actual deadline was set roughly one minute away, not a synthetic finished state.
sleep 1
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/native-timer-finishing.xml
export ANDROID_TIMER_NOW=$(adb shell date +%s | tr -d '\r')
python3 - <<'PYTIMER'
import os, xml.etree.ElementTree as ET
root = ET.parse('/tmp/native-timer-finishing.xml').getroot()
deadline = next(int(n.get('value')) for n in root if n.get('name') == 'startTimerEndAt')
assert 48000 <= deadline - 1000 * int(os.environ["ANDROID_TIMER_NOW"]) <= 61000, deadline
PYTIMER
timer_shows_start() {
  python3 - <<'PYTIMERUI'
import sys, xml.etree.ElementTree as ET
try:
    nodes = ET.parse('/tmp/android-timer-finished.xml').iter('node')
    seen = any(n.get('text') == 'START!' and
               n.get('resource-id') == 'com.goldenfalcons.sailinggps:id/tvStartCountdown' for n in nodes)
except ET.ParseError:
    seen = False
sys.exit(0 if seen else 1)
PYTIMERUI
}
sleep 56
for _ in {1..8}; do
  adb shell rm -f /sdcard/timer-finished.xml
  adb shell uiautomator dump /sdcard/timer-finished.xml >/dev/null || true
  adb exec-out cat /sdcard/timer-finished.xml > /tmp/android-timer-finished.xml || true
  if timer_shows_start; then break; fi
  sleep 2
done
timer_shows_start || { echo 'The timer did not reach START!' >&2; exit 1; }
adb exec-out screencap -p > screenshots/Android-timer-finished.png
tap timer-reset
printf '%s\n' 'PASS Android UI: all timer presets, align, pause, resume, actual countdown to START!, and reset.' > screenshots/android-timer-actions.txt
# Feed different fixes through the emulator's actual location provider. The
# same two app buttons must update the original waypoint IDs, not append more.
capture_timer_endpoint() {
  local kind=$1 label=$2 lat=$3 lon=$4 stage=$5
  for _ in {1..8}; do
    adb emu geo fix "$lon" "$lat" >/dev/null
    sleep 2
    tap "$label"
    sleep 1
    adb exec-out run-as "$APP" cat shared_prefs/display.xml > "/tmp/timer-endpoint-$stage-display.xml"
    adb exec-out run-as "$APP" cat shared_prefs/waypoints.xml > "/tmp/timer-endpoint-$stage-library.xml"
    if python3 - "$kind" "$lat" "$lon" "$stage" <<'PYENDPOINT'
import json, pathlib, sys, xml.etree.ElementTree as ET
kind, lat, lon, stage = sys.argv[1:]
def rows(suffix):
    return {n.get('name'): (n.text or n.get('value')) for n in
            ET.parse(f'/tmp/timer-endpoint-{stage}-{suffix}.xml').getroot()}
display, library = rows('display'), rows('library')
ident = display.get('startLine.' + kind + '.waypointId')
items = [w for w in json.loads(library.get('items', '[]')) if w['id'] == ident]
if len(items) != 1 or abs(items[0]['lat']-float(lat)) > .00001 or abs(items[0]['lon']-float(lon)) > .00001:
    sys.exit(1)
pathlib.Path(f'/tmp/timer-endpoint-{stage}.json').write_text(json.dumps(items[0]))
PYENDPOINT
    then return 0; fi
  done
  echo "The timer waypoint did not save the live fix ($stage)." >&2
  adb exec-out screencap -p > "screenshots/Android-timer-endpoint-$stage-failed.png"
  return 1
}
capture_timer_endpoint outer timer-outer-mark 0.012 0.021 outer-created
capture_timer_endpoint signal timer-signal-boat 0.017 0.031 signal-created
capture_timer_endpoint outer timer-outer-mark 0.013 0.022 outer-updated
capture_timer_endpoint signal timer-signal-boat 0.018 0.032 signal-updated
python3 - <<'PYENDPOINTIDS'
import json
from pathlib import Path
def read(stage):
    return json.loads(Path('/tmp/timer-endpoint-'+stage+'.json').read_text())
for kind, name, mark in [('outer', 'アウターマーク', 'symbol:marine.buoy'), ('signal', 'シグナルボート', 'symbol:sailboat.fill')]:
    a, b = read(kind+'-created'), read(kind+'-updated')
    assert a['id']==b['id'] and (a['lat'],a['lon'])!=(b['lat'],b['lon']), (a,b)
    assert b['name']==name and b['archiveMark']==mark, b
PYENDPOINTIDS
printf '%s\n' 'PASS Android UI: two live start-line fixes were stored and then updated with different coordinates under the same waypoint IDs.' > screenshots/android-timer-endpoints.txt

# Withdraw the emulated provider after a valid fix. Disabled UI alone is not
# enough: taps while disconnected must also leave the saved endpoints untouched.
timer_capture_enabled() {
  local expected=$1
  adb shell rm -f /sdcard/timer-gps-state.xml
  adb shell uiautomator dump /sdcard/timer-gps-state.xml >/dev/null || true
  adb exec-out cat /sdcard/timer-gps-state.xml > /tmp/android-timer-gps-state.xml 2>/dev/null || true
  python3 - "$expected" <<'PYGPSUI'
import sys, xml.etree.ElementTree as ET
ids = {'btnCaptureOuterMark', 'btnCaptureSignalBoat'}
try:
    states = {n.get('resource-id', '').rsplit('/', 1)[-1]: n.get('enabled')
              for n in ET.parse('/tmp/android-timer-gps-state.xml').iter('node')}
except ET.ParseError:
    sys.exit(1)
sys.exit(0 if all(states.get(k) == sys.argv[1] for k in ids) else 1)
PYGPSUI
}
wait_timer_capture() {
  for _ in {1..10}; do
    if [[ $1 = true ]]; then adb emu geo fix 0.032 0.018 >/dev/null; fi
    if timer_capture_enabled "$1"; then return 0; fi
    sleep 1
  done
  echo "Expected both timer capture buttons enabled=$1" >&2
  adb exec-out screencap -p > "screenshots/Android-timer-gps-$1-failed.png"
  return 1
}
case "$(adb get-serialno)" in emulator-*) ;; *) echo 'GPS interruption requires a disposable emulator' >&2; exit 1 ;; esac
adb emu geo fix 0.032 0.018 >/dev/null
wait_timer_capture true
(
  trap 'adb shell cmd location set-location-enabled true >/dev/null || true' EXIT
  adb shell cmd location set-location-enabled false >/dev/null
  test "$(adb shell cmd location is-location-enabled | tr -d '\r\n')" = false
  wait_timer_capture false
  tap timer-outer-mark
  tap timer-signal-boat
  adb exec-out run-as "$APP" cat shared_prefs/waypoints.xml > /tmp/timer-stale-library.xml
  cmp /tmp/timer-endpoint-signal-updated-library.xml /tmp/timer-stale-library.xml
  adb exec-out screencap -p > screenshots/Android-timer-gps-unavailable.png
)
test "$(adb shell cmd location is-location-enabled | tr -d '\r\n')" = true
adb emu geo fix 0.032 0.018 >/dev/null
wait_timer_capture true
printf '%s\n' 'PASS Android UI: both endpoint controls disabled after the emulator lost location; taps left waypoints unchanged; controls restored when fixes resumed.' > screenshots/android-timer-gps-outage.txt

# Reset only the active line and timer, not the saved map data.
tap timer-preset-3
adb exec-out run-as "$APP" cat shared_prefs/display.xml > screenshots/start-line-before-reset.xml
reset_button_coordinates() {
  adb shell rm -f /sdcard/timer-reset-button.xml
  timeout 12s adb shell uiautomator dump /sdcard/timer-reset-button.xml >/dev/null || true
  adb exec-out cat /sdcard/timer-reset-button.xml > screenshots/timer-reset-button.xml 2>/dev/null || true
  python3 - <<'PYRESETXY'
import re,xml.etree.ElementTree as E
nodes=[n for n in E.parse('screenshots/timer-reset-button.xml').iter('node')
       if n.get('resource-id')=='com.goldenfalcons.sailinggps:id/btnResetTimer']
assert len(nodes)==1 and nodes[0].get('text')=='リセット' and nodes[0].get('enabled')=='true',nodes
a,b,c,d=map(int,re.findall(r'\d+',nodes[0].get('bounds','')))
assert 0<=a<c and 0<=b<d
print((a+c)//2,(b+d)//2)
PYRESETXY
}
reset_xy=
for _ in {1..5}; do
  if reset_xy=$(reset_button_coordinates); then break; fi
  sleep 1
done
test -n "$reset_xy"
adb shell input tap $reset_xy
# SharedPreferences.apply() persists asynchronously: observe the write before
# force-stopping the process, so a killed writer cannot invalidate the test.
line_reset_written() {
  adb exec-out run-as "$APP" cat shared_prefs/display.xml > screenshots/start-line-written-reset.xml
  python3 - <<'PYRESETWRITE'
import xml.etree.ElementTree as E
keys={n.get('name') for n in E.parse('screenshots/start-line-written-reset.xml').getroot()}
assert not keys.intersection('startLine.'+end+'.'+part
                             for end in ('outer','signal') for part in ('set','lat','lon')),keys
PYRESETWRITE
}
for _ in {1..8}; do
  if line_reset_written; then break; fi
  sleep 1
done
line_reset_written
adb shell am force-stop "$APP"
adb shell am start -W -n "$APP/.MainActivity" >/dev/null
adb exec-out run-as "$APP" cat shared_prefs/display.xml > screenshots/start-line-after-reset.xml
adb exec-out run-as "$APP" cat shared_prefs/waypoints.xml > /tmp/start-line-after-reset-library.xml
cmp /tmp/timer-endpoint-signal-updated-library.xml /tmp/start-line-after-reset-library.xml
python3 - <<'PYLINERESET'
import xml.etree.ElementTree as E
def prefs(phase):
    return {n.get('name'): (n.get('value') or n.text) for n in
            E.parse('screenshots/start-line-'+phase+'-reset.xml').getroot()}
before, after = prefs('before'), prefs('after')
for kind in ('outer','signal'):
    prefix='startLine.'+kind+'.'
    for suffix in ('set','lat','lon'):
        assert prefix+suffix in before,('missing before',kind,suffix)
        assert prefix+suffix not in after,('restored after restart',kind,suffix)
    assert before[prefix+'set']=='true',kind
    assert after[prefix+'waypointId']==before[prefix+'waypointId'],kind
assert 'startTimerEndAt' not in after and 'startTimerPausedSeconds' not in after
PYLINERESET
reset_line_screen() {
  adb shell rm -f /sdcard/timer-line-reset.xml
  timeout 12s adb shell uiautomator dump /sdcard/timer-line-reset.xml >/dev/null || true
  adb exec-out cat /sdcard/timer-line-reset.xml > /tmp/timer-line-reset.xml 2>/dev/null || true
  python3 - <<'PYLINEUI'
import xml.etree.ElementTree as E
nodes={n.get('resource-id','').rsplit('/',1)[-1]:n.get('text','') for n in E.parse('/tmp/timer-line-reset.xml').iter('node')}
assert nodes.get('tvOuterMark')=='アウターマーク：未設定', nodes.get('tvOuterMark')
assert nodes.get('tvSignalBoat')=='シグナルボート：未設定', nodes.get('tvSignalBoat')
assert nodes.get('tvStartLineDistance','').rstrip().endswith('—'), nodes.get('tvStartLineDistance')
PYLINEUI
}
for _ in {1..5}; do
  if reset_line_screen; then break; fi
  sleep 1
done
reset_line_screen
adb exec-out screencap -p > screenshots/Android-timer-line-reset.png
printf '%s\n' 'PASS Android UI: explicit reset cleared the start line across relaunch; saved waypoint file is byte-identical.' > screenshots/android-timer-line-reset.txt

# Verify a compact portrait viewport and enlarged system text with the actual
# timer controls, then restore the original emulator configuration for map tests.
(
  case "$(adb get-serialno)" in emulator-*) ;; *) exit 1 ;; esac
  OLD_SIZE=$(adb shell wm size | tr -d '\r' | awk '/Override size:/ {print $3}')
  OLD_DENSITY=$(adb shell wm density | tr -d '\r' | awk '/Override density:/ {print $3}')
  OLD_FONT=$(adb shell settings get system font_scale | tr -d '\r\n')
  restore_timer_display() {
    adb shell wm size "${OLD_SIZE:-reset}" >/dev/null || true
    adb shell wm density "${OLD_DENSITY:-reset}" >/dev/null || true
    if [[ $OLD_FONT == null || -z $OLD_FONT ]]; then
      adb shell settings delete system font_scale >/dev/null || true
    else
      adb shell settings put system font_scale "$OLD_FONT" >/dev/null || true
    fi
    adb shell am force-stop "$APP" >/dev/null || true
  }
  trap restore_timer_display EXIT
  adb shell wm size 640x1280 >/dev/null
  adb shell wm density 320 >/dev/null
  adb shell settings put system font_scale 1.3 >/dev/null
  adb shell am force-stop "$APP" >/dev/null
  adb shell am start -W -n "$APP/.MainActivity" >/dev/null

  compact_timer_layout() {
    adb shell rm -f /sdcard/timer-compact-ui.xml
    adb shell uiautomator dump /sdcard/timer-compact-ui.xml >/dev/null || true
    adb exec-out cat /sdcard/timer-compact-ui.xml > /tmp/android-timer-compact-ui.xml 2>/dev/null || true
    python3 - <<'PYCOMPACT'
import re, sys, xml.etree.ElementTree as ET
try:
    nodes=list(ET.parse('/tmp/android-timer-compact-ui.xml').iter('node'))
    labels=['1分','3分','5分','10分','開始','0秒合わせ','リセット']
    bounds={}
    for label in labels:
        button=next((n for n in nodes if n.get('text')==label and n.get('class','').endswith('Button')), None)
        assert button is not None, ('not visible', label)
        x1,y1,x2,y2=map(int,re.findall(r'\d+',button.attrib['bounds']))
        assert 0<=x1<x2<=640 and 0<y1<y2<1280 and y2-y1>=80, (label,button.attrib['bounds'])
        bounds[label]=(x1,y1,x2,y2)
    for row in (labels[:4],labels[4:]):
        assert all(bounds[a][2]<=bounds[b][0] for a,b in zip(row,row[1:])), bounds
    assert max(bounds[label][3] for label in labels[:4])<=min(bounds[label][1] for label in labels[4:]),bounds
    for label in ('1分','開始','リセット'):
        x1,y1,x2,y2=bounds[label]
        print((x1+x2)//2,(y1+y2)//2)
except (AssertionError, ET.ParseError, KeyError, ValueError) as error:
    print(f'Compact timer layout: {error}', file=sys.stderr)
    sys.exit(1)
PYCOMPACT
  }
  coordinates=
  for _ in {1..5}; do
    if coordinates=$(compact_timer_layout); then break; fi
    adb shell input swipe 320 1020 320 670 320
  done
  adb exec-out screencap -p > screenshots/Android-timer-compact-large-text.png
  cp /tmp/android-timer-compact-ui.xml screenshots/android-timer-compact-hierarchy.xml
  [[ -n $coordinates ]] || { echo 'Compact timer controls overlap, are clipped or are not reachable' >&2; exit 1; }
  mapfile -t controls <<< "$coordinates"
  [[ ${#controls[@]} -eq 3 ]]
  adb shell input tap ${controls[0]}
  adb shell input tap ${controls[1]}
  for _ in {1..8}; do
    adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/compact-timer-running.xml
    grep -Fq 'startTimerEndAt' /tmp/compact-timer-running.xml && break
    sleep 1
  done
  tap timer-reset
  for _ in {1..8}; do
    adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/compact-timer-reset.xml
    if ! grep -Fq 'startTimerEndAt' /tmp/compact-timer-reset.xml; then break; fi
    sleep 1
  done
  python3 - <<'PYCOMPACTSTATE'
import xml.etree.ElementTree as ET
def prefs(state):
    return {n.get('name'):n.get('value') for n in ET.parse('/tmp/compact-timer-'+state+'.xml').getroot()}
running,reset=prefs('running'),prefs('reset')
assert running.get('startTimerPreset')=='0' and int(running.get('startTimerEndAt') or 0)>0,running
assert 'startTimerEndAt' not in reset and 'startTimerPausedSeconds' not in reset,reset
PYCOMPACTSTATE
  printf '%s\n' 'PASS Android UI: timer presets and actions fit without overlapping at 320dp / font scale 1.3; real 1-minute start and reset passed.' > screenshots/android-timer-compact-actions.txt
)

# Confirm the group action returns to the same library screen, preserving shapes on deletion.
tap_map_control() {
  local value=$1 mode=${2:-tap} coords scroll
  for attempt in {1..6}; do
    adb shell rm -f /sdcard/map-parity-ui.xml
    adb shell uiautomator dump /sdcard/map-parity-ui.xml >/dev/null || true
    adb exec-out cat /sdcard/map-parity-ui.xml > /tmp/android-map-parity-ui.xml || true
    coords=$(python3 - "$value" <<'PYTAPMAP'
import re, sys, xml.etree.ElementTree as ET
try:
    root = ET.parse('/tmp/android-map-parity-ui.xml')
except ET.ParseError:
    sys.exit()
for node in root.iter('node'):
    if ' '.join(sys.argv[1].casefold().split()) not in (' '.join((node.get('text') or '').casefold().split()), ' '.join((node.get('content-desc') or '').casefold().split())):
        continue
    left, top, right, bottom = map(int, re.findall(r'\d+', node.attrib['bounds']))
    if right > left and bottom > top:
        print((left+right)//2, (top+bottom)//2)
        break
PYTAPMAP
)
    if [[ -n $coords && $mode != absent ]]; then
      if [[ $mode == tap ]]; then adb shell input tap $coords; fi
      return
    elif [[ -z $coords && $mode == absent ]] && grep -q "<hierarchy" /tmp/android-map-parity-ui.xml; then
      return
    fi
    if [[ $value == 'デモ海域 の操作' ]]; then
      scroll=$(python3 - <<'PYMAPSCROLL'
import re, xml.etree.ElementTree as ET
try:
    root = ET.parse('/tmp/android-map-parity-ui.xml')
except ET.ParseError:
    raise SystemExit
for node in root.iter('node'):
    if node.get('scrollable') == 'true':
        l, t, r, b = map(int, re.findall(r'\d+', node.attrib['bounds']))
        x = (l+r)//2
        print(x, t + 3*(b-t)//4, x, t + (b-t)//4)
        break
PYMAPSCROLL
)
      if [[ -n $scroll ]]; then adb shell input swipe $scroll 350; fi
    fi
    sleep 1
  done
  echo "Map library control not found: $value" >&2
  cp /tmp/android-map-parity-ui.xml screenshots/android-map-last-hierarchy.xml || true
  adb exec-out screencap -p > screenshots/Android-map-last-ui.png || true
  return 1
}
adb shell am force-stop "$APP"
adb shell am start -W -n "$APP/.MainActivity" --ez previewLibrary true >/dev/null
adb exec-out run-as "$APP" cat shared_prefs/waypoints.xml > /tmp/android-map-group-before.xml
tap_map_control 'デモ海域 の操作'
tap_map_control '削除・地点はメインフォルダへ'
tap_map_control 'キャンセル'
adb exec-out run-as "$APP" cat shared_prefs/waypoints.xml > /tmp/android-map-group-cancel.xml
tap_map_control 'デモ海域 の操作'
tap_map_control '削除・地点はメインフォルダへ'
tap_map_control 'グループを削除'
# The main library's close button must be visible, rather than the old standalone group list.
tap_map_control '地点・グループ・エリア' check
tap_map_control '閉じる'
adb exec-out run-as "$APP" cat shared_prefs/waypoints.xml > /tmp/android-map-group-deleted.xml
python3 - <<'PYGROUP'
import json, xml.etree.ElementTree as ET
def read(suffix):
    return {node.get('name'): node.text for node in ET.parse('/tmp/android-map-group-'+suffix+'.xml').getroot()}
before, cancelled, deleted = (read(x) for x in ('before', 'cancel', 'deleted'))
assert before == cancelled
assert before.get('activeId') == deleted.get('activeId')
assert {p['id'] for p in json.loads(before['items'])} == {p['id'] for p in json.loads(deleted['items'])}
old, new = (json.loads(x['library']) for x in (before, deleted))
assert 'デモ海域' in old['groups'] and 'デモ海域' not in new['groups']
assert len(old['features']) == len(new['features']) == 3
assert [{**f, 'group': ''} for f in old['features']] == new['features']
PYGROUP
printf '%s\n' 'PASS Android UI: cancelling a group deletion preserves state; confirmation keeps all points, shapes and the selected target.' > screenshots/android-map-group-actions.txt

# Use the real system file picker and cancel without reading or changing files.
adb shell am force-stop "$APP"
adb shell am start -W -n "$APP/.MainActivity" --ez previewLibrary true >/dev/null
adb exec-out run-as "$APP" cat shared_prefs/waypoints.xml > /tmp/android-map-picker-before.xml
tap_map_control 'KMZ / KML / JSONを取り込む'
PICKER_READY=0
for _ in {1..12}; do
  adb shell dumpsys activity activities > /tmp/android-map-picker-activity.txt
  if grep -Eq 'ResumedActivity.*[.]documentsui/' /tmp/android-map-picker-activity.txt; then
    PICKER_READY=1
    break
  fi
  sleep 1
done
(( PICKER_READY == 1 )) || { echo 'Android system file picker did not come to the foreground.' >&2; exit 1; }
adb shell input keyevent KEYCODE_BACK
RETURNED=0
for _ in {1..12}; do
  adb shell dumpsys activity activities > /tmp/android-map-picker-activity.txt
  if grep -F 'ResumedActivity' /tmp/android-map-picker-activity.txt | grep -F "$APP/" >/dev/null; then
    RETURNED=1
    break
  fi
  sleep 1
done
(( RETURNED == 1 ))
tap_map_control 'KMZ / KML / JSONを取り込む' check
adb exec-out run-as "$APP" cat shared_prefs/waypoints.xml > /tmp/android-map-picker-after.xml
cmp /tmp/android-map-picker-before.xml /tmp/android-map-picker-after.xml
printf '%s\n' 'PASS Android UI: native import picker opened, then cancel preserved the stored library and target.' > screenshots/android-map-picker-cancel.txt

# Push a temporary synthetic document to the disposable emulator, then use the real picker.
# One point has a specific folder, the other must use the app's standard main folder.
fixture_name=parity-map-import.json
fixture_path=/sdcard/Download/$fixture_name
cat > "/tmp/$fixture_name" <<'FIXTURE'
{"format":"sailing-gps-waypoints","version":1,"waypoints":[
 {"id":"00000000-0000-4000-8000-000000004451","name":"PARITY IMPORT A","latitude":0.012,"longitude":0.026,"mark":"text:A","color":"#FFAA00","group":"ParityImport"},
 {"id":"00000000-0000-4000-8000-000000004452","name":"PARITY IMPORT B","latitude":0.018,"longitude":0.030,"mark":"text:B","color":"#00AAFF"}
]}
FIXTURE
adb shell mkdir -p /sdcard/Download
adb push "/tmp/$fixture_name" "$fixture_path" >/dev/null
adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d "file:///storage/emulated/0/Download/$fixture_name" >/dev/null || true

open_map_library() {
  adb shell am force-stop "$APP"
  adb shell am start -W -n "$APP/.MainActivity" --ez previewLibrary true >/dev/null
}
choose_import_fixture() {
  open_map_library
  tap_map_control 'KMZ / KML / JSONを取り込む'
  if ! tap_map_control "$fixture_name"; then
    tap_map_control 'Show roots'
    tap_map_control 'Downloads'
    tap_map_control "$fixture_name"
  fi
  tap_map_control 'ウェイポイントを取り込みますか？' check
}
read_map_storage() {
  adb exec-out run-as "$APP" cat shared_prefs/waypoints.xml > "/tmp/map-parity-io-$1.xml"
}
transfer_stage=starting
capture_map_transfer_failure() {
  local status=$?
  if (( status != 0 )); then
    echo "Map file flow failed at: $transfer_stage" >&2
    adb shell uiautomator dump /sdcard/map-transfer-ui.xml >/dev/null || true
    adb exec-out cat /sdcard/map-transfer-ui.xml > screenshots/android-map-transfer-last-hierarchy.xml || true
    adb exec-out screencap -p > screenshots/Android-map-transfer-last-ui.png || true
    adb logcat -d -s SailingGpsLogger:D > /tmp/android-map-transfer-log.txt || true
    grep -E 'Waypoint transfer failed|Waypoints exported|Waypoints imported' /tmp/android-map-transfer-log.txt | tail -15 || true
    adb shell ls -l /sdcard/Download >&2 || true
  fi
}
trap capture_map_transfer_failure EXIT
read_map_storage before
transfer_stage=cancel-import-confirmation
choose_import_fixture
tap_map_control 'キャンセル'
tap_map_control 'ウェイポイントを取り込みますか？' absent
read_map_storage cancelled
cmp /tmp/map-parity-io-before.xml /tmp/map-parity-io-cancelled.xml
tap_map_control 'KMZ / KML / JSONを取り込む' check
transfer_stage=confirm-import
choose_import_fixture
tap_map_control '追加する'
tap_map_control 'ウェイポイントを取り込みますか？' absent
tap_map_control 'KMZ / KML / JSONを取り込む' check
read_map_storage imported
transfer_stage=confirm-duplicate
choose_import_fixture
tap_map_control '追加する'
tap_map_control 'ウェイポイントを取り込みますか？' absent
tap_map_control 'KMZ / KML / JSONを取り込む' check
read_map_storage duplicate

transfer_stage=choose-export-scope
open_map_library
tap_map_control '対象：全件  ⌄'
tap_map_control 'グループ'
tap_map_control 'ParityImport'
tap_map_control '対象：ParityImport  ⌄' check
transfer_stage=open-save-picker
tap_map_control 'JSON・地点のみ'
tap_map_control 'Show roots'
tap_map_control 'Downloads'
transfer_stage=name-and-save-document
adb shell uiautomator dump /sdcard/map-save-ui.xml >/dev/null
adb exec-out cat /sdcard/map-save-ui.xml > /tmp/android-map-save-ui.xml
NAME_BOUNDS=$(python3 - <<'PYMAPNAME'
import re, xml.etree.ElementTree as ET
nodes=ET.parse('/tmp/android-map-save-ui.xml').iter('node')
n=next(n for n in nodes if n.get('class')=='android.widget.EditText' and n.get('text','').startswith('SailingGPS-waypoints-'))
l,t,r,b=map(int,re.findall(r'\d+',n.attrib['bounds']))
print((l+r)//2,(t+b)//2,len(n.get('text')))
PYMAPNAME
)
read -r NAME_X NAME_Y NAME_LENGTH <<< "$NAME_BOUNDS"
adb shell input tap "$NAME_X" "$NAME_Y"
adb shell input keyevent KEYCODE_MOVE_END
for (( i=0; i<NAME_LENGTH; i++ )); do adb shell input keyevent KEYCODE_DEL; done
# The picker may keep the original .json extension when the basename is replaced.
adb shell input text parity-map-export.json
adb shell input keyevent KEYCODE_BACK
tap_map_control 'Save'
tap_map_control 'KMZ / KML / JSONを取り込む' check
transfer_stage=read-saved-document
EXPORTED=
for _ in {1..20}; do
  for suffix in .json .json.json; do
    possible="/sdcard/Download/parity-map-export$suffix"
    if adb shell test -s "$possible"; then EXPORTED=$possible; break 2; fi
  done
  sleep 1
done
[[ -n $EXPORTED ]] || { echo 'Save picker returned but the named document was not found in Downloads.' >&2; exit 1; }
adb exec-out cat "$EXPORTED" > /tmp/map-parity-io-saved.json
transfer_stage=verify-saved-content

python3 - <<'PYMAPTRANSFER'
import json
import xml.etree.ElementTree as ET

def read(suffix):
    rows = {node.get('name'): node.text for node in ET.parse('/tmp/map-parity-io-'+suffix+'.xml').getroot()}
    return rows['activeId'], {p['id']: p for p in json.loads(rows['items'])}, json.loads(rows['library'])

before, imported, duplicate = (read(s) for s in ('before', 'imported', 'duplicate'))
assert before[0] == imported[0] == duplicate[0]
assert imported == duplicate, 'Confirming the same file again changed saved data.'
new = {ident: p for ident, p in imported[1].items() if ident not in before[1]}
assert {p['name']: p['group'] for p in new.values()} == {
    'PARITY IMPORT A': 'ParityImport', 'PARITY IMPORT B': 'メインフォルダ',
}, new
assert all(imported[1][ident] == p for ident, p in before[1].items())
assert before[2]['features'] == imported[2]['features']
with open('/tmp/map-parity-io-saved.json') as f:
    saved = json.load(f)
assert saved['format'] == 'sailing-gps-waypoints'
assert [p['name'] for p in saved['waypoints']] == ['PARITY IMPORT A'], saved
PYMAPTRANSFER
printf '%s\n' 'PASS Android UI: real file selection, confirmation cancellation, import, duplicate suppression and group-scoped file save.' > screenshots/android-map-transfer.txt

trap - EXIT

# Exercise single-track removal through the real list, after checking the two
# tracks produced by the recording test. Only the third synthetic row may go.
TRACK_FIXTURE=files/tracks/parity-synthetic-track.csv
case "$(adb get-serialno)" in emulator-*) ;; *) exit 1 ;; esac
adb shell am force-stop "$APP"
printf '%s\n' '# synthetic deletion fixture' | adb shell run-as "$APP" sh -c "'cat > $TRACK_FIXTURE'"
adb exec-out run-as "$APP" sha256sum "files/tracks/$FIRST" "files/tracks/$SECOND" "$TRACK_FIXTURE" > /tmp/track-delete-before.txt
adb shell am start -W -n "$APP/.MainActivity" >/dev/null
python3 - "$APP" "$FIRST" "$SECOND" "$TRACK_FIXTURE" <<'PYTRACKDELETE'
import re, subprocess, sys, time, xml.etree.ElementTree as ET
from pathlib import Path
app, first, second, fixture = sys.argv[1:]
remote = "/sdcard/gps-parity-track-delete.xml"
base = "parity-synthetic-track"

def adb(*args):
    return subprocess.check_output(["adb", *map(str,args)], timeout=14)

def shell(*args):
    return adb("shell", *args)

prefix = "android-track-delete"

def scan(stage, query, scroll=False):
    for attempt in range(7 if scroll else 6):
        try:
            shell("uiautomator", "dump", remote)
            xml = adb("exec-out", "cat", remote)
            result = query(ET.fromstring(xml))
            if result is not None:
                Path("screenshots", f"{prefix}-{stage}.xml").write_bytes(xml)
                return result
        except (subprocess.SubprocessError, ET.ParseError):
            pass
        time.sleep(.5)
        if scroll and attempt > 0:
            shell("input", "swipe", 320, 880, 320, 480, 350)
    raise AssertionError("No live UI match: " + stage)

def match(root, predicate):
    return next((n for n in root.iter("node") if predicate(n)), None)

def touch(n):
    a,b,c,d = map(int, re.findall(r"[0-9]+", n.get("bounds", "")))
    assert c>a and d>b, n.attrib
    shell("input", "tap", (a+c)//2, (b+d)//2)

def has_text(root, text):
    return match(root, lambda n: n.get("text") == text) is not None

def open_list():
    options = scan("menu-button", lambda root: match(root, lambda n:
        n.get("resource-id") in (f"{app}:id/btnMenu", f"{app}:id/btnFocusMenu")))
    touch(options)
    tile = scan("menu-tile", lambda root: match(root, lambda n:
        n.get("text", "").startswith("航跡一覧") and n.get("clickable") == "true"))
    touch(tile)

def fixture_delete(root):
    label = match(root, lambda n: n.get("text") == base)
    if label is None:
        return None
    parents = {child: parent for parent in root.iter() for child in parent}
    while label in parents:
        label = parents[label]
        controls = [n for n in label.iter("node") if n.get("text") == "削除" and n.get("clickable") == "true"]
        if controls:
            assert len(controls)==1, [n.attrib for n in controls]
            return controls[0]
    return None

def alert_button(root, label):
    if has_text(root, "航跡を削除") and has_text(root, base+" の航跡を削除しますか？"):
        return match(root, lambda n: n.get("text") == label and n.get("clickable") == "true")

def current_hashes(include_fixture):
    paths = [f"files/tracks/{first}", f"files/tracks/{second}"]
    return adb("exec-out", "run-as", app, "sha256sum", *paths, *([fixture] if include_fixture else []))

initial = Path("/tmp/track-delete-before.txt").read_bytes()
open_list()
touch(scan("row-before", fixture_delete))
touch(scan("confirmation-cancel", lambda root: alert_button(root, "キャンセル")))
scan("row-after-cancel", lambda root: fixture_delete(root) if not has_text(root, "航跡を削除") else None)
assert current_hashes(True) == initial, "Cancelling changed saved tracks"
touch(scan("row-before-confirm", fixture_delete))
touch(scan("confirmation-delete", lambda root: alert_button(root, "削除")))
def after(root):
    return True if has_text(root, "航跡一覧（2件）") and not has_text(root, base) else None
scan("after", after)
shell("run-as", app, "test", "!", "-e", fixture)
shell("am", "force-stop", app)
shell("am", "start", "-W", "-n", f"{app}/.MainActivity")
open_list()
scan("after-relaunch", after)
shell("run-as", app, "test", "!", "-e", fixture)
unchanged = current_hashes(False)
assert unchanged.splitlines() == initial.splitlines()[:2], "Deleting one row changed a different track"
Path("screenshots/android-track-delete.txt").write_text(
    "PASS Android: UI cancellation retained three byte-identical files; confirming removed only the chosen fixture and survived restart.\n")
# Add only a synthetic, uniquely identifiable 2:03 track. The two other
# recorded tracks stay unchanged; never choose a recipient in Android Sharesheet.
gpx_fixture = "files/tracks/parity-gpx-selected.csv"
fixture_data = b"1700000000123,0.011,0.021,4,7.5,,2.25,90\n1700000123456,0.013,0.024,4,8.5,,3.25,90\n"
subprocess.run(["adb", "shell", "run-as", app, "sh", "-c", f"'cat > {gpx_fixture}'"],
               input=fixture_data, check=True, timeout=14)
shell("input", "keyevent", "KEYCODE_BACK")
open_list()

def gpx_control(root):
    label = match(root, lambda n: "00:02:03   2 点" in n.get("text", ""))
    if label is None:
        return None
    parents = {child: parent for parent in root.iter() for child in parent}
    while label in parents:
        label = parents[label]
        controls = [n for n in label.iter("node") if n.get("text") == "GPX" and n.get("clickable") == "true"]
        if controls:
            assert len(controls) == 1, [n.attrib for n in controls]
            return controls[0]
    return None

touch(scan("gpx-selected-row", gpx_control))
for _ in range(10):
    windows = shell("dumpsys", "activity", "activities").decode()
    resumed = [line for line in windows.splitlines() if "ResumedActivity" in line]
    if any("ChooserActivity" in line or "IntentResolver" in line for line in resumed):
        Path("screenshots/android-track-gpx-share.txt").write_text("\n".join(resumed) + "\n")
        break
    time.sleep(1)
else:
    raise AssertionError("Android's share chooser did not become active: " + repr(resumed))
exports = shell("run-as", app, "ls", "files/exports").decode().splitlines()
assert len(exports) == 1 and re.fullmatch(r"sailing-track-[0-9_]+\.gpx", exports[0]), exports
gpx = adb("exec-out", "run-as", app, "cat", "files/exports/" + exports[0])
root = ET.fromstring(gpx)
ns = {"g": "http://www.topografix.com/GPX/1/1", "t": "http://www.garmin.com/xmlschemas/TrackPointExtension/v2"}
tracks = root.findall("g:trk", ns)
assert len(tracks) == 1 and tracks[0].findtext("g:name", namespaces=ns) == "parity-gpx-selected", tracks
points = root.findall("g:trk/g:trkseg/g:trkpt", ns)
assert len(points) == 2 and not root.findall(".//g:trkpt/g:speed", ns), points
values = [(float(p.attrib["lat"]), float(p.attrib["lon"]), float(p.findtext("g:ele", namespaces=ns)),
           p.findtext("g:time", namespaces=ns), float(p.findtext("g:extensions/t:TrackPointExtension/t:speed", namespaces=ns))) for p in points]
assert values == [(0.011, 0.021, 7.5, "2023-11-14T22:13:20.123Z", 2.25),
                  (0.013, 0.024, 8.5, "2023-11-14T22:15:23.456Z", 3.25)], values
assert current_hashes(False) == unchanged
assert adb("exec-out", "run-as", app, "cat", gpx_fixture) == fixture_data
Path("screenshots/android-selected-track.gpx").write_bytes(gpx)
print("PASS Android: selected track GPX opened the chooser with exactly two expected points")
shell("input", "keyevent", "KEYCODE_BACK")

shell("rm", "-f", remote)
PYTRACKDELETE
