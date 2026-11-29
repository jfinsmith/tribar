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

# Menu bar: two stand-in icons from other processes, started after Tribar so they land left of the divider.
"$BIN" --fixture-status-item Alpha &
FIX1=$!
sleep 1
"$BIN" --fixture-status-item Bravo &
FIX2=$!
sleep 2
cmd menubar-scan
sleep 2
dump 09-menubar-hidden
cmd menubar-open
sleep 1.5
dump 10-menubar-dropdown
shot 10-menubar-dropdown
cmd menubar-close
cmd menubar-activate Alpha
sleep 3
dump 11-menubar-activated
shot 11-menubar-activated
"$BIN" --keys "esc"
sleep 1
cmd menubar-hide
sleep 1.5
cmd menubar-scan
sleep 2
dump 12-menubar-rehidden
shot 12-menubar-rehidden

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
kill "$FIX1" "$FIX2" 2>/dev/null || true
ls /tmp/tribar-fixture-*-opened > "$OUT/fixtures-opened.txt" 2>/dev/null || true

echo "---- app log"; tail -50 "$OUT/app.log" || true
python3 "$ROOT/Scripts/check_smoke.py" "$OUT"
RESULT=$?
[ "${QUIT_FAILED:-0}" = "1" ] && RESULT=1
exit $RESULT
