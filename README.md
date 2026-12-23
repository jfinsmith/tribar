# Tribar

One native Mac app that replaces three: a menu bar manager, a Windows-style window switcher
and a taskbar. They share one window tracker, one thumbnail cache and one look.

- **Count button.** A badge in the menu bar shows how many icons are hidden. Click it for a
  list; click a name to open that icon's own menu.
- **Switcher.** Hold Option and tap Tab for a grid of window thumbnails, most recent first.
  Release to switch. A quick tap jumps to the previous window without drawing anything.
- **Taskbar.** A bar at the bottom of every display with a button per window, pinned apps,
  Dock badges and a clock.

Works on macOS 14 and later, on Apple silicon and Intel.

## Install

1. Download `Tribar-<version>.dmg` from the latest build and drag Tribar to Applications.
2. Open Tribar. This build is not notarised by Apple, so macOS blocks the first launch:
   open **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.
   If you prefer the Terminal, this does the same:

   ```bash
   xattr -dr com.apple.quarantine /Applications/Tribar.app
   ```

3. Tribar's settings window opens on the Permissions tab. Grant **Accessibility**; the
   switcher, taskbar and count button start as soon as you do.
4. Optional: grant **Screen Recording** for window thumbnails, then reopen Tribar. Without
   it, Tribar shows app icons instead.

Tribar has no Dock icon. Open its settings from the count button's dropdown, by
right-clicking the taskbar, or by opening Tribar again from Applications.

## Using it

### Switcher

| Key | What it does |
| --- | --- |
| Option-Tab | Open the switcher, or move to the next window |
| Option-` (the key above Tab) | Switch between the windows of the app in front |
| Shift | Move backwards |
| Arrow keys, pointer | Select a window |
| Release Option, Return | Switch to the selected window |
| W / M / Q | Close the window / minimize it / quit its app |
| S or / | Search: type to narrow the windows, Return to switch |
| Esc | Cancel |

Settings can replace Command-Tab instead of using Option-Tab, and set the thumbnail size.

Thumbnails are captured only at the moment the switcher or a taskbar preview opens. While
one is captured, macOS shows its screen-recording indicator in the menu bar. That indicator
belongs to macOS and no app can hide or move it. **Show window thumbnails** in Settings ›
General turns capturing off altogether; Tribar then shows app icons and the indicator never
appears.

### Start menu

- The Start button at the left of the taskbar, or Control-Escape, opens a list of your apps
  with the most used at the bottom, next to the button.
- Start typing to search. Return opens the highlighted app; the arrow keys move the highlight.
- Change the icon or the shortcut, or switch it off, in Settings › Taskbar. The default icon
  is the Apple logo drawn from the system font; if you ship your own build of Tribar, note
  that Apple does not allow its logo in other people's apps, and pick another icon.

### Taskbar

- Click a button to bring its window forward. Click the focused window's button to minimize it.
- Middle-click closes a window. Right-click for more, including pinning an app.
- Drag a button or a pinned app along the bar to reorder it. The order sticks: windows keep
  their place across Spaces and restarts, a new window opens beside its app's others, and a
  reopened app returns to where it was.
- Hover a button for a thumbnail.
- **Click the clock** for a popup with a month calendar, today's events and the tasks due
  today. The first time, allow Calendar and Reminders in the popup. Tick a task to mark it done.
- The **tray** button next to the clock shows how many menu bar icons are hidden and opens
  the same list as the count button.
- **Show Desktop** (left of the clock) slides every window aside; click again to bring them back.
- **Widgets** next to the clock, each with its own switch: media controls, battery, keep
  awake, processor load and clipboard history. Control-Option-V opens the clipboard history
  from anywhere; choosing an entry pastes it. Copies are kept in memory only, and text that
  password managers mark as private is skipped.
- **World clocks** show in the clock popup once you add them in Settings › Taskbar.
- **Look** (Settings › Taskbar): edge to edge or floating, any height from 26 to 68, text
  size on its own slider, a colour wash, buttons on the left or in the centre, titles on or
  off, and a second row that appears when the buttons no longer fit. As windows pile up the
  buttons narrow together and shorten their titles to fill the bar; a button shows its icon
  alone only when no letters would fit.
- **One button per app** groups an app's windows; each click steps to its next window.
- **Hide the Dock** hides the real Dock while the taskbar is on. The Dock comes back exactly
  as it was when you turn this off or quit Tribar.
- macOS cannot reserve screen space for another app, so Tribar resizes or moves windows that
  reach under the bar. Switch this off in Settings › Taskbar if an app misbehaves.

### Count button

How icons are hidden depends on the macOS version, because macOS 27 changed the menu bar.

- **macOS 27 and later.** The dropdown lists each app with an icon. Click the eye to hide or
  show it. Tribar uses macOS's own "Allow in the Menu Bar" switches, so the first time it
  asks you to pick the file that holds them. Quitting Tribar brings every icon back.
- **macOS 26 and earlier.** Choose **Show All Icons** in the dropdown, hold Command and drag
  icons to the left of the thin divider line, then choose **Hide Icons**. Tribar remembers
  where the divider sits. A newly installed app's icon appears at the far left, so it starts
  hidden.

### Notch panel

On a MacBook with a notch, rest the pointer on the notch, or drag files up to it. A panel
drops down with media controls, the date and your next event, the battery, and a shelf:
drop files on it to park them, drag them out later, double-click to open. Switch it off in
Settings › General.

### Updates

- Tribar checks for a new version shortly after it starts and every six hours after that.
  When there is one, a window shows what is new, with **Install and Restart**, **Later** and
  **Skip This Version**.
- Install and Restart downloads the new disk image, checks it, replaces the app and reopens
  it. Your permissions and settings carry over.
- **What's New** (Settings › General, or right-click the taskbar) shows the release notes
  for the version you are running. It also opens by itself after an update.
- Switch automatic checks off in Settings › General. **Check Now** is always available there.

Before replacing anything, the updater checks the download's size and SHA-256 against the
values GitHub publishes for the release, the app's identifier and version, and that its code
signature is intact. Updates are not signed with a private key of their own, so they are as
trustworthy as the GitHub repository they come from.

## Known limits

- Not notarised. A paid Apple Developer account is needed to remove the first-launch warning.
- Windows on other Spaces rely on private macOS calls and may stop appearing after a macOS update.
- With Screen Recording granted, macOS may ask from time to time whether Tribar may keep
  capturing the screen. That prompt comes from macOS and cannot be switched off by an app.
- While a password field has secure input on, macOS withholds key presses from every app,
  so the switcher shortcut does nothing until you leave the field.
- Icons of Apple's own controls (Wi-Fi, Sound and so on) are hidden from System Settings ›
  Menu Bar on macOS 27, not from Tribar.
- The macOS 27 test machine runs 27.0.1; later 27.x releases have not been tested by automation.
- Tested by automation on macOS 15 (Apple silicon and Intel), 26 and 27 with one display. Multiple displays, the
  notch and Stage Manager are handled in code but have not been tested on real hardware.

## Build and test

```bash
swift test
```

```bash
Scripts/package.sh 0.1.0
```

`Scripts/package.sh` writes `dist/Tribar.app` and `dist/Tribar-<version>.dmg`.

To publish a version: add a `## <version>` section at the top of `CHANGELOG.md`, then either
push a tag named `v<version>`, or open **Actions › Build and test › Run workflow** on GitHub
and type the version. CI builds, tests on every supported system, and creates the GitHub
release with the DMG and that section as its notes. Installed copies pick it up from there.

`Scripts/smoke.sh dist/Tribar.app out/` runs the end-to-end test: it opens real windows,
drives the app with real key presses and checks what it reports. The test needs Accessibility
for the terminal that runs it. CI runs both on macOS 15 (Apple silicon and Intel), 26 and 27 for every push.

## How it is put together

- `Sources/TribarKit/Compat` — the only code that touches private or permission-gated macOS
  calls. Symbols are resolved at run time, so a call Apple removes switches one feature off
  instead of stopping the app.
- `Sources/TribarKit/Core` — the window registry and thumbnail cache that the switcher and
  taskbar share.
- `Sources/TribarKit/Switcher`, `Taskbar`, `MenuBar` — the three modules. Each has a small
  pure-logic file covered by unit tests.

See [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) for the open-source work Tribar builds on.
