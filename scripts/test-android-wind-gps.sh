#!/usr/bin/env bash
set -euo pipefail
APP=com.goldenfalcons.sailinggps
mkdir -p screenshots
# Let a real emulator fix age with the same wind screen still open.
# Only this disposable emulator's location setting is briefly changed.
case "$(adb get-serialno)" in emulator-*) ;; *) exit 1 ;; esac
adb shell am force-stop "$APP"
adb shell am start -W -n "$APP/.MainActivity" --ez previewWindMarkLog true --ez previewWindTab true >/dev/null
python3 - "$APP" <<'PYWINDGPS'
from pathlib import Path
import subprocess
import sys
import time
import xml.etree.ElementTree as E

app = sys.argv[1]
remote = "/sdcard/parity-wind-gps.xml"

def adb(*args, timeout=14):
    return subprocess.check_output(("adb", *args), timeout=timeout)

def matches_position(node, expected):
    text = node.get("text", "")
    prefix = "記録位置: "
    if not text.startswith(prefix):
        return False
    value = text[len(prefix):]
    if isinstance(expected, str):
        return value == expected
    try:
        actual = tuple(float(part) for part in value.split(","))
    except ValueError:
        return False
    # Android Emulator quantizes injected GPS coordinates before the app sees them.
    return len(actual) == 2 and all(abs(a - b) <= 0.000005 for a, b in zip(actual, expected))

def wait(stage, enabled, position, limit, replenish=None):
    end = time.monotonic() + limit
    last_fix = None
    while time.monotonic() < end:
        if replenish is not None:
            adb("emu", "geo", "fix", *replenish)
            last_fix = time.monotonic()
        try:
            adb("shell", "rm", "-f", remote)
            adb("shell", "uiautomator", "dump", remote)
            raw = adb("exec-out", "cat", remote)
            Path(f"screenshots/android-wind-gps-{stage}.xml").write_bytes(raw)
            root = E.fromstring(raw)
            nodes = [n for n in root.iter("node") if n.get("package") == app]
        except (E.ParseError, subprocess.SubprocessError):
            nodes = []
        if (any(n.get("text") == "現在地で風を記録" and n.get("enabled") == enabled for n in nodes)
                and any(matches_position(n, position) for n in nodes)):
            Path(f"screenshots/Android-wind-gps-{stage}.png").write_bytes(adb("exec-out", "screencap", "-p"))
            return last_fix
        time.sleep(.75)
    Path(f"screenshots/Android-wind-gps-{stage}-failed.png").write_bytes(adb("exec-out", "screencap", "-p"))
    raise AssertionError(f"Wind GPS state not reached: {stage}, enabled={enabled}, position={position}")

get = ("shell", "cmd", "location", "is-location-enabled")
set_state = ("shell", "cmd", "location", "set-location-enabled")
assert adb(*get).strip() == b"true"
try:
    last_fix = wait("fresh", "true", (0.023, 0.070), 30, ("0.070000", "0.023000"))
    adb(*set_state, "false")
    assert adb(*get).strip() == b"false"
    wait("expired", "false", "GPS受信待ち", 78)
    age = time.monotonic() - last_fix
    assert age >= 57, f"Wind button did not wait for the retained fix to expire: {age:.1f}s"
finally:
    adb(*set_state, "true")
assert adb(*get).strip() == b"true"
wait("recovered", "true", (0.024, 0.071), 30, ("0.071000", "0.024000"))
adb("shell", "rm", "-f", remote)
Path("screenshots/android-wind-gps-outage.txt").write_text(
    f"PASS: existing real emulator fix expired without reopening, after {age:.1f}s, and a new fix re-enabled wind recording.\n")
print("PASS Android wind recording GPS expiry and recovery in the same screen")
PYWINDGPS
