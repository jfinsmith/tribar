#!/usr/bin/env python3
"""Prints macOS 27's "Allow in the Menu Bar" list as key=allowed lines (test helper)."""
import os
import plistlib
import sys

path = os.path.expanduser("~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist")
try:
    with open(path, "rb") as handle:
        outer = plistlib.load(handle)
    items = plistlib.loads(outer["trackedApplications"])
except Exception as error:  # noqa: BLE001 - a test helper reporting whatever went wrong
    print(f"unreadable: {error}")
    sys.exit(0)

for index in range(0, len(items) - 1, 2):
    key, entry = items[index], items[index + 1]
    name = key.get("bundle", {}).get("_0") or key.get("adhocBinary", {}).get("_0", {}).get("relative") or str(key)
    print(f"{name}={entry.get('isAllowed')}")
