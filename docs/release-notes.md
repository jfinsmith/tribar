First build of Tribar: a menu bar count button, an Option-Tab window switcher and a taskbar in one app.

**Install**

1. Download the DMG below, open it and drag Tribar to Applications.
2. Open Tribar. It is not notarised by Apple, so macOS blocks the first launch: open System Settings › Privacy & Security, scroll down and click **Open Anyway**.
3. Grant Accessibility in the window that opens. Screen Recording is optional and adds window thumbnails.

Runs on macOS 14 and later, Apple silicon and Intel. See the README for how to use each part and for known limits.

**How it was tested**

Every build runs unit tests and an end-to-end test on macOS 15 (Apple silicon and Intel), 26 and 27 that opens real windows, drives the app with real key presses and checks the results. It has not yet been run on a physical Mac, with more than one display, or on a MacBook with a notch.
