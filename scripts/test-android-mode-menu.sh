#!/usr/bin/env bash
# Run against an already installed debug APK on a disposable emulator only.
set -euo pipefail
case "$(adb get-serialno)" in emulator-*) ;; *) exit 1 ;; esac
app=com.goldenfalcons.sailinggps
mkdir -p screenshots
adb shell am force-stop "$app"
adb emu geo fix 0.067 0.018 >/dev/null
adb shell am start -W -n "$app/.MainActivity" >/dev/null
python3 - "$app" <<'PYMODEMENU'
import re, subprocess, sys, time, xml.etree.ElementTree as ET
from pathlib import Path
app = sys.argv[1]
remote = "/sdcard/gps-parity-mode-menu.xml"

def adb(*args):
    return subprocess.check_output(["adb", *map(str,args)], timeout=14)

def shell(*args):
    return adb("shell", *args)

prefix = "android-mode-menu"

def scan(stage, query, scroll=False):
    for attempt in range(13 if scroll else 6):
        try:
            shell("uiautomator", "dump", remote)
            xml = adb("exec-out", "cat", remote)
            Path("screenshots", f"{prefix}-{stage}-latest.xml").write_bytes(xml)
            result = query(ET.fromstring(xml))
            if result is not None:
                Path("screenshots", f"{prefix}-{stage}.xml").write_bytes(xml)
                return result
        except (subprocess.SubprocessError, ET.ParseError):
            pass
        time.sleep(.5)
        if scroll and 0 < attempt < 12:
            # Each half of the main menu is independently scrollable. Swipe
            # inside both columns, not the central gap between their cards.
            x = 160 if attempt <= 5 else 480 if attempt <= 10 else 320
            shell("input", "swipe", x, 1040, x, 460, 400)
    raise AssertionError("No live UI match: " + stage)

def match(root, predicate):
    return next((n for n in root.iter("node") if predicate(n)), None)

def touch(n):
    a,b,c,d = map(int, re.findall(r"[0-9]+", n.get("bounds", "")))
    assert c>a and d>b, n.attrib
    shell("input", "tap", (a+c)//2, (b+d)//2)

def has_text(root, text):
    return match(root, lambda n: n.get("text") == text) is not None

# Select from the actual menu rather than setting displayMode directly.
names = ["スピードメーター", "ナビゲーション", "セーリング", "タイマー", "シグナル", "風・マーク記録"]

def mode_title(root, expected=None):
    return match(root, lambda n: n.get("resource-id") == f"{app}:id/tvModeTitle" and
                 (expected is None or n.get("text") == expected))

def mode_label(node):
    # Android's menu button accessible value includes the subtitle on a new line.
    return node.get("text", "").partition("\n")[0]

def mode_button(root, label):
    return match(root, lambda n: mode_label(n) == label and n.get("clickable") == "true")

def open_main_mode_menu():
    touch(scan("mode-menu", lambda root: match(root, lambda n:
        n.get("resource-id") in (f"{app}:id/btnMenu", f"{app}:id/btnFocusMenu"))))

def open_mode_picker(compact=False):
    touch(scan("mode-tile", lambda root: mode_button(root, "モード"), scroll=compact))
    def picker(root):
        visible = [mode_label(n) for n in root.iter("node") if n.get("clickable") == "true" and mode_label(n) in names]
        return True if has_text(root, "モード選択") and (bool(visible) if compact else visible == names) else None
    scan("mode-picker", picker)
    if compact:
        Path("screenshots/Android-mode-compact-picker.png").write_bytes(adb("exec-out", "screencap", "-p"))

def exercise_mode_menu(compact=False):
    def action(stage, label):
        return scan(stage, lambda root: mode_button(root, label),
                    scroll=compact)

    previous = scan("mode-initial-title", mode_title).get("text")
    open_main_mode_menu()
    open_mode_picker(compact)
    touch(action("mode-cancel", "キャンセル"))
    open_mode_picker(compact)  # parent must still be open
    touch(action("mode-back", "戻る"))
    touch(action("mode-done", "完了"))
    scan("mode-unchanged", lambda root: mode_title(root, previous))
    for index, name in enumerate(names):
        open_main_mode_menu()
        open_mode_picker(compact)
        touch(action(f"mode-select-{index}", name))
        if index == 5:
            scan("mode-wind-mark-screen", lambda root: True if
                 has_text(root, name) and mode_button(root, "完了") is not None else None)
            touch(action("mode-wind-mark-done", "完了"))
            scan("mode-wind-return", lambda root: mode_title(root, names[0]))
        else:
            scan(f"mode-dashboard-{index}", lambda root: mode_title(root, name))
        print(("PASS Android compact menu mode: " if compact else "PASS Android menu mode: ") + name)

exercise_mode_menu()
Path("screenshots/android-mode-menu.txt").write_text("\n".join(names) + "\n")

# Rotate the disposable phone's system preference, never override the app's
# requested orientation. Require an app-owned portrait root and a usable menu.
rotation_pref = shell("settings", "get", "system", "accelerometer_rotation").decode().strip()
user_rotation = shell("settings", "get", "system", "user_rotation").decode().strip()
assert rotation_pref in ("0", "1", "null") and user_rotation in ("0", "1", "2", "3", "null")
prefix = "android-phone-orientation"

def portrait_root(root):
    for n in root.iter("node"):
        if n.get("package") != app:
            continue
        coords = list(map(int, re.findall(r"\d+", n.get("bounds", ""))))
        if len(coords) == 4:
            x1,y1,x2,y2 = coords
            if x2-x1 >= 300 and y2-y1 > x2-x1:
                return n
    return None

try:
    shell("wm", "user-rotation", "lock", "1")
    assert shell("settings", "get", "system", "user_rotation").strip() == b"1"
    scan("rotation-portrait", lambda root: portrait_root(root) if mode_title(root) is not None else None)
    open_main_mode_menu()
    scan("rotation-menu-open", lambda root: mode_button(root, "モード") if portrait_root(root) is not None else None)
    touch(scan("rotation-menu-done", lambda root: mode_button(root, "完了")))
    scan("rotation-dashboard-return", mode_title)
    Path("screenshots/android-phone-portrait.txt").write_text(
        "PASS Android: portrait app root and working menu with a landscape system rotation request.\n")
finally:
    shell("wm", "user-rotation", "lock", user_rotation if user_rotation != "null" else "0")
    if rotation_pref != "0":
        shell("wm", "user-rotation", "free")
    if user_rotation == "null":
        shell("settings", "delete", "system", "user_rotation")
    if rotation_pref == "null":
        shell("settings", "delete", "system", "accelerometer_rotation")

original = {
    command: re.search(rb"Override \w+: (\S+)", shell("wm", command))
    for command in ("size", "density")
}
font = shell("settings", "get", "system", "font_scale").decode().strip()
try:
    shell("am", "force-stop", app)
    shell("wm", "size", "640x1280")
    shell("wm", "density", "320")
    shell("settings", "put", "system", "font_scale", "1.3")
    assert b"Override size: 640x1280" in shell("wm", "size")
    assert b"Override density: 320" in shell("wm", "density")
    assert shell("settings", "get", "system", "font_scale").strip() == b"1.3"
    shell("am", "start", "-W", "-n", f"{app}/.MainActivity")
    prefix = "android-mode-compact"
    exercise_mode_menu(compact=True)
    Path("screenshots/android-mode-compact.txt").write_text(
        "320 dp portrait; system font scale 1.3; six selections, Cancel, Back and Done passed.\n"
        + "\n".join(names) + "\n")
except Exception:
    Path("screenshots/Android-mode-compact-failed.png").write_bytes(adb("exec-out", "screencap", "-p"))
    raise
finally:
    shell("am", "force-stop", app)
    for command, match_override in original.items():
        shell("wm", command, match_override.group(1).decode() if match_override else "reset")
    if font and font != "null":
        shell("settings", "put", "system", "font_scale", font)
    else:
        shell("settings", "delete", "system", "font_scale")
shell("rm", "-f", remote)
PYMODEMENU
