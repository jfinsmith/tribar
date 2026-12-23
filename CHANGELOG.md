# Tribar release notes

## 0.3.4

### Taskbar

- A crowded bar no longer jumps to icons only. Buttons share the whole width and get a little narrower with each window you open, shortening their titles as they go.
- A title that does not fit fades out at the end, which leaves room for a letter or two more than an ellipsis did.
- A button shows its icon alone only when there is no room left for about three letters, and it still takes its share of the bar, so no space sits empty.

## 0.3.3

### Taskbar

- The bar no longer rearranges itself. A window keeps its place when you switch Spaces, when its app is busy, and when Tribar restarts or updates.
- A new window of an app opens next to that app's other windows.
- An app you close and reopen comes back where it was, between the same neighbours.

### Fixes

- Windows on other Spaces no longer flicker in and out of the switcher's list.

## 0.3.2

### Taskbar

- Drag a window button along the bar to put it where you want; the others slide out of the way. Pinned apps can be dragged into a new order the same way.
- Tighter spacing throughout, so pinned apps, widgets and the clock take less room and window buttons get more.
- Right-click the Start button, a widget, the hidden-icons count, Show Desktop or the clock and choose Hide from Taskbar.
- The switches for the clock, Show Desktop and the hidden-icons count now sit together in Settings › Taskbar › Next to the clock.

### Fixes

- Clipboard history no longer misses a copy now and then. It used to give up when it looked at the clipboard a moment before the text arrived.
- Less redrawing while many app icons load at once, as when the Start menu opens.

## 0.3.0

### Start menu

- A Start button at the left of the taskbar opens a list of your apps, most used at the bottom next to the button.
- Start typing to search. Return opens the highlighted app; the arrow keys move the highlight.
- Control-Escape opens it from anywhere. Change the shortcut or the icon in Settings › Taskbar.

### Taskbar

- Text size is now its own setting and no longer shrinks with the bar. The bar can be as short as 26 points; a short bar tightens its spacing and puts the date beside the time.
- Show Desktop button next to the clock: click to slide every window aside, click again to bring them back.
- New optional widgets next to the clock: media controls, battery, keep awake, processor load, and clipboard history.
- Clipboard history remembers recent text you copy. Open it from the taskbar or with Control-Option-V; choosing an entry pastes it. It is kept in memory only, and text that password managers mark as private is skipped.
- World clocks in the clock popup. Add them in Settings › Taskbar.

### Window switcher

- Press S or / with the switcher open and type to search your windows. Return switches, Esc cancels.

### Notch

- On a MacBook with a notch, rest the pointer on the notch or drag files up to it for a panel with media controls, the date and next event, the battery, and a shelf to park files on.

## 0.2.0

### Taskbar

- Change how the bar looks in Settings › Taskbar: edge to edge or floating, any height from 32 to 68, a colour wash, and buttons on the left or in the centre.
- The bar grows to a second row when its buttons no longer fit.
- Click the clock for a popup with a month calendar, today's events and the tasks due today. Tick a task to mark it done.
- A tray button shows how many menu bar icons are hidden and opens the same list as the count button.
- Optional: one button per app instead of one per window, icons without titles, 24-hour time, and switches for the pinned apps, tray and clock.

### Window switcher

- The key above Tab switches between the windows of the app in front.
- Choose small, medium or large thumbnails.

### Menu bar

- On macOS 26 and earlier, Tribar now remembers where its divider sits, so your hidden icons stay hidden after a restart.

### Privacy

- A new switch turns window thumbnails off. Tribar then never captures the screen, so the macOS screen-recording indicator never appears.

### Fixes

- Tribar no longer freezes for a moment when macOS is slow to hand over app icons.
- A busy app no longer makes its buttons vanish from the taskbar or holds up the others.

## 0.1.0

The first version of Tribar: three tools in one app.

### Menu bar count button

- A badge in the menu bar shows how many icons are hidden.
- Click it for a list of the hidden icons, then click a name to open that icon's own menu.
- On macOS 27, hide and show each app's icon from the same list.
- On macOS 26 and earlier, hold Command and drag icons left of the divider to hide them.

### Window switcher

- Hold Option and tap Tab for a grid of window thumbnails, most recently used first.
- A quick tap jumps to the previous window without showing the grid.
- W closes the selected window, M minimizes it and Q quits its app.
- Includes minimized windows, hidden apps and windows on other Spaces.

### Taskbar

- A bar at the bottom of every display with a button for each window.
- Click to focus, click again to minimize, middle-click to close.
- Pinned apps, Dock badges, a clock, and a thumbnail when you hover a button.
- Optionally hides the Dock and keeps windows from sitting under the bar.

### Updates

- Tribar checks for a new version every six hours and asks before installing.
- Install and Restart downloads the update, checks it and relaunches Tribar.
- What's New shows these notes at any time from Settings.
