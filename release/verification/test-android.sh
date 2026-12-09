#!/usr/bin/env bash
set -euo pipefail
mkdir -p evidence
APP=com.goldenfalcons.sailinggps
adb install android/app/build/outputs/apk/debug/app-debug.apk
adb shell pm grant "$APP" android.permission.ACCESS_FINE_LOCATION
adb shell pm grant "$APP" android.permission.ACCESS_COARSE_LOCATION
adb shell pm grant "$APP" android.permission.ACCESS_BACKGROUND_LOCATION
adb shell pm grant "$APP" android.permission.POST_NOTIFICATIONS
open_mode() {
  adb shell am start -W -n "$APP/.MainActivity" --ez previewWindMarkLog true >/dev/null
}
open_mode
sleep 3
adb shell am force-stop "$APP"
adb shell run-as "$APP" mkdir -p files/wind-mark-logs files/tracks
adb shell run-as "$APP" sh -c "'cat > files/wind-mark-logs/mark-log.json'" <<'JSON'
[{"date":"2026-01-01","time":"10:15:00","markTag":"Remove","latitude":0.01,"longitude":0.05},{"date":"2026-01-02","time":"10:15:00","markTag":"Keep","latitude":0.01,"longitude":0.05}]
JSON
adb shell run-as "$APP" sh -c "'cat > files/wind-mark-logs/wind-log.json'" <<'JSON'
[{"date":"2026-01-01","time":"10:15:00","latitude":0.01,"longitude":0.05,"windFromDegrees":270,"windSpeedKnots":12},{"time":"2026-01-02T12:00:00Z","latitude":0.01,"longitude":0.05,"windFromDegrees":270,"windSpeedKnots":12},{"time":"18:00:00","latitude":0.01,"longitude":0.05,"windFromDegrees":0,"windSpeedKnots":8}]
JSON
printf 'record-mode-test-track\n' | adb shell run-as "$APP" sh -c "'cat > files/tracks/retained.csv'"
open_mode
ui() {
 local label=$1 kind=${2:-tap} xy
 for _ in {1..8}; do
  adb shell rm -f /sdcard/record-release.xml
  adb shell uiautomator dump /sdcard/record-release.xml >/dev/null 2>&1 || continue
  adb exec-out cat /sdcard/record-release.xml > evidence/android-record-ui.xml
  if xy=$(python3 - "$label" "$kind" <<'PY'
import re,sys,xml.etree.ElementTree as E
label,kind=sys.argv[1:]
nodes=[n for n in E.parse("evidence/android-record-ui.xml").iter("node")
       if n.get("package")=="com.goldenfalcons.sailinggps" and n.get("text")==label]
if kind=="tap": nodes=[n for n in nodes if n.get("enabled")=="true"]
assert len(nodes)==1,(label,len(nodes))
if kind=="tap":
    x,y,X,Y=map(int,re.findall(r"\d+",nodes[0].get("bounds","")))
    assert x<X and y<Y
    print((x+X)//2,(y+Y)//2)
PY
  ); then
   if [[ -n "$xy" ]]; then
    printf 'Tapping %s at %s\n' "$label" "$xy"
    adb shell input tap $xy
   fi
   return
  fi
  if [[ "$label" == 全削除 || "$label" == 日付を選択 ]]; then adb shell input swipe 540 1710 540 1120 280; fi
  if [[ "$label" == 記録済み:* ]]; then adb shell input swipe 540 1120 540 1710 280; fi
 done
 adb exec-out screencap -p > evidence/android-record-failed.png
 return 1
}
logsum() {
 adb exec-out run-as "$APP" sha256sum files/wind-mark-logs/mark-log.json files/wind-mark-logs/wind-log.json
}
logsum > /tmp/before-day
ui 日付を選択
ui 2026-01-01
ui 'マーク 1件・風 1件' present
ui 選んだ日を削除
ui '選んだ日の記録を削除しますか？' present
ui キャンセル
logsum > /tmp/cancel-day
cmp /tmp/before-day /tmp/cancel-day
ui 選んだ日を削除
ui '選んだ日の記録を削除しますか？' present
# Wait for the UI and both on-disk writes before force-stopping the app.
ui 削除
ui '記録済み: 1件' present
for kind in mark wind; do
 adb exec-out run-as "$APP" cat "files/wind-mark-logs/$kind-log.json" > "evidence/android-day-before-relaunch-$kind.json"
done
adb shell am force-stop "$APP"
open_mode
ui '記録済み: 1件' present
for kind in mark wind; do
 adb exec-out run-as "$APP" cat "files/wind-mark-logs/$kind-log.json" > "evidence/android-day-$kind.json"
done
python3 - <<'PY'
import json
from pathlib import Path
read=lambda name: json.loads(Path(f"evidence/android-day-{name}.json").read_text())
assert [(x["date"],x["markTag"]) for x in read("mark")]==[("2026-01-02","Keep")]
assert [x["time"] for x in read("wind")]==["2026-01-02T12:00:00Z","18:00:00"]
for kind in ("mark","wind"):
    live=Path(f"evidence/android-day-before-relaunch-{kind}.json").read_bytes()
    assert live==Path(f"evidence/android-day-{kind}.json").read_bytes()
PY
logsum > /tmp/before-all
ui 全削除
ui '風・マークの記録を全削除しますか？' present
ui キャンセル
logsum > /tmp/cancel-all
cmp /tmp/before-all /tmp/cancel-all
ui 全削除
ui '風・マークの記録を全削除しますか？' present
ui 全削除
ui '記録済み: 0件' present
adb shell am force-stop "$APP"
open_mode
ui '記録済み: 0件' present
adb shell run-as "$APP" test ! -e files/wind-mark-logs/mark-log.json
adb shell run-as "$APP" test ! -e files/wind-mark-logs/wind-log.json
adb exec-out run-as "$APP" cat files/tracks/retained.csv > /tmp/retained-track
cmp <(printf 'record-mode-test-track\n') /tmp/retained-track
printf '%s\n' 'PASS Android scoped release: cancellation kept raw files, selected date only removed, legacy undated/other day survived, full clear persisted, track identical.' > evidence/android-result.txt
