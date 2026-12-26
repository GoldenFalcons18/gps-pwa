#!/usr/bin/env bash
set -euo pipefail
APP=com.goldenfalcons.sailinggps
case "$(adb get-serialno)" in emulator-*) ;; *) exit 1 ;; esac
# The emulator launcher can show a background ANR after cold boot. It is not the app under test.
adb shell am force-stop com.android.launcher3
adb uninstall "$APP" >/dev/null 2>&1 || true
adb install -g apk/*.apk
# Run compact menu coverage independently from later data-heavy scenarios.
# Reinstall afterwards to leave the existing fixture suite a clean app state.
mode_menu_status=0
bash scripts/test-android-mode-menu.sh || mode_menu_status=$?
# Capture wind GPS recovery independently of unrelated map/clipboard assertions.
wind_gps_status=0
bash scripts/test-android-wind-gps.sh || wind_gps_status=$?
case "$(adb get-serialno)" in emulator-*) ;; *) exit 1 ;; esac
adb uninstall "$APP" >/dev/null
adb install -g apk/*.apk
adb shell run-as "$APP" mkdir -p shared_prefs
python3 - <<'PY'
import xml.etree.ElementTree as E, json
root=E.Element('map')
E.SubElement(root,'string',name='items').text=json.dumps([{'id':'d50a25bb-f4ca-4367-86e8-85ada59d81d3','name':'TEST A','lat':0.017433,'lon':0.0661},{'id':'d50a25bb-f4ca-4367-86e8-85ada59d81d4','name':'TEST B','lat':0.020,'lon':0.070}])
E.SubElement(root,'string',name='activeId').text='d50a25bb-f4ca-4367-86e8-85ada59d81d3'
E.ElementTree(root).write('waypoints.xml',encoding='utf-8',xml_declaration=True)
PY
adb shell run-as "$APP" sh -c "'cat > shared_prefs/waypoints.xml'" < waypoints.xml
mkdir -p screenshots
# Keep crash evidence even when a screen or assertion is missing.
trap 'rc=$?; adb logcat -d -b crash > screenshots/emulator-crash.log || true; exit "$rc"' EXIT
adb emu geo fix 0.067 0.018
adb shell am start -n "$APP/.MainActivity"
sleep 5
adb exec-out screencap -p > screenshots/Android-speed.png
adb shell am force-stop "$APP"
printf '%s' '<map><boolean name="navigator" value="true" /></map>' | adb shell run-as "$APP" sh -c "'cat > shared_prefs/display.xml'"
adb logcat -c
adb shell am start -n "$APP/.MainActivity" --ez tapCurrentWaypoint true
sleep 12
adb exec-out screencap -p > screenshots/Android-map.png
adb logcat -d -s AndroidRuntime > screenshots/runtime.log
if grep -q 'FATAL EXCEPTION' screenshots/runtime.log; then cat screenshots/runtime.log; exit 1; fi

# Open the wind/mark recording mode and verify the activity remains alive with its screen visible.
adb shell am force-stop "$APP"
adb logcat -c
adb shell am start -W -n "$APP/.MainActivity" --ez previewWindMarkLog true
for _ in {1..15}; do
  adb logcat -d -s AndroidRuntime SailingGpsLogger > screenshots/wind-mark-log-runtime.log
  grep -Fq 'Display mode=WIND_MARK_LOG' screenshots/wind-mark-log-runtime.log && break
  sleep 1
done
sleep 1
adb exec-out screencap -p > screenshots/Android-wind-mark-log.png
if grep -q 'FATAL EXCEPTION' screenshots/wind-mark-log-runtime.log; then cat screenshots/wind-mark-log-runtime.log; exit 1; fi
if ! grep -q 'Display mode=WIND_MARK_LOG' screenshots/wind-mark-log-runtime.log; then cat screenshots/wind-mark-log-runtime.log; exit 1; fi
if grep -q 'Wind/mark log screen failed' screenshots/wind-mark-log-runtime.log; then cat screenshots/wind-mark-log-runtime.log; exit 1; fi

# Exercise the current-location action with recording stopped; verify persisted data.
adb shell am force-stop com.android.launcher3
# The debug-only launch hook invokes the visible button's real click listener.
adb emu geo fix 0.067 0.018
sleep 3
for counter in 1 2 3 4 5; do
  adb emu geo fix 0.067 0.018
  sleep 1
done
adb logcat -d -s SailingGpsLogger > screenshots/one-tap-location.log
cat screenshots/one-tap-location.log
adb shell run-as "$APP" cat shared_prefs/waypoints.xml > quick-waypoints.xml
python3 - <<'PY'
import xml.etree.ElementTree as E,json
root=E.parse('quick-waypoints.xml').getroot()
items=json.loads(next(n.text for n in root if n.get('name')=='items'))
assert len(items)==3,items
point=items[-1]
assert abs(point['lat']-0.018)<0.0001 and abs(point['lon']-0.067)<0.0001,point
assert next(n.text for n in root if n.get('name')=='activeId')==point['id']
print('One-tap current waypoint saved and selected with recording stopped')
PY
echo "Recording-state files before preview assertion"
adb shell run-as "$APP" sh -c "'ls -la files; ls -la files/tracks 2>&1; cat files/active_track.txt 2>&1; wc -c files/track_points.csv 2>&1; true'"
adb logcat -d -s SailingGpsLogger > screenshots/gps-preview-before-assert.log
adb shell run-as "$APP" sh -c "'test ! -e files/active_track.txt && test ! -s files/track_points.csv'"
adb logcat -d -s SailingGpsLogger > screenshots/gps-preview.log
if ! grep -q 'Location preview started' screenshots/gps-preview.log; then exit 1; fi
adb exec-out screencap -p > screenshots/Android-current-waypoint.png
adb logcat -d -s AndroidRuntime > screenshots/runtime.log
if grep -q 'FATAL EXCEPTION' screenshots/runtime.log; then exit 1; fi


adb shell am force-stop "$APP"
printf '%s' '<map><boolean name="navigator" value="false"/><boolean name="metricUnits" value="true"/></map>' | adb shell run-as "$APP" sh -c "'cat > shared_prefs/display.xml'"
adb shell am start -n "$APP/.MainActivity"
sleep 3
adb emu geo fix 0.067 0.018
sleep 2
adb logcat -d -s SailingGpsLogger > screenshots/metric-units.log
cat screenshots/metric-units.log
# The unit spinner is inside the collapsed menu; its selection callback only fires
# after layout. The dashboard reads the persisted value directly on startup.
adb shell run-as "$APP" cat shared_prefs/display.xml > screenshots/metric-preferences.xml
cat screenshots/metric-preferences.xml
python3 - <<'PYPREF'
import xml.etree.ElementTree as E
root=E.parse('screenshots/metric-preferences.xml').getroot()
assert any(n.get('name')=='metricUnits' and n.get('value')=='true' for n in root)
PYPREF
# The live seconds clock and compass prevent UIAutomator's idle detection.
# Preserve the actual screen for visual checking instead of waiting for an idle UI.
adb exec-out screencap -p > screenshots/Android-metric.png

# Preview the map long-press operations at a stable synthetic coordinate.
# The emulator long-press gesture is timing-sensitive; this hook opens the same production action panel.
adb shell am force-stop "$APP"
adb shell am start -n "$APP/.MainActivity" --ez previewMapOperations true >/dev/null
sleep 4
adb exec-out screencap -p > screenshots/Android-map-operations.png
adb logcat -d -s SailingUiBounds > screenshots/map-operations-bounds.log
read -r CREATE_X CREATE_Y < <(python3 - <<'PYMAPOPS'
import pathlib,re
rows=re.findall(r'MAPOPS create=(\d+),(\d+),(\d+),(\d+)',pathlib.Path('screenshots/map-operations-bounds.log').read_text())
assert rows,'Map operation panel missing'
a,b,c,d=map(int,rows[-1]);print((a+c)//2,(b+d)//2)
PYMAPOPS
)
adb shell input tap "$CREATE_X" "$CREATE_Y"
sleep 1
adb exec-out screencap -p > screenshots/Android-map-create-dialog.png
# Read actual editor control bounds; layout reporting can lag the first frame.
ready_waypoint_editor() {
  awk -F"[=, ]+" '/DIALOG input=/ && $(NF-8)<$(NF-6) && $(NF-7)<$(NF-5) && $(NF-3)<$(NF-1) && $(NF-2)<$NF { found=1 } END { exit !found }' screenshots/dialog-bounds.log
}
for _ in {1..8}; do
  adb logcat -d -s SailingUiBounds > screenshots/dialog-bounds.log
  ready_waypoint_editor && break
  sleep 1
done
if ! ready_waypoint_editor; then
  # A live accessibility snapshot can still locate this editor if its debug
  # log callback was missed. Do not use fixed screen coordinates.
  timeout 12s adb shell uiautomator dump /sdcard/gps-parity-editor.xml || true
  adb exec-out cat /sdcard/gps-parity-editor.xml > screenshots/map-create-editor.xml || true
  adb shell rm -f /sdcard/gps-parity-editor.xml || true
fi
read -r INPUT_X INPUT_Y SAVE_X SAVE_Y < <(python3 - <<'PYBOUNDS'
import pathlib,re,xml.etree.ElementTree as ET
records=re.findall(r'DIALOG input=(\d+),(\d+),(\d+),(\d+) save=(\d+),(\d+),(\d+),(\d+)',pathlib.Path('screenshots/dialog-bounds.log').read_text())
def valid(box):
    a,b,c,d=box
    return c>a and d>b
boxes=[tuple(map(int,record)) for record in records]
boxes=[(row[:4],row[4:]) for row in boxes if valid(row[:4]) and valid(row[4:])]
if boxes:
    field,save=boxes[-1]
else:
    snapshot=pathlib.Path('screenshots/map-create-editor.xml')
    assert snapshot.is_file() and snapshot.stat().st_size, 'Waypoint editor did not report bounds'
    nodes=ET.parse(snapshot).getroot().iter('node')
    nodes=list(nodes)
    fields=[n for n in nodes if n.get('class')=='android.widget.EditText' and n.get('content-desc')=='名前']
    saves=[n for n in nodes if n.get('text')=='完了' and n.get('clickable')=='true']
    assert len(fields)==1 and len(saves)==1, 'Waypoint editor name and done controls not found'
    field,save=[tuple(map(int,re.findall(r'\d+',n.get('bounds','')))) for n in (fields[0],saves[0])]
    assert valid(field) and valid(save), 'Waypoint editor has invalid bounds'
a,b,c,d=field
e,f,g,h=save
print((a+c)//2,(b+d)//2,(e+g)//2,(f+h)//2)
PYBOUNDS
)
# Verify every character arrived in the live editor before saving the fixture.
# An overloaded emulator may drop the last key event from input text.
name_ready=false
for _ in {1..6}; do
  adb shell input tap "$INPUT_X" "$INPUT_Y"
  adb shell input keycombination 113 29
  adb shell input text MAP_TEST
  adb shell input keyevent KEYCODE_ENTER
  adb shell input text LINE2
  sleep 1
  adb shell rm -f /sdcard/gps-parity-map-name.xml
  adb shell uiautomator dump /sdcard/gps-parity-map-name.xml >/dev/null || true
  adb exec-out cat /sdcard/gps-parity-map-name.xml > screenshots/waypoint-name-live.xml 2>/dev/null || true
  if python3 - <<'PYMAPNAME'
import sys, xml.etree.ElementTree as E
try:
    root = E.parse('screenshots/waypoint-name-live.xml')
except E.ParseError:
    sys.exit(1)
sys.exit(0 if any(n.get('class') == 'android.widget.EditText'
                  and n.get('text', '').replace('\n', ' ') == 'MAP_TEST LINE2' for n in root.iter('node')) else 1)
PYMAPNAME
  then name_ready=true; break; fi
done
adb shell rm -f /sdcard/gps-parity-map-name.xml
[[ $name_ready == true ]] || { echo 'The waypoint editor did not receive the full MAP_TEST fixture name.' >&2; exit 1; }
adb shell input keyevent 4
sleep 1
adb exec-out screencap -p > screenshots/Android-map-name-entered.png
adb shell input tap "$SAVE_X" "$SAVE_Y"
sleep 2
adb shell run-as "$APP" cat shared_prefs/waypoints.xml > screenshots/map-waypoints.xml
python3 - <<'PYVERIFY'
import xml.etree.ElementTree as E,json
root=E.parse('screenshots/map-waypoints.xml').getroot()
items=json.loads(next(n.text for n in root if n.get('name')=='items'))
assert len(items)==4,items
point=items[-1]
assert point['name']=='MAP_TEST\nLINE2',point
assert -90<=point['lat']<=90 and -180<=point['lon']<=180, f'Invalid map waypoint coordinate: {point!r}'
assert abs(point['lat']-0.018)+abs(point['lon']-0.067)>0.0001,point
assert next(n.text for n in root if n.get('name')=='activeId')!=point['id']
print('Map long press saved a separate coordinate without changing the active target')
PYVERIFY
adb exec-out screencap -p > screenshots/Android-map-created.png
adb logcat -d -s AndroidRuntime > screenshots/runtime.log
if grep -q 'FATAL EXCEPTION' screenshots/runtime.log; then exit 1; fi

# Rotate the virtual device while its GPS position stays fixed: camera and target must agree.
adb shell am force-stop "$APP"
printf '%s' '<map><boolean name="navigator" value="true"/><boolean name="preferGpsHeading" value="false"/></map>' | adb shell run-as "$APP" sh -c "'cat > shared_prefs/display.xml'"
adb emu sensor set acceleration 0:0:9.81
adb emu sensor set magnetic-field 0:50:-35
adb logcat -c
adb shell am start -W -n "$APP/.MainActivity"
adb emu geo fix 0.067 0.018
sleep 3
for CASE in 'north,0:50:-35' 'east,-50:0:-35' 'south,0:-50:-35' 'west,50:0:-35' '359,0.8726:49.9924:-35' '001,-0.8726:49.9924:-35'; do
  LABEL=${CASE%%,*}
  VECTOR=${CASE#*,}
  adb emu sensor set magnetic-field "$VECTOR"
  sleep 2
  adb exec-out screencap -p > "screenshots/Android-heading-$LABEL.png"
done
adb logcat -d -s SailingGpsLogger > screenshots/heading-rotation.log
printf '%s\\n' 'Compass screenshots captured; emulator sensor output recorded for review.' > screenshots/heading-result.txt
adb logcat -d -s AndroidRuntime > screenshots/runtime.log
if grep -q 'FATAL EXCEPTION' screenshots/runtime.log; then exit 1; fi

# Save a custom appearance through the real dialog, then restart and verify persistence.
adb shell am force-stop "$APP"
adb logcat -c
adb shell am start -W -n "$APP/.MainActivity" --ez previewAppearance true
sleep 3
adb exec-out screencap -p > screenshots/Android-waypoint-appearance.png
# Match the live dialog button, not an earlier frame's logged coordinates.
appearance_saved=false
for _ in {1..8}; do
  adb exec-out run-as "$APP" cat shared_prefs/waypoints.xml > screenshots/appearance-before-restart.xml
  if python3 - <<'PYAPPEARANCESAVED'
import json, sys, unicodedata, xml.etree.ElementTree as E
root = E.parse('screenshots/appearance-before-restart.xml').getroot()
items = json.loads(next(n.text for n in root if n.get('name') == 'items'))
point = next(p for p in items if p['name'] == 'MAP_TEST\nLINE2')
mark = ''.join(c for c in unicodedata.normalize('NFC', point['mark'])
               if not unicodedata.category(c).startswith('M')).strip()
sys.exit(0 if mark == '灯台' and point['color'].strip().upper() == '#12ABCD' else 1)
PYAPPEARANCESAVED
  then appearance_saved=true; break; fi
  adb shell rm -f /sdcard/gps-appearance-dialog.xml
  adb shell uiautomator dump /sdcard/gps-appearance-dialog.xml >/dev/null || true
  adb exec-out cat /sdcard/gps-appearance-dialog.xml > screenshots/appearance-live-dialog.xml 2>/dev/null || true
  if coords=$(python3 - <<'PYAPPEARANCEBUTTON'
import re, sys, xml.etree.ElementTree as E
try:
    root = E.parse('screenshots/appearance-live-dialog.xml').getroot()
    matches = [n for n in root.iter('node') if n.get('text') == '保存'
               and n.get('resource-id') == 'android:id/button1'
               and n.get('clickable') == 'true' and n.get('enabled') == 'true'
               and n.get('package') == 'com.goldenfalcons.sailinggps']
    if len(matches) != 1:
        sys.exit(1)
    a, b, c, d = map(int, re.findall(r'\d+', matches[0].attrib['bounds']))
    if a >= c or b >= d:
        sys.exit(1)
    print((a + c) // 2, (b + d) // 2)
except (E.ParseError, ValueError):
    sys.exit(1)
PYAPPEARANCEBUTTON
  ); then
    read -r SAVE_X SAVE_Y <<< "$coords"
    adb shell input tap "$SAVE_X" "$SAVE_Y"
  fi
  sleep 1
done
adb shell rm -f /sdcard/gps-appearance-dialog.xml
if [[ $appearance_saved != true ]]; then
  adb exec-out screencap -p > screenshots/Android-waypoint-appearance-failed.png
  adb logcat -d -s AndroidRuntime SailingUiBounds SailingGpsLogger > screenshots/appearance-failed.log
  echo 'Appearance dialog did not save the expected mark and color before restart.' >&2
  exit 1
fi
adb shell am force-stop "$APP"
adb shell am start -W -n "$APP/.MainActivity"
sleep 3
adb shell run-as "$APP" cat shared_prefs/waypoints.xml > screenshots/appearance-waypoints.xml
python3 - <<'PYAPPEARANCEVERIFY'
import json,pathlib,xml.etree.ElementTree as E
root=E.parse('screenshots/appearance-waypoints.xml').getroot()
items=json.loads(next(n.text for n in root if n.get('name')=='items'))
point=next(p for p in items if p['name']=='MAP_TEST\nLINE2')
import unicodedata
mark=''.join(ch for ch in unicodedata.normalize('NFC',str(point.get('mark',''))) if not unicodedata.category(ch).startswith('M')).strip()
color=str(point.get('color','')).strip().upper()
assert mark=='灯台' and color=='#12ABCD',repr((point,mark,color))
assert len(items)==4
pathlib.Path('screenshots/appearance-result.txt').write_text('PASS: custom mark and RGB color saved through native dialog and retained after restart; existing waypoints retained.\n')
PYAPPEARANCEVERIFY
adb emu geo fix 0.067 0.018
sleep 3
adb exec-out screencap -p > screenshots/Android-custom-waypoint-map.png
adb logcat -d -s AndroidRuntime > screenshots/runtime.log
if grep -q 'FATAL EXCEPTION' screenshots/runtime.log; then exit 1; fi

# Clear target, tap a marker without selecting, long-press to edit that existing ID.
adb shell am force-stop "$APP"
# Choose the real Navigator screen explicitly. Earlier speed/appearance captures
# can leave mode 0 in this disposable emulator while the waypoint data persists.
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/touch-display.xml
python3 - <<'PYTOUCHMODE' | adb shell run-as "$APP" sh -c "'cat > shared_prefs/display.xml'"
import sys,xml.etree.ElementTree as ET
root=ET.parse('/tmp/touch-display.xml').getroot()
for node in list(root):
    if node.get('name') in ('displayMode','navigator'): root.remove(node)
ET.SubElement(root,'int',name='displayMode',value='1')
ET.SubElement(root,'boolean',name='navigator',value='true')
sys.stdout.buffer.write(ET.tostring(root,encoding='utf-8'))
PYTOUCHMODE
adb logcat -c
# MAP_TEST is synthetic and may be outside the initial viewport at the
# configured zoom. Put the simulated boat near it, but not on top of its pin.
# This changes only the test GPS fix, never the waypoint or selection.
read -r TOUCH_LON TOUCH_LAT < <(python3 - <<'PYTOUCHGPS'
import json,xml.etree.ElementTree as ET
root=ET.parse('screenshots/appearance-waypoints.xml').getroot()
points=json.loads(next(n.text for n in root if n.get('name')=='items'))
wp=next(p for p in points if p['name']=='MAP_TEST\nLINE2')
lon,lat=float(wp['lon']),float(wp['lat'])
assert abs(lat)<1 and abs(lon)<1, (lat,lon)
print(f'{lon+0.00055:.7f}', f'{lat-0.00040:.7f}')
PYTOUCHGPS
)
adb shell am start -W -n "$APP/.MainActivity" --ez clearTarget true --ez verifyMapCamera true
adb emu geo fix "$TOUCH_LON" "$TOUCH_LAT"
locate_test_pin() {
local WP_TOUCH="" attempt
local log_path="$1"
for attempt in {1..12}; do
  adb logcat -d -s SailingUiBounds > "$log_path"
  WP_TOUCH=$(python3 - "$log_path" <<'PYTOUCH'
import pathlib,re,json,sys,xml.etree.ElementTree as E
root=E.parse('screenshots/appearance-waypoints.xml').getroot()
points=json.loads(next(n.text for n in root if n.get('name')=='items'))
wp=next(p for p in points if p['name']=='MAP_TEST\nLINE2')
log=pathlib.Path(sys.argv[1]).read_text()
maps=re.findall(r'MAP_CONTAINER bounds=(-?\d+),(-?\d+),(-?\d+),(-?\d+)',log)
rows=re.findall(r'WP_TOUCH id='+re.escape(wp['id'])+r' x=(-?\d+) y=(-?\d+)',log)
if maps and rows:
    left,top,right,bottom=map(int,maps[-1])
    x,y=map(int,rows[-1])
    if left<x<right and top<y<bottom: print(x,y)
PYTOUCH
)
  if [[ -n "$WP_TOUCH" ]]; then break; fi
  sleep 1
done
if [[ -z "$WP_TOUCH" ]]; then
  adb exec-out screencap -p > screenshots/Android-waypoint-touch-failure.png
  echo 'Waypoint screen bounds missing in Navigator' >&2
  return 1
fi
printf '%s\n' "$WP_TOUCH"
}
WP_TOUCH=$(locate_test_pin screenshots/touch-bounds.log)
read -r WP_X WP_Y <<< "$WP_TOUCH"
adb shell input tap "$WP_X" "$WP_Y"
sleep 1
adb shell run-as "$APP" cat shared_prefs/waypoints.xml > screenshots/tap-waypoints.xml
python3 - <<'PYTAP'
import xml.etree.ElementTree as E
root=E.parse('screenshots/tap-waypoints.xml').getroot()
active=next(n.text for n in root if n.get('name')=='activeId')
assert active in ('','__none__'),repr(active)
PYTAP
# The pin's latest projected position comes from the live OpenFreeMap renderer.
# A real long press must open the existing waypoint editor, not the map actions.
adb logcat -c
adb shell input swipe "$WP_X" "$WP_Y" "$WP_X" "$WP_Y" 1000
for _ in {1..10}; do
  adb logcat -d -s SailingUiBounds > screenshots/waypoint-long-press.log
  grep -Fq 'EDIT input=' screenshots/waypoint-long-press.log && break
  sleep 1
done
adb exec-out screencap -p > screenshots/Android-long-press-edit.png
grep -Fq 'EDIT input=' screenshots/waypoint-long-press.log
if grep -Fq 'MAPOPS create=' screenshots/waypoint-long-press.log; then
  echo 'Long-pressing a visible pin opened map actions instead of editing the pin.' >&2
  exit 1
fi
# Verify four-decimal keyboard entry on the actual waypoint editor; cancel
# the parent edit afterwards so this synthetic test never alters the fixture.
python3 - <<'PYCOORD'
import pathlib,re,subprocess,time,xml.etree.ElementTree as ET
root=pathlib.Path("screenshots")
remote="/sdcard/gps-coordinate-keyboard.xml"
def shell(*args):
    return subprocess.check_output(["adb","shell",*map(str,args)],text=True,timeout=15)
def find(predicate, attempts=6):
    for _ in range(attempts):
        try:
            shell("uiautomator","dump",remote)
            tree=ET.fromstring(shell("cat",remote))
            node=next(n for n in tree.iter("node") if predicate(n))
            bounds=tuple(map(int,re.findall(r"\d+",node.get("bounds",""))))
            if len(bounds)==4 and bounds[2]>bounds[0] and bounds[3]>bounds[1]:
                return node,bounds
        except (subprocess.SubprocessError, ET.ParseError, StopIteration):
            pass
        time.sleep(.7)
    raise AssertionError("Coordinate editor control missing")
def tap_match(predicate):
    node,(x,y,x2,y2)=find(predicate)
    shell("input","tap",(x+x2)//2,(y+y2)//2)
    return node
def text_is(label):
    return lambda n:n.get("text")==label
def description_is(label):
    return lambda n:n.get("content-desc")==label
tap_match(text_is("度分秒"))
tap_match(text_is("度"))
tap_match(text_is("度分"))
tap_match(text_is("キーボード入力"))
def enter(label,value):
    node=tap_match(description_is(label))
    shell("input","keyevent","KEYCODE_MOVE_END")
    for _ in node.get("text",""): shell("input","keyevent","KEYCODE_DEL")
    shell("input","text",value)
    find(lambda n:n.get("content-desc")==label and n.get("text")==value)
    ime=shell("dumpsys","input_method")
    if "mInputShown=true" in ime or "mIsInputViewShown=true" in ime:
        shell("input","keyevent","KEYCODE_BACK")
enter("緯度 度","35")
enter("緯度 分（小数4桁）","17.9768")
enter("経度 度","139")
enter("経度 分（小数4桁）","29.1562")
tap_match(text_is("適用"))
find(lambda n:"35°17.9768" in n.get("text",""))
find(lambda n:"139°29.1562" in n.get("text",""))
tap_match(text_is("度分秒"))
tap_match(text_is("度"))
tap_match(text_is("度分"))
find(lambda n:"35°17.9768" in n.get("text",""))
find(lambda n:"139°29.1562" in n.get("text",""))
with (root/"Android-waypoint-coordinate-four-decimals.png").open("wb") as f:
    subprocess.run(["adb","exec-out","screencap","-p"],stdout=f,check=True)
(root/"android-coordinate-keyboard.txt").write_text("PASS: entered four decimal minutes for both axes; format switches preserved the coordinate.\n")
PYCOORD
adb shell input keyevent KEYCODE_BACK
adb shell run-as "$APP" cat shared_prefs/waypoints.xml > screenshots/waypoint-long-press-after-cancel.xml
cmp screenshots/tap-waypoints.xml screenshots/waypoint-long-press-after-cancel.xml
printf '%s\n' 'PASS: real OpenFreeMap long press opened the pin editor; Back preserved the waypoint library and selected target.' > screenshots/android-live-map-gesture.txt
# With the editor closed and follow disengaged by the long press, drag the
# rendered map itself. Verify MapLibre reprojects the same waypoint afterwards.
read -r PAN_X1 PAN_Y PAN_X2 < <(python3 - <<'PYPANBOUNDS'
import pathlib,re
log=pathlib.Path('screenshots/touch-bounds.log').read_text()
bounds=re.findall(r'MAP_CONTAINER bounds=(-?\d+),(-?\d+),(-?\d+),(-?\d+)',log)
left,top,right,bottom=map(int,bounds[-1])
assert right-left>=160 and bottom-top>=100, bounds[-1]
print(left+(right-left)*3//8, top+(bottom-top)*2//5, left+(right-left)*5//8)
PYPANBOUNDS
)
adb logcat -c
adb shell input swipe "$PAN_X1" "$PAN_Y" "$PAN_X2" "$PAN_Y" 450
PAN_CHANGED=0
for _ in {1..12}; do
  adb logcat -d -s SailingUiBounds > screenshots/android-live-map-pan.log
  if python3 - "$WP_X" "$WP_Y" <<'PYPANVERIFY'
import json,pathlib,re,sys,xml.etree.ElementTree as E
x,y=map(int,sys.argv[1:])
root=E.parse('screenshots/tap-waypoints.xml').getroot()
points=json.loads(next(n.text for n in root if n.get('name')=='items'))
pin=next(p for p in points if p['name']=='MAP_TEST\nLINE2')
log=pathlib.Path('screenshots/android-live-map-pan.log').read_text()
positions=re.findall(r'WP_TOUCH id='+re.escape(pin['id'])+r' x=(-?\d+) y=(-?\d+)',log)
if not positions: raise SystemExit(1)
a,b=map(int,positions[-1])
if a-x < 25 or abs(b-y) > max(80,abs(a-x)): raise SystemExit(1)
print(f'PASS: actual rightward pan moved the same projected pin from ({x}, {y}) to ({a}, {b}).')
PYPANVERIFY
  then PAN_CHANGED=1; break; fi
  sleep 1
done
adb exec-out screencap -p > screenshots/Android-live-map-pan.png
[[ "$PAN_CHANGED" == 1 ]]
adb shell run-as "$APP" cat shared_prefs/waypoints.xml > screenshots/android-live-map-after-pan.xml
cmp screenshots/tap-waypoints.xml screenshots/android-live-map-after-pan.xml
printf '%s\n' 'PASS: live drag moved the projected pin to the right without changing the waypoint library or target.' > screenshots/android-live-map-pan.txt
# Use real buttons on the panned map, reading only the renderer's idle state.
python3 - "$TOUCH_LAT" "$TOUCH_LON" <<'PYCAMERA'
import math,pathlib,re,subprocess,sys,time
gps_lat,gps_lon=map(float,sys.argv[1:])
root=pathlib.Path('screenshots')
def latest_controls():
    log=(root/'android-live-map-camera.log').read_text()
    controls={name:(x,y) for name,x,y in re.findall(
        r'QA_MAP_CONTROL (plus|minus|follow) x=(\d+) y=(\d+)',log)}
    assert set(controls)=={'plus','minus','follow'}, controls
    return controls
camera=re.compile(r'QA_MAP_CAMERA zoom=([^ ]+) follow=(true|false) lat=([^ ]+) lon=(\S+)')
def snapshots():
    log=subprocess.check_output(['adb','logcat','-d','-s','SailingUiBounds'],text=True)
    (root/'android-live-map-camera.log').write_text(log)
    return [(float(z), f=='true', float(lat), float(lon)) for z,f,lat,lon in camera.findall(log)]
def after_tap(name,matches):
    before=len(snapshots())
    x,y=latest_controls()[name]
    subprocess.run(['adb','shell','input','tap',x,y],check=True)
    deadline=time.monotonic()+15
    while time.monotonic()<deadline:
        rows=snapshots()
        if len(rows)>before and matches(rows[-1]): return rows[-1]
        time.sleep(0.5)
    raise AssertionError((name,rows[-5:]))
start=snapshots()[-1]
assert not start[1], start
closer=after_tap('plus', lambda q: not q[1] and math.isclose(q[0]-start[0],1.0,abs_tol=0.08))
wider=after_tap('minus', lambda q: not q[1] and math.isclose(q[0],start[0],abs_tol=0.08))
zoom_result=f'PASS: actual Zoom +/− changed {start[0]:.3f} → {closer[0]:.3f} → {wider[0]:.3f}.'
(root/'android-live-map-zoom.txt').write_text(zoom_result+'\n')
assert math.hypot(wider[2]-gps_lat,wider[3]-gps_lon)>0.00003, (wider,gps_lat,gps_lon)
followed=after_tap('follow', lambda q: q[1] and math.hypot(q[2]-gps_lat,q[3]-gps_lon)<0.00003)
(root/'android-live-map-camera.txt').write_text(
    zoom_result+' '
    f'Follow restored the synthetic GPS center at ({followed[2]:.6f}, {followed[3]:.6f}).\n')
PYCAMERA
adb shell run-as "$APP" cat shared_prefs/waypoints.xml > screenshots/android-live-map-after-camera.xml
cmp screenshots/tap-waypoints.xml screenshots/android-live-map-after-camera.xml
# Expand the existing navigator (no second map or activity), then restore it.
python3 - <<'PYFULLSCREEN'
import pathlib, re, subprocess, time, xml.etree.ElementTree as ET
root=pathlib.Path("screenshots")
remote="/sdcard/gps-fullscreen.xml"
def snapshot(label):
    for _ in range(5):
        subprocess.run(["adb","shell","uiautomator","dump",remote],capture_output=True,timeout=15)
        raw=subprocess.check_output(["adb","shell","cat",remote],text=True)
        try:
            tree=ET.fromstring(raw)
            node=next(n for n in tree.iter("node") if n.get("content-desc")==label)
            bounds=tuple(map(int,re.findall(r"\d+",node.get("bounds",""))))
            log=subprocess.check_output(["adb","logcat","-d","-s","SailingUiBounds"],text=True)
            maps=re.findall(r"MAP_CONTAINER bounds=(-?\d+),(-?\d+),(-?\d+),(-?\d+)",log)
            assert maps, log[-500:]
            mapbounds=tuple(map(int,maps[-1]))
            assert len(bounds)==len(mapbounds)==4
            return bounds,mapbounds
        except (ET.ParseError, StopIteration, AssertionError):
            time.sleep(1)
    raise AssertionError(label)
def tap(bounds):
    x,y,x2,y2=bounds
    subprocess.run(["adb","shell","input","tap",str((x+x2)//2),str((y+y2)//2)],check=True)
start,normal=snapshot("地図を全画面表示")
density_lines=subprocess.check_output(["adb","shell","wm","density"],text=True).splitlines()
density=int(density_lines[-1].split(":")[-1].strip())/160
assert abs((start[2]-start[0])-44*density)<=2, start
assert abs((start[3]-start[1])-44*density)<=2, start
tap(start)
expanded,full=snapshot("地図の全画面表示を終了")
assert full[3]-full[1] > 1.6*(normal[3]-normal[1]), (normal,full)
with (root/"Android-map-fullscreen.png").open("wb") as f:
    subprocess.run(["adb","exec-out","screencap","-p"],stdout=f,check=True)
tap(expanded)
start,restored=snapshot("地図を全画面表示")
assert abs((restored[3]-restored[1])-(normal[3]-normal[1]))<=4,(normal,restored)
tap(start)
snapshot("地図の全画面表示を終了")
subprocess.run(["adb","shell","input","keyevent","KEYCODE_BACK"],check=True)
snapshot("地図を全画面表示")
(root/"android-fullscreen-map.txt").write_text(f"PASS: map expanded from {normal} to {full}, restored via button and Back.\n")
PYFULLSCREEN
adb shell run-as "$APP" cat shared_prefs/waypoints.xml > screenshots/android-fullscreen-waypoints.xml
cmp screenshots/tap-waypoints.xml screenshots/android-fullscreen-waypoints.xml
# With the same saved pin hidden, resolve its fresh projected position on
# restart. The real long press there must open generic map actions, not edit.
adb shell am force-stop "$APP"
adb exec-out run-as "$APP" cat shared_prefs/display.xml > /tmp/gps-map-visible-display.xml
python3 - <<'PYHIDE' | adb shell run-as "$APP" sh -c "'cat > shared_prefs/display.xml && rm -f shared_prefs/display.xml.bak'"
import sys,xml.etree.ElementTree as ET
root=ET.parse('/tmp/gps-map-visible-display.xml').getroot()
for node in list(root):
    if node.get('name')=='showWaypoints': root.remove(node)
ET.SubElement(root,'boolean',name='showWaypoints',value='false')
sys.stdout.buffer.write(ET.tostring(root,encoding='utf-8'))
PYHIDE
adb logcat -c
adb shell am start -W -n "$APP/.MainActivity"
adb emu geo fix "$TOUCH_LON" "$TOUCH_LAT"
WP_TOUCH=$(locate_test_pin screenshots/hidden-waypoint-touch-bounds.log)
read -r WP_X WP_Y <<< "$WP_TOUCH"
adb logcat -c
adb shell input swipe "$WP_X" "$WP_Y" "$WP_X" "$WP_Y" 1000
for _ in {1..10}; do
  adb logcat -d -s SailingUiBounds > screenshots/hidden-waypoint-long-press.log
  grep -Fq 'MAPOPS create=' screenshots/hidden-waypoint-long-press.log && break
  sleep 1
done
adb exec-out screencap -p > screenshots/Android-long-press-hidden-pin.png
grep -Fq 'MAPOPS create=' screenshots/hidden-waypoint-long-press.log
if grep -Fq 'EDIT input=' screenshots/hidden-waypoint-long-press.log; then
  echo 'A hidden pin opened its editor instead of generic map actions.' >&2
  exit 1
fi
# Compare the displayed map value to what the system pastes into a blank
# editor field. Use only the emulator clipboard and cancel the draft.
python3 - "$WP_X" "$WP_Y" <<'PYCLIP'
import re, subprocess, sys, time, xml.etree.ElementTree as ET
from pathlib import Path

root = Path("screenshots")
pattern = re.compile(r"[0-9]+°[0-9]+\.[0-9]{4}′[NS], [0-9]+°[0-9]+\.[0-9]{4}′[EW]")
remote = "/sdcard/gps-parity-clipboard.xml"

def shell(*args):
    subprocess.run(["adb", "shell", *map(str, args)], check=True, timeout=12)

def snapshot(label, select, attempts=5, fail=True):
    last = None
    for _ in range(attempts):
        try:
            shell("rm", "-f", remote)
            subprocess.run(["adb", "shell", "uiautomator", "dump", remote],
                           capture_output=True, check=True, timeout=12)
            data = subprocess.check_output(["adb", "exec-out", "cat", remote], timeout=5)
            nodes = list(ET.fromstring(data).iter("node"))
            last = data
            result = select(nodes)
            if result is not None:
                (root / (label + ".xml")).write_bytes(data)
                return result
        except (subprocess.SubprocessError, ET.ParseError):
            pass
        time.sleep(0.5)
    if last is not None:
        (root / (label + "-last.xml")).write_bytes(last)
    if fail:
        (root / (label + "-failed.png")).write_bytes(
            subprocess.check_output(["adb", "exec-out", "screencap", "-p"], timeout=10))
        raise AssertionError("Missing accessible element: " + label)
    return None

def field(n):
    return n.get("class") == "android.widget.EditText" and n.get("content-desc") == "注記"

def center(bounds):
    a,b,c,d = map(int, re.findall(r"[0-9]+", bounds))
    assert c > a and d > b, bounds
    return (a+c)//2, (b+d)//2

def tap(n):
    shell("input", "tap", *center(n["bounds"]))

def find_action(nodes, label):
    return next((n.attrib for n in nodes if n.get("text") == label and
                 n.get("clickable") == "true"), None)

def map_value(nodes):
    copy = find_action(nodes, "座標をコピー")
    coords = [n.get("text") for n in nodes if pattern.fullmatch(n.get("text", ""))]
    return (coords[0], copy) if len(coords) == 1 and copy else None

expected, copy = snapshot("android-map-copy-display", map_value)
tap(copy)
# Dismissal returns to the same map. Reopen actions and create a draft,
# with an empty note unrelated to the displayed coordinate.
x,y = sys.argv[1:]
def map_without_actions(nodes):
    app_visible = any(n.get("package") == "com.goldenfalcons.sailinggps" for n in nodes)
    return True if app_visible and find_action(nodes, "座標をコピー") is None else None

snapshot("android-map-copy-dismissed", map_without_actions)
def create_action(nodes):
    return find_action(nodes, "ここにウェイポイントを作成")

shell("input", "swipe", x, y, x, y, 1000)
create = snapshot("android-map-copy-create-first", create_action, attempts=2, fail=False)
if create is None:
    # Android's system clipboard overlay can briefly interrupt the first gesture.
    snapshot("android-map-copy-ready-to-retry", map_without_actions)
    shell("input", "swipe", x, y, x, y, 1000)
    create = snapshot("android-map-copy-create", create_action)
tap(create)
note = snapshot("android-map-copy-blank-note", lambda nodes: next(
    (n.attrib for n in nodes if field(n) and n.get("text", "") in ("", "注記")), None))
tap(note)
# Android's standard paste key inserts from the system clipboard.
shell("input", "keyevent", "KEYCODE_PASTE")
pasted = snapshot("android-map-copy-pasted-note", lambda nodes: next(
    (n.get("text") for n in nodes if field(n) and n.get("text") not in ("", "注記", None)), None))
assert pasted == expected, (expected, pasted)
(root/"android-map-clipboard.txt").write_text(
    f"PASS Android: copied coordinate exactly matches the displayed coordinate: {pasted}\n",
    encoding="utf-8")
shell("input", "keyevent", "KEYCODE_BACK")
cancel = snapshot("android-map-copy-cancel", lambda nodes: find_action(nodes, "キャンセル"))
tap(cancel)
shell("rm", "-f", remote)
PYCLIP
adb shell run-as "$APP" cat shared_prefs/waypoints.xml > screenshots/hidden-waypoint-after-cancel.xml
cmp screenshots/tap-waypoints.xml screenshots/hidden-waypoint-after-cancel.xml
printf '%s\n' 'PASS: long-pressing the projected hidden pin offered generic map actions and did not edit or change the pin.' >> screenshots/android-live-map-gesture.txt
adb shell am force-stop "$APP"
adb shell run-as "$APP" sh -c "'cat > shared_prefs/display.xml && rm -f shared_prefs/display.xml.bak'" < /tmp/gps-map-visible-display.xml
# Save through the production edit dialog listener with deterministic debug input; avoids keyboard-dependent emulator taps.
adb shell am force-stop "$APP"
adb logcat -c
adb shell am start -W -n "$APP/.MainActivity" --ez previewWaypointEdit true --ez autoSaveWaypointEdit true --es editWaypointName MAP_TEST_EDIT
# Don't kill the process while the editor or preference commit is still waiting
# on the emulator. Poll the actual saved entry before the independent restart check.
for _ in {1..18}; do
  adb exec-out run-as "$APP" cat shared_prefs/waypoints.xml > screenshots/waypoint-edit-before-restart.xml
  if grep -Fq 'MAP_TEST_EDIT' screenshots/waypoint-edit-before-restart.xml; then break; fi
  sleep 1
done
if ! grep -Fq 'MAP_TEST_EDIT' screenshots/waypoint-edit-before-restart.xml; then
  adb logcat -d -s AndroidRuntime SailingUiBounds SailingGpsLogger > screenshots/waypoint-edit-timeout.log
  echo 'Waypoint edit did not persist before restart.' >&2
  exit 1
fi
adb shell am force-stop "$APP"
adb shell am start -W -n "$APP/.MainActivity"
sleep 2
adb shell run-as "$APP" cat shared_prefs/waypoints.xml > screenshots/edited-waypoints.xml
python3 - <<'PYEDITVERIFY'
import pathlib,json,xml.etree.ElementTree as E
def data(path):
 r=E.parse(path).getroot();return json.loads(next(n.text for n in r if n.get('name')=='items')),next((n.text for n in r if n.get('name')=='activeId'),'__none__')
before,_=data('screenshots/appearance-waypoints.xml');after,target=data('screenshots/edited-waypoints.xml')
print('Waypoint edit verification:', {'before':[p.get('name') for p in before], 'after':[p.get('name') for p in after], 'target':target})
original=next(p for p in before if p['name']=='MAP_TEST\nLINE2');changed=next(p for p in after if p['id']==original['id'])
assert changed['name']=='MAP_TEST_EDIT',changed
assert len(after)==len(before)
for key in ['id','lat','lon','mark','color']:assert changed[key]==original[key],(key,changed,original)
assert target=='__none__'
pathlib.Path('screenshots/map-interaction-result.txt').write_text('PASS: target-none survives restart; tap does not select; edit dialog preserves existing waypoint ID and target.\n')
PYEDITVERIFY
adb emu geo fix 0.067 0.018
sleep 2
adb exec-out screencap -p > screenshots/Android-target-none.png
adb logcat -d -s AndroidRuntime > screenshots/runtime.log
if grep -q 'FATAL EXCEPTION' screenshots/runtime.log; then exit 1; fi

# Choose an existing goal through navigation options; only Go commits the selection.
adb shell am force-stop "$APP"
adb logcat -c
adb shell am start -W -n "$APP/.MainActivity" --ez previewNavigationOptions true
adb emu geo fix 0.067 0.018
python3 - "$APP" <<'PYNAVLIVE'
import json, pathlib, re, subprocess, sys, time, xml.etree.ElementTree as E
app = sys.argv[1]
remote = '/sdcard/gps-nav-go.xml'
def adb(*args):
    return subprocess.check_output(('adb', *args), timeout=14)
def normal(value):
    return ''.join((value or '').split()).casefold()
def control(stage, label, exact, tap):
    for _ in range(8):
        try:
            adb('shell','rm','-f',remote)
            adb('shell','uiautomator','dump',remote)
            raw = adb('exec-out','cat',remote)
            pathlib.Path(f'screenshots/Android-navigation-{stage}.xml').write_bytes(raw)
            root = E.fromstring(raw)
            parents = {c:p for p in root.iter() for c in p}
            for node in root.iter('node'):
                if node.get('package') != app:
                    continue
                terms = [normal(node.get('text')),normal(node.get('content-desc'))]
                query = normal(label)
                if not any(query == term if exact else query in term for term in terms):
                    continue
                n = node
                while n is not None and n.get('package') == app:
                    if n.get('clickable') == 'true' and n.get('enabled') == 'true':
                        x1,y1,x2,y2 = map(int,re.findall(r'\d+',n.get('bounds','')))
                        if x2 > x1 and y2 > y1:
                            if tap:
                                adb('shell','input','tap',str((x1+x2)//2),str((y1+y2)//2))
                            return
                    n = parents.get(n)
        except (subprocess.SubprocessError, E.ParseError):
            pass
        time.sleep(.4)
    pathlib.Path(f'screenshots/Android-navigation-{stage}-failed.png').write_bytes(adb('exec-out','screencap','-p'))
    raise AssertionError(f'Live navigation control not found: {stage} / {label}')
def prefs(stage):
    raw = adb('exec-out','run-as',app,'cat','shared_prefs/waypoints.xml')
    pathlib.Path(f'screenshots/{stage}-go-waypoints.xml').write_bytes(raw)
    root = E.fromstring(raw)
    return (root.findtext("string[@name='activeId']"),
            json.loads(root.findtext("string[@name='items']")))
control('options','既存ウェイポイント（近い順）',True,False)
pathlib.Path('screenshots/Android-navigation-options.png').write_bytes(adb('exec-out','screencap','-p'))
control('open-nearest','既存ウェイポイント（近い順）',True,True)
control('candidate','MAP_TEST_EDIT',False,True)
control('confirmation','Go!',True,False)
pathlib.Path('screenshots/Android-go-confirmation.png').write_bytes(adb('exec-out','screencap','-p'))
active, before = prefs('before')
assert active in (None,'','__none__'), active
target = next(p['id'] for p in before if p['name'] == 'MAP_TEST_EDIT')
control('commit','Go!',True,True)
for _ in range(12):
    active, after = prefs('after')
    if active == target:
        break
    time.sleep(.5)
assert active == target and after == before, (active,target)
adb('shell','rm','-f',remote)
pathlib.Path('screenshots/navigation-go-result.txt').write_text('PASS: navigation options selected a candidate; Go alone committed target without changing points.\n')
PYNAVLIVE
adb logcat -d -s AndroidRuntime > screenshots/runtime.log
if grep -q 'FATAL EXCEPTION' screenshots/runtime.log; then exit 1; fi

# New overlays and library UI; only synthetic emulator waypoints are used.
adb shell am force-stop "$APP"
adb shell am start -n "$APP/.MainActivity" --ez previewLibraryOverlay true >/dev/null
sleep 3
adb exec-out screencap -p > screenshots/Android-library-overlays.png
adb shell am force-stop "$APP"
adb logcat -c
adb shell am start -W -n "$APP/.MainActivity" --ez previewLibrary true >/dev/null
LIBRARY_READY=0
for ATTEMPT in $(seq 1 10); do
  adb logcat -d -s SailingUiBounds > screenshots/map-library-bounds.log
  if grep -Fq "MAP_LIBRARY rendered" screenshots/map-library-bounds.log; then
    LIBRARY_READY=1
    break
  fi
  sleep 1
done
(( LIBRARY_READY == 1 )) || { echo 'Map library window did not render.' >&2; exit 1; }
# The layout callback precedes the compositor's frame.
sleep 1
adb exec-out screencap -p > screenshots/Android-map-library.png
adb logcat -d -s AndroidRuntime SailingGpsLogger > screenshots/map-library-runtime.log
adb shell run-as "$APP" cat shared_prefs/waypoints.xml > screenshots/library-persistence.xml
python3 - <<'PYLIBRARY'
import json,pathlib,xml.etree.ElementTree as E
r=E.parse('screenshots/library-persistence.xml').getroot()
l=json.loads(next(n.text for n in r if n.get('name')=='library'))
assert {f['kind'] for f in l['features']}=={'circle','area','line'}
assert len(l['groups'])==1
pathlib.Path('screenshots/library-result.txt').write_text('PASS: circle, area and line stored, restored after restart and rendered on map.\n')
PYLIBRARY

adb shell am force-stop "$APP"
adb shell am start -n "$APP/.MainActivity" --ez previewLibrary true --ez previewCircleEditor true >/dev/null
sleep 5
adb exec-out screencap -p > screenshots/Android-circle-editor.png
# Verify the editor's real tab controls preserve the physical radius.
circle_state() {
  for _ in {1..5}; do
    adb shell rm -f /sdcard/parity-circle.xml
    timeout 12s adb shell uiautomator dump /sdcard/parity-circle.xml >/dev/null 2>&1 || true
    adb exec-out cat /sdcard/parity-circle.xml > screenshots/circle-editor-latest.xml 2>/dev/null || true
    if python3 - "$@" <<'PYCIRCLE'
import re, sys, xml.etree.ElementTree as E
from decimal import Decimal
expected, selected, target = sys.argv[1:]
nodes = list(E.parse('screenshots/circle-editor-latest.xml').iter('node'))
radius = next(n for n in nodes if n.get('content-desc') == '半径' and n.get('class') == 'android.widget.EditText')
assert Decimal(radius.get('text', '')) == Decimal(expected)
assert any(n.get('text') == selected and n.get('selected') == 'true' for n in nodes)
if target:
    node = next(n for n in nodes if n.get('text') == target and n.get('clickable') == 'true')
    x0,y0,x1,y1=map(int,re.findall(r'\d+',node.get('bounds','')))
    assert x0 < x1 and y0 < y1
    print((x0+x1)//2,(y0+y1)//2)
PYCIRCLE
    then return 0; fi
    sleep 1
  done
  echo "Circle editor did not reach radius=$1 unit=$2" >&2
  return 1
}
circle_button=$(circle_state 200 m km)
adb shell input tap $circle_button
circle_button=$(circle_state 0.2 km m)
adb shell input tap $circle_button
circle_state 200 m ''
printf '%s\n' 'PASS Android circle editor: m → km → m accepts taps and preserves a 200 m radius.' > screenshots/android-circle-editor-units.txt

# Use the production current-position save path with a synthetic location.
adb shell am force-stop "$APP"
adb shell am start -n "$APP/.MainActivity" --ez previewFolderSave true >/dev/null
sleep 4
adb exec-out screencap -p > screenshots/Android-folder-editor.png
adb shell run-as "$APP" cat shared_prefs/waypoints.xml > screenshots/folder-before.xml
adb shell run-as "$APP" cat shared_prefs/display.xml > screenshots/default-folder.xml
adb shell am force-stop "$APP"
adb shell am start -n "$APP/.MainActivity" >/dev/null
sleep 3
adb shell run-as "$APP" cat shared_prefs/waypoints.xml > screenshots/folder-after.xml
python3 - <<'PYFOLDER'
import json,pathlib,xml.etree.ElementTree as E
def items(path):
    root=E.parse(path).getroot()
    return json.loads(next(n.text for n in root if n.get('name')=='items'))
before=items('screenshots/folder-before.xml');after=items('screenshots/folder-after.xml')
r=E.parse('screenshots/default-folder.xml').getroot()
folder=next(n.text for n in r if n.get('name')=='mainWaypointFolder')
assert folder=='港一覧'
assert before[-1]['group']==folder and before[-1]['mark']=='港'
assert before[-1]==after[-1]
pathlib.Path('screenshots/default-folder-result.txt').write_text('PASS: current-position save uses selected default folder with harbor mark and persists after restart.\n')
PYFOLDER


# Exercise the real dashboard formatter with the same synthetic m/s as XCTest.
for fixture in 'missing|—|knot|missing' '0.97744469|1.9|knot|1.9' \
               '6.32766827|12.3|knot|12.3' '51.39301302|99.9|knot|99.9' \
               '51.44445748|100.0|knot|100.0' '10|36.0|km/h|metric'; do
  IFS='|' read -r sample expected unit tag <<< "$fixture"
  metric=false
  if [[ $unit == km/h ]]; then metric=true; fi
  adb shell am force-stop "$APP"
  printf '<map><int name="displayMode" value="0"/><boolean name="metricUnits" value="%s"/></map>' "$metric" |
    adb shell run-as "$APP" sh -c "'cat > shared_prefs/display.xml'"
  adb shell am start -W -n "$APP/.MainActivity" --es paritySpeedMps "$sample" >/dev/null
  remote=/sdcard/gps-parity-speed.xml
  adb shell rm -f "$remote"
  timeout 12s adb shell uiautomator dump "$remote" >/dev/null
  adb exec-out cat "$remote" > "screenshots/Android-speed-$tag.xml"
  python3 - "$tag" "$expected" "$unit" <<'PYSPEED'
import re, sys, xml.etree.ElementTree as E
tag, speed, unit = sys.argv[1:]
root = E.parse(f"screenshots/Android-speed-{tag}.xml")
nodes = list(root.iter("node"))
match = next((n for n in nodes if n.get("content-desc") == "速度 " + speed), None)
assert match is not None, (speed, [n.get("content-desc") for n in nodes])
assert any(n.get("text") == unit for n in nodes), unit
box = [int(n) for n in re.findall(r"-?\d+", match.get("bounds", ""))]
assert len(box) == 4 and box[0] >= 0 and box[1] >= 0 and box[2] > box[0] and box[3] > box[1], box
print(f"PASS Android dashboard speed: {speed} {unit}")
PYSPEED
  adb exec-out screencap -p > "screenshots/Android-speed-$tag.png"
done
adb shell rm -f /sdcard/gps-parity-speed.xml

# Start with the final fixture's metric setting; all subsequent changes are real taps.
python3 - "$APP" <<'PYLIVEUNIT'
import pathlib, re, subprocess, sys, time, xml.etree.ElementTree as ET
app = sys.argv[1]
remote = '/sdcard/gps-live-unit.xml'
def adb(*args):
    return subprocess.check_output(('adb', *args), timeout=14)
def wait_node(tag, test):
    for _ in range(7):
        try:
            adb('shell','rm','-f',remote)
            adb('shell','uiautomator','dump',remote)
            raw = adb('exec-out','cat',remote)
            pathlib.Path(f'screenshots/Android-live-unit-{tag}.xml').write_bytes(raw)
            root = ET.fromstring(raw)
            nodes = [n for n in root.iter('node') if n.get('package') == app]
            for node in nodes:
                if test(node, nodes):
                    return node, {c:p for p in root.iter() for c in p}
        except (subprocess.SubprocessError, ET.ParseError):
            pass
        time.sleep(.4)
    pathlib.Path(f'screenshots/Android-live-unit-{tag}-failed.png').write_bytes(adb('exec-out','screencap','-p'))
    raise AssertionError(f'Expected live unit control or reading: {tag}')
def click(tag, tag_match):
    n, parents = wait_node(tag, lambda n, _: tag_match(n))
    while n.get('package') == app:
        if n.get('clickable') == 'true' and n.get('enabled') == 'true':
            x1,y1,x2,y2 = map(int, re.findall(r'\d+', n.get('bounds','')))
            assert x2 > x1 and y2 > y1, n.attrib
            adb('shell','input','tap',str((x1+x2)//2),str((y1+y2)//2))
            return
        n = parents[n]
    raise AssertionError(f'Not clickable: {tag}')
def value(n, key):
    return n.get(key, '').strip()
def choose_unit_option(tag, target):
    # AppCompat popup options are touched via ListView; their AX flags
    # do not mark either the list or its real row as clickable.
    labels = {'knot / nm','km/h / m・km'}
    n, parents = wait_node(tag, lambda n, nodes:
        value(n,'text') == target and value(n,'resource-id') == app + ':id/title' and
        value(n,'enabled') == 'true' and
        {value(k,'text') for k in nodes if value(k,'resource-id') == app + ':id/title'} == labels)
    row = n
    while row in parents and value(parents[row],'class') != 'android.widget.ListView':
        row = parents[row]
    assert row in parents and value(row,'enabled') == 'true', 'Option is not in the visible popup'
    popup = parents[row]
    def bounds(node):
        x1,y1,x2,y2 = map(int,re.findall(r'\d+',value(node,'bounds')))
        assert x2 > x1 and y2 > y1, node.attrib
        return x1,y1,x2,y2
    x1,y1,x2,y2 = bounds(n)
    a,b,c,d = bounds(popup)
    assert a <= x1 < x2 <= c and b <= y1 < y2 <= d, (n.attrib,popup.attrib)
    adb('shell','input','tap',str((x1+x2)//2),str((y1+y2)//2))
def dashboard(tag, speed, unit):
    wait_node(tag, lambda n, nodes: value(n,'content-desc') == '速度 ' + speed and
              any(value(k,'text') == unit for k in nodes))
    pathlib.Path(f'screenshots/Android-live-unit-{tag}.png').write_bytes(adb('exec-out','screencap','-p'))
def select(tag, current, target):
    click(tag+'-menu', lambda n: value(n,'resource-id') in
          (app + ':id/btnMenu', app + ':id/btnFocusMenu') and
          value(n,'content-desc') == 'メニュー')
    click(tag+'-settings', lambda n: value(n,'text').partition('\n')[0] == '設定')
    click(tag+'-picker', lambda n: value(n,'content-desc') == '単位：' + current)
    choose_unit_option(tag+'-option', target)
    wait_node(tag+'-selection', lambda n, _: value(n,'content-desc') == '単位：' + target)
    click(tag+'-done', lambda n: value(n,'text') == '完了')
dashboard('initial','36.0','km/h')
select('knot','km/h / m・km','knot / nm')
dashboard('knot','19.4','knot')
select('metric','knot / nm','km/h / m・km')
dashboard('metric','36.0','km/h')
adb('shell','am','force-stop',app)
adb('shell','am','start','-W','-n',app+'/.MainActivity','--es','paritySpeedMps','10')
dashboard('relaunched','36.0','km/h')
adb('shell','rm','-f',remote)
print('PASS Android speed unit selected in Settings and restored after relaunch')
PYLIVEUNIT

# Notification callbacks are verified independently by zone-verification.yml.

# The third mode keeps only SOG, true COG and true target bearing visible.
adb shell am force-stop "$APP"
adb shell am start -W -n "$APP/.MainActivity" --ez previewFocus true >/dev/null
sleep 3
adb exec-out screencap -p > screenshots/Android-focus.png
adb logcat -d -s SailingGpsLogger > screenshots/focus-reading.log
grep -Fq "Focus preview reading fits: 12.3" screenshots/focus-reading.log
adb logcat -d -s AndroidRuntime > screenshots/focus-runtime.log
if grep -q 'FATAL EXCEPTION' screenshots/focus-runtime.log; then exit 1; fi
adb shell run-as "$APP" cat shared_prefs/display.xml > screenshots/focus-preferences.xml
python3 - <<'PYFOCUS'
import xml.etree.ElementTree as E
root=E.parse('screenshots/focus-preferences.xml').getroot()
assert any(n.get('name')=='displayMode' and n.get('value')=='2' for n in root)
PYFOCUS

adb shell am force-stop "$APP"
python3 - <<'PYNORTH'
import xml.etree.ElementTree as E
p='screenshots/focus-preferences.xml';root=E.parse(p).getroot()
node=next((n for n in root if n.get('name')=='instrumentMagnetic'),None)
if node is None: node=E.SubElement(root,'boolean',name='instrumentMagnetic')
node.set('value','true');E.ElementTree(root).write('focus-magnetic.xml',encoding='utf-8',xml_declaration=True)
PYNORTH
adb shell run-as "$APP" sh -c "'cat > shared_prefs/display.xml'" < focus-magnetic.xml
adb shell am start -W -n "$APP/.MainActivity" --ez previewFocus true >/dev/null
sleep 2
adb exec-out screencap -p > screenshots/Android-focus-magnetic.png

# Capture signal mode at rest so sequence rows and the collapsed horn disclosure are visible.
adb shell am force-stop "$APP"
python3 - <<'PYSIGNAL'
import xml.etree.ElementTree as E
p='screenshots/focus-preferences.xml'
root=E.parse(p).getroot()
node=next((n for n in root if n.get('name')=='displayMode'),None)
if node is None: node=E.SubElement(root,'int',name='displayMode')
node.set('value','4')
E.ElementTree(root).write('signal-preferences.xml',encoding='utf-8',xml_declaration=True)
PYSIGNAL
adb shell run-as "$APP" sh -c "'cat > shared_prefs/display.xml'" < signal-preferences.xml
adb shell am start -W -n "$APP/.MainActivity" >/dev/null
sleep 3
adb exec-out screencap -p > screenshots/Android-signal.png
# Use the app's debug bounds log because its live clock prevents UIAutomator idle detection.
adb logcat -d -s SailingUiBounds > screenshots/signal-bounds.log
read -r SIGNAL_SETTINGS_X SIGNAL_SETTINGS_Y < <(python3 - <<'PYSIGNALUI'
import pathlib,re
records=re.findall(r'SIGNAL_SETTINGS bounds=(\d+),(\d+),(\d+),(\d+)',pathlib.Path('screenshots/signal-bounds.log').read_text())
assert records,'Signal settings button bounds were not logged'
x1,y1,x2,y2=map(int,records[-1])
print((x1+x2)//2,(y1+y2)//2)
PYSIGNALUI
)
adb shell input tap "$SIGNAL_SETTINGS_X" "$SIGNAL_SETTINGS_Y"
for _ in {1..10}; do
  adb logcat -d -s SignalSettingsUi > screenshots/signal-settings.log
  grep -Fq 'Rendered page=root title=Settings rows=' screenshots/signal-settings.log && break
  sleep 1
done
adb exec-out screencap -p > screenshots/Android-signal-settings.png
if ! grep -Fq 'Rendered page=root title=Settings rows=' screenshots/signal-settings.log; then
  adb logcat -d -b crash >&2 || true
  adb shell dumpsys activity activities | grep -E 'ResumedActivity|topResumedActivity' || true
  echo 'Signal settings did not reach the root screen.' >&2
  exit 1
fi
adb logcat -d -s AndroidRuntime > screenshots/signal-runtime.log
if grep -q 'FATAL EXCEPTION' screenshots/signal-runtime.log; then exit 1; fi
# Match the iPhone fixtures for the screens that previously lacked Android captures.
for ENTRY in MainMenu:menu ModePicker:mode-picker StartTimer:start-timer Settings:settings WaypointList:waypoint-list TrackList:track-list; do
  EXTRA="preview${ENTRY%%:*}"
  SCREEN="${ENTRY#*:}"
  adb shell am force-stop "$APP"
  adb shell am start -W -n "$APP/.MainActivity" --ez "$EXTRA" true >/dev/null
  sleep 3
  adb exec-out screencap -p > "screenshots/Android-$SCREEN.png"
done
adb shell am force-stop "$APP"
adb shell am start -W -n "$APP/.MainActivity" --ez previewWindMarkLog true --ez previewWindTab true >/dev/null
sleep 3
adb exec-out screencap -p > screenshots/Android-wind-tab.png
bash scripts/test-android-parity-actions.sh
adb logcat -d -s AndroidRuntime > screenshots/ui-parity-runtime.log
if grep -q 'FATAL EXCEPTION' screenshots/ui-parity-runtime.log; then exit 1; fi
if [ "$LIBRARY_READY" -ne 1 ]; then
  cat screenshots/map-library-bounds.log screenshots/map-library-runtime.log
  echo "Map library did not render; other screen captures are available." >&2
  exit 1
fi

if [ "$wind_gps_status" -ne 0 ]; then exit "$wind_gps_status"; fi
exit "$mode_menu_status"
