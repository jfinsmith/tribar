#!/usr/bin/env python3
"""Checks the state files written by Scripts/smoke.sh. Exits non-zero on any failure."""
import json
import os
import sys

out = sys.argv[1]
failures = []
passes = []


def load(name):
    path = os.path.join(out, name + ".json")
    if not os.path.exists(path):
        failures.append(f"{name}: no state file")
        return None
    with open(path) as handle:
        return json.load(handle)


def read(name):
    path = os.path.join(out, name)
    return open(path).read().strip() if os.path.exists(path) else ""


def dock_setting(name):
    """The Dock's autohide value, with 'never set' normalised so two reads compare equal."""
    text = read(name)
    return "unset" if "does not exist" in text else text


def check(label, condition, detail=""):
    (passes if condition else failures).append(label + (f" ({detail})" if detail and not condition else ""))


s = load("01-launch")
major = 0
if s:
    major = int(s["os"].split(".")[0])
    check("accessibility granted", s["permissions"]["accessibility"])
    check("Show Desktop is available", s["capabilities"].get("showDesktop") is True, str(s["capabilities"]))
    apps = [w["app"] for w in s["registry"]["windows"]]
    check("registry sees two TextEdit windows", apps.count("TextEdit") >= 2, str(apps))
    check("registry sees Calculator", "Calculator" in apps, str(apps))
    titles = [w["title"] for w in s["registry"]["windows"]]
    check("registry reads window titles", any("tribar-alpha" in t for t in titles), str(titles))
    check("switcher is listening", s.get("switcher", {}).get("listening") is True)
    bars = s.get("taskbar", [])
    check("one taskbar per screen", len(bars) == len(s["screens"]), f"{len(bars)} bars")
    if bars:
        check("taskbar is visible", bars[0]["visible"])
        check("taskbar lists the open windows", len(bars[0]["items"]) >= 3, str(bars[0]["items"]))
        check("taskbar spans the screen width", abs(bars[0]["frame"][2] - s["screens"][0][2]) < 1, str(bars[0]["frame"]))
    check("menu bar module started", "menubar" in s)

opened = load("02-switcher-open")
second = load("03-switcher-second")
committed = load("04-switcher-committed")
if opened and second and committed and s:
    sw = opened["switcher"]
    check("switcher opens on Option-Tab", sw["active"] and sw["visible"], str(sw))
    check("switcher offers every window", sw["count"] >= 3, str(sw["count"]))
    check("switcher starts on the previous window", sw["selected"] != "" and sw["selected"] != s["registry"]["focused"],
          f"selected={sw['selected']} focused={s['registry']['focused']}")
    check("Tab moves the selection", second["switcher"]["selected"] != sw["selected"],
          f"{sw['selected']} -> {second['switcher']['selected']}")
    check("releasing Option closes the switcher", not committed["switcher"]["active"] and not committed["switcher"]["visible"])
    check("releasing Option focuses the selected window",
          committed["registry"]["focused"] == second["switcher"]["selected"],
          f"focused={committed['registry']['focused']} wanted={second['switcher']['selected']}")
    if opened.get("permissions", {}).get("screenRecording"):
        check("thumbnails were captured", opened.get("thumbnails", 0) >= 1, str(opened.get("thumbnails")))

quick = load("05-quick-tap")
if quick and committed:
    check("a quick tap switches windows", quick["registry"]["focused"] != committed["registry"]["focused"]
          and quick["registry"]["focused"] != "",
          f"before={committed['registry']['focused']} after={quick['registry']['focused']}")
    check("a quick tap leaves no panel", not quick["switcher"]["visible"])

other = load("05b-taskbar-other")
if other:
    check("taskbar click focuses another window", "tribar-alpha" in other["registry"]["focused"], other["registry"]["focused"])
focus = load("06-taskbar-focus")
minimized = load("07-taskbar-minimized")
restored = load("08-taskbar-restored")
if focus and minimized and restored:
    check("taskbar click focuses the window", focus["registry"]["focused"].startswith("Calculator"), focus["registry"]["focused"])
    check("taskbar marks the focused button", focus["taskbar"][0]["focused"].startswith("Calculator"), focus["taskbar"][0]["focused"])
    calc = [w for w in minimized["registry"]["windows"] if w["app"] == "Calculator"]
    check("clicking the focused button minimizes", bool(calc) and calc[0]["minimized"], str(calc))
    calc = [w for w in restored["registry"]["windows"] if w["app"] == "Calculator"]
    check("clicking again restores", bool(calc) and not calc[0]["minimized"], str(calc))

if restored and s:
    # Every window should end above the taskbar, including ones that cannot be resized.
    bar = restored["taskbar"][0]["frame"]
    screen_height = restored["screens"][0][3]
    bar_top = screen_height - (bar[1] + bar[3])
    under = [w for w in restored["registry"]["windows"]
             if not w["minimized"] and w["frame"][1] + w["frame"][3] > bar_top + 1]
    check("windows are kept clear of the taskbar", not under, f"bar top {bar_top}, under it: {under}")

closed = load("08b-switcher-closed")
if closed and restored:
    before = len(restored["registry"]["windows"])
    after = len(closed["registry"]["windows"])
    check("W closes the selected window from the switcher", after == before - 1, f"{before} -> {after}")
    check("the switcher closes afterwards", not closed["switcher"]["active"])

same_app = load("08a-switcher-same-app")
if same_app:
    textedit = sum(1 for w in same_app["registry"]["windows"] if w["app"] == "TextEdit")
    check("the key above Tab lists only the front app's windows",
          same_app["switcher"]["active"] and same_app["switcher"]["count"] == textedit and textedit >= 2,
          f"switcher offers {same_app['switcher']['count']}, TextEdit has {textedit}")

floating = load("08c-taskbar-floating")
icons = load("08d-taskbar-icons")
if floating and s:
    bar = floating["taskbar"][0]
    screen = floating["screens"][0]
    base = s["taskbar"][0]["frame"]
    check("floating style insets the bar", bar["style"] == "floating" and abs(bar["frame"][0] - 8) < 1
          and abs(bar["frame"][2] - (screen[2] - 16)) < 1 and abs(bar["frame"][1] - (base[1] + 8)) < 1, str(bar["frame"]))
    check("the height setting resizes the bar", abs(bar["frame"][3] - 60) < 1, str(bar["frame"]))
    under = [w for w in floating["registry"]["windows"] if not w["minimized"]
             and w["frame"][1] + w["frame"][3] > screen[3] - (bar["frame"][1] + bar["frame"][3]) + 1]
    check("windows stay clear of the taller bar", not under, str(under))
if icons:
    check("the bar still lists every window without titles", len(icons["taskbar"][0]["items"]) >= 2, str(icons["taskbar"][0]))

grouped = load("08e-taskbar-grouped")
if grouped:
    bar = grouped["taskbar"][0]
    check("grouping shows one button per app", len(bar["buttons"]) < len(bar["items"])
          and any(b.startswith("TextEdit x") and not b.endswith("x1") for b in bar["buttons"]), str(bar["buttons"]))
    check("the bar returns to the edge-to-edge style", bar["style"] == "bar" and abs(bar["frame"][0]) < 1, str(bar["frame"]))

two_rows = load("08f-taskbar-two-rows")
one_row = load("08g-taskbar-one-row")
if two_rows and one_row:
    bar = two_rows["taskbar"][0]
    if two_rows["screens"][0][2] <= 1100:
        check("the bar grows to two rows when crowded", bar["rows"] == 2 and bar["frame"][3] > 46 and len(bar["items"]) >= 5,
              f"rows={bar['rows']} frame={bar['frame']} items={len(bar['items'])}")
    else:
        # A wide display has room for every button in one row.
        check("the bar stays at one row while the buttons fit", bar["rows"] == 1 and len(bar["items"]) >= 5,
              f"rows={bar['rows']} frame={bar['frame']} items={len(bar['items'])}")
    check("two rows can be switched off", one_row["taskbar"][0]["rows"] == 1 and abs(one_row["taskbar"][0]["frame"][3] - 46) < 1,
          str(one_row["taskbar"][0]["frame"]))

before_crowd = load("08j1-taskbar-before-crowd")
crowded = load("08j2-taskbar-crowded")
packed = load("08j3-taskbar-packed")
uncrowded = load("08j4-taskbar-uncrowded")


def window_buttons(state):
    return [f for f in state.get("buttonFrames", []) if f["id"].startswith(("window-", "app-"))]


if before_crowd and crowded and packed and uncrowded:
    limits = crowded["buttonLimits"]
    buttons = window_buttons(crowded)
    widths = [b["w"] for b in buttons]
    detail = f"count={len(buttons)} widths={min(widths, default=0):.1f}..{max(widths, default=0):.1f} " \
             f"slack={crowded['buttonSlack']:.1f} limits={limits} rows={crowded['taskbar'][0]['rows']}"
    check("crowded buttons narrow together to share the row",
          len(buttons) >= 4 and crowded["taskbar"][0]["rows"] == 1 and max(widths) - min(widths) < 1.5
          and max(widths) < limits["max"] - 20 and crowded["buttonSlack"] <= 6, detail)
    check("narrowed buttons keep part of their titles",
          all(b["titled"] and b["titleWidth"] >= 18 for b in buttons), detail)
    buttons = window_buttons(packed)
    widths = [b["w"] for b in buttons]
    detail = f"count={len(buttons)} widths={min(widths, default=0):.1f}..{max(widths, default=0):.1f} " \
             f"slack={packed['buttonSlack']:.1f} limits={limits}"
    check("a packed bar still fills its row", len(buttons) > len(window_buttons(crowded))
          and max(widths) - min(widths) < 1.5 and min(widths) >= limits["min"] - 0.5 and packed["buttonSlack"] <= 6, detail)
    check("titles give way to icons only when no letters fit", not any(b["titled"] for b in buttons), detail)
    check("the real buttons come back afterwards",
          sorted(b["name"] for b in window_buttons(uncrowded)) == sorted(b["name"] for b in window_buttons(before_crowd))
          and any("Filler" in b["name"] for b in buttons),
          f"before={[b['name'] for b in window_buttons(before_crowd)]} after={[b['name'] for b in window_buttons(uncrowded)]}")

agenda_open = load("08h-agenda-open")
agenda_closed = load("08i-agenda-closed")
if agenda_open and agenda_closed:
    check("the clock popup opens", agenda_open["agenda"]["visible"], str(agenda_open["agenda"]))
    check("the clock popup closes", not agenda_closed["agenda"]["visible"], str(agenda_closed["agenda"]))

before_drag = load("08i2-before-drag")
after_drag = load("08i3-after-drag")
if before_drag and after_drag:
    was = before_drag["taskbar"][0]["items"]
    now = after_drag["taskbar"][0]["items"]
    check("dragging a button moves it along the bar", len(was) >= 3 and now == was[1:3] + [was[0]] + was[3:],
          f"before {was} after {now}")
    check("a drag does not press the button", after_drag["registry"]["focused"] == before_drag["registry"]["focused"],
          f"{before_drag['registry']['focused']} -> {after_drag['registry']['focused']}")

short = load("08j-taskbar-short")
if short:
    check("the bar can be made short", abs(short["taskbar"][0]["frame"][3] - 28) < 1, str(short["taskbar"][0]["frame"]))

start_open = load("08k-start-open")
start_launched = load("08l-start-launched")
start_hotkey = load("08m-start-hotkey")
if start_open:
    check("the Start menu opens and lists installed apps", start_open["start"]["open"] and start_open["start"]["apps"] >= 20,
          str(start_open["start"]))
if start_launched:
    check("typing and Return in the Start menu opens the app",
          not start_launched["start"]["open"] and start_launched["registry"]["focused"].startswith("Calculator"),
          f"open={start_launched['start']['open']} focused={start_launched['registry']['focused']}")
if start_hotkey:
    check("Control-Escape opens the Start menu", start_hotkey["start"]["open"] and start_hotkey["hotkeys"]["start"],
          str(start_hotkey["start"]["open"]))

clipboard = load("08n-clipboard-open")
if clipboard:
    entries = clipboard["clipboard"]["entries"]
    check("clipboard history lists recent copies, newest first",
          clipboard["clipboard"]["open"] and entries[:2] == ["tribar clipboard second", "tribar clipboard first"], str(entries))

widgets = load("08o-widgets")
if widgets:
    check("widgets can be switched on", "cpu" in widgets["widgets"]["enabled"] and widgets["hotkeys"]["clipboard"],
          str(widgets["widgets"]))
    check("Keep Awake switches on", widgets["widgets"]["keepAwake"] is True, str(widgets["widgets"]))
    print("note: battery widget reads:", widgets["widgets"]["battery"], "| processor load:", widgets["widgets"]["cpu"])

search = load("08q-switcher-search")
search_done = load("08r-switcher-search-done")
if search and search_done:
    sw = search["switcher"]
    check("searching in the switcher narrows the windows", sw["active"] and sw["visible"] and sw["count"] == 1
          and sw["selected"].startswith("Calculator"), str(sw))
    check("Return switches to the search result", not search_done["switcher"]["active"]
          and search_done["registry"]["focused"].startswith("Calculator"), search_done["registry"]["focused"])

notch_open = load("08u-notch-open")
notch_closed = load("08v-notch-closed")
if notch_open and notch_closed:
    notch = notch_open["notch"]
    check("the notch panel opens with a parked file", notch["available"] and notch["open"] and notch["shelf"] == ["tribar-alpha.txt"],
          str(notch))
    check("the notch panel closes and the shelf clears", not notch_closed["notch"]["open"] and notch_closed["notch"]["shelf"] == [],
          str(notch_closed["notch"]))

tray = load("10b-tray-open")
if tray:
    check("the tray button opens the hidden-icon list", tray["menubar"]["dropdownOpen"], str(tray["menubar"]["dropdownOpen"]))
    check("the tray shows the hidden count", tray["taskbar"][0]["trayCount"] == tray["menubar"]["count"],
          f"tray={tray['taskbar'][0]['trayCount']} count={tray['menubar']['count']}")

initial = load("09a-menubar-initial")
hidden = load("09-menubar-hidden")
dropdown = load("10-menubar-dropdown")
activated = load("11-menubar-activated")
rehidden = load("12-menubar-rehidden")
mode = (initial or {}).get("menubar", {}).get("mode", "")
if mode == "divider" and hidden:
    mb = hidden["menubar"]
    labels = " ".join(mb["hidden"])
    check("count button counts the hidden icons", mb["count"] >= 2, str(mb))
    check("hidden list names both icons", "Alpha" in labels and "Bravo" in labels, str(mb["hidden"]))
    check("icons are hidden at launch", mb["collapsed"], str(mb))
    if dropdown:
        check("dropdown opens", dropdown["menubar"]["dropdownOpen"])
    if activated:
        check("choosing a hidden icon opens its own menu", "Alpha" in read("fixtures-opened.txt"), read("fixtures-opened.txt"))
        check("only the chosen icon was opened", "Bravo" not in read("fixtures-opened.txt"), read("fixtures-opened.txt"))
    if rehidden:
        check("icons hide again", rehidden["menubar"]["collapsed"] and rehidden["menubar"]["count"] >= 2, str(rehidden["menubar"]))
elif mode == "systemSwitches" and initial and hidden:
    first = initial["menubar"]
    check("menu bar switches are readable", not first["needsAccess"], str(first))
    check("both icons can be hidden", sum("Fixture" in label for label in first["hideable"]) >= 2, str(first))
    check("nothing is hidden at first", first["count"] == 0, str(first["hidden"]))
    mb = hidden["menubar"]
    check("hiding an app raises the count", mb["count"] == 1 and "Alpha" in " ".join(mb["hidden"]), str(mb))
    check("the hidden app left the list of visible ones", not any("Alpha" in label for label in mb["hideable"]), str(mb["hideable"]))
    check("macOS switch is off for the hidden app", "app.tribar.fixture.alpha=False" in read("allowlist-hidden.txt"), read("allowlist-hidden.txt"))
    if dropdown:
        check("dropdown opens", dropdown["menubar"]["dropdownOpen"])
    if activated:
        check("choosing a hidden icon opens its own menu", "Alpha" in read("fixtures-opened.txt"), read("fixtures-opened.txt"))
        check("only the chosen icon was opened", "Bravo" not in read("fixtures-opened.txt"), read("fixtures-opened.txt"))
    if rehidden:
        check("the icon hides again afterwards", rehidden["menubar"]["count"] == 1, str(rehidden["menubar"]))
    shown = load("12b-menubar-shown")
    if shown:
        check("showing an app lowers the count", shown["menubar"]["count"] == 0, str(shown["menubar"]))
    check("an app is hidden before quitting", "app.tribar.fixture.bravo=False" in read("allowlist-before-quit.txt"), read("allowlist-before-quit.txt"))
    check("quitting brings hidden icons back", "app.tribar.fixture.bravo=True" in read("allowlist-after-quit.txt")
          and "app.tribar.fixture.alpha=True" in read("allowlist-after-quit.txt"), read("allowlist-after-quit.txt"))
else:
    failures.append(f"menu bar: no usable state (mode={mode!r})")

settings = load("13-settings")
if settings:
    check("settings window opens", settings["settingsVisible"])

offered = load("13a-update-offered")
refused = load("13b-update-refused")
installed = load("13c-update-installed")
if offered:
    update = offered["update"]
    check("the update check finds the newer version", update["available"] == "99.0.0", str(update))
    check("the update window opens", update["windowVisible"], str(update))
    check("release notes stop at the rule", "two" in update["notes"] and "Install notes" not in update["notes"], update["notes"])
if refused:
    update = refused["update"]
    check("a download that does not match is refused", "does not match" in update["phase"], update["phase"])
    check("the app is untouched after a refused update", read("version-after-refusal.txt") == read("version-original.txt")
          or read("version-after-refusal.txt") == offered["version"], read("version-after-refusal.txt"))
    check("the app keeps running after a refused update", refused.get("pid") == (offered or {}).get("pid"), str(refused.get("pid")))
if installed:
    check("the update replaces the app on disk", read("version-after-update.txt") == "99.0.0", read("version-after-update.txt"))
    check("the app restarts as the new version", installed["version"] == "99.0.0", installed["version"])
    check("the restarted app is a new process", installed.get("pid") != (offered or {}).get("pid"), read("update-pids.txt"))
    check("What's New opens after updating", installed["update"]["whatsNewVisible"], str(installed["update"]))
    check("no update leftovers remain", read("update-leftovers.txt") == "", read("update-leftovers.txt"))
    if mode == "divider" and rehidden:
        check("the hidden-icon layout survives a restart",
              installed["menubar"]["count"] == rehidden["menubar"]["count"] and installed["menubar"]["count"] >= 2,
              f"before {rehidden['menubar']['hidden']}, after {installed['menubar']['hidden']}; saved: {read('status-item-defaults.txt')}")
    if offered:
        check("the taskbar keeps its order across a restart",
              installed["taskbar"][0]["items"] == offered["taskbar"][0]["items"] and len(offered["taskbar"][0]["items"]) >= 3,
              f"before {offered['taskbar'][0]['items']} after {installed['taskbar'][0]['items']}")
    check("modules run again after updating", installed.get("switcher", {}).get("listening") is True
          and len(installed.get("taskbar", [])) >= 1, str(installed.get("switcher")))

dock = load("14-dock-hidden")
if dock:
    check("Dock is hidden on request", dock["dockHiddenByTribar"])
    check("Dock autohide is on while hidden", dock_setting("dock-autohide-during.txt") == "1", dock_setting("dock-autohide-during.txt"))
    check("taskbar sits on the screen edge with the Dock hidden", abs(dock["taskbar"][0]["frame"][1]) < 1, str(dock["taskbar"][0]["frame"]))
    check("quitting restores the Dock setting", dock_setting("dock-autohide-after.txt") == dock_setting("dock-autohide-before.txt"),
          f"before={dock_setting('dock-autohide-before.txt')!r} after={dock_setting('dock-autohide-after.txt')!r}")

if dock:
    print("note: Dock badges read:", dock.get("badges"))
print(f"\nmacOS {major}: {len(passes)} passed, {len(failures)} failed")
for label in passes:
    print("  PASS", label)
for label in failures:
    print("  FAIL", label)
sys.exit(1 if failures else 0)
