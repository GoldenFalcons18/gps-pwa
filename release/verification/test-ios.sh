#!/usr/bin/env bash
set -euo pipefail
mkdir -p evidence
cp release/verification/RecordModeVerification.swift evidence/
cd ios
mkdir -p RecordModeVerification
cp ../release/verification/RecordModeVerification.swift RecordModeVerification/
python3 - <<'PY'
from pathlib import Path
p=Path('project.yml')
s=p.read_text().replace('    scheme: {}','    scheme:\n      testTargets: [RecordModeVerification]',1)
p.write_text(s+'''
  RecordModeVerification:
    type: bundle.ui-testing
    platform: iOS
    sources: [RecordModeVerification]
    dependencies:
      - target: SailingGPS
    settings:
      base:
        GENERATE_INFOPLIST_FILE: YES
        PRODUCT_BUNDLE_IDENTIFIER: com.goldenfalcons.sailinggps.recordmodeverification
''')
PY
xcodegen generate
DEVICE=$(xcrun simctl list devices available --json | python3 -c 'import json,sys; d=json.load(sys.stdin)["devices"]; print(next(v["udid"] for k in sorted(d,reverse=True) if "iOS-" in k for v in d[k] if v["name"].startswith("iPhone")))')
APP=com.goldenfalcons.sailinggps
xcodebuild -project SailingGPS.xcodeproj -scheme SailingGPS -destination "id=$DEVICE" -configuration Debug -derivedDataPath record-build CODE_SIGNING_ALLOWED=NO build-for-testing > ../evidence/ios-build.log 2>&1
install_app() {
  if ! xcrun simctl list devices booted | grep -Fq "$DEVICE"; then xcrun simctl boot "$DEVICE" || return; fi
  xcrun simctl bootstatus "$DEVICE" -b || return
  xcrun simctl install "$DEVICE" record-build/Build/Products/Debug-iphonesimulator/SailingGPS.app
}
if ! install_app > ../evidence/ios-install.log 2>&1; then
  if ! grep -Fq 'Unable to lookup in current state: Shutdown' ../evidence/ios-install.log; then
    cat ../evidence/ios-install.log
    exit 1
  fi
  install_app >> ../evidence/ios-install.log 2>&1
fi
xcrun simctl privacy "$DEVICE" grant location-always "$APP"
DATA=$(xcrun simctl get_app_container "$DEVICE" "$APP" data)
export DATA
python3 - <<'PY'
import json,os
from pathlib import Path
d=Path(os.environ["DATA"])/"Documents"
logs=d/"wind-mark-logs"; logs.mkdir(parents=True,exist_ok=True)
tracks=d/"tracks"; tracks.mkdir(exist_ok=True)
(tracks/"retained.csv").write_bytes(b"record-mode-test-track\n")
mark=[dict(date=day,time="10:15:00",mark_tag=tag,latitude=.01,longitude=.05) for day,tag in [("2026-01-01","Remove"),("2026-01-02","Keep")]]
wind=[dict(item,latitude=.01,longitude=.05,wind_from_deg=270,wind_speed_kn=12) for item in [dict(date="2026-01-01",time="10:15:00"),dict(time="2026-01-02T12:00:00Z"),dict(time="18:00:00")]]
for name,rows in [("mark",mark),("wind",wind)]: (logs/f"{name}-log.json").write_text(json.dumps(rows))
PY
(
  while :; do
    xcrun simctl location "$DEVICE" set "0.020000,0.069000"
    sleep 2
    xcrun simctl location "$DEVICE" set "0.020005,0.069000"
    sleep 2
  done
) &
FEED=$!
trap 'kill "$FEED" 2>/dev/null || true' EXIT
xcodebuild -project SailingGPS.xcodeproj -scheme SailingGPS -destination "id=$DEVICE" -configuration Debug -derivedDataPath record-build -parallel-testing-enabled NO -resultBundlePath ../evidence/record-mode.xcresult -only-testing:RecordModeVerification CODE_SIGNING_ALLOWED=NO test-without-building | tee ../evidence/ios-record-mode.log
DATA=$(xcrun simctl get_app_container "$DEVICE" "$APP" data)
test ! -e "$DATA/Documents/wind-mark-logs/mark-log.json"
test ! -e "$DATA/Documents/wind-mark-logs/wind-log.json"
cmp <(printf 'record-mode-test-track\n') "$DATA/Documents/tracks/retained.csv"
printf '%s\n' 'PASS iPhone scoped release: actual today recording, dated cancellation and deletion, relaunch, full clear, preserved track bytes.' > ../evidence/ios-result.txt
