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

hidden = load("09-menubar-hidden")
dropdown = load("10-menubar-dropdown")
activated = load("11-menubar-activated")
rehidden = load("12-menubar-rehidden")
if hidden and hidden.get("menubar", {}).get("supported"):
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
elif hidden:
    print(f"note: menu bar hiding is not supported on macOS {major}; hiding checks skipped")

settings = load("13-settings")
if settings:
    check("settings window opens", settings["settingsVisible"])

dock = load("14-dock-hidden")
if dock:
    check("Dock is hidden on request", dock["dockHiddenByTribar"])
    check("Dock autohide is on while hidden", dock_setting("dock-autohide-during.txt") == "1", dock_setting("dock-autohide-during.txt"))
    check("taskbar sits on the screen edge with the Dock hidden", abs(dock["taskbar"][0]["frame"][1]) < 1, str(dock["taskbar"][0]["frame"]))
    check("quitting restores the Dock setting", dock_setting("dock-autohide-after.txt") == dock_setting("dock-autohide-before.txt"),
          f"before={dock_setting('dock-autohide-before.txt')!r} after={dock_setting('dock-autohide-after.txt')!r}")

print(f"\nmacOS {major}: {len(passes)} passed, {len(failures)} failed")
for label in passes:
    print("  PASS", label)
for label in failures:
    print("  FAIL", label)
sys.exit(1 if failures else 0)
