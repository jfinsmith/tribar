#!/bin/bash
# End-to-end test: runs the built app against real windows and checks what it reports.
# Usage: Scripts/smoke.sh <path to Tribar.app> <output directory>
set -uo pipefail
APP="$1"
OUT="$2"
BIN="$APP/Contents/MacOS/Tribar"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$OUT"
export TRIBAR_TEST_HOOKS=1
export TRIBAR_TEST_DUMP="$OUT/state.json"

shot() { screencapture -x "$OUT/$1.png" 2>/dev/null || true; }
dump() { "$BIN" --test dump && cp "$TRIBAR_TEST_DUMP" "$OUT/$1.json"; }
cmd() { "$BIN" --test "$@"; }

defaults delete app.tribar.Tribar >/dev/null 2>&1 || true
rm -f /tmp/tribar-fixture-*-opened
"$BIN" --version

# A wallpaper makes the glass surfaces visible in screenshots. Best effort only.
WALLPAPER="$(ls "/System/Library/Desktop Pictures/"*.heic 2>/dev/null | head -1)"
if [ -n "$WALLPAPER" ]; then
    ( osascript -e "tell application \"System Events\" to tell every desktop to set picture to \"$WALLPAPER\"" >/dev/null 2>&1 & 
      WP=$!; sleep 8; kill $WP 2>/dev/null ) || true
fi

echo "alpha" > /tmp/tribar-alpha.txt
echo "beta" > /tmp/tribar-beta.txt
open -a TextEdit /tmp/tribar-alpha.txt /tmp/tribar-beta.txt
open -a Calculator
sleep 5

"$BIN" > "$OUT/app.log" 2>&1 &
APP_PID=$!
sleep 6
if ! kill -0 "$APP_PID" 2>/dev/null; then
    echo "FAIL: Tribar exited at launch"; cat "$OUT/app.log"; exit 1
fi

dump 01-launch
shot 01-launch

# Switcher, driven by real key events through the event tap.
"$BIN" --keys "opt+ tab sleep:2.5 tab sleep:2.0 opt-" &
KEYS_PID=$!
# A stack sample of the first appearance, kept for diagnosing stalls.
( sample "$APP_PID" 2 -file "$OUT/sample-switcher.txt" >/dev/null 2>&1 \
    || sudo -n sample "$APP_PID" 2 -file "$OUT/sample-switcher.txt" >/dev/null 2>&1 || true ) &
sleep 1.6
dump 02-switcher-open
shot 02-switcher-open
sleep 1.6
dump 03-switcher-second
wait "$KEYS_PID"
sleep 1.2
dump 04-switcher-committed
shot 04-switcher-committed

# A quick tap switches without drawing the panel.
"$BIN" --keys "opt+ tab opt-"
sleep 1.2
dump 05-quick-tap

# Taskbar: click a button to focus, click again to minimize.
cmd taskbar-activate tribar-alpha
sleep 1.5
dump 05b-taskbar-other
cmd taskbar-activate Calculator
sleep 1.5
dump 06-taskbar-focus
cmd taskbar-activate Calculator
sleep 2.0
dump 07-taskbar-minimized
shot 07-taskbar-minimized
cmd taskbar-activate Calculator
sleep 1.5
dump 08-taskbar-restored

# Closing a window from the switcher with W.
"$BIN" --keys "opt+ tab sleep:1.5 w sleep:2.0 opt-"
sleep 1.5
dump 08b-switcher-closed

# Menu bar: two stand-in apps with an icon each, started after Tribar.
make_fixture() {
    local name="$1" lower
    lower="$(echo "$1" | tr '[:upper:]' '[:lower:]')"
    local dir="/Applications"
    sudo -n true 2>/dev/null || dir="/tmp"
    local app="$dir/TribarFixture$name.app"
    local run=""; [ "$dir" = "/Applications" ] && run="sudo"
    $run rm -rf "$app"
    $run mkdir -p "$app/Contents/MacOS"
    $run cp "$BIN" "$app/Contents/MacOS/TribarFixture$name"
    cat > "/tmp/tribar-fixture-$name.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.tribar.fixture.$lower</string>
<key>CFBundleExecutable</key><string>TribarFixture$name</string>
<key>CFBundleName</key><string>Fixture $name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
    $run cp "/tmp/tribar-fixture-$name.plist" "$app/Contents/Info.plist"
    $run codesign --force --sign - "$app" >/dev/null 2>&1 || true
    "$app/Contents/MacOS/TribarFixture$name" --fixture-status-item "$name" &
}
make_fixture Alpha
FIX1=$!
sleep 1
make_fixture Bravo
FIX2=$!
sleep 3
cmd menubar-scan
sleep 2
dump 09a-menubar-initial
python3 "$ROOT/Scripts/dump_allowlist.py" > "$OUT/allowlist-initial.txt" 2>&1 || true
MODE=$(python3 -c "import json;print(json.load(open('$OUT/09a-menubar-initial.json'))['menubar']['mode'])" 2>/dev/null || echo unknown)
echo "menu bar mode: $MODE"

if [ "$MODE" = "systemSwitches" ]; then
    cmd menubar-hide-app Alpha
    sleep 3
    cmd menubar-scan
    sleep 2
fi
dump 09-menubar-hidden
shot 09-menubar-hidden
cmd menubar-open
sleep 1.5
dump 10-menubar-dropdown
shot 10-menubar-dropdown
cmd menubar-close
cmd menubar-activate Alpha
sleep 4
dump 11-menubar-activated
shot 11-menubar-activated
"$BIN" --keys "esc"
sleep 1
if [ "$MODE" = "systemSwitches" ]; then
    cmd menubar-rehide
    sleep 3
else
    cmd menubar-hide
    sleep 1.5
fi
cmd menubar-scan
sleep 2
dump 12-menubar-rehidden
shot 12-menubar-rehidden
if [ "$MODE" = "systemSwitches" ]; then
    python3 "$ROOT/Scripts/dump_allowlist.py" > "$OUT/allowlist-hidden.txt" 2>&1 || true
    cmd menubar-show-app Alpha
    sleep 3
    cmd menubar-scan
    sleep 2
    dump 12b-menubar-shown
    shot 12b-menubar-shown
    # Left hidden on purpose: quitting must bring it back.
    cmd menubar-hide-app Bravo
    sleep 3
    python3 "$ROOT/Scripts/dump_allowlist.py" > "$OUT/allowlist-before-quit.txt" 2>&1 || true
fi

# Settings window.
cmd settings General
sleep 1.5
dump 13-settings
shot 13-settings

# Hiding the Dock, then quitting, must put the Dock back as it was.
defaults read com.apple.dock autohide > "$OUT/dock-autohide-before.txt" 2>&1 || true
cmd set taskbarHideDock=1
sleep 6
dump 14-dock-hidden
shot 14-dock-hidden
defaults read com.apple.dock autohide > "$OUT/dock-autohide-during.txt" 2>&1 || true
cmd quit
sleep 4
defaults read com.apple.dock autohide > "$OUT/dock-autohide-after.txt" 2>&1 || true
shot 15-after-quit
if kill -0 "$APP_PID" 2>/dev/null; then
    echo "FAIL: Tribar did not quit"; kill -9 "$APP_PID"; QUIT_FAILED=1
fi
python3 "$ROOT/Scripts/dump_allowlist.py" > "$OUT/allowlist-after-quit.txt" 2>&1 || true
kill "$FIX1" "$FIX2" 2>/dev/null || true
ls /tmp/tribar-fixture-*-opened > "$OUT/fixtures-opened.txt" 2>/dev/null || true

echo "---- app log"; tail -50 "$OUT/app.log" || true
python3 "$ROOT/Scripts/check_smoke.py" "$OUT"
RESULT=$?
[ "${QUIT_FAILED:-0}" = "1" ] && RESULT=1
exit $RESULT
