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
# The updater reads this local feed instead of GitHub; the file is written later in the test.
UPDATE_DIR="$OUT/update"
mkdir -p "$UPDATE_DIR"
export TRIBAR_UPDATE_FEED="file://$UPDATE_DIR/feed.json"
# The hosted Macs have no notch, so the notch panel is tested against a pretend one.
export TRIBAR_FAKE_NOTCH=1

shot() { screencapture -x "$OUT/$1.png" 2>/dev/null || true; }
dump() {
    if "$BIN" --test dump; then
        cp "$TRIBAR_TEST_DUMP" "$OUT/$1.json"
    else
        # The app did not answer: record what its threads are doing.
        sample "$APP_PID" 2 -file "$OUT/stall-$1.txt" >/dev/null 2>&1 || true
    fi
}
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

# Wait until the app has read the open windows; a cold machine can take a while.
for attempt in $(seq 1 25); do
    "$BIN" --test dump >/dev/null 2>&1 || true
    COUNT=$(python3 -c "import json;print(len(json.load(open('$TRIBAR_TEST_DUMP'))['registry']['windows']))" 2>/dev/null || echo 0)
    [ "$COUNT" -ge 3 ] && break
    sleep 1
done
echo "ready after $attempt checks with $COUNT windows"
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

# The key above Tab switches between the windows of the app in front.
cmd taskbar-activate tribar-alpha
sleep 1.5
"$BIN" --keys "opt+ grave sleep:2.2 opt-" &
KEYS_PID=$!
sleep 1.3
dump 08a-switcher-same-app
wait "$KEYS_PID"
sleep 1.2

# Closing a window from the switcher with W.
"$BIN" --keys "opt+ tab sleep:1.5 w sleep:2.0 opt-"
sleep 1.5
dump 08b-switcher-closed

# Taskbar appearance: floating style and a taller bar.
cmd set taskbarSecondRow=0
cmd set taskbarStyle=floating
cmd set taskbarHeight=60
sleep 2
dump 08c-taskbar-floating
shot 08c-taskbar-floating
cmd set taskbarTint=dark
cmd set taskbarAlignment=center
cmd set taskbarShowsLabels=0
sleep 2
dump 08d-taskbar-icons
shot 08d-taskbar-icons
cmd set taskbarStyle=bar
cmd set taskbarHeight=46
cmd set taskbarTint=none
cmd set taskbarAlignment=leading
cmd set taskbarShowsLabels=1
cmd set taskbarSecondRow=1

# More windows than fit in one row: the bar grows to two.
for name in gamma delta epsilon zeta; do echo "$name" > "/tmp/tribar-$name.txt"; done
open -a TextEdit /tmp/tribar-gamma.txt /tmp/tribar-delta.txt /tmp/tribar-epsilon.txt /tmp/tribar-zeta.txt
sleep 5
dump 08f-taskbar-two-rows
shot 08f-taskbar-two-rows
cmd set taskbarSecondRow=0
sleep 2
dump 08g-taskbar-one-row
cmd set taskbarSecondRow=1

# One button per app.
cmd set taskbarGroupsByApp=1
sleep 2
dump 08e-taskbar-grouped
shot 08e-taskbar-grouped
cmd set taskbarGroupsByApp=0
sleep 1

# The clock opens a popup with the calendar, today's events and tasks.
cmd agenda-toggle
sleep 2.5
dump 08h-agenda-open
shot 08h-agenda-open
cmd agenda-toggle
sleep 1
dump 08i-agenda-closed

# Dragging a button with the mouse reorders the bar.
dump 08i2-before-drag
DRAG_ARGS=$(python3 - "$OUT/08i2-before-drag.json" <<'PY'
import json, sys
frames = [f for f in json.load(open(sys.argv[1])).get("buttonFrames", []) if f["id"].startswith(("window-", "app-"))]
if len(frames) >= 3:
    first, target = frames[0], frames[2]
    print(first["x"], first["y"], target["x"] + 12, target["y"])
PY
)
if [ -n "$DRAG_ARGS" ]; then
    # shellcheck disable=SC2086
    "$BIN" --drag $DRAG_ARGS
    sleep 1.5
fi
dump 08i3-after-drag
shot 08i3-after-drag

# A short bar keeps its text readable and puts the date beside the time.
cmd set taskbarSecondRow=0
cmd set taskbarHeight=28
sleep 2
dump 08j-taskbar-short
shot 08j-taskbar-short
cmd set taskbarHeight=46
sleep 1.5

# A crowded bar: buttons share the room and shorten their titles, then fall back to icons
# only when there is no room for letters. The bar is given a set number of buttons.
dump 08j1-taskbar-before-crowd
cmd taskbar-crowd 64
sleep 2.5
dump 08j2-taskbar-crowded
shot 08j2-taskbar-crowded
cmd taskbar-crowd 36
sleep 2.5
dump 08j3-taskbar-packed
shot 08j3-taskbar-packed
cmd taskbar-crowd 0
sleep 1.5
dump 08j4-taskbar-uncrowded
cmd set taskbarSecondRow=1
sleep 1

# Start menu: opens above the button, typing searches, Return launches.
cmd start-toggle
sleep 3.5
dump 08k-start-open
shot 08k-start-open
"$BIN" --keys "c a l c sleep:1.2"
shot 08k-start-search
"$BIN" --keys "return"
sleep 2.5
dump 08l-start-launched
# Its keyboard shortcut works from anywhere.
"$BIN" --keys "ctrl+ esc ctrl-"
sleep 1.5
dump 08m-start-hotkey
cmd start-toggle
sleep 0.5

# Clipboard history records copies and lists them.
printf 'tribar clipboard first' | pbcopy
sleep 2.5
printf 'tribar clipboard second' | pbcopy
sleep 2.5
cmd clipboard-toggle
sleep 1.5
dump 08n-clipboard-open
shot 08n-clipboard-open
cmd clipboard-toggle

# Widgets and Keep Awake.
cmd widget-on cpu
cmd keep-awake 1
sleep 3
dump 08o-widgets
shot 08o-widgets
cmd keep-awake 0
cmd widget-off cpu

# World clocks in the clock popup.
cmd world-clock "Asia/Tokyo,Europe/London"
cmd agenda-toggle
sleep 2
shot 08p-world-clocks
cmd agenda-toggle
cmd world-clock ""

# Searching in the switcher: S, then type, then Return.
cmd taskbar-activate tribar-zeta
sleep 1.5
"$BIN" --keys "opt+ tab sleep:1.2 s sleep:0.4 opt- sleep:0.6 c a l c sleep:3.0 return" &
KEYS_PID=$!
sleep 4.2
dump 08q-switcher-search
shot 08q-switcher-search
wait "$KEYS_PID"
sleep 1.5
dump 08r-switcher-search-done

# Show Desktop slides the windows aside and back.
cmd show-desktop
sleep 2.5
shot 08s-show-desktop
cmd show-desktop
sleep 2.5
shot 08t-desktop-restored

# The notch panel, with a parked file.
cmd shelf-add /tmp/tribar-alpha.txt
cmd notch-open
sleep 1.5
dump 08u-notch-open
shot 08u-notch-open
cmd notch-close
cmd shelf-clear
sleep 0.5
dump 08v-notch-closed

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
# The taskbar's tray button opens the same list from below.
cmd tray-click
sleep 1.5
dump 10b-tray-open
shot 10b-tray-open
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

# Updating: a stand-in "next version" served from a local feed.
ORIGINAL_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
NEXT_VERSION="99.0.0"
rm -rf "$UPDATE_DIR/stage" && mkdir -p "$UPDATE_DIR/stage"
cp -R "$APP" "$UPDATE_DIR/stage/Tribar.app"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $NEXT_VERSION" "$UPDATE_DIR/stage/Tribar.app/Contents/Info.plist"
codesign --force --sign - --identifier app.tribar.Tribar -r='designated => identifier "app.tribar.Tribar"' \
    "$UPDATE_DIR/stage/Tribar.app" >/dev/null 2>&1
ln -s /Applications "$UPDATE_DIR/stage/Applications"
hdiutil create -volname "Tribar" -srcfolder "$UPDATE_DIR/stage" -ov -format UDZO "$UPDATE_DIR/Tribar-$NEXT_VERSION.dmg" >/dev/null
rm -rf "$UPDATE_DIR/stage"
write_feed() { # $1 = sha256 to publish
    python3 - "$UPDATE_DIR" "$NEXT_VERSION" "$1" <<'PY'
import json, os, sys
directory, version, digest = sys.argv[1:4]
image = os.path.join(directory, f"Tribar-{version}.dmg")
feed = {
    "tag_name": f"v{version}",
    "draft": False,
    "html_url": "https://example.com/release",
    "body": "### Test update\n\n- A stand-in release used by the automated test.\n- It has **two** bullet points.\n\n---\n\nInstall notes that the app must not show.",
    "assets": [{"name": os.path.basename(image), "browser_download_url": "file://" + image,
                "size": os.path.getsize(image), "digest": "sha256:" + digest}],
}
json.dump(feed, open(os.path.join(directory, "feed.json"), "w"))
PY
}
REAL_DIGEST="$(shasum -a 256 "$UPDATE_DIR/Tribar-$NEXT_VERSION.dmg" | cut -d' ' -f1)"

# A download that does not match the published digest must be refused.
write_feed "0000000000000000000000000000000000000000000000000000000000000000"
cmd update-check
sleep 3
dump 13a-update-offered
shot 13a-update-offered
cmd update-install
sleep 6
dump 13b-update-refused
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" > "$OUT/version-after-refusal.txt"

# The real one installs, restarts the app and shows What's New.
write_feed "$REAL_DIGEST"
cmd update-check
sleep 3
cmd update-install
sleep 14
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" > "$OUT/version-after-update.txt"
ls -a "$(dirname "$APP")" | grep -i "tribar-" > "$OUT/update-leftovers.txt" 2>/dev/null || true
OLD_PID="$APP_PID"
APP_PID="$(pgrep -x Tribar | head -1)"
echo "old pid $OLD_PID, new pid ${APP_PID:-none}" > "$OUT/update-pids.txt"
sleep 4
cmd menubar-scan
sleep 2
dump 13c-update-installed
shot 13c-update-installed
defaults read app.tribar.Tribar 2>/dev/null | grep -i "NSStatusItem" > "$OUT/status-item-defaults.txt" || true
echo "$ORIGINAL_VERSION" > "$OUT/version-original.txt"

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
if [ -n "${APP_PID:-}" ] && kill -0 "$APP_PID" 2>/dev/null; then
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
