# BangBar — Feature Spec

## Panel Behavior

BangBar is a top-pinned notch panel with three visible modes:

- Hidden: the panel is ordered out, unless music is playing.
- Compact: shown at menu-bar/notch height while music is playing.
- Expanded: full widget panel opened by hover.

The panel background is pure sRGB black (`0,0,0`) inside the clipped notch shape. The `NSPanel` itself remains transparent so the clipped shape does not render as a rectangle.

### Hidden → Expanded

- Triggered by hovering the stable notch trigger zone.
- Panel appears pinned to the top edge.
- Expanded panel width is calculated from `PanelLayout`: horizontal padding, intrinsic widget widths, divider widths, and spacing.
- Expanded panel width must not be maintained as a separate hardcoded window width.
- The panel grows and shrinks to the enabled widgets that fit the current width budget; widgets must never overlap or be covered by a wider neighbor.
- The maximum expanded width is the smaller of the original full-widget budget (`1468 pt`) and the current screen's visible width minus `8 pt` on each side.
- This is a width budget, not a hardcoded widget-count limit. A future narrow widget may still fit where a wider one does not.
- The panel must not visually detach from the top edge during frame animation.
- Expanded content fades in after the frame animation begins.

### Expanded → Hidden

- The reverse of opening: content fades out in 0.1 s (`PanelLayout.contentFadeDuration`), then the black shape shrinks toward the top edge (`PanelLayout.collapseDuration`, 0.22 s ease-in-out, no spring) to the notch's width (`HoverPanel.collapsedScale(on:)`), where it disappears into the notch; it stays opaque and only fades in the last 0.08 s (`collapseFadeDuration`). On displays without a notch it shrinks to 0.22 and fades.
- Opening and collapsing are Core Animation animations of `PanelScalingView`, which holds the panel's SwiftUI views; an interrupted one continues from what is on screen. Animating the scale in SwiftUI laid out every widget on every display frame.
- The hidden window keeps the open size, so the next opening does not lay the widgets out twice; on displays without a notch the hover trigger zone uses `HoverPanel.hoverTriggerWidth`, the strip's width.
- The window frame does not shrink during the collapse, so the window and the SwiftUI scale never animate against each other (that read as a grey ghost sliding into the notch). The window ignores mouse events until it is ordered out after `hideDelay` or reopened.
- The widgets stay hidden while the panel collapses, so closing from Clipboard History or the terminal never shows them through the fading content.

### Hidden → Compact

- If music starts while the panel is hidden, the compact panel appears instead of staying fully hidden.
- Initial frame is `concealedCompactFrame`, centered behind the notch with menu-bar height.
- It expands to `compactFrame` by width while staying pinned to the top.
- Artwork and the playing indicator are hidden until the compact frame has enough space.
- Artwork and indicator reveal after a short delay; current delay is ~60 ms.
- Compact artwork reveals with scale/opacity only for first appearance from hidden/music-start.

### Compact → Expanded

- Triggered by hovering the compact panel, its visible frame plus a 10 px perimeter activation buffer, or the stable notch trigger zone.
- The transition animates from the current compact frame to the expanded frame.
- A short grace period prevents immediate re-closing while the mouse is on the boundary.
- Compact hover hit testing must not depend only on the clipped shape, because artwork and indicator can be visually inside areas that shape hit testing treats as edge cases.

### Expanded → Compact

- If music is playing and the mouse leaves the expanded panel, the panel collapses to compact instead of hiding.
- The collapse uses the current expanded frame as the animation start.
- The top edge stays pinned during the whole animation.
- Compact artwork must be restored without the initial music-start reveal animation.

### Compact → Hidden

- When music stops, compact mode hides by reversing the compact appearance:
  - artwork and indicator collapse/disappear first;
  - then the panel width shrinks toward `concealedCompactFrame`;
  - the window is ordered out only after it reaches the concealed width.
- The window position must not jump down or right during this hide animation.

### Hover Stability

- The panel activation threshold is configurable from `−20...+40 px` and defaults to `0`.
- At `0`, the hidden panel opens exactly at the built-in notch bounds; in compact mode it opens at the visible `NotchPanelShape` contour. Transparent margins of the compact window never trigger expansion.
- Positive values expand the activation rect and negative values inset it.
- Because both hidden and compact activation areas are pinned to the physical top edge, the threshold moves their reachable bottom edge once. A negative threshold must not also inset the unreachable top edge and collapse the compact area's height.
- Closing logic uses a small buffer around the panel and trigger zone to avoid boundary flicker.
- `HoverHostingView` forwards `mouseEntered` and `mouseMoved` from inside the panel to the same hover handler used by global tracking. This keeps hover behavior stable over interactive SwiftUI content such as album artwork.
- `syncCompactVisibility` must not repeatedly call `enterCompactMode()` while the panel is already compact; now-playing updates happen frequently and should not restart compact animations.
- Hover and status-menu opening interrupt an in-flight transition instead of dropping the request. The requested expanded state survives a Space/display transition even before the opening animation finishes.
- Deferred opening, hiding, artwork cleanup, and Space retries belong to a transition identifier; superseded callbacks must not change the panel.
- The panel does not hide automatically when the application deactivates. Hidden and visible windows both check active-Space membership on presentation; off-Space windows temporarily use `moveToActiveSpace`, then restore the all-Spaces policy. Presentation checks membership after a delay and permits at most two retries.
- Sleep/wake and Space/display changes cancel pending transitions and rebuild the requested mode. Hidden panels stay ordered out rather than being flashed onscreen at zero opacity.
- Playback-position ticks must not trigger compact-window animations; unchanged frame targets complete immediately.

Manual regression coverage for panel lifecycle: open from hover and the status menu on two desktops and a full-screen Space; switch Spaces while expanding/collapsing; open during a page animation; start/stop music while compact; sleep/wake in hidden and expanded modes; repeat on another display. Confirm that stale callbacks never reopen a dismissed panel and that the log contains no exhausted Space-presentation retries.

## Now Playing Transitions

### Hero Artwork

Album artwork should read visually as one continuous element between compact and expanded modes.

- During `compact → expanded`, a temporary `ArtworkHeroView` is drawn above the normal widgets.
- Compact artwork and expanded artwork are hidden as needed while the hero layer is active.
- Hero progress is driven by the AppKit frame animation, not by an independent SwiftUI timer.
- The hero interpolates:
  - position;
  - size;
  - corner radius.
- At the end of `compact → expanded`, expanded artwork becomes visible underneath the hero before the hero layer is removed. This overlap prevents a one-frame blink.
- At `expanded → compact`, the hero animation runs in reverse (`1 → 0`) and compact artwork is restored without the initial reveal scale animation.
- Any delayed hero cleanup work must be cancelled when a new transition starts.

### Compact Now Playing

- Compact mode shows album artwork on the left and a subtle animated playing indicator on the right.
- The indicator uses thin low-opacity vertical bars so it does not distract from the menu bar.
- Compact content uses `PanelLayout.compactHorizontalPadding(for:)` so artwork and the indicator sit clear of the rounded side corners while remaining visible at menu-bar height.
- Artwork size is smaller than the bar height and clipped with a small rounded rectangle.
- Clicking artwork opens the active player.
- Compact mode remains available only while music or audio from another app is playing (see "Audio From Other Apps").

## Current Widgets

### Widget Settings

- The Widgets settings screen has a centered secondary tab bar: General, Calendar, Moon, Reminders, Focus Timer, GitHub, and Habits. Calendar selection and meeting-alert configuration live together in the Calendar tab; there is no separate Calendar sidebar destination.
- Widgets without additional settings do not get an empty secondary tab.
- General owns widget enable/disable controls and drag-and-drop ordering.
- Calendar owns calendar selection, Moon owns location selection, Reminders owns reminder-list selection, Focus Timer owns session-duration and round settings, GitHub owns the public username, and Habits owns habit management and statistics.
- Widget-specific settings must not be added back to General.

### Component Structure

- The panel is layered, bottom to top: `PanelBackdropView` (material, edges, compact strip content, artwork hero), `PanelContentView` (widgets, other surfaces, top bar), `PanelNotchFrame` (glass only), the AppKit terminal. Each is a hosting view of its own.
- `PanelContentView` outlives closing and the compact strip. Behind the strip `PanelScalingView` hides it and keeps its size, so widgets are neither rebuilt nor laid out while the window resizes. Widgets must therefore stop their work when `isActive` / `isPanelContentVisible` turns false rather than rely on `onDisappear`.
- Whatever changes by itself every second or two sits in a `PanelIsland` (a hosting view of its own) or in Core Animation layers, and reads an object separate from its service: `PomodoroCountdown`, `PlaybackPosition`, `MetricHistory`, `ArtworkHeroFlight`. Otherwise each tick lays out the whole panel.
- `PanelContentView` is the thin composition root for the expanded panel:
  - owns shared runtime state used by the panel surface (`MirrorCameraService`, `CalendarEventService`, current time timer);
  - chooses the shown surface and widget page;
  - wires panel-level animation, clipping, opacity, and hover-driven lifecycle hooks.
- Panel constants and observable panel animation state live in `PanelLayout.swift`.
- Widget implementations are split by responsibility:
  - `NowPlayingWidgets.swift`: expanded now-playing widget, compact now-playing widget, artwork placeholder, artwork hero transition, and playing indicator;
  - `ClockWidget.swift`: clock header, calendar event rendering, empty calendar state, and the no-plans walking figure (`MaskedLoopAnimation`: `man.mp4` decoded once into frames with its black made transparent, cycled by Core Animation, so it sits on any panel material);
  - `MirrorWidget.swift`: mirror button, camera preview SwiftUI wrapper, and AppKit preview container;
  - `ClipboardHistoryView.swift`: clipboard history surface, item cards, image-group cards, and group detail view;
  - `CompactClipboardGroupWidget.swift`: compact image-collection status shown while a group is active;
  - `PanelTopBar.swift`: panel navigation, clipboard filters and image-group collection controls;
  - `NotchPanelShape.swift`: custom panel clipping shape.
- `SystemWidget.swift` provides live CPU, memory, power/disk, thermal status, and local IPv4 information.
- `SystemWidget.swift` lives outside `PanelContentView`.
- New widget UI should be added as a separate file instead of growing `PanelContentView.swift`.

### Layout Constants

- Expanded layout is configured by `PanelLayout`.
- Each widget declares its layout width in `BangBarWidget.layoutWidth`; the panel itself derives its width from the enabled content:
  - `NowPlayingWidget`: 300×110
  - `ClockWidget`: 210×110
  - `MoonWidget`: 110×110, with a 78×78 moon image
  - `PomodoroWidget` (displayed as **Focus Timer**): 110×110
  - `CountdownWidget`: 150×110
  - `MirrorWidget`: 94×94
  - `SystemWidget`: 160×110
  - `GitHubWidget`: 150×110
  - `AIUsageWidget`: 140×110
  - `HabitsWidget`: 220×110
  - `TranslatorWidget`: 150×110
  - divider: 1×60
  - visible edge padding: 20 pt from the shaped side wall and bottom edge
  - raw SwiftUI horizontal padding: `panelTopEarInset + panelTopRadius + visible padding`
  - compact width: `min(max(notchWidth + compactNotchSidePadding * 2, 320), 360)`, with `compactNotchSidePadding = 100`
  - compact horizontal padding: `min(max(height + 18, 50), 50)`
  - widget spacing: 12
- Current expanded width formula:
  - `padding * 2 + sum(widget.layoutWidth) + dividerWidth * (widget count - 1) + spacing * 2 * (widget count - 1)`
- Settings evaluates the proposed enabled-widget set before enabling another widget. If it exceeds `PanelLayout.maximumExpandedWidth(on:)`, that toggle is disabled and its subtitle explains that another widget must be turned off.
- Runtime rendering also calls `widgetsThatFit(_:maximumWidth:)` in saved order as a safety boundary, so older preferences and smaller screens cannot produce overlapping widgets.
- Widgets use their declared frames directly without compensating negative offsets or negative horizontal padding. Calendar received a wider declared frame and GitHub a narrower one so neighboring widgets are pushed normally instead of being overdrawn.
- Future widgets must provide `BangBarWidget.layoutWidth`; no separate panel/window-width constant should be added.

### Clipboard History — Implemented

**Status:** ✅ Implemented, including separate `All`, `Text`, and `Images` views and image grouping.

- Clipboard history is a panel-level surface, not an item in the reorderable widget row.
- The clipboard button in `PanelTopBar` switches the expanded panel between widgets and history.
- Optional two-finger trackpad swipe navigation can be configured in Settings → Clipboard → Gestures. By default, a downward swipe over non-scrollable expanded-panel content opens Clipboard History and an upward swipe returns to the normal widget surface; an inversion toggle swaps those directions. When disabled, scroll events are not intercepted. The entire Habits widget is an explicit navigation-swipe exclusion region, so its header and vertical list never switch panel surfaces. Gesture routing happens at the panel-window level so vertical navigation continues to work while the pointer is directly over Clipboard cards; horizontal deltas still pass through to the card scroller.
- History has `All`, `Text`, and `Images` filters. Image groups appear in `All` and `Images`, but not in `Text`.
- The top bar retains the Settings button and, while history is open, also provides Clear History and image-group collection controls.
- Text and image cards are shown in a horizontally scrolling row. Clicking a card writes it back to the system pasteboard; hover and context-menu actions allow individual deletion.
- Image cards (including those inside a group) show an open button in the top-left corner on hover, plus an `Open Image` context-menu item; both open the persisted full-size image in BangBar's own preview window, centered on the screen under the pointer and fitted to 80% of its visible area (never upscaled). `Esc` or the close button dismisses it. If the file is missing, an alert is shown.
- Image-group cards show a stacked preview and item count, open into a group detail view, and support copy, rename, and delete actions.
- Copying a group writes its persisted image file URLs as separate pasteboard items so Finder and destination editors receive a real multi-file paste.

**Capture and persistence:**

- `ClipboardHistoryService` polls `NSPasteboard.general` every 0.6 seconds and captures non-empty text, PNG/TIFF images, and image file URLs.
- Content marked with an nspasteboard.org type (`org.nspasteboard.ConcealedType`, `TransientType` or `AutoGeneratedType`) is never stored. Password managers mark copied passwords as concealed.
- Image file URLs are read and normalized to PNG before storage. Re-copying a stored single image writes the image back to the pasteboard; copying a group uses file URLs.
- Content is fingerprinted with SHA-256. An identical text or image payload is deduplicated and moved to the newest position instead of retaining duplicate history entries.
- Image payloads are read from the pasteboard on main (NSPasteboard is not documented as thread-safe, and reading at poll time keeps the text fallback and never loses a copy). Fingerprint hashing, PNG normalization and the file write run on `imageProcessingQueue`; a payload matching the last stable fingerprint is dropped there before any encoding. Adopting the current content as already seen (launch, after suspension, suppressed changes) also hashes images off main.
- `ClipboardIndexStore` writes on a background serial queue, debounced by 300 ms, from a snapshot taken on main; the last snapshot wins.
- A copy, a pin or an eviction appends one line to `index-journal.jsonl` instead of rewriting `index.json` with every text in the history. The journal is folded into `index.json` by the first save after a launch, when it outgrows both 256 KB and `index.json`, and synchronously on app termination (older versions read only `index.json`). A last line cut short by a crash is ignored.
- Removing an item or a group and clearing the history rewrite `index.json` at once and delete the journal, so removed text does not stay on disk.
- History is stored under Application Support in `BangBar/ClipboardHistory/`:
  - `index.json` stores item metadata and text payloads;
  - `groups.json` stores image-group metadata;
  - `Images/` stores normalized PNG payloads;
  - `Thumbnails/` stores small copies of the images for the cards, made after capture or when first shown and removed with their image.
- The legacy `clipboard-history.json` format is migrated on load.
- History is limited to 200 items and 20 MB per item. A user-selectable total storage limit of 50, 100, 250, or 500 MB defaults to 100 MB; oldest entries and their image files are removed when a limit is exceeded.
- Current storage usage is published for Settings. Clear History removes unpinned items, image files, and groups while preserving pinned cards.

**Temporary clipboard protection:**

- Optional transient-change filtering waits 0.5–2.0 seconds before accepting a changed pasteboard, defaulting to 1 second. If the pasteboard returns to the previous stable content during that window, the temporary value is not saved.
- An optional recorded transcription shortcut suppresses capture while the shortcut is held and for a configurable 0.5–3.0 second grace period after release, defaulting to 1.5 seconds.
- Shortcut recording supports normal modifier/key combinations and a standalone `fn` key. `Esc` clears the recorded shortcut.

**Image groups:**

- `New Image Group` starts a collection session and assigns subsequently captured images to that group; text remains outside the group.
- Collection stops manually or automatically after 2 minutes without a new image, 15 minutes total, or 30 collected images.
- While collection is active, clipboard content takes priority over Focus Timer and Now Playing in compact mode. The compact surface shows previews, group name, image count, and the remaining inactivity time.
- Expanding the panel during collection opens Clipboard History with the Images filter selected.
- An active collection keeps the panel available in compact mode even when music and Focus Timer are inactive. Compact width receives additional room for the collection status.

**Pinned cards — Implemented:**

- ✅ Text cards, image cards, and image-group cards can be pinned and unpinned from their context menu or card action.
- Pin actions use a warm orange `#FF9F0A` pin icon that complements the default red accent while remaining visually distinct.
- Pinned cards always appear before unpinned cards in the history row. Within each section, newest items remain first.
- Pin state is persisted with the card metadata and restored after relaunch.
- `Clear All` / Clear History removes only unpinned cards. Pinned cards and their persisted image files remain intact.
- A pinned card can still be removed explicitly with its individual Delete action; pinning protects it only from bulk clearing and automatic storage eviction.
- When a pinned card is copied again, it remains pinned and moves to the newest position within the pinned section.
- Filters continue to apply normally: pinned text appears in `All` and `Text`; pinned images and image groups appear in `All` and `Images`.

### Terminal

A full terminal inside the expanded panel, the third panel-level surface next to widgets and Clipboard History. The terminal core is adapted from the author's DropTerm project (`../DropTerm`).

**Opening and closing:**

- Vertical surfaces form a stack: Terminal ↑ Widgets ↓ Clipboard. A two-finger swipe up over the widgets opens the terminal; a swipe down over the top bar returns to the widgets. The clipboard inversion toggle swaps both directions together. Swipes over the terminal itself always scroll its scrollback and never switch surfaces.
- A global shortcut (Settings → Terminal, default `⌃⌥T`) opens the panel straight into the terminal on the screen under the pointer, or closes it when the terminal is already shown. It is registered with `RegisterEventHotKey`, so it needs no Accessibility access and the focused app never receives it. A shortcut without ⌘, ⌃ or ⌥ is not registered.
- On opening, the panel grows from the widget frame to the terminal frame (top edge pinned, same `animateFrame` as every panel state); the widgets fade out first, and the terminal fades in after the frame settles, so the PTY is resized once instead of on every animation step. The panel becomes key and the shell's input line has focus immediately; no click is needed.
- While the terminal is shown the panel does not hide when the mouse leaves it. It closes when:
  - the user clicks outside the panel (the panel resigns key): the terminal closes and the panel slides out;
  - the small `xmark` button at the right of the top bar is clicked: back to widgets;
  - the swipe down described above: back to widgets;
  - the global shortcut is pressed again: the panel slides out.
- `Esc` belongs to the terminal (vim, less, fzf) and never closes it.
- Closing the terminal surface without hiding the panel gives keyboard focus back to the previously active app. The panel has `animationBehavior = .none`: every transition is drawn by SwiftUI or `animateFrame`, and AppKit's default fade on re-ordering made the panel vanish for ~0.3 s and left a ghost of the terminal over the widgets.
- Back to the widgets is the reverse of opening: the terminal fades out in 0.1 s, and from that fade's completion the panel animates to the widget frame while the widgets fade in. Closing the whole panel fades the terminal out with the rest of the content.

**Layout:**

- Terminal frame: width comes from Settings (`terminalWidth`, default 860 pt), but is never narrower than the current widget page nor wider than the expanded width budget (the screen's visible width minus 8 pt on each side, at most 1468 pt).
- Height follows the content of the selected tab: a fresh shell opens one prompt line tall, and the panel grows by a row as each new line appears. Rows in use run down to the cursor, or to the last non-empty row below it: zsh prints Tab completions under the input line while the cursor stays on it, up to the maximum height from Settings, set in lines (`terminalMaxLines`, default 17, about the earlier 330 pt). From there the terminal scrolls. Full-screen programs on the alternate screen (vim, less, htop) always get the maximum height. When the cursor moves back up (`clear`, `⌘K`), the panel shrinks back to the content once the smaller row count has held for 0.15 s: zsh moves the cursor up a row while it redraws the prompt after a failed command, and that must not shrink the panel. Growth is immediate. Switching tabs resizes the panel to that tab's content at once.
- The PTY is always the maximum size; only the visible part changes. Each tab's view is pinned to the top of a clipping container and keeps the full height, so growing or shrinking never resizes the PTY or makes the shell redraw. Height changes animate in 0.12 s with the top edge pinned, and the container follows every animation step.
- The terminal view is an AppKit subview over the hosting view, not a SwiftUI representable, because the expanded panel is drawn with a `scaleEffect` that would blur terminal text and offset its mouse coordinates. Its frame is computed inside the scaled panel shape: below the top bar, inside the shape's ears and bottom corners.
- The top bar keeps Settings; while the terminal is shown it hides the clipboard controls and adds the close button. Page swipes and the page indicator are disabled.

**Session:**

- `TerminalSessionService` owns the tabs for the life of the app, one `TerminalSurfaceView` (one shell) per tab, so shells, their running commands and their directories survive hiding the panel. AI command generation (DropTerm's Ollama bar) is out of scope and will not be added.
- Engine: SwiftTerm (MIT, Swift Package) — PTY, VT/ANSI, true color, alternate screen, selection, scrollback, mouse reporting.
- The user's login shell (`/bin/zsh` when the configured shell is not executable) starts with `TERM=xterm-256color` and true color in the default folder from Settings (`~` by default; the home directory when the folder no longer exists). Every new tab starts there too, not in the current tab's folder.
- For zsh, a private `ZDOTDIR` wraps the user's own startup files and adds shell integration: OSC 133 prompt marks, history written after every command, prefix history search on ↑/↓.
- Font: MesloLGS NF when installed (Powerlevel10k glyphs), otherwise the system monospaced font; 12 pt. Blinking bar cursor in the accent color. Transparent background over the panel black.
- `⌘C` / `⌘V` / `⌘A` copy, paste and select all; `⇧⌘C` and a labeled **Copy output** button in the top bar next to Settings (accent, like Clear; shown only while there is output to copy; "Copied" with a check mark for a moment; on a terminal too narrow for the label beside the notch, just its icon) copy the last command's output (found through the prompt marks). An unlabeled icon there went unnoticed, and a button over the terminal's bottom-right corner, as in DropTerm, covered the right-hand prompt. A single click on the input line moves the cursor there; ⌘-hover shows links.
- The input source switches to English while the terminal has focus and is restored when it closes.
- When the shell exits (`exit`, `Ctrl+D`), the terminal surface closes and the next opening starts a new shell.
- On quit and on session close the foreground process group and the shell receive `SIGHUP`, like Terminal.app, so programs started in the terminal do not outlive it.

**Interaction with other features:**

- The keyboard layout auto-switcher ignores keystrokes while the terminal has focus. The panel is non-activating, so the frontmost app stays the previous one and its exclusion list would not apply.

**Tabs:**

- Tabs sit in the top bar left of the notch, where the clipboard controls are in the other surfaces, so they cost no terminal height. Each tab shows its folder name (`~` for home), followed by a `+` button; the selected tab is accent-colored and underlined like the Clipboard filter tabs. Tabs scroll horizontally when they do not fit.
- The folder name comes from OSC 7, which the zsh integration reports before every prompt.
- Inside a git repository the tab shows the branch after the folder: `BangBar (main)`. On every OSC 7 report the service walks up from the folder to the nearest `.git` (a directory, or a file pointing to a worktree's git dir) and reads `HEAD` off the main thread: `ref: refs/heads/<branch>` gives the branch, a detached HEAD shows its first 7 characters. No `git` process is started. A checkout made while a command runs shows at the next prompt.
- A tab whose shell is running a command shows a small green dot before its title; the tooltip shows the command and the full folder path. The zsh integration reports the command line with a private OSC (7701, handled through SwiftTerm's `registerOscHandler`) in `preexec`, truncated to 80 characters, and clears it in `precmd`. Window titles (OSC 2) stay with the user's shell and programs, so a theme or program that sets titles never marks an idle tab as busy.
- Hovering a tab shows its close button. Closing a tab hangs up its shell (`SIGHUP`, as on quit). When a shell exits on its own the tab closes too. Closing the last tab returns the panel to the widgets; the next opening starts a fresh tab.
- Shortcuts while the terminal has focus: `⌘T` new tab, `⌘W` close tab, `⌘1`…`⌘9` select a tab, `⇧⌘[` / `⇧⌘]` previous / next tab.
- All shells keep running in background tabs; only the selected tab's view is shown, and only it runs event monitors.
- No limit on the number of tabs and no restoration after relaunch.

**Files:** `TerminalSurfaceView.swift` (PTY session, zsh integration, rows in use, copy-output, shortcuts), `TerminalSessionService.swift` (tabs, git branch, session lifetime, input source), `TerminalTabBar.swift` (tabs, built from `PanelTopBarTabLabel`); `TerminalCopyOutputButton` there too, built on the shared `PanelTopBarTextButton`, `GlobalHotKey.swift` (Carbon hotkey), `TerminalSettingsView.swift`; panel wiring in `HoverPanel.swift` (`PanelSurface` in `PanelLayout.swift` replaces the separate clipboard flag).

**Settings:** Settings → Terminal → SIZE: `Width`, a slider from the first widget page's width to the width budget of the main screen, in 10 pt steps, disabled when the first page already fills the screen; the terminal opens at the new width next time (opening Settings closes it). Settings → Terminal: `Swipe up to open` (`terminalSwipeEnabled`, default on), the global shortcut (`terminalShortcutKeyCode` / `terminalShortcutModifiers` / `terminalShortcutLabel`), `Maximum height` in lines (`terminalMaxLines`: 1, 2, 3, 5, 8, 10, 12, 15, 17, 20, 25 or 30, default 17; the PTY is exactly that many rows, measured with SwiftTerm's row height for the terminal font, and changing it resizes every tab's PTY once), and `Default folder` (`terminalStartingDirectory`, default `~`), chosen with a folder picker and reset to `~` with a button. Changing the folder affects new tabs only.

### ClockWidget

- Combines the clock and calendar-event surface in one 190×110 widget.
- Header shows current time in `HH:mm` format:
  - hours and minutes are large, bold, rounded, and monospaced;
  - the colon is dimmer than the digits.
- Date appears on the same row as the time, aligned to the right side of the clock widget:
  - format is `EEE d MMM`, e.g. `TUE 19 MAY`;
  - weekday and month are small and dim;
  - day number is slightly larger, bolder, and rendered in the user's accent color;
  - month and weekday use the user's current system locale.
- The widget updates every second via the shared timer.
- Calendar event data refreshes at most once per minute while authorized.

### Calendar Events In ClockWidget

- Calendar events are provided by `CalendarEventService` using EventKit.
- The app requires calendar permission and uses `NSCalendarsFullAccessUsageDescription`.
- The app entitlement includes `com.apple.security.personal-information.calendars`.
- Passive startup checks the current calendar authorization status but does not request access automatically.
- Clicking the calendar area is the user action that:
  - requests full calendar access when status is not determined;
  - opens macOS Calendar privacy settings when access is denied or restricted.
- Calendar access states:
  - `unknown`: show access prompt text;
  - `requesting`: show access prompt text while request is in flight;
  - `authorized`: show events or empty state;
  - `denied`: show settings prompt;
  - `failed`: show failure prompt and log the failure.
- The service fetches up to two upcoming events for today:
  - calendar filtering is controlled by `BangBarSettings.Key.selectedCalendarIds`;
  - an empty calendar filter setting means all calendars are shown;
  - an explicit empty selected calendar list means no calendar events are shown;
  - all-day events are ignored;
  - events that already ended are ignored;
  - events are sorted by start date;
  - title whitespace is trimmed;
  - each event carries its calendar color.
- Event rendering:
  - the first event is the primary row;
  - the second event, when present, is rendered as a compact secondary row;
  - each event has its own vertical left marker in that event's calendar color;
  - the event start time and title use the event calendar color;
  - the end time is not shown;
  - no timeline/progress line is shown;
  - calendar icons are not shown, to preserve title space;
  - each event shows relative status below the title using compact duration text: durations below 24 hours use hours and minutes (for example `starts in 2h 30min`), while durations of 24 hours or more use days and remaining hours (for example `ends in 5d 2h`). Zero-value trailing units are omitted.
- Empty authorized state:
  - shown when calendar access is authorized and there are no more non-all-day events today;
  - displays a left-aligned looping `man.mp4` illustration at 55×55;
  - text block to the right is centered in the remaining space;
  - text is `No plans` and `walking free`;
  - `MaskedLoopAnimation` decodes `man.mp4` once into frames at twice the shown size, with the black made transparent (the grey figure keeps its brightness), and Core Animation cycles them; no player runs, and the last frame, which repeats the first, is dropped so the loop does not stutter;
  - when "Tint walking figure" is enabled in settings, `.colorMultiply(accentColor)` is applied to the animation.

### NowPlayingWidget

- Always shows the player widget in expanded mode; it does not fall back to a calendar widget when no player is open.
- Shows artwork (110×110, rounded), title, artist, progress bar, playback controls, shuffle, and repeat controls.
- When no player is open:
  - title is `No player open`;
  - subtitle is `Ready when music starts`;
  - artwork area shows `ArtworkPlaceholder`: dark background, accent-colored music note with a soft radial glow;
  - controls are disabled/dimmed.
- Supports Spotify and Apple Music via AppleScript.
- Shuffle and repeat state are read with now-playing metadata.
- Shuffle button toggles shuffle for Spotify and Music.
- Repeat button cycles Music through `off → all → one → off`; Spotify toggles repeat as `off/all`.
- Click on artwork opens the player app.
- For Apple Music, a favorited track shows an accent-colored top-right artwork corner with a white heart. For an unfavorited track, the corner appears on artwork hover and can be clicked to favorite the track.
- Spotify does not show the favorite corner because its AppleScript API does not expose library favorite state or mutation.
- Title truncates with `…` if too long.
- Progress bar updates every second via local tick timer (no extra AppleScript calls).
- All AppleScript runs through `AppleScriptRunner` (`/usr/bin/osascript` via `Process`, off the main thread), never `NSAppleScript`. `AppleScriptSession` keeps an interactive osascript alive between scripts (up to two idle, closed after about a minute), since launching one costs about 90 ms; a session is dropped after any error, and a script that may have run is never sent twice.
- Refreshes are event-driven: `com.apple.Music.playerInfo` / `com.spotify.client.PlaybackStateChanged` distributed notifications (observed with `.deliverImmediately`, because AppKit suspends them for an inactive menu bar app) and player launch/quit trigger a refresh, coalesced over 200 ms because players post bursts. Polling is only a fallback: every 10 s while the expanded widget is visible, every 30 s otherwise. The last active player is queried first.
- Each refresh runs a cheap state script (track ID, title, artist, state, position, duration, shuffle, repeat). The details script (favorite lookup through the library and Music artwork export to `/tmp/bangbar_artwork.png`) runs only when the track changes or after a favorite command. Right after a track change the player may not have the artwork yet: an empty artwork result is not cached, and details are re-fetched after 1 s, up to 3 times per track (sharing the coalesced notification poll). The iTunes Search fallback runs only on the last attempt.
- Player commands update controls optimistically and request an immediate refresh without a fixed delay. Each command bumps a generation counter; a refresh that started before the command, or while any command is still running, is discarded so it cannot flip an optimistic toggle back. Commands run on one serial queue, in the order they were issued.
- Metadata refreshes are coalesced so a slow one cannot create overlapping AppleScript requests.
- Expanded artwork participates in the hero artwork transition from compact mode.
- When the active player closes or no track can be read, `NowPlayingService` clears the entire `NowPlayingInfo`, including artwork, so stale artwork is not displayed.

### Audio From Other Apps

Shows audio from browsers and media players (YouTube in a browser, a film in IINA) in the Now Playing widget and compact mode, not only Spotify and Music.

- A playing Spotify or Music track always wins. A paused player is replaced while another app plays and comes back when that audio stops.
- Detection uses public Core Audio process objects only (`kAudioHardwarePropertyProcessObjectList`, `kAudioProcessPropertyIsRunningOutput`, `kAudioProcessPropertyPID`, `kAudioProcessPropertyBundleID`) in `AudioActivityMonitor`. No permission is needed and nothing is polled: listeners on the process list and on each process's `kAudioProcessPropertyIsRunning` drive it, and each event re-reads `IsRunningOutput` of that process. Core Audio does not notify `IsRunningOutput` changes itself (verified on macOS 27), so listening to it alone misses every stop.
- Audio usually comes from a helper process. Its owning app is, in order: the process itself when it is a regular app; the first regular app among its parent processes (Chrome, Firefox and Electron helpers); a running regular app whose bundle ID prefixes the helper's (`com.google.Chrome.helper`); a running regular app whose name starts the process name (WebKit's GPU process is named after its app, e.g. `Safari Graphics and Media`; the longest name wins). Processes without an owning app (system sounds, daemons) are ignored.
- Only media apps count: browsers (Safari, Chrome and its channels, Chromium, Brave, Edge, Arc, Dia, Vivaldi, Yandex Browser, Opera, Firefox, Zen, Orion, DuckDuckGo), players (QuickTime Player, TV, Podcasts, Books, IINA, VLC, mpv, Infuse, Plex, Elmedia) and streaming apps (Yandex Music, Tidal, Deezer), matched by bundle ID in `AudioActivityMonitor.mediaApps`. Sounds from any other app, such as a dictation tool's chime or a messenger alert, never open Now Playing. Spotify and Music are not in the list because they have their own integration.
- Browsers keep their output stream running for 0.3–6 s after a pause, and may not close it at all between quick pauses (measured on Safari and Chrome). So an app whose output has run past the start delay also gets a `SilenceDetector` (a notification sound never does): a private process tap (`ProcessAudioTap`, the same helper the live bars use) on its audio bundle ID, with 4096-frame buffers (about 12 wake-ups a second), created and destroyed on the detector's own queue because both block on coreaudiod. It lives until the app's output stops. Once the app has been heard, 0.5 s of exact silence (peak ≤ 1e-6; dither in quiet audio is about 3e-5) counts as stopped, and sound after that counts as a new start. The tap needs the System Audio Recording permission, which macOS asks for the first time another app plays; without it taps deliver zeros, the app is never "heard", and only the running flag counts.
- Output must run for 0.5 s before the app is shown, so short notification sounds do not open compact mode (longer ones and voice messages may, briefly). The app stays shown until its output has been stopped for 1 s; output that restarts within that time keeps it shown without a new start delay, which bridges the gap between videos. With several apps playing, the one that started last is shown.
- Display: for a browser, the playing tab's media (see "Browser Tab Preview"); otherwise, or until the lookup finishes, title is the app name, subtitle `Playing audio`, artwork is the app icon (compact, expanded and hero). No progress bar and no favorite corner.
- Previous, play/pause and next post the system media keys (`SystemMediaKey`, `NX_KEYTYPE_PREVIOUS` / `PLAY` / `NEXT` through `NSEvent.otherEvent(.systemDefined)`), which macOS hands to the app it treats as now playing; that is normally the app that plays, but the keys can reach another app the system still considers current. Posting needs Accessibility. Seeking, shuffle, repeat and favorites stay disabled: without MediaRemote there is no public way to do them for another app. Verified with Yandex Music: play/pause pauses and resumes it.
- A paused app's stream goes quiet, so it would leave Now Playing and could not be resumed from the panel. A play or pause sent from BangBar is therefore held as `audioAppCommand`: after a pause the app stays shown as paused (subtitle `Paused` when no page title is known, compact mode hides as for a paused player) for up to 120 s, until it is heard starting again after its audio stopped, another app starts, a player plays, the app quits, or showing other apps' audio is turned off. Without Accessibility nothing is held, since the key was not posted. After a play, the app shows as playing for up to 4 s until its audio confirms it. Clicking the artwork brings the app forward through Launch Services (`NSWorkspace.open`), because `activate()` is ignored while BangBar is not active.
- Live bars tap the audio process's bundle ID (for example every `com.google.Chrome.helper` process), the same way as for players.
- Known limitation: without the System Audio Recording permission, a browser page that keeps its audio stream running while silent (some pages using Web Audio) counts as playing.
- Known limitation: `IsRunning` covers input and output together, so while a process keeps its microphone input running (a call, dictation), its output starting or stopping is not noticed until the input stops.
- Settings → Widgets → Now Playing: `Browsers and media players` toggle (`nowPlayingShowsOtherAudio`, default on), observed through KVO on that key only. Turning it off removes the Core Audio listeners.

#### Yandex Music Artwork

Yandex Music (`ru.yandex.desktop.music`, an Electron app without AppleScript) publishes track details only to the system Now Playing, which needs MediaRemote. BangBar shows its album cover from the app's own files instead (`YandexMusicArtwork`, used by `OtherAppMedia` as a second source next to browsers):

- The app's play log lives in its IndexedDB (`~/Library/Application Support/YandexMusic/IndexedDB/music-application_desktop_0.indexeddb.leveldb/*.log`). New records are appended; the last `albumId` in the newest log's final 64 KB is the album playing now.
- The app caches that album's cover; a Chromium cache entry in `Cache/Cache_Data` has the key `https://avatars.yandex.net/get-music-content/<shard>/<hash>.a.<albumId>-<n>/<size>`. BangBar reads the first 4 KB of the newest entries to find it, then downloads the `400x400` image from that public CDN and scales it like other previews. Results are cached per album in the shared page cache.
- `YandexMusicTracker` checks every 1 s while Yandex Music is shown, and reads files only when the newest log's or the cache directory's modification date changed. A track change appears in the cache first: the app stores the new album's cover in 200x200 and 800x800 at the moment the track starts, while the log writes the track's first record 2 to 10 s later and then repeats the current album every 10 s. The newest such pair from the last 60 s is shown at once; a log record replaces it only when it is newer than the shown album, so a late record of the previous track cannot undo a change, and the next log record corrects a pair that came from browsing albums. A track from an album whose cover is already cached adds no cache entries, so then the cover follows the log, up to about 10 s later. Measured: the cover changes within 1.5 s of pressing next.
- No title or artist: they are not on disk, and the public API (`api.music.yandex.net/tracks/<id>`) answers `Unavailable For Legal Reasons` without sign-in. The widget keeps the app name and `Playing audio`.
- Both formats are undocumented. A missing file, an unexpected layout or a failed download yields nil and the app icon stays; nothing else reads or writes Yandex Music's data.

#### Browser Tab Preview

When the playing app is a scriptable browser, Now Playing shows the playing page instead of the browser icon: page title, channel/author or site name, and a preview image (`OtherAppMedia`, which also builds the name-and-icon fallback for every other app).

- Browsers: Safari and Safari Technology Preview; Chrome (all channels), Brave, Edge, Arc, Vivaldi, Yandex Browser and Chromium through the Chrome AppleScript dictionary. Firefox has no tab scripting and keeps the icon. macOS asks once per browser for Automation permission; when it is denied the icon stays.
- One osascript call reads the front tab's URL and every tab's URL and title through bulk property reads (three Apple Events however many tabs are open). Browsers do not say which tab plays, so the tab is picked as: a media page that is the front tab; otherwise the first media page; otherwise the front tab. Media pages are YouTube video URLs (`watch`, `shorts`, `live`, `embed`, `youtu.be`, YouTube Music) and known media hosts (Vimeo, SoundCloud, Twitch, Spotify Web, Apple Music, Dailymotion, Bandcamp, Deezer, Tidal, Yandex Music, Rutube, Netflix, Kinopoisk, Prime Video, Disney+, Apple TV).
- While a browser is shown the tabs are re-read every 5 s, so autoplay moving to the next video is picked up, and every 15 s once the shown page has not changed for 30 s. Only a different media key triggers a new lookup; results of media pages are cached per key (YouTube video ID, otherwise the URL without fragment; the 8 most recently used); a lookup cancelled by an app change is not cached. A different helper process of the same browser taking over the audio keeps the shown page.
- Lookup, all public and without keys:
  - YouTube: title and channel from `youtube.com/oembed`, image `i.ytimg.com/vi/<id>/mqdefault.jpg` (16:9, no letterbox).
  - Vimeo, SoundCloud, Spotify, Dailymotion: their oEmbed endpoints (title, author, thumbnail).
  - Other media hosts: their Open Graph tags (`og:title`, `og:site_name`, `og:image`, falling back to `twitter:*`), read up to `</head>`, at most 512 KB.
  - Any other tab (the front-tab fallback) and failed lookups: the tab title and the host name, with the browser icon, without a network request.
  - Preview images are decoded and scaled to 320 px off the main thread.
- Requests go only to the playing page's own site or its oEmbed endpoint, through an ephemeral `URLSession` without a URL cache (no cookies), with a 6 s timeout.
- Known limitation: with several media tabs open, a background tab that plays while another media tab is in front is shown wrong.

### MirrorWidget

- Mirror widget is shown on the right side of the expanded panel.
- Default state is a circular video button.
- Clicking starts the camera preview when permission is available.
- Running state shows a mirrored camera preview clipped to a rounded rectangle.
- The mirror stops when compact mode is entered, when the expanded panel disappears, or when explicitly toggled off.

**Photo capture:**

- While the preview is running, a small circular shutter button sits at the bottom-center of the preview, alongside the existing stop button at the top-trailing corner. It is only visible in the `.running` state.
- Tapping the shutter captures a single still frame from the live `AVCaptureSession` through an `AVCapturePhotoOutput` (JPEG).
- The saved image is mirrored horizontally so it matches the on-screen preview (Photo Booth–style selfie). Preferred approach: set the photo connection's `isVideoMirrored = true` (with `automaticallyAdjustsVideoMirroring = false`); fall back to a manual horizontal flip of the captured `CGImage` if mirroring is unsupported.
- Photos are written to `~/Pictures/BangBar/` (folder created on first use) as `BangBar-yyyy-MM-dd-HHmmss.jpg`. No sandbox or extra entitlement is required (`ENABLE_APP_SANDBOX = NO`).
- Feedback: on success the widget plays a brief white flash and momentarily shows a checkmark; on failure the shutter shows a short red flash. The capture button is disabled while a capture is in flight.
- `MirrorCameraService` additions:
  - `AVCapturePhotoOutput` created and added to the session during configuration (reset together with the session).
  - `capturePhoto()` method, guarded to `.running`, that builds `AVCapturePhotoSettings` and triggers capture on the session queue.
  - An `AVCapturePhotoCaptureDelegate` that decodes, mirrors, and writes the file, then publishes results on the main queue.
  - `@Published` flags for UI feedback: `isCapturing`, `didCapturePhoto` (brief flash), `captureDidFail`, and `lastPhotoURL`.
- Out of scope for the first version (possible follow-ups): choosing the save folder in Settings, a "Reveal in Finder" action, capturing without the mirror flip, and countdown/burst modes.

**Development plan — Mirror photo capture:**

1. **Session output.** In `MirrorCameraService.configureSessionIfNeeded()`, create a `photoOutput` property and `session.addOutput(photoOutput)` when `canAddOutput` is true (inside the existing `beginConfiguration`/`commitConfiguration` block). Clear it in `resetSession()`.
2. **Mirroring.** After adding the output, configure its video connection: if `isVideoMirroringSupported`, set `automaticallyAdjustsVideoMirroring = false` and `isVideoMirrored = true` so captures match the preview.
3. **Capture API.** Add `capturePhoto()`: guard `state == .running` and not already capturing, set `isCapturing = true`, then on `sessionQueue` call `photoOutput.capturePhoto(with: AVCapturePhotoSettings, delegate:)`. Keep the delegate retained for the duration of the capture.
4. **Delegate + save.** Implement `photoOutput(_:didFinishProcessingPhoto:error:)`: on success take `fileDataRepresentation()`, ensure `~/Pictures/BangBar/` exists, write `BangBar-<timestamp>.jpg`; publish `lastPhotoURL`, pulse `didCapturePhoto`, clear `isCapturing`. On error set `captureDidFail` and clear `isCapturing`. (If step 2's mirroring is unsupported, flip the `CGImage` here before writing.)
5. **Shutter button.** In `MirrorWidget`, in the `.running` branch add a bottom-center shutter button (white ring, ~26pt) calling `service.capturePhoto()`, disabled while `service.isCapturing`.
6. **Feedback.** Overlay a white flash whose opacity animates off `didCapturePhoto`, plus a transient checkmark; drive a short red flash off `captureDidFail`.
7. **Verify.** Build, run, open the panel, start the mirror, capture, and confirm the flash feedback and a new file in `~/Pictures/BangBar/`. Confirm capture is ignored when the camera is off/denied.

---

## Planned Widgets

### Near-Term Plan

1. ✅ Focus Timer (`PomodoroWidget` internally) is implemented and wired into the expanded panel, compact mode, and Settings.
2. ✅ Settings entry points are implemented through the app menu and expanded-panel chrome button.
3. ✅ `MoonWidget` is implemented with local astronomical calculations, optional Core Location access, manual-city fallback, and widget ordering.
4. ✅ `RemindersWidget` and `ReminderService` are implemented and wired into Settings and widget ordering.
5. ✅ Clipboard History is implemented as a panel-level surface with `All`, `Text`, and `Images` filters, persistent text/image items, and image-group collection and management.
6. ⬜ Implement Mirror photo capture according to the development plan above.
7. ✅ Task hover tooltip appears next to the hovered row, clamped to the panel bounds.
8. ✅ `CountdownWidget` is implemented as a local, user-configured date countdown widget with a create/edit window, Settings toggle and widget ordering.
9. ⬜ Consider `NotionWidget` after the local widgets and interaction fixes.
10. ✅ Pinned Clipboard History cards stay first and survive Clear History.
11. ❌ Companion is dropped and not planned. Its code stays in the project, hidden from the interface, with the runtime service not started.
12. ✅ `HabitsWidget` is implemented with daily completion, local history/statistics, and Settings management according to the plan below.
13. Keep new implementation split into separate component/service files instead of growing `PanelContentView.swift`.
14. ✅ Swipeable widget pages/surfaces are implemented — see "Planned: Widget Pages (Swipe Between Surfaces)" below.
15. ✅ Keyboard Layout Switcher, Phase 1 (manual conversion by hotkey) — see "Keyboard Layout Switcher" below.
16. ✅ Keyboard Layout Switcher, Phase 2 (automatic conversion).
17. ⬜ Work through the Refactoring Backlog (P1 items first) — see "Refactoring Backlog" below.
18. ✅ Now Playing shows audio from browsers and media players — see "Audio From Other Apps".
19. ✅ File Shelf with AirDrop and the converter (December 2026). See "FileShelf" below.
20. ⬜ The rest of the competitive roadmap — see "Competitive Roadmap (December 2026)" below.
21. ✅ Panel themes, phase 1 — see "Panel Themes" below. Phase 2 waits for the Dynamic Island hardware.

### FileShelf

**Status:** ✅ Implemented (December 2026). Most notch apps have it (7 of 9 compared), so it was the biggest gap against them.

**Goal:** a temporary place for files at the notch. Drag a file onto the notch to keep it there or to send it with AirDrop; take it back later by dragging it into another app or Finder.

**Where it lives:** its own panel surface (`PanelSurface.fileShelf`, shown by `FileShelfView`), not a widget in the reorderable row. A tray button (`tray.full`) in the top bar's right group, next to Settings, opens and closes it from any surface but the terminal; it is not a fourth Clipboard History filter tab, because the left zone of the top bar has no room for one in narrow panels. Swipes do not lead to it: a swipe up from the shelf returns to the widgets, as from Clipboard History.

**Opening while dragging:**
- Drags send no mouse-moved events, so `AppDelegate` also watches `.leftMouseDragged` with its global monitor. A drag counts only when the drag pasteboard (`NSPasteboard(name: .drag)`) holds file URLs and has changed since the last mouse-up, so dragging a window or a text selection to the top of the screen never opens the panel. The pasteboard is read once per drag, not on every event.
- `FileDragDetector` classifies drags: a drag counts when the drag pasteboard holds a file URL, an image (PNG/TIFF) or a URL (`FileShelfImporter.draggedTypes`, kept in step with the accepted drop types). The pasteboard is read only while the pointer is near the notch or over the open panel, only until the drag is classified, and on mouse-up only after a drag, so plain clicks read nothing. The same technique (change count of the drag pasteboard, global `.leftMouseDragged` monitor) works in DropShelf's `DragDetector`.
- A transparent drop window over the notch was considered instead of the drag monitor and rejected: it would take the mouse-moved events the hover activation relies on, and on displays without a notch it would cover menu bar items.
- When such a drag enters the area the open panel covers (as wide as the panel's last frame and as tall as the expanded panel, plus the notch activation zone), the panel opens or switches to the file shelf and enters drop mode (`PanelState.isFileDropActive`). The zone is that large on purpose: macOS opens Mission Control's Spaces bar when a drag reaches the top edge of the screen ("Drag windows to top of screen to enter Mission Control", on by default), so the shelf must already be open, with its drop tiles below the notch, before the pointer gets there. Leaving the panel while still dragging closes it as usual; the left mouse-up ends drop mode.

**Drop mode:** the files view shows two drop targets side by side at the start of the row: **Keep** (adds the files to the shelf) and **AirDrop** (opens the system AirDrop picker with them). The target under the pointer highlights in the accent color. Dropping anywhere else in the files view also keeps the files.

**Shelf:**
- Holds references, not copies: each file is stored as a bookmark (`URL.bookmarkData()`, no security scope since BangBar is not sandboxed), so a file that is renamed or moved is still found. A file that no longer resolves is dropped from the shelf when the shelf is shown.
- Accepted drops (`FileShelfImporter`, adapted from DropShelf's `PasteboardImporter`): real files as they are; an image without a file (dragged from a browser) is saved as `Dropped Image <id>.png`; a web link becomes `<host> <id>.webloc`. These two kinds are BangBar's own copies in `~/Library/Application Support/BangBar/FileShelf/Imports/` and are deleted when their card leaves the shelf (remove, clear, or the limit). Nothing is downloaded: DropShelf fetches files behind links, the shelf keeps the link. Plain text is refused.
- Up to 50 files; adding more drops the oldest. A file already on the shelf moves to the front instead of appearing twice.
- Newest first, as a horizontally scrolling row of cards in the clipboard card style: a Quick Look thumbnail (`QLThumbnailGenerator`, the Finder icon until it arrives), the name truncated in the middle, and the size or the item count of a folder.
- A card can be dragged out into any app or Finder; the file stays on the shelf. Click opens it with its default app. Hover shows a remove button. Context menu: Open, Show in Finder, Copy (writes the file URL to the pasteboard), AirDrop, Remove.
- The AirDrop target is also a button outside drop mode: clicking it sends every file on the shelf.
- While the shelf is shown, the top bar's Clear button empties it (it never deletes the user's files, only the shelf's own imported copies), and the clipboard filters and image-group control are hidden.
- Bookmarks are resolved without UI and without mounting volumes, so a file on an unplugged drive cannot stall the panel; such a file leaves the shelf on the next prune. A card's size or folder item count is read off the main thread.
- The shelf index is stored in `~/Library/Application Support/BangBar/FileShelf/shelf.json`.

**Not included:** copying the user's files into BangBar's own storage, and a compact-strip indicator for the shelf.

#### Converter

**Status:** ✅ Implemented (December 2026). NotchNook Pro and DynamicLake have file conversion.

**Where:** part of the file shelf, not a separate widget: a drag to the notch already opens the shelf, and a widget on the widgets page would compete with that drag.
- A third drop tile, **Convert**, between Keep and AirDrop.
- A **Convert to** submenu in a shelf card's context menu, listing the formats for that file.

**Flow:**
- Dropping files on Convert shows a format picker in place of the file row: a title such as `Convert 2 images` and one button per format, plus Cancel. Only formats that suit every dropped file are offered; a drop that mixes kinds (an image and an audio file) says so and offers nothing. The kind comes from the file extension alone, so asking costs no disk access. The picker is view state of the shelf and does not survive the panel closing.
- Choosing a format queues one job per file; at most two run at once, because the video encoders already use every core. Jobs appear as cards at the start of the file row with the source name, the target format and a progress bar, and can be cancelled (a cancelled or failed job deletes its partial output). A failed job stays as a card with the error until dismissed. Each job is its own observable and reports progress only when it moved by a percent, so a fast audio conversion does not flood the main thread.
- Jobs belong to `FileConversionService` (owned by `HoverPanel`, next to `FileShelfService`), so they keep running when the panel closes. The service looks for ffmpeg once, off the main thread, when it is created.
- Each result is saved next to its original under the same name with the new extension (`photo.heic` → `photo.jpg`); an existing file or another job's output is never overwritten (`photo 2.jpg`). When the original's folder is not writable, the result goes to `~/Downloads`. A browser image or link dropped on Convert is first copied to `FileShelfService.transientImportsDirectory`; its result goes into the shelf's own imports, since the copy is temporary. The result is added to the front of the shelf.

**Formats.** Each `ConversionFormat` has up to two recipes, a native one and an ffmpeg one (arguments plus the encoders they need), and a preference. The preferred recipe runs first; when it cannot read the source, the other takes over. A format is offered when it has a native recipe, or when ffmpeg is found at `/opt/homebrew/bin/ffmpeg` or `/usr/local/bin/ffmpeg` and its build has every encoder the recipe needs (checked once per launch with `ffmpeg -encoders`). ffmpeg runs locally through `Process`.

| Source | Native (ImageIO / AVFoundation) | With ffmpeg |
|---|---|---|
| Image (anything ImageIO reads, incl. WebP, RAW, HEIC) | JPEG, PNG, HEIC, AVIF, TIFF, GIF, PDF (each only if ImageIO can write it on this Mac) | WebP (`libwebp`) |
| Audio (anything Core Audio reads) | M4A (AAC, variable bit rate, at most 48 kHz), M4A Lossless (ALAC), WAV, AIFF, FLAC | MP3 (`libmp3lame`, VBR `-q:a 0`), Opus (`libopus`) |
| Video | MP4 (H.264), MOV (HEVC), MP4 720p, GIF (up to 480 px wide, 10 fps, first 15 s), M4A (audio track) | WebM (`libvpx-vp9` + `libopus`, `yuv420p`), MP3 (audio track) |

- Images keep their pixel size, orientation and metadata; lossy formats use quality 0.9. Transparency turns white in a JPEG. A multi-frame source writes its first frame, except GIF to GIF. Images going to ffmpeg (WebP) are encoded from an upright uncompressed TIFF that ImageIO decodes first, because ffmpeg ignores EXIF orientation and cannot read every HEIC.
- Audio keeps its bit depth (16 or 24) in the lossless formats; a source above 48 kHz is resampled for AAC with `AVAudioConverter`; more than two channels keep their channel layout.
- Video exports are optimized for streaming (`shouldOptimizeForNetworkUse`, the faststart equivalent). The audio-track formats (Audio M4A, Audio MP3) check for a sound track first, whichever recipe runs, and fail with "This video has no audio track".
- GIF: 10 fps because GIF frame delays are in hundredths of a second (12 fps would play fast). With ffmpeg, GIFs come from its palette pipeline (`palettegen` / `paletteuse` with `sierra2_4a` dithering), which looks far better than ImageIO's fixed quantizer.
- **Sources macOS cannot read** (MKV, WebM, AVI, Ogg, WMA; MKV is recognized by its extension because it has no system type) go through ffmpeg when it is installed, with arguments per format: H.264 via `libx264 -crf 20 -pix_fmt yuv420p -movflags +faststart`, HEVC via `hevc_videotoolbox` tagged `hvc1` so QuickTime plays it, audio via ffmpeg's own AAC, ALAC, FLAC and PCM encoders. Without ffmpeg such a file fails with a message saying that installing ffmpeg adds formats.
- macOS cannot encode MP3 or WebP itself, so without ffmpeg those formats are simply absent.
- An output that is empty after conversion counts as a failure and is deleted.

**Engine:** `FileConverter`, `nonisolated` and `@concurrent` (the target's approachable concurrency would otherwise run it on the main actor). Images through `CGImageSource` / `CGImageDestination`; audio through `AVAudioFile` read and write in chunks; video through `AVAssetExportSession` (progress from its states) and, for GIF without ffmpeg, `AVAssetImageGenerator` frames into an ImageIO GIF (a frame that fails to decode repeats the previous one, so the declared frame count holds); ffmpeg with `-loglevel error -progress pipe:1 -nostats -n`, progress from `out_time_us` (lines buffered across pipe reads) against the duration from AVFoundation or, for containers it cannot open, `ffprobe`. stderr is drained continuously and its last line becomes the error.

**Learned from open-source converters** (ideas only; their code is GPL or proprietary and BangBar is MIT): EasyConvert (native first, ffmpeg fallback), Flux (ffmpeg arguments and progress parsing), Gifski (GIF frame timing), PureMP3 (MP3 VBR presets).

**Not included:** batch settings (quality, size, bitrate pickers), merging files, a notice when a job finishes while the panel is closed.

### MoonWidget

**Goal:** Show current moon phase, illuminated percentage, and the next new and full moon dates.

**Data source:** Astronomical values are calculated locally — no network is required after coordinates are known.
- Compute approximate solar and lunar ecliptic longitudes from J2000.
- Current illumination uses lunar elongation: `(1 - cos(elongation)) / 2`.
- Next new and full moon dates are found by sampling forward from the current date and refining the illumination minimum or peak.
- The observing coordinates come from Core Location when automatic location is enabled, otherwise from the city saved in Settings. Resolving a newly entered city may use the system geocoder and network.

**Display:**
```
100%                 Last
ILLUM.              PHASE
       [MoonTexture]
NEW                 FULL
Jun 15            Jun 30
```
- Moon image: `MoonTexture` asset clipped to a circle.
- No moon-cycle progress arc is drawn.
- Phase shadow: render a darkened full `MoonTexture` base, then render the bright texture above it through a calculated illumination mask. The mask area matches the calculated illumination percentage; everything outside it stays under shadow.
- The illumination mask is rotated to match the bright limb as seen relative to the observer's local horizon; it is not kept permanently vertical.
- Moon disk is slightly smaller than the original 90×90 design and vertically positioned to balance the text overlay.
- Shadow side uses a darker overlay than the default texture shadow.
- Top-left: rounded illuminated fraction, shown as a percent without a leading dot.
- Top-right: `PHASE` label with the current phase short name above it, title-cased, white, medium weight.
- Bottom-left: `NEW` label with the next calculated new moon date below it, white, medium weight; date is never in the past.
- Bottom-right: `FULL` label with the next calculated full moon date below it, white, medium weight; date is never in the past.
- Accent-colored moon values use `BangBarSettings.Key.accentColorHex`; non-accent values remain white.

**Phases (8):** New → Waxing Crescent → First Quarter → Waxing Gibbous → Full → Waning Gibbous → Last Quarter → Waning Crescent

**Shadow orientation:**

1. Convert the approximate ecliptic positions of the Sun and Moon to apparent equatorial right ascension and declination using the obliquity of the ecliptic. Let these be `(αs, δs)` and `(αm, δm)`.
2. Calculate the position angle of the Moon's bright limb, measured eastward from celestial north:
   ```
   χ = atan2(
       cos(δs) · sin(αs − αm),
       sin(δs) · cos(δm) − cos(δs) · sin(δm) · cos(αs − αm)
   )
   ```
3. Calculate local apparent sidereal time from J2000 days and observer longitude, then the Moon's hour angle `H = LST − αm`.
4. Calculate the Moon's parallactic angle for observer latitude `φ`:
   ```
   q = atan2(
       sin(H) · cos(φ),
       sin(φ) · cos(δm) − cos(φ) · sin(δm) · cos(H)
   )
   ```
5. The bright-limb angle relative to the local zenith is `χ − q`. `MoonIlluminationMask` is authored with its illuminated side pointing right rather than up, so add `90°`. SwiftUI screen coordinates have Y increasing downward, so mirror the final angle:
   ```
   screenRotation = −(degrees(χ − q) + 90°)
   ```
6. Recalculate from the live panel date. This makes the shadow orientation change with time, observer latitude, and longitude while the illumination fraction continues to determine the mask shape.

The mask is always authored with its illuminated limb on the right, for both waxing and waning phases. Its terminator is `x = (1 − 2 · illumination) · sqrt(radius² − y²)`. Never mirror it based on phase: the bright-limb angle already points toward the Sun. Screen right is not celestial east; looking at the sky, positive eastward angles run counterclockwise from up. Orientation regression checks run with `bash scripts/test_moon_geometry.sh` and compare the rotated mask against an independent 3D projection of sunlight.

The approximation is intended for a small visual widget rather than telescope pointing. The calculation lives in `MoonOrientation.swift`; `MoonPhase` continues to own phase, illumination, and full-moon timing. `MoonLocationService` owns permission requests, current coordinates, and manual-city resolution.

**Settings:**
- Enabled/disabled via the Moon toggle in General widget settings.
- Settings → Widgets → Moon contains an automatic-location toggle and manual city field.
- Automatic and manual coordinates are persisted separately, so a Core Location refresh never overwrites the selected fallback city.
- When automatic location is denied, disabled, or has not produced coordinates yet, the saved manual city is used. Automatic coordinates have no hardcoded default.
- The rows use text labels without decorative leading icons.

---

### GitHubWidget

**Goal:** Show a compact GitHub-style public contribution calendar using the user's accent color.

**Data source and loading:**
- The username is stored in `BangBarSettings.Key.githubUsername`; no token or GitHub authentication is required.
- `GitHubContributionsService` requests the user's public GitHub contribution HTML for each calendar year intersecting the trailing-year range and merges days by `data-date`.
- While the widget is active, contribution data refreshes every 30 minutes. A successful response is cached for the same interval.
- Requests identify the app with a `BangBar` user agent. Invalid usernames, parsing failures, and unavailable responses produce compact empty/error states.
- Successful results for the same username are cached in memory for three hours.
- `PanelContentView` owns `GitHubContributionsService`; `GitHubWidget` observes the injected service. Switching to Clipboard removes the widget view but must not destroy its loaded contribution state or visibly reinitialize it when returning.
- The service loads approximately 53 weeks so the footer can report the total for the trailing 365 days, even though only the latest 13 weeks are rendered.

**Display:**
- The widget is a static 150×110 surface; it does not scroll horizontally.
- It shows the latest 13 calendar weeks, approximately the last three months.
- Month labels appear above the grid. Labels too close to the following month are suppressed to avoid overlap.
- Only `Mon`, `Wed`, and `Fri` weekday labels are printed on the left.
- Empty past/today cells remain subtly visible; future dates are rendered as clear space with no square.
- Contribution levels 1–4 use increasing opacity of the current accent color. Level 0 uses a faint neutral square.
- Hovering a day opens the shared adaptive-width tooltip with either `No contributions on …` or the exact contribution count and date.
- The footer is centered below the grid and reads `N contributions in the last year` using the full trailing-year total.
- The GitHub name/header and decorative icon are not shown inside the widget, preserving room for the grid.

**Settings:**
- Enabled/disabled via the GitHub toggle in General widget settings.
- Settings → Widgets → GitHub contains the public username field and no decorative leading icon.
- An empty username shows `Add username in Settings` in the widget.

### SystemWidget visual details

- CPU and RAM charts use the same sparkline implementation and both include an accent-colored area gradient beneath the line.
- The gradient runs from accent color at `34%` opacity near the line to `2%` at the bottom.
- Sparkline grid dots use `8 pt` spacing, `1.25 pt` diameter, and white at `24%` opacity: denser but quieter than the original grid.
- The sparkline endpoint remains a 4×4 accent dot with glow.
- The filled center of the separate pulsing status indicator is 6×6; its outer ring remains 19×19.

---

### Focus Timer (`PomodoroWidget`)

**Goal:** Focus timer with configurable work / break cycles (defaults: 25 min work / 5 min break).

**Naming:** The product-facing name is **Focus Timer**. Existing `Pomodoro…` Swift types and `UserDefaults` keys remain unchanged for source and saved-settings compatibility.

**Layout:** Square 110×110, implemented in `PomodoroWidget.swift` + `PomodoroService.swift`.

**Visual design:**
- Circular tick ring: 72 evenly-spaced dashes around the perimeter; elapsed ticks colored in accent color, remaining ticks at 18% opacity
- Center: colored dot + session label (9pt semibold rounded, uppercased); dot and label dim when paused
- Timer: 26pt bold rounded + `.monospacedDigit()`, white 94% opacity
- Cycle counter: `"N / rounds"` in a capsule outline (9pt, white 50%), where `rounds` is the configured focus sessions before a long break
- Bottom-left: `arrow.counterclockwise` reset button (13pt bold, white 45%)
- Bottom-right: `play.fill` / `pause.fill` button (13pt bold, white 45%)
- Tapping anywhere on the widget also toggles play/pause
- Accent color is shared with the rest of the panel via `@AppStorage`

**State machine:**
```
idle → work(running) → work(paused) → break(running) → break(paused) → work...
```

**Durations:** all configurable in Settings → Widgets → FOCUS TIMER (persisted in `UserDefaults`, read live by `PomodoroService`):
- Work / Focus: default 25 min (`pomodoroWorkMinutes`, range 5–90, step 5)
- Short break: default 5 min (`pomodoroShortBreakMinutes`, range 1–30, step 1)
- Long break: default 15 min (`pomodoroLongBreakMinutes`, range 5–45, step 5)
- Rounds before long break: default 4 (`pomodoroRounds`, range 2–8)

Changing a setting while the timer is idle updates the displayed time immediately (via `UserDefaults.didChangeNotification`); a running timer is left untouched until its next session.

**Cycle counter** shows which focus session is active in the current set of `rounds`:
- During work: `(completedPomodoros % rounds) + 1`
- During break: completed count in cycle (shows `rounds` after the last)

**Service:** `PomodoroService: ObservableObject`
- `@Published` properties: `sessionType`, `isRunning`, `secondsRemaining`, `completedPomodoros`, `didJustComplete`
- Uses `Timer` on `.main` run loop
- `completedPomodoros` persisted in `UserDefaults`
- `reset()` stops timer and returns to work session at the configured focus duration
- Auto-advances to next session on completion; `didJustComplete` briefly set true for flash feedback
- Does NOT send notifications (requires entitlement) — panel visual feedback only
- Enabled/disabled via "Focus Timer" toggle in Settings

---

### Day Plans storage

- Plans live in one `plans.json`, in iCloud Drive when it is available, shared by every Mac running the app.
- An unfinished plan moves to the current day in memory only. The move is never saved by itself: at midnight every Mac would write the file at once, and the copy that won in iCloud reopened plans completed on another Mac.
- Each plan stores `modifiedAt`, its last change by the user, and the file lists deleted plans for 180 days. When the file changes on disk, and for every unresolved iCloud conflict version, copies are merged plan by plan and the latest change wins (`DayPlanData.merging`). Copies saved by older app versions have no change dates; there a completed plan stays completed.
- Conflict versions are marked resolved only after the merged file is saved.

### RemindersWidget

**Goal:** Show a small list or count of incomplete Apple Reminders that matter now.

**Data source:** Apple Reminders via EventKit.

- Use `EKEventStore` with reminder entity type (`.reminder`).
- Requires `NSRemindersFullAccessUsageDescription`.
- Sandboxed macOS app must include `com.apple.security.personal-information.reminders`.
- Request access from an explicit user action, not passively on launch.
- Use `requestFullAccessToReminders` on modern macOS.
- Fetch reminders with EventKit reminder predicates, for example incomplete reminders due today or overdue.
- Ignore completed reminders by default.

**Possible display modes:**
```
3 tasks
2 overdue
```
or:
```
09:00  Pay invoice
Today  Buy milk
```

**Service:** `ReminderService: ObservableObject`

- Tracks authorization state separately from calendar authorization.
- Fetches incomplete reminders asynchronously through EventKit callbacks.
- Normalizes reminders into app-owned value types before rendering.
- Refreshes periodically while the panel is expanded and when reminder access changes.

**Current behavior:**

- Shows the incomplete reminders of the list chosen in Settings → Widgets → Reminders (`reminderListId`), or of every list with `All Reminders`. Overdue items come first and are drawn in the accent color, then the rest by due date; at most 10 are kept.
- The widget has room for four rows. With more items, three are listed and the fourth row reads `+N more`, so the list never grows past the widget into the page indicator.
- Clicking an item's circle completes it in Reminders; the `+` button opens a small window that adds a reminder with an optional due date. Changes made in Reminders or synced from other devices arrive through `EKEventStoreChanged`.

---

### HabitsWidget

**Status:** ✅ Implemented.

**Goal:** Let the user define actions they intend to perform every day, mark each one complete directly in the expanded panel, and review enough history to understand consistency over time.

**Scope and states:**
- Every configured habit is daily; custom weekdays, frequencies, reminders, quantities, notes, and partial progress are out of scope for the first version.
- A habit has exactly two states for the current local day: incomplete and complete.
- Incomplete is the default. Clicking a row's status control or title toggles today to complete; clicking again returns it to incomplete.
- Past days can be corrected: clicking a day in a habit's history strip (widget or Settings) toggles that day. Marking a day before the habit's creation day backfills it by moving the creation day back to that date.
- Completed habits remain in their configured position. They are never hidden, moved to the bottom, or removed from the day's list.
- A newly created habit is incomplete for the current day. Renaming or reordering a habit preserves its identity and history.

**Layout and interaction:**
- Fixed `220×110` expanded widget, implemented in `HabitsWidget.swift`.
- Header is a single 16pt line matching other widget headers: an accent `checklist` icon, today's value such as `3/5`, and a segmented progress bar with one segment per habit. When every habit is done, the icon becomes `checkmark.seal.fill` and the value reads `All done`.
- The header reserves only the height required by its visible content so four rows fit before scrolling.
- Each habit row shows a seven-day history strip of small rounded squares for the trailing seven local calendar days (today last, outlined in the accent color while incomplete) and the current streak. Accent squares mean complete, neutral squares mean incomplete, and very faint squares mean the habit did not exist yet. Hovering a square shows its date and state; clicking toggles that day.
- The streak shows an accent `flame.fill` when today is done, an outlined dim `flame` when a streak exists but today is not done yet, and `–` without a streak.
- The habit list occupies the remaining height and scrolls vertically when it does not fit. The scroll view must not show a permanent scrollbar and must retain comfortable row hit targets.
- Whenever the panel closes, the habit list is reset to its first row without animation while hidden. The next opening must already be at the top; no visible reverse scrolling or opening jitter is allowed.
- Habit row buttons must not trigger AppKit focus-preserving auto-scroll. The ScrollView uses a native top default anchor and its identity is reset only after panel content becomes hidden; no programmatic `scrollTo` is allowed during view appearance.
- An incomplete row uses an accent-outlined status circle and near-white text.
- A complete row fills the status circle with the accent color and a black checkmark, and dims the title. Completed rows remain readable but visibly recede behind incomplete work.
- State changes animate with a short spring without changing row order. Rows highlight on hover.
- Long names truncate to one line in the widget; the full title is available through the shared tooltip behavior.
- Empty state reads `Add habits in Settings` with a small accent-colored status mark.
- The widget has no add, delete, rename, or reorder controls; configuration belongs to Settings.

**Daily rollover:**
- Day boundaries use `Calendar.autoupdatingCurrent.startOfDay(for:)`, so reset follows the user's current locale, calendar, time zone, and daylight-saving changes.
- Completion is stored against a local day identifier rather than being destructively cleared at midnight. When the observed day changes, the service publishes a fresh incomplete state for the new day and preserves previous records as history.
- The service checks the day when it starts, when the panel becomes active, after settings changes, and when the system reports a significant time or calendar-day change. The app does not need to remain running at midnight.
- Moving the clock or time zone backward must reveal the records belonging to the resulting local date rather than overwriting them.

**Data model and persistence:**
- `HabitDefinition`: stable UUID, title, sort order, and creation-day identifier.
- `HabitDayRecord`: local day identifier plus the set of completed habit UUIDs for that day.
- A small `HabitService` owns CRUD, ordering, completion toggles, rollover observation, statistics, serialization, and change publication.
- Persist definitions and day records as versioned `Codable` JSON in `UserDefaults` under dedicated `BangBarSettings.Key` values. Malformed data falls back safely to an empty collection without crashing the panel.
- Keep a rolling 365 days of records. Pruning never removes habit definitions.
- Deleting a habit requires confirmation and removes that habit plus its associated history. Renaming and reordering never rewrite history.
- No network, account, notification, calendar, or health permission is required.

**History and statistics:**
- Statistics count only dates on or after a habit's creation date; days before the habit existed are excluded from denominators.
- Settings → Widgets → Habits shows:
  - a summary strip: today's completed count, aggregate completion rates for the last 7 and 30 days, and the best streak with its habit;
  - a tracker with one row per habit: in-place name editing (saved on Return or focus loss), a clickable strip of the trailing 7–21 days sized to the available width, current streak, and 30-day completion rate; the drag handle and delete button appear on hover, and delete is also in the context menu;
  - a GitHub-style weekly activity heatmap filling the available width (up to 53 weeks) with month and weekday labels, a Less→More legend, and per-day completed versus available counts on hover.
- A streak is a run of consecutive eligible local days with that habit completed. Today's incomplete state does not break the current streak until the day has ended.
- Aggregate daily completion is `completed eligible habits / eligible habits`. Days with no eligible habits are excluded.
- Undoing today's completion updates the widget and all statistics immediately.

**Settings:**
- Enabled/disabled through a `Habits` toggle in Widgets → General and included in drag-and-drop widget ordering as `BangBarWidget.habits`.
- Widgets → Habits is a real secondary tab because it contains configuration and statistics.
- The Habits settings tab is a single column: summary strip, tracker (with the new-habit row as its last row), then activity heatmap. It uses the monospaced settings typography throughout.
- The configuration list supports adding, renaming, deleting, and drag-and-drop reordering.
- Habit titles are trimmed, must not be empty, and are limited to 80 characters. Duplicate titles are allowed because identity is UUID-based.
- Add and rename changes are persisted immediately. Delete presents a confirmation explaining that the habit's history will also be removed.
- The settings list and history/statistics view use the same shared `HabitService` data and update live after a widget toggle.

**Architecture and wiring:**
- `HabitService.swift` contains the persisted value types, storage migration/version handling, daily calendar logic, and testable statistics calculations.
- `HabitsWidget.swift` contains the widget and focused row/progress subviews.
- `SettingsView` owns the management and statistics surface but does not duplicate storage logic.
- `PanelContentView` receives or owns the shared service according to its existing service-lifetime pattern and only wires `HabitsWidget` into the ordered widget row.

### TranslatorWidget

- Fixed `150×110` widget implemented in `TranslatorWidget.swift`.
- Translates Russian to English and English to Russian with Apple's system Translation framework; no API key or remote service is required.
- The direction button swaps RU/EN. If a translation exists, the result becomes the new source text.
- Translation starts with Return or the submit button. The result can be copied to the clipboard.
- An expand button opens a resizable two-pane translator window for long messages, with scrollable source and result editors, clear/copy actions, and Command-Return translation.
- The selected direction persists in `UserDefaults`.
- Enabled/disabled through a `Translator` toggle in Widgets → General and included in drag-and-drop ordering as `BangBarWidget.translator`.
- Add `.habits` to `BangBarWidget`, use `PanelLayout.habitsWidgetWidth`, and extend enablement, ordering, width-budget validation, labels, and icon mapping without adding a separate panel-width constant.
- Add a dedicated settings asset (proposed name `widgetHabits`) consistent with the existing monochrome widget icon set.

**Acceptance criteria:**
1. The user can add, rename, delete, and reorder habits in Settings, and the widget reflects every change without relaunching.
2. Clicking an incomplete habit marks it complete; it stays in place, becomes dim white, and gains a strikethrough and checkmark.
3. Clicking a completed habit returns it to the near-white title and accent-ring incomplete state.
4. More habits than fit in `220×110` can be reached by vertical scrolling without expanding or overlapping the panel.
5. Reopening the app on the same date restores that day's states; opening it on a later local date shows all eligible habits incomplete while retaining prior history.
6. Seven-day, 30-day, per-habit streak, and 30-day history values follow the definitions above and update after every toggle.
7. Widget enablement, ordering, and panel width budgeting behave like existing optional widgets.
8. Empty, first-day, clock-change, time-zone-change, malformed-storage, rename, reorder, and confirmed-delete cases do not crash or corrupt other settings.

**Implementation plan:**
1. Add persisted models and pure date/statistics helpers, then cover rollover, streak, denominator, retention, and migration behavior with focused tests.
2. Implement `HabitService` CRUD, ordering, current-day toggling, `UserDefaults` persistence, pruning, and date-change observation.
3. Build the `220×110` widget with the approved row states, weekday strip, circular progress, seven-day history dots, current streak, scrolling, tooltip, and empty state.
4. Add `.habits` to widget metadata, settings keys/defaults, panel rendering, ordering, and width-budget calculations.
5. Build Settings → Widgets → Habits management, delete confirmation, 7/30-day summary, per-habit streaks, and 30-day history.
6. Add the matching widget icon asset and accessibility labels for toggle rows, completion controls, progress, and statistics.
7. Build and manually verify live updates, persistence across relaunch, midnight/time-zone rollover, scrolling, panel width limits, and behavior with zero, one, and many habits.

---

### CountdownWidget — Implemented

**Status:** ✅ Implemented.

**Goal:** Show a user-created countdown to a chosen future date.

**Data source:** Local app state only — no network or system permission required.

**Layout:** Fixed 150×110 widget (`PanelLayout.countdownWidgetWidth`), implemented in `CountdownWidget.swift`, with `CountdownService.swift` (persistence), `CountdownEditorView.swift` (create/edit window) and `CountdownFormatter.swift` (pure remaining-time formatting).

**Empty state:**
- Header row: dim `hourglass` icon on the left and a `plus` icon button on the right (icons as in the display below, with the hourglass dim white instead of accent).
- Centered text: `No countdown` with `pick a date` below it.
- The plus button, a click anywhere on the widget, or the context menu's `New Countdown…` opens the creation window.

**Create/edit flow:**
- `CountdownEditorWindowController` presents `CountdownEditorView` in a small dark titled window (`New Countdown` / `Edit Countdown`), the same way the add-reminder window is presented; the app is activated so the title field receives focus.
- Fields:
  - `TITLE` text field, trimmed, limited to 80 characters;
  - `DATE` compact date picker (defaults to seven days from today for a new countdown);
  - `TIME` switch; when on, a compact hour/minute picker appears and the countdown targets that exact time. When off, the countdown targets the start of the chosen local day.
- A live status line under the fields previews the result, e.g. `In 2y 3m 4d`.
- Actions:
  - `Cancel` (Escape) closes without saving;
  - `Create` (Return; labelled `Save` when editing) saves the countdown and updates the widget immediately, then shows a brief confirmation and closes;
  - `Delete` (only when editing) removes the countdown and returns the widget to the empty state.
- `Create`/`Save` is disabled until the trimmed title is non-empty. The date picker always holds a valid date.
- **Past dates are allowed, not rejected:** the status line switches to an accent-colored `Elapsed · the widget will show done`, and the widget shows `done`. This keeps renaming or editing an already-elapsed countdown possible without forcing a new date.

**Display:**
```
⌛                    ✎
       Trip to Tokyo
         2y 3m 4d
   ( JAN 17, 2029 · 05:55 )
```
- Header: `16 pt` tall row with two bare `11 pt` bold symbols, no background. Left: accent `hourglass` (`hourglass.bottomhalf.filled` once elapsed). Right: `pencil` edit button, white 50%.
- Everything below the header is centered horizontally; no divider lines and no glow.
- Title on one line, 13 pt semibold, near-white, truncated with `…`, pinned `2 pt` under the header. The date pill is pinned to the bottom and the remaining time is centered vertically between the title and the pill.
- Remaining time: 30 pt bold rounded, `.monospacedDigit()`, scaled down to fit (minimum 0.6) for very long ranges. The first (most significant) number uses the shared accent color, later numbers are near-white, and unit letters are 16 pt semibold and dim. `done` is shown entirely in the accent color.
- Target date pill: 9 pt monospaced, white 60%, uppercased (e.g. `JAN 17, 2029` or `JAN 17, 2029 · 05:55` when a time is set), in a capsule with white 6% fill and a `1 pt` white 10% border, `10 pt` × `3 pt` padding.
- Remaining time is calculated from the panel clock (`PanelContentView`'s shared timer), which runs at least once per minute while the countdown is on the visible expanded page and is refreshed whenever the panel opens.
- Compact format produced by `CountdownFormatter.remaining(now:target:includesTime:calendar:)`, using `Calendar.dateComponents` (so month ends follow Foundation clamping, e.g. Jan 31 → Feb 28 is `1m`):
  - at least one month left: years, months and days, e.g. `2y 3m 4d`;
  - under a month with a time: days and hours, e.g. `14d 6h`;
  - under a day: hours and minutes, e.g. `6h 20m`; under a minute: `<1m`;
  - date-only targets count whole calendar days from today and never show hours (`tomorrow` is `1d` even late in the evening);
  - zero-valued units are omitted (`1y 4d`, `14d`, `20m`);
  - `done` once the target instant (or, for date-only targets, the target day) has arrived.

**Persistence:**
- `CountdownService.shared` (`@MainActor final class`, `ObservableObject`) stores a versioned `Codable` JSON payload in `UserDefaults` under `BangBarSettings.Key.countdownData`.
- Persisted fields: title, target date/time, `includesTime`, `createdAt`, `updatedAt`. Editing keeps `createdAt` and refreshes `updatedAt`.
- Malformed or unknown-version data falls back to the empty state.
- V1 supports one active countdown. Multiple countdowns can be considered later if there is a clear UI need.

**Interactions:**
- Empty: plus button / widget click creates a countdown.
- Existing countdown: the pencil button or a click on the widget reopens the window to edit/replace it.
- Delete is available in the edit window and as `Remove Countdown` in the widget's context menu.

**Settings:** Enabled/disabled via a `Countdown` toggle (icon asset `widgetCountdown`, Tabler-style hourglass) in Widgets → General, default off (`BangBarSettings.Key.showCountdownWidget`), and included in drag-and-drop ordering and page assignment as `BangBarWidget.countdown`. Existing saved widget orders get it appended automatically. No separate Countdown settings tab.

**Tests:** `bash scripts/test_countdown_formatter.sh` compiles `CountdownFormatter.swift` with `Tests/CountdownFormatterTests.swift` and checks long ranges, under a month, under a day, date-only targets, exactly-now/past `done`, month-end clamping and daylight-saving changes.

---

### Companion Widget

**Status:** ❌ Dropped — not planned. The existing code and saved state remain in the project but stay hidden: `.companion` may remain in the internal `BangBarWidget` enum and legacy saved ordering for compatibility, but it must be excluded from user-visible widget cases, settings tabs, ordering controls, panel width calculation, and runtime rendering, and its runtime service is not started.

---

### NotionWidget

**Goal:** Show tasks from a single column of a user's Notion database (board), e.g. all tasks whose Status is `In progress`. Which column is shown is chosen in Settings.

**Data source:** Notion REST API over HTTPS (`api.notion.com`) via `URLSession`. No private frameworks, no entitlements — a plain network request, consistent with the no-Developer-ID constraint.

**Authentication:**
- Uses a user-provided **internal integration token** (created by the user at notion.so/my-integrations).
- The token is stored in the macOS **Keychain**, never in `UserDefaults` and never committed to the repo.
- All requests send headers:
  - `Authorization: Bearer <token>`
  - `Notion-Version: 2022-06-28`
  - `Content-Type: application/json`
- The user must share the target database with the integration (Notion page `•••` → Connections → add integration), otherwise the API returns 404. Settings surfaces this as a hint on connection failure.

**Concept mapping:**
- A Board view's columns are the option values of one database property of type `status` (or `select`). BangBar does not model columns separately — showing a column means filtering the database query by that property value.

**Configuration (stored keys):**
- Keychain: integration token.
- `UserDefaults` via `BangBarSettings.Key`:
  - `notionDatabaseId` — 32-char database id.
  - `notionStatusProperty` — the property name used for grouping/filter (e.g. `Status`).
  - `notionStatusPropertyType` — `status` or `select`, needed to build the correct filter shape.
  - `notionSelectedStatus` — the chosen column value (e.g. `In progress`).
  - `showNotionWidget` — enable/disable toggle.

**Database id parsing:**
- Settings accepts either a raw id or a full Notion URL. The id is the last 32 hex characters of the URL path (dashes optional, ignore any `?v=` view query). Store the normalized 32-char id.

**Schema fetch (Settings only):**
- `GET /v1/databases/{id}` retrieves the database.
- From `properties`, collect every property whose type is `status` or `select`; these are candidate grouping properties. Each candidate exposes its `options[].name` as the selectable columns.
- Settings uses this to populate the "Status property" and "Show column" dropdowns with the user's real values instead of free text.

**Task query:**
- `POST /v1/databases/{id}/query` with body:
  ```json
  {
    "filter": { "property": "<notionStatusProperty>", "<type>": { "equals": "<notionSelectedStatus>" } },
    "page_size": 10
  }
  ```
  where `<type>` is `status` or `select` per `notionStatusPropertyType`.
- Task title is read from the database's `title`-type property (`properties[titleProp].title[].plain_text`, joined).
- Each result page carries its `id` and public `url` for opening in Notion.

**Data model:**
```swift
struct NotionTask: Identifiable {
    let id: String        // page id
    let title: String
    let url: URL?         // page url, for click-to-open
}
```

**Service:** `NotionService: ObservableObject` (mirrors `ReminderService` structure)
- `@Published private(set) var items: [NotionTask]`
- `@Published private(set) var state: State` where
  ```swift
  enum State { case notConfigured, loading, ready, error(String) }
  ```
- `notConfigured` when token or database id is missing.
- Polls on a background queue on a timer (~60 s while relevant) and publishes on `DispatchQueue.main`; refresh is also triggered when relevant settings change (`UserDefaults.didChangeNotification`).
- `refresh()` runs the query; network/decoupling failures set `.error` with a short message; non-200 responses (401/404) map to concise text ("Check token", "Share DB with integration").
- `fetchSchema(completion:)` used only by Settings to load candidate properties and their options.
- Results capped (e.g. first 10; widget shows first ~4 with a "+N more").

**Display (mirrors RemindersWidget):**
- Fixed size, proposed 190×110 (same as `ClockWidget`), added to `PanelLayout.expandedWidgetWidths` as `notionWidgetWidth` so the panel grows automatically.
- Header row: small SF Symbol + selected column name + task count on the left.
- Up to `maxVisible` (~4) task rows; each row is title (truncated with `…`) with a leading circular marker; overflow shows `+N more`.
- Clicking a row opens the page `url` in the browser / Notion app.
- Hover tooltip shows the full title, reusing the tooltip tracking pattern from `RemindersWidget`.
- States:
  - `notConfigured`: quiet prompt "Set up in Settings".
  - `loading`: subtle placeholder on first load only.
  - `ready` + empty: empty state ("Nothing here").
  - `error`: concise error text.

**Complete action (phase 2 — checkbox):**
- Phase 1 is read-only. Phase 2 adds a circular checkbox per row (like `ReminderRow`) that marks a task done.
- Notion `status` properties have grouped options (typically To-do / In Progress / Complete groups). Completing a task means `PATCH /v1/pages/{id}` setting the status property to the first option in the "Complete" group (resolved from the schema's `status.groups`). For a plain `select` property, Settings must let the user pick which value represents "done".
- On success, optimistically remove the row and `refresh()`.

**Settings section (NOTION):**
- Integration token field (secure), stored to Keychain.
- Database URL / ID field with a `Connect` action that runs `fetchSchema`.
- After a successful connect:
  - "Status property" dropdown (shown when more than one candidate exists).
  - "Show column" dropdown listing that property's option values.
- Connection errors show concise guidance (invalid token, database not shared).

**Constraints:**
- Public Notion API only; the only secret is the user's own token, held in Keychain, never committed.
- No third-party dependencies; `URLSession` + `Codable` only.
- Enabled/disabled via a "Notion" toggle in Settings and included in widget ordering (`BangBarWidget.notion`).

---

### AIUsageWidget

**Goal:** Show how much of the Codex and Claude Code subscription rate limits have been used, mirroring the always-on-menu-bar UX of [CodexBar](https://codexbar.app) but scoped to the two providers the user actually uses. Fully automatic — no API key entry, no settings beyond the enable toggle.

**Concept:** BangBar reuses the OAuth session each CLI already created on this Mac (the same approach CodexBar documents in its own provider guides) and calls the same usage endpoints the official `codex` and `claude` CLIs call. It never logs in, never stores a password, and never writes back to either CLI's credential file.

**Codex data source:**
- Reads `~/.codex/auth.json` (or `$CODEX_HOME/auth.json` when set). Shape:
  ```json
  {
    "OPENAI_API_KEY": null,
    "tokens": { "id_token": "...", "access_token": "...", "refresh_token": "...", "account_id": "..." },
    "last_refresh": "2026-08-01T12:00:00Z"
  }
  ```
- Calls `GET https://chatgpt.com/backend-api/wham/usage` with headers `Authorization: Bearer <tokens.access_token>`, `ChatGPT-Account-Id: <tokens.account_id>`, `User-Agent: BangBar`.
- Response:
  ```json
  {
    "plan_type": "pro",
    "rate_limit": {
      "primary_window": { "used_percent": 15, "reset_at": 1735401600, "limit_window_seconds": 18000 },
      "secondary_window": { "used_percent": 5, "reset_at": 1735920000, "limit_window_seconds": 604800 }
    }
  }
  ```
  `primary_window` and `secondary_window` do **not** reliably mean "5h" and "7d" — some ChatGPT plans expose only one pooled window (e.g. a weekly-only limit shared across Codex/Work/Workspace Agents), which still arrives as `primary_window`. The displayed duration label (`5h`, `36h`, `7d`, …) is derived from that window's own `limit_window_seconds`, never assumed from its position in the response. `reset_at` is Unix seconds.
- BangBar is read-only: it never redeems `refresh_token` or rewrites `auth.json`. Token refresh remains owned by the Codex CLI.

**Claude data source:**
- Credential lookup order:
  1. `~/.claude/.credentials.json` → `.claudeAiOauth.accessToken`.
  2. macOS Keychain generic-password item named `Claude Code-credentials` (the item Claude Code itself creates), read via `/usr/bin/security find-generic-password -s "Claude Code-credentials" -w` through `Process` — the same `Process`-based system-call pattern already used for `osascript` elsewhere in this app. The JSON payload is parsed for `.claudeAiOauth.accessToken`; an item containing only `.mcpOAuth` (no `claudeAiOauth`) is treated as Claude being unavailable.
  - The first Keychain read triggers a normal macOS access prompt naming BangBar; choosing "Always Allow" stops future prompts. A "Deny" is treated the same as "Claude not signed in" (row hidden), never surfaced as an error.
- Calls `GET https://api.anthropic.com/api/oauth/usage` with headers `Authorization: Bearer <accessToken>`, `anthropic-beta: oauth-2025-04-20`.
- Response fields used: `five_hour.utilization` / `five_hour.resets_at` (labeled `5h`), `seven_day.utilization` / `seven_day.resets_at` (labeled `7d`) — these labels are fixed because Anthropic's field names are a stable contract, unlike Codex's positional windows. Model-scoped windows (`seven_day_sonnet`, `seven_day_opus`) and `extra_usage` are ignored in v1.

**Availability and error handling:**
- A provider with no readable credentials is treated as "not in use" and its row is omitted entirely — no error state, no empty placeholder for that provider alone.
- `401`/`403` on either endpoint also means "not signed in" for display purposes (token expired/revoked) and hides the row the same way.
- A transient failure (network error, 5xx, decode failure) for a provider that previously loaded successfully keeps showing its last good snapshot rather than disappearing; no explicit "stale" marker in v1.
- When neither provider has usable credentials, the widget shows one quiet empty state: a gauge icon and "Sign in with `codex` or `claude` in Terminal".

**Service:** `AIUsageService: ObservableObject`
- `@Published private(set) var codex: ProviderUsage?` and `@Published private(set) var claude: ProviderUsage?`, each `nil` when that provider is unavailable.
  ```swift
  struct ProviderUsage {
      let planLabel: String?
      let primary: UsageWindow?    // Codex: primary_window; Claude: five_hour
      let secondary: UsageWindow?  // Codex: secondary_window; Claude: seven_day
  }
  struct UsageWindow {
      let label: String   // e.g. "5h", "36h", "7d" — derived from the window's own duration for Codex, fixed for Claude
      let usedPercent: Int
      let resetsAt: Date?
  }
  ```
- Polls both providers independently every 5 minutes while the widget is visible, matching `GitHubContributionsService`'s `.task(id:)` + `Task.sleep` loop; publishes on the main actor.
- All file, Keychain, and network work happens off the main thread; only the published snapshot hops to `DispatchQueue.main` / `@MainActor`, per the project's service convention.

**Display:**
- Fixed 140×110 surface, no scrolling.
- Header row: small gauge SF Symbol + "AI Usage" label.
- One block per available provider, in fixed order Codex then Claude: provider name + plan label (right-aligned, e.g. "Pro", "Max"), then one thin capsule progress bar per available window (primary, then secondary — Codex plans without a separate weekly cap show only one bar), each labeled with its actual duration and, trailing the bar on the same line, the used percentage plus a short countdown to when it unlocks (e.g. `100% ·3d`, `22% ·14h`, `4% ·22m`, or `·now` once the reset time has passed). A window at ≥90% used switches its bar and percentage to orange; the countdown stays dim regardless. The countdown is computed at render time from the window's `resetsAt`, so it advances on each 5-minute refresh rather than ticking live.
- Only one block renders when just one provider is signed in; the block fills the widget's vertical space instead of leaving a gap.
- No manual refresh control in v1.

**Settings:**
- Single "AI Usage" toggle in Settings → Widgets → General (`BangBarSettings.Key.showAIUsageWidget`, default off, like GitHub/System/Habits/Translator). No dedicated settings sub-tab — there is nothing to configure.

**Constraints:**
- Only calls the same public-facing endpoints the official CLIs call, using the user's own already-authorized session; no API key is ever entered or committed.
- No third-party dependencies; `URLSession` + `Codable` + `Process` (for the Keychain read) only.
- Included in widget ordering as `BangBarWidget.aiUsage`.

---

## Live Activities

Short notices that grow out of the notch for system events, so the notch reacts on its own instead of only on hover.

**Presentation:**
- All notch notices go through one `NotchNoticeCenter` owned by `AppDelegate`: one click-through `NSPanel` above the status bar, never part of the hover panel lifecycle. A new notice of any kind (layout switch or live activity) replaces the visible one, and the center drops notices while the expanded panel is open. Live activities and volume sit beside the notch (`NotchStripGeometry`), not under it: a black strip in the compact strip's shape (`NotchPanelShape`, same corners) at least as wide as the compact strip and widened only when the right-hand text needs it (capped at 480 pt), and one 18 pt footer row taller than the notch. The accent-colored symbol sits left of the notch where the compact artwork is, the value right of it where the playing indicator is (both at the strip's 50 pt padding), and the footer runs under the notch. Without the compact strip it grows sideways and down out of the notch on a spring. While the strip is shown, its content first leaves (scales down and fades in `PanelLayout.compactContentExitDuration`, 0.08 s, via `PanelState.compactContentCovered` through `NotchNoticeCenter.setCompactStripCovered`; no blur, because the strip is on screen most of the time), and the notice waits exactly that long before its opaque black grows out of the strip; the black never fades, so the strip's content never shows through the notice. Each item (symbol, value, footer) scales up in its own place from 60% (`focusReveal`, shared with the strip) under one 6 pt blur on the whole content while the body grows, and leaves the same way ahead of it when the notice hides. The body then shrinks back into the strip in 0.16 s, the window orders out, and the artwork and indicator return. Whatever is there when the notice hides (strip or notch) is what it shrinks into. The window is ordered in with the concealed shape already drawn and grows on the next pass, so even the first notice after launch grows instead of popping in. On displays without a notch the sides meet in the middle of a menu-bar-high strip. The layout switch notice keeps its own shape: it hangs below the notch (or next to the caret) through the stem-and-fillet `NotchNoticeShape`; on displays without a notch it floats below the menu bar with a thin light outline.
- Content: the activity's symbol on the left, its detail on the right (e.g. `82%`, `Connected`), and its title in the footer (e.g. `Charging`, the device name), dimmer and truncated in the middle if long.
- Visible for 2.4 s, then shrinks back into the notch or the compact strip. A new activity replaces the current one immediately.
- Shown on the compact strip's screen while the strip is shown, otherwise on the screen that has the notch, otherwise on the main screen.
- Not shown while the expanded panel is open; the panel already shows the system state. A visible notice is not hidden when the panel expands. Exception: while the volume keys are taken over (`Replace system HUD`), volume notices show over the expanded panel, because they are then the only volume feedback (`present(_:overridesSuppression:)`).

**Activities:**
- **Power** (`PowerSourceMonitor`): when the power adapter is connected or disconnected (`notify_register_dispatch` on `kIOPSNotifyPowerSource`, which posts only when the providing source switches, compared against the previous `kIOPSPowerSourceStateKey`). Connected shows `bolt.fill` · `Charged` when full, `Charging` while charging, otherwise `Plugged in` (charge limit or optimized charging hold) · battery percent; disconnected shows the battery symbol for the level (`BatteryStatus.symbolName`, shared with `SystemWidget`) · `On battery` · percent. Macs without an internal battery never post it. The state at launch is recorded without a notice.
- **Bluetooth audio** (`AudioOutputMonitor`): when the default output device changes to a device whose transport type is Bluetooth or Bluetooth LE (`kAudioHardwarePropertyDefaultOutputDevice` listener). Shows `headphones` · device name · `Connected`. Switching away from Bluetooth shows nothing. No Bluetooth permission is needed because only Core Audio is read.

- **Volume** (`AudioOutputMonitor`): whenever the default output device's volume or mute changes, from any source (keys, Control Center, AirPods controls). Listens to `kAudioHardwareServiceDeviceProperty_VirtualMainVolume` and `kAudioDevicePropertyMute` on the output scope and moves the listeners when the default output device changes; a device switch alone shows nothing, and volume changes in the first second after a switch are ignored (Bluetooth devices push a volume sync on connect, which would replace the `Connected` notice). Shows a speaker symbol for the level (`speaker.slash.fill` when muted or at 0, otherwise `speaker.wave.1/2/3.fill`) left of the notch, the percent in monospaced digits right of it (the strip is sized for `100%`, so its width never changes with the level), and an accent-colored level bar across the footer. Visible for 1.5 s; repeated changes update the bar in place and restart the timer.
- **Replace system HUD** (`VolumeKeyInterceptor`, optional): takes the volume keys away from the system so its HUD never appears.
  - A HID-level (`cghidEventTap`) `EventTap` for `NX_SYSDEFINED` media key events (subtype `NX_SUBTYPE_AUX_CONTROL_BUTTONS`) swallows the key-down of volume up / down / mute and applies the change itself. A session-level tap is too late: the system has already handled the key and shown its HUD there. Key-ups pass through; on their own they do nothing. Verified on macOS 27 with real keys: one volume step per press, no system HUD, no click.
  - Key-downs include auto-repeat, so a held key keeps stepping. Steps are 1/16 of the range, 1/64 with Option+Shift (the system's fine step); Option+Shift is read from the event flags and the live session modifier state, because media key events do not always carry them. Volume up while muted unmutes. Mute needs only a settable mute, and the volume is written only when it changes. The Core Audio work runs on a private serial queue (the tap callback itself runs on the main run loop), so a slow device cannot stall input and rapid presses stay in order; only the unchanged-press notice hops back to main. A press that changes nothing (up at full volume, down at zero, or a device without a settable volume or mute) fires no Core Audio listener, so the interceptor presents the volume notice itself.
  - No feedback click: with the keys taken over the volume changes silently, even when "Play feedback when volume is changed" is on. The system click only plays when the system handles the keys (option off).
  - Without Accessibility the tap cannot be created and the keys keep working through the system (both HUDs then show); revoking Accessibility while it runs removes the tap (`EventTap` keeps polling trust while enabled). Volume notices override the expanded panel only while the tap is really installed (`VolumeKeyInterceptor.isActive`). Disabled when the toggle turns off and on quit (`LiveActivityController.stop()`); the interceptor leaves no system state behind.
  - History: an earlier version concluded that macOS 27 handles the volume keys before any tap and remapped them to F18–F20 through `UserKeyMapping`. That conclusion came from a bug: the tap handlers returned `self?.handle(...) ?? passUnretained(event)`, which turned "swallow" into "pass". With `EventTapDecision` the plain HID tap works, and the remap was removed.

**Settings:** Appearance → `LIVE ACTIVITIES` card:
- `Charging` (`liveActivityPowerEnabled`, default on) and `Bluetooth audio` (`liveActivityAudioEnabled`, default on). Disabling a toggle stops showing that activity; the monitors keep running because they cost nothing between events.
- `Volume` (`liveActivityVolumeEnabled`, default on).
- `Replace system HUD` (`volumeHUDReplacesSystem`, default on), disabled while `Volume` is off. Its subtitle says it needs Accessibility. The interceptor is enabled or disabled as soon as either toggle changes (KVO on the two defaults keys, not `UserDefaults.didChangeNotification`). Repeated volume notices with unchanged geometry only swap the content and restart the hide timer.

## Keyboard Layout Switcher

**Goal:** Fix text typed in the wrong keyboard layout (`ghbdtn` → `привет`, `руддщ` → `hello`) without retyping it by hand. Delivered in two phases: manual conversion by hotkey first, automatic detection later on top of the same machinery.

**Not a panel widget.** It is a background feature with no `BangBarWidget` case and no panel UI. `KeyboardSwitcherService` is owned by `AppDelegate`, starts at launch, and stays idle unless enabled in Settings.

### Files

- `KeyboardWordBuffer.swift` — pure logic with no AppKit/Carbon: the last-word keystroke buffer and the double-tap modifier detector. Covered by `Tests/KeyboardWordBufferTests.swift` (`scripts/test_keyboard_switcher.sh` runs all keyboard tests).
- `KeyboardLayouts.swift` — Text Input Sources wrapper: enabled keyboard layouts, current layout, selecting a layout, translating key codes to text with `UCKeyTranslate`, converting arbitrary text between layouts.
- `EventTap.swift` — event tap wrapper (session level by default, HID level for the volume key interceptor): install once Accessibility is granted, remove when it is revoked, re-enable after a timeout. Handlers return `EventTapDecision` (`.pass` / `.swallow`) rather than an optional event, so `self?.handle(...) ?? .pass` cannot turn a swallow into a pass.
- `KeyboardSwitcherService.swift` — `CGEventTap`, buffer bookkeeping, trigger detection, choosing word vs. selection mode, last-word correction.
- `SelectedTextConverter.swift` — selection conversion through a pasteboard round-trip.
- `SyntheticKeyboard.swift` — posting marked synthetic key events (Backspace, Unicode text, ⌘C/⌘V, ⇧←), either at session level or through the tap proxy.
- `KeyboardAutoSwitchRules.swift` — pure decision rules for automatic conversion.
- `KeyboardLetterPatterns.swift` — pure lookup of letter combinations a language never uses, loaded from the bundled `KeyboardImpossibleLetters-en.txt` / `KeyboardImpossibleLetters-ru.txt` (generated by `scripts/build_keyboard_letter_patterns.py`; do not edit by hand).
- `KeyboardAutoSwitcher.swift` — spell-checker languages, ignored and learned words, excluded apps; produces an `AutoSwitchPlan` for a finished word and learns manual conversions.
- `KeyboardLearnedWords.swift` — pure storage for learned words.
- `KeyboardSwitcherSettingsView.swift` — Settings › Keyboard section.
- `KeyboardSwitchNotice.swift` — the notice shown at the text caret (or the notch) after an automatic switch.
- `FocusedTextElement.swift` — Accessibility lookups on the focused text field: selected range, caret line and field frame.

### Phase 1 — Manual Conversion (Implemented)

**Trigger** (Settings › Keyboard):
- `Double Shift` (default): two taps of either Shift within `0.4 s`. Each tap must be a clean press/release (held under `0.3 s`) with no other key, modifier, or mouse click in between, so typing capitals never triggers it. Shift events are passed through to apps unchanged.
- `Custom shortcut`: recorded with `ShortcutRecorderField` (key + modifiers, or `fn`). The matching key-down and key-up are swallowed so the focused app never sees them.

**Action:** converts text in the focused app into the next enabled keyboard layout and switches the system input source to that layout, so typing continues correctly.
- **Word mode** — when the word buffer is not empty (the user was just typing): converts the last typed word.
- **Selection mode** — when the word buffer is empty: converts the selected text. Selecting text by mouse, arrows, or ⌘A always resets the word buffer, and typing replaces any selection, so the two modes never compete.
- Pressing the trigger again without typing cycles to the next layout; with two layouts it toggles back to the original text (selection mode reselects the pasted text for this).
- If there is nothing to convert (empty buffer and no selection, or fewer than two enabled layouts) the trigger does nothing — no beep.
- A trigger while a selection conversion is still running is ignored.

**Word buffer** (keystrokes, not characters):
- Stores `(keyCode, shift, capsLock)` for each printable key-down, plus the layout the word was typed in. Storing key codes keeps the word layout-independent: the same keys are re-translated through any layout.
- Every printable key belongs to the word, including keys that are punctuation in one layout and letters in another (`,` ↔ `б`, `;` ↔ `ж`, `[` ↔ `х`, `` ` `` ↔ `ё`).
- Space after a word is kept as trailing spaces; the next printable key starts a new word. Conversion retypes the trailing spaces after the converted word.
- Backspace removes trailing spaces first, then the last keystroke; deleting a whole word brings back the word before it.
- Up to 3 earlier words separated from the current one only by spaces are kept as history (cleared by anything that resets the buffer). Automatic conversion uses it to fix short words before a switched word.
- Reset on: Return, Tab, Escape, arrows, Home/End/Page keys, forward delete, function keys, any key with ⌘/⌃/⌥, any mouse click, frontmost app change, or a key typed in a different layout than the rest of the word.
- Lives only in memory, holds at most the current word, is never logged or written to disk.

**Conversion:**
1. Translate the buffered keystrokes through the word's layout (text currently on screen) and through the next enabled layout (replacement), using `UCKeyTranslate` with the layout's `kTISPropertyUnicodeKeyLayoutData`.
   - The on-screen text is translated with dead-key composition, so layouts like U.S. International delete the right number of characters (`'` + `e` → `é` is one character; a pending dead key counts as one). The replacement is translated without dead keys, producing literal characters.
   - Whether a key is printable is decided by translating it through the current layout, not from the event's characters — dead keys (`'` = `э`, `` ` `` = `ё` in U.S. International) report no characters but are still part of the word.
2. Post Backspace × (on-screen length + trailing spaces).
3. Post the replacement text + trailing spaces as Unicode key events (`keyboardSetUnicodeString`), independent of the active layout, so there is no race with the input-source switch.
4. `TISSelectInputSource` the target layout; the buffer keeps the keystrokes and records the new layout for further cycling.
- All posted events carry explicit modifier flags (none for Backspace and text, so a held hotkey modifier never turns Backspace into ⌥⌫) and a private `eventSourceUserData` marker so the tap ignores its own events.

**Selection conversion** (`SelectedTextConverter`):
1. Check the focused element's `kAXSelectedTextRangeAttribute` (`0.25 s` messaging timeout). A zero-length selection aborts. Apps that do not expose it (many Electron apps and web views) fall through to the clipboard probe.
2. Snapshot every pasteboard item and type, suspend Clipboard History capture for the whole operation (`ClipboardHistoryService.suspendCapture()` / `resumeCapture()`; on resume the pasteboard's current state is adopted as already seen, not captured), post ⌘C, and wait up to `0.5 s` for `changeCount` to change. No change means nothing was selected — abort without touching the pasteboard.
3. Abort and restore if there is no plain text, or if Accessibility could not confirm a selection and the copied text ends with a line break — VS Code and JetBrains copy the whole current line when nothing is selected.
4. Source layout = the enabled layout that can type the most letters of the text; target = the next enabled layout. Each character is mapped back to its key in the source layout (`(keyCode, shift)`, main keys preferred over keypad) and translated through the target. Characters the source layout cannot type (text already in the target layout, emoji, line breaks) are kept as is, so mixed text like `ghbdtn мир` becomes `привет мир`.
5. Write the result with `org.nspasteboard.TransientType` (so third-party clipboard managers skip it), post ⌘V, then ⇧← × length to reselect it (only up to 1,000 characters), and select the target layout.
6. After `0.4 s` (the app reads the pasteboard while handling ⌘V) restore the snapshot, then resume capture.

**Layouts:** enabled, selectable keyboard layouts (`kTISTypeKeyboardLayout`) with Unicode layout data, in system order. Input methods (e.g. Japanese) are ignored; their underlying keyboard layout is used.

**Event tap:**
- Session-level active `CGEventTap` on the main run loop for key-down, key-up, flags-changed, and mouse-down events.
- Re-enabled automatically after `tapDisabledByTimeout` / `tapDisabledByUserInput`.
- Secure input (password fields, Terminal secure keyboard entry) hides keystrokes from the tap, so passwords never enter the buffer.

**Permission:** requires Accessibility (System Settings › Privacy & Security › Accessibility). Enabling the switcher without access shows the system prompt; while enabled and not yet trusted the service rechecks every `2 s` and installs the tap as soon as access is granted.

### Phase 2 — Automatic Conversion (Implemented)

Off by default; enabled with "Switch automatically" in Settings › Keyboard (only shown while the switcher is on).

**When:** on Space, Return, or keypad Enter (without ⌘/⌃/⌥) right after a word — the buffer is not empty and has no trailing spaces yet — and the frontmost app is not excluded.

**Decision** (`KeyboardAutoSwitcher` + pure `KeyboardAutoSwitchRules`, covered by `Tests/KeyboardAutoSwitchRulesTests.swift`):
- Each layout's spell-check language is the first of its `kTISPropertyInputSourceLanguages` that `NSSpellChecker` supports (`en`, `ru`). Layouts without a supported language never take part.
- For every other enabled layout in cycle order, translate each keystroke in both layouts. Convert into the first layout where the typed word is **not** a word and the candidate **is**:
  - Edge keys outside the candidate's letters are punctuation and are not spell-checked (`ghbdtn?` → `привет,`, `руддщб` → `hello,`). A typed letter may only become sentence punctuation (`,.;:!?'"()`) there — `ещё` must never be judged as `to` after its `ё` turns into `§`.
  - The candidate core may contain only letters, `-`, and `'` (no digits).
  - The typed word counts as a word only if it has no punctuation inside (the spell checker skips punctuation, so `dc§` for `всё` would pass as `dc`) and `NSSpellChecker` accepts it.
  - Candidates of 3+ letters must pass `NSSpellChecker`. Two-letter candidates convert only into a short list of common words (`не`, `да`, `на`, … / `it`, `is`, `to`, …). Single letters never convert on their own.
- **Words before a switched word:** when a word switches, the words right before it in the history (same original layout, not yet converted) switch with it while each becomes a common short word in the target language, including single letters (`я в с к у о и а` / `I a`): `z nt,z` → `я тебя`, `vs c nj,jq` → `мы с тобой`. The switched word is the evidence a dictionary cannot give for `z` alone. English `a` / `I` typed in Russian become `ф` / `Ш`, which are not Russian words, so English text is unaffected.
- **Unknown in both dictionaries** (slang like `закомить`, `пофиксить`, names): converts only on letter-shape evidence (`KeyboardAutoSwitchRules.isUnknownWordConvertible`), otherwise nothing happens (`kubernetes`, `json`, `privet`):
  - The candidate core has at least 4 letters, letters only, is lowercase or capitalised (never `CGEvent`-style identifiers or ALL-CAPS acronyms), its language has a letter-pattern table, and it contains no letter combination that language never uses.
  - Then either the typed core has at least 2 letter pairs/triples its own language never uses (`pfrjvbnm` has `vb`, `frj`, `bnm`, `nm$`) — one is not enough, code prefixes like `cgevent` have one —
  - or the candidate has at least 5 letters, is 1 edit (case-insensitive Levenshtein) from one of `NSSpellChecker`'s guesses, and the typed word is more than 1 edit from all of its own guesses (`rhby;` → `кринж`). Guesses cost 5–20 ms each, so this runs only when the letter rule did not decide; the letter rule itself takes under 1 ms.
- **Letter-pattern tables:** a pair or triple (`^` / `$` mark word edges) is impossible when it never occurs in a large word list (English: macOS `/usr/share/dict` web2/web2a/words; Russian: hunspell-ru stems by A. Lebedev, BSD-style licence) and also never occurs in a running-text corpus (random Wikipedia intros), which removes inflected forms the stems miss. Nothing containing `ё` counts as impossible, because word lists often spell it `е`. Triples whose own pairs are already impossible are left out. Only English and Russian have tables; other languages never take part in unknown-word conversion.
- Words in the ignored list are skipped.
- **Learned words** convert without any dictionary check — this is how slang and terms the dictionaries lack (`гитхаб`, `деплой`) get switched. See below.
- Measured on this machine's U.S. International – PC / Russian – PC dictionaries: zero false positives on a mixed English/Russian/code-word sample; ~70–80% of wrong-layout words fixed by the dictionaries alone (misses were slang, abbreviations, single letters).
- Unknown-word conversion, measured on held-out Wikipedia words neither dictionary knows (tables built without them): Russian typed in English 89% converted, 0 of 4,621 Russian words typed correctly converted; English typed in Russian 84% converted, 5 of 2,797 English words typed correctly converted (rare acronyms and names; ALL-CAPS acronyms are now excluded). Remaining misses are mostly short words and transliterated foreign names.
- Dictionaries and letter-pattern tables are warmed up / loaded when the feature turns on (tables again when enabled layouts change), so the first check never stalls the tap.

**Correction:** done synchronously inside the tap callback and posted with `CGEventTapPostEvent` through the tap proxy, so the deletes, the replacement, and a copy of the boundary key reach the app in order before any key the user pressed afterward. The original boundary event is swallowed. The target layout is selected and the buffer keeps the word (in the new layout) plus the space.

**Undo:**
- Backspace immediately after an automatic switch on Space restores the typed words (including short words switched with it), consumes the space (as Backspace would), switches back to the original layout, and counts the undo for the typed word (`keyboardSwitcherUndoCounts`). On the 5th undo of the same word (`KeyboardAutoSwitcher.undosBeforeException`) it is added to the ignored list, its count is dropped, and it is forgotten if it was learned; before that the word keeps switching.
- Triggering a manual conversion right after an automatic switch counts as the same undo (and is not learned).
- Any other key, click, or app switch ends the undo window. Return has no undo (the text may already be sent).

**Learning from manual conversions** (`KeyboardLearnedWords`, covered by `Tests/KeyboardLearnedWordsTests.swift`):
- Converting the last word with the trigger records `(source layout, target layout, converted word core)`, e.g. `us → ru, гитхаб`. From then on automatic switching converts that word from that layout whenever its candidate core matches, regardless of case or edge punctuation (`Гитхаб`, `гитхаб,`). Learned words work only while automatic switching is on.
- The lesson is relative to the word as first typed: pressing the trigger repeatedly (cycling layouts) re-learns the final result and forgets the intermediate ones; converting back to the layout it was typed in forgets it.
- Never learned: words whose typed core is a real word in the typed layout (so a stray conversion of `hello` cannot break English), results shorter than 2 letters, manual reverts of an automatic switch, and selection conversions.
- Learning a word removes it from the ignored list and resets its undo count; the 5th undo of a learned switch forgets it and ignores it.
- At most 500 entries; re-learning moves an entry to the end and the oldest drop out first.

**Settings** (stored as newline-separated strings):
- `keyboardSwitcherAutoEnabled` — default `false`.
- `keyboardSwitcherExceptions` — ignored words (lowercased typed form), shown in Settings as "Ignored words" with a Clear button (which also resets the undo counts).
- `keyboardSwitcherUndoCounts` — undos per typed word (lowercased) not yet ignored, one `word<TAB>count` per line.
- `keyboardSwitcherLearnedWords` — learned words, one tab-separated `source target word` per line, shown as "Learned words" with a Clear button.
- `keyboardSwitcherExcludedApps` — bundle IDs with no automatic switching (the manual trigger still works). Defaults: Terminal, iTerm2, Ghostty, Warp, Xcode, VS Code. Apps are added via an open panel and removed per row.

**Switch notice** (`KeyboardSwitchNotice.swift`, setting `keyboardSwitcherShowsNotice`, default on, "Show what was changed" in the Automatic card):
- After every automatic switch, `original → replacement` (including short words switched with it; dimmed original, accent arrow, white replacement, 13 pt medium) is shown for `1.8 s`, then collapses. A new switch while it is visible updates the text and restarts the timer; an undo dismisses it immediately. Manual conversions show nothing.
- Placement: next to the text caret when the focused app exposes it through Accessibility (`kAXSelectedTextRangeAttribute` + `kAXBoundsForRangeParameterizedAttribute`, falling back to the bounds of the character before the caret; field frame from `kAXPosition`/`kAXSize`; looked up off the main thread with a `0.25 s` messaging timeout). The body sits above the focused field (`6 pt` gap) when the field is at most `120 pt` tall (inputs, chat boxes — so it never covers the field), otherwise above the caret line (`14 pt` gap, which also clears the field's own padding); it grows upward. When there is no room above within the screen's visible frame it sits the same distance below and grows downward. Its right edge is `14 pt` past the caret so the replacement ends over the replaced word, clamped to the visible frame. It is a plain rounded body (no stem) with a `1 pt` white 14% stroke. Otherwise (no caret, e.g. many Electron apps and web views) it grows out of the notch as below.
- Notch shape: a stem exactly the notch's width behind the physical notch, flaring through `8 pt` concave fillets into a `30 pt` tall body with `12 pt` corners. The body is the text width plus padding, at least notch width + 40 pt, at most 300 pt (longer text truncates in the middle). Because only the notch-wide stem overlaps the menu bar row, the compact panel's artwork and indicator stay visible; the body hangs below the compact panel.
- Displays without a notch: a rounded body floating `6 pt` below the menu bar.
- Reveal: spring (`response 0.32`, `damping 0.82`) of the body height from 0; hide: `0.22 s` ease-in, then the window is ordered out.
- Shown through the shared `NotchNoticeCenter` (see Live Activities): a borderless, non-activating, click-through `NSPanel` one level above the hover panel, on all Spaces and over full-screen apps; the notch fallback uses `NSScreen.main`. It never touches the hover panel's lifecycle and is skipped while the hover panel is expanded. It replaces a visible live activity, and an undo dismisses only a layout switch notice.

**Not yet implemented:** letter-pattern tables for languages other than English and Russian.

---

## Settings Panel

Implemented as a custom dark macOS settings window (`SettingsView`), opened from the app menu or expanded-panel chrome button.

**Window chrome:**
- Initial size: 1180×700, minimum size 960×600.
- Opening the settings window, including first creation, uses an initially centered content rect and keeps the new window transparent until its final centered frame is applied, so it does not visibly jump into place.
- Uses a transparent/full-size titlebar so the Apple window controls sit over the black settings surface.
- Titlebar separator/material backgrounds are removed or forced black from `AppDelegate`.
- Window background dragging is disabled so it does not conflict with widget drag/drop inside settings.
- Settings content uses compact in-window spacing: a shorter titlebar and reduced top/leading/bottom padding compared with the original roomy layout.
- The settings window does not draw internal divider lines under the titlebar or between the sidebar and main content.

**Sidebar tabs:**
- `WIDGETS`
- `PERMISSIONS`
- `APPEARANCE`
- `CLIPBOARD`
- `KEYBOARD`
- `ABOUT`
- Tabs are centered in the left sidebar and highlight with the current accent color.
- Sidebar illustration uses the `settingsIllustration` asset from the asset catalog, is bottom-aligned inside its frame, and is grouped near the footer logo without a divider line below it.
- Sidebar footer is rendered in SwiftUI as a small left-aligned `OLCHU_ STUDIO` text logo with a plain accent dot, not as an image asset; the current app version from `CFBundleShortVersionString` is shown opposite it, right-aligned.

**About section:**
- Displays the app icon, app name, and current version (`CFBundleShortVersionString`).
- Contains a "Check for Updates" button that triggers `UpdateService.checkForUpdates()`.
- Shows update status text below the button: `Up to date`, `Version X.Y.Z available`, download progress percentage, or an error message.
- When an update is available, a second "Update & Restart" button appears; tapping it calls `UpdateService.downloadAndInstall()`.
- The check button is disabled while a check or download is in progress.
- See **Auto-Update** section for the full implementation spec.

**Widgets section:**
- Every secondary-tab button uses the full visual tab rectangle as its hit target, not only the text glyphs.
- Sidebar navigation rows likewise use the full highlighted row as their hit target while retaining their centered, fixed-width layout.
- Closing and reopening Settings always returns to `WIDGETS → General`, regardless of the previously selected sidebar item or widget tab.
- Shows helper text explaining that widgets can be enabled, disabled, and reordered.
- Top tray shows currently enabled widgets in saved order; top tray chips do not show toggles and are sized proportionally to their real panel widget widths.
- Top tray uses native SwiftUI `onDrag`/`onDrop` reordering for enabled widgets, with a solid black drag preview for each chip.
- Available widgets list shows every widget with icon, title, description, and toggle.
- Calendar selection is shown as a separate Calendar setting with each EventKit calendar name on the left and a right-aligned switch toggle, plus quick All/None actions.
- Settings toggles use a custom dark-theme switch style: on state is accent-filled, off state has a dark track with a visible light outline.
- Reminders list selection is shown as a separate Reminders setting, not inline inside the available widgets list.
- Drag/drop on either the top tray or available list updates `BangBarSettings.Key.widgetOrder`.
- `PanelContentView` reads the saved widget order and renders enabled widgets in that order.
- Toggle: Music — show/hide `NowPlayingWidget`
- Toggle: Calendar — show/hide `ClockWidget`
- Toggle: Moon — show/hide `MoonWidget`
- Toggle: GitHub — show/hide `GitHubWidget`
- Toggle: Focus Timer — show/hide `PomodoroWidget`
- Toggle: Countdown — show/hide `CountdownWidget`
- Toggle: Notion — show/hide `NotionWidget`
- Toggle: Habits — show/hide `HabitsWidget`
- Toggle: Mirror — show/hide `MirrorWidget`

**Shared tooltips:**
- Tooltip width is content-adaptive: short text hugs its content, with a minimum width of `44 pt`.
- Long text wraps at a maximum tooltip width of `260 pt`; height is then calculated from the wrapped text.
- Tooltips are clamped to the active screen's visible frame and suppressed during panel transitions to avoid detached or stale overlays.

**Permissions section:**
- Toggle: Open BangBar at login (via `SMAppService`)
- Camera: shows authorization status, requests access or opens System Settings
- Calendar: shows authorization status, requests full access or opens System Settings
- Location: requested from the Moon settings when automatic location is enabled; denial falls back to the saved city
- Automation: opens System Settings › Privacy › Automation (required for Spotify/Music AppleScript control)
- Accessibility: shows trust status, shows the system prompt or opens System Settings › Privacy › Accessibility (required for the keyboard layout switcher)

**Appearance section:**
- Accent color picker is shown as a wide swatch button with the current hex value; clicking it opens the system color panel, stores the value as a hex string in `UserDefaults`, and defaults to `#FF383C`. Reset button disables itself when the current value equals the default.
- Toggle: Accent from artwork (default off) — while a track plays, the panel and the notch notices take the color of its artwork (see Panel Themes › Step 1).
- Toggle: Tint walking figure — applies accent color to the no-plans MP4 animation.

**Clipboard section:**
- Storage card selects the total history limit, shows current disk usage and the fixed item limits, and provides Clear History.
- Temporary Changes card enables delayed stable-content capture and selects the wait duration.
- Transcription card enables shortcut-based suppression, records the shortcut (including `fn`), and selects the post-release protection duration.

**Keyboard section:**
- Layout Switcher card: toggle "Convert wrong layout" (default off), trigger picker (`Double Shift` / `Custom shortcut`), shortcut recorder when the trigger is custom.
- Accessibility row inside the card shows trust status with Request/Open actions while the switcher needs it.
- Layouts row lists the enabled keyboard layouts in cycle order (`ABC → Russian – PC`) and warns when fewer than two are enabled.
- Automatic card (shown while the switcher is on): "Switch automatically" toggle; when on, "Show at the notch", the learned-words and ignored-words rows (each with Clear), and the excluded-apps list (icon, name, bundle ID, Remove; "Add App…").

**Accent color** is read via `@AppStorage` in `ClockWidget` (day number), `ArtworkPlaceholder` (glow + icon), `PomodoroWidget`, `MoonWidget`, `HabitsWidget` (incomplete rows and progress), `CountdownWidget` (leading number and status icon), and `SettingsView`. The `Color(hex:)` / `hexString` helpers live in `BangBarSettings.swift`.

---

## Auto-Update

### Goal

Allow the user to check for updates and install them without leaving the app, without Developer ID, and without any third-party framework.

### Distribution

- Releases are published on GitHub Releases, tagged with semver (`v1.2.3`).
- Each release contains a single asset named `BangBar.zip` — a zip archive with `BangBar.app` at its root.
- The GitHub repo owner and name are stored as compile-time constants in `UpdateService.swift`.

### UpdateService

`final class UpdateService: ObservableObject`, lives in `UpdateService.swift`.

**State machine:**
```
idle → checking → upToDate
                → available(latestVersion: String, downloadURL: URL)
                → error(String)

available → downloading(progress: Double)
          → error(String)

downloading → installing
            → error(String)
```

**Published property:** `@Published var state: UpdateState`

**Methods:**
- `func checkForUpdates() async` — hits GitHub API, compares versions, transitions to `upToDate` or `available`.
- `func downloadAndInstall() async` — downloads the zip, unzips, writes the updater script, launches it, terminates the app.

### Version Check

- GET `https://api.github.com/repos/<owner>/<repo>/releases/latest` using `URLSession.shared`.
- Parse `tag_name` (strip leading `v`) and compare against `Bundle.main.infoDictionary["CFBundleShortVersionString"]` using semver component comparison (`Int` comparison per dot-segment, not string lexicographic).
- Store `browser_download_url` of the asset named `BangBar.zip` for later download.
- No GitHub auth token — public repo API only.

### Download

- `URLSession.shared.downloadTask(with:delegate:)` with a delegate that reports `fractionCompleted` to update `state` to `.downloading(progress)` on the main queue.
- Save the downloaded zip to `FileManager.default.temporaryDirectory`.

### Install

1. Unzip via `Process`: `unzip -o <zip_path> -d <temp_dir>/BangBar_update/`
2. Determine install destination: `Bundle.main.bundleURL` (replaces the running copy in-place).
3. Write a shell script to `/tmp/bangbar_updater.sh`:
   ```bash
   #!/bin/bash
   sleep 1.5
   cp -R "<temp_dir>/BangBar_update/BangBar.app" "<install_destination>"
   open "<install_destination>"
   rm -rf "<temp_dir>/BangBar_update" /tmp/bangbar_updater.sh
   ```
4. `chmod +x /tmp/bangbar_updater.sh`
5. Launch the script via `Process` with `launchPath = "/bin/bash"`, `arguments = ["/tmp/bangbar_updater.sh"]`, no pipe — fully detached.
6. Call `NSApp.terminate(nil)`.

The app quits; the script runs in the background, waits 1.5 s for the process to exit, copies the new app over itself, and reopens it.

### Error Handling

- Network failure or non-200 response → `.error("Could not reach update server")`
- Zip not found in release assets → `.error("Update package not found")`
- Unzip failure (non-zero exit) → `.error("Failed to unpack update")`
- All errors are displayed as status text in the ABOUT tab; no alerts.

### Constraints

- No Sparkle, no third-party dependencies.
- No sandbox, no hardened runtime — direct `cp -R` works without privilege escalation.
- No background polling — update check is user-initiated only (button in ABOUT tab).
- No delta updates — always downloads the full zip.

---

## Layout Plan (after new widgets)

```
[NowPlayingWidget] | Divider | [ClockWidget] | Divider | [RemindersWidget] | Divider | [HabitsWidget] | Divider | [NotionWidget] | Divider | [MoonWidget] | [PomodoroWidget] | [CountdownWidget] | Divider | [MirrorWidget]
```

Panel width may need to increase to accommodate all widgets.
Each widget separated by `Divider` at 35pt height.

`RemindersWidget` and `CountdownWidget` can be added as optional widgets once the settings panel can enable/disable optional surfaces.

---

## Widget Pages (Swipe Between Surfaces) — Implemented

**Status:** ✅ Implemented.

**Goal:** Let the user swipe left/right on the expanded panel to switch between two pages ("surfaces") of widgets, so more widgets can be enabled overall without one page becoming too wide/crowded.

**Concept:**
- Every widget is assigned to Page 1 or Page 2. All widgets default to Page 1 (the primary/home surface) unless reassigned, so the feature is additive and does not change the default layout.
- Two-finger trackpad swipe over the expanded panel content (not the compact panel) moves between pages, using the same trackpad scroll-wheel interception mechanism as Clipboard History's vertical swipe (`HoverHostingView.handlePanelScrollWheel`), branching on horizontal vs. vertical dominant-axis deltas in the same function.
- Paging is only active when Page 2 has at least one fitted widget; with an empty Page 2 the panel behaves exactly as before this feature, with no indicator and no swipe response.
- Settings → Widgets → General gains a per-widget Page 1 / Page 2 picker next to each widget's enable toggle (`WidgetSettingsRow`).

**Panel width across pages:**
- Each page has its own independent width, computed the same way the single page always was: `PanelLayout.fittedWidgets(forPage:on:)` / `expandedWidth(forPage:on:)`, capped only by the shared `maximumExpandedWidth(on:)` — Page 2 is not constrained by Page 1's width.
- The `NSPanel` frame animates its width live during the swipe, pinned to the top edge and horizontally re-centered on screen, via the existing `animateFrame` interpolation helper in `HoverPanel` (the same mechanism already used for compact↔expanded transitions) — driven by `advancePage(by:)`.
- `PanelContentView` renders each page's widget row (`pageLayer(page:hideExpandedArtwork:)`) offset by that specific page's own width in the correct direction — never by a shared/live container width — so a narrower off-screen page can never bleed into view under a wider active page (or vice versa) while the frame is mid-resize.
- Settings applies the same per-page width-budget guard independently to each page (`canEnableWidget`, `canAssign(_:toPage:)`, `pageEnabledWidgets(_:excluding:)` in `SettingsView`), reusing the exact validation pattern the app already used for the single-page case.

**Page indicator:**
- Two small dots, shown only when Page 2 has fitted widgets, hidden in compact mode and while Clipboard History is open.
- Vertically centered in the bottom edge padding (`expandedVisibleEdgePadding / 2` above the panel's bottom), so widgets filled to their full height, such as Reminders with its `+N more` line, keep clear of the dots.
- Positioned with SwiftUI `.position(x: geo.size.width / 2, y: ...)` — true absolute placement in the panel's coordinate space, not a `.frame(width:alignment:)`-based layout — wrapped in `.transaction { $0.animation = nil; $0.disablesAnimations = true }` so it never participates in the page-swipe animation and always renders at the same screen point regardless of which page (or width) is active.

**Gesture safety:**
- Reuses `containsSwipeExclusion`/`PanelSwipeExclusionView` unchanged, so `HabitsWidget` stays excluded from page-swipe the same way it's excluded from Clipboard History's vertical swipe.
- Horizontal page-swipe is gated off while Clipboard History is open, in compact mode, or while a frame animation is already in flight.
- Does not conflict with `NowPlayingWidget`'s scrub bar or any click-drag gesture, since trackpad-swipe interception and `DragGesture` are different input channels.

**Settings:**
- `BangBarSettings.Key.widgetPages` stores a JSON `[widgetRawValue: pageIndex]` dictionary (missing entry = Page 1), separate from the existing `widgetOrder` key/format.
- `BangBarSettings.Key.pageSwipeInverted` (Settings → Widgets → General → "Invert page swipe direction") swaps which two-finger swipe direction advances to the next page, mirroring the existing Clipboard swipe-inversion toggle.

---

## Refactoring Backlog

Found by the whole-project `/simplify` review (October 2026). Safe, locally verifiable fixes were applied in commits `a4227c8`, `6f1b244`, `79aabd4`. Everything below was deliberately postponed because it touches panel lifecycle or UI behavior that can only be verified by running the app, or because the fix would change behavior. Take items one at a time; each lists the problem, the intended fix, and how to verify it.

Priority: **P1** — real cost or fragility users can hit; **P2** — duplication that slows every change in the area; **P3** — cleanup.

### Panel lifecycle (needs manual regression pass from "Hover Stability")

1. **P1 — Timing hacks instead of a target frame.** `AppDelegate.compactExpansionGraceUntil` (0.85 s), `HoverPanel.slideOut`'s `openedAt > 0.5 s` guard, the `!isAnimatingFrame` early return, and `TooltipManager.suppressShowing(for:)` (0.7 s / 0.5 s) all paper over one cause: `evaluateHover` tests the mouse against `panel.frame` while it is still animating from compact size.
   - Fix: store the destination frame in `animateFrame` / `slideIn` and expose it as `HoverPanel.restingFrame`; hover tests use it. Remove the grace timestamps; end tooltip suppression in the frame-animation completion.
   - Verify: the manual regression list under "Hover Stability", plus compact → expanded with the mouse resting on the boundary.
2. **P1 — Compact content decided in ~8 places.** "clipboard group collecting / Pomodoro running / music playing" and the choice of `PanelState.CompactContent` are re-derived in three Combine sinks, `slideOut`, `recoverAfterSystemTransition` and `exitCompactMode`; `compactWidth` special-cases the clipboard group (`+110`).
   - Fix: one `desiredCompactContent: CompactContent?` from a single `Publishers.CombineLatest3(...).map(...).removeDuplicates()` sink, used everywhere; move the extra width onto `CompactContent` (e.g. `extraWidth`).
   - Verify: start/stop music, Pomodoro and image collection in every combination while hidden, compact and expanded.
3. **P2 — Page layout computed three times.** Which widgets sit on which page (and whether page 2 exists) is computed separately in `PanelContentView.activeWidgets(forPage:)` (`NSScreen.main`), `HoverPanel` (`self.screen`, swipe eligibility, `advancePage`) and `SettingsView.canEnableWidget` — on a second display or right after a settings change they can disagree.
   - Fix: `HoverPanel` computes `pages: [[BangBarWidget]]` for its own screen on `UserDefaults.didChangeNotification` and publishes it on `PanelState`; the view renders `state.pages`, swipes use `state.pages.count`.
   - Verify: two displays with different widths, toggle widgets with the panel open, swipe pages.
4. **P2 — Widget-specific work in the root view.** `PanelContentView` calls `mirror.stop()` in 4 handlers (already done by `MirrorWidget`), `reminders.stop()` (already done by `RemindersWidget`), `dayPlans.reload()` on every open (bypasses `syncFromStorageIfChanged`), starts/refreshes calendar events from the clock tick, and hard-codes tick rates per widget (`.clock` → 1 s, `.moon` / `.countdown` → 60 s).
   - Fix: delete the root-level calls; `ClockWidget` refreshes events from its own `onChange(of: date)`; add `BangBarWidget.tickInterval` and use the minimum over visible widgets.
5. **P2 — Scroll workaround copy-pasted.** `HabitsWidget` and `DayPlansWidget` both enable their `ScrollView` after a 500 ms sleep and reset its identity after 120 ms; `PanelSwipeExclusionView` / `ScrollElasticityDisabler` (panel infrastructure) live in `HabitsWidget.swift` next to a second mechanism, `HoverHostingView.isInsideVerticalScrollView`.
   - Fix: one `PanelScrollList` view/modifier; drive enabling from a `PanelState` "settled" flag set when slide-in finishes; move exclusion types next to `HoverHostingView`.
6. **P3 — `PanelTopBar` uses `NSScreen.main`** instead of the panel's own screen. Pass the panel screen in (use `PanelLayout.notchRect(on:)`).

### Efficiency (main thread is shared with the keyboard event tap)

7. ~~P1 — Now Playing polling.~~ Done: event-driven refresh, cheap state script, details only on track change.
8. ~~P1 — Root panel view re-renders on every service tick.~~ Done: the root holds the services as plain `let`, clipboard controls in `PanelTopBar` observe `ClipboardHistoryService` themselves (only while the history is shown), visualizer levels live in `LiveAudioLevels` observed only by the compact bars, the panel clock is held in `@State` and read through `PanelClockReader` only by Clock, Moon and Countdown (Clock refreshes calendar events from its own date change), and both pages are computed from one settings decode per body. Remaining: services are still `ObservableObject`, so a widget re-renders on any published change of its service; moving to `@Observable` would make tracking per property.
9. ~~P1 — Clipboard copies do heavy work on the main thread.~~ Done: image hashing off main, debounced background index writes. Each copy appends to a journal instead of rewriting `index.json`.
10. **P2 — Synchronous startup and open-path work.** Clipboard history load checks up to 200 image files and rewrites both indexes even when nothing was pruned; `DayPlanService.shared` reads iCloud Drive synchronously (blocks if the file is evicted); `CalendarEventService.start()` runs EventKit queries on the main thread 1–2× per panel open; the health monitor writes a checkpoint file on every hover-open; services for disabled widgets are created anyway.
    - Fix: save only if load pruned something; load in the background; call only `refreshIfNeeded` and fetch EventKit off the main thread; throttle checkpoints or write them in the background; create services lazily per enabled widget.
11. **P3 — `AppDelegate.evaluateHover` on every system-wide mouse move** queries screens and defaults and, in compact mode, builds a `NotchPanelShape` path; inside the panel it runs twice per move. Return early when the pointer is well below the top edge and the panel is hidden.
12. **P3 — Keyboard switcher leftovers.** Memoize `KeyboardLayouts` character maps per layout ID (selection conversion builds ~512 `UCKeyTranslate` calls per layout each time); a small LRU of `NSSpellChecker` results keyed by (word, language).

### Duplication

13. **P2 — Finish widget-visibility centralization.** Keys and defaults now live on `BangBarWidget`, but `PanelContentView` and `SettingsView` still declare 14 `@AppStorage` flags each plus a `switch` (`isWidgetVisible`, `toggleBinding(for:)`) to stay reactive. Replace with one observable store publishing `[BangBarWidget: Bool]` (or bindings built from `visibilityKey`).
14. **P2 — Small modal windows.** `AddReminderWindowController` and `CountdownEditorWindowController` build the same dark window; "show or bring to front" is repeated in `RemindersWidget`, `CountdownWidget`, `DayPlansWindow`, `TranslatorWidget` and `ClipboardImagePreviewWindow`; the success overlay, `TITLE` label + focused field and close-after-0.75 s are duplicated in both editors. Fix: one `DarkModalWindowController<Content>` with `present()`, plus shared editor pieces.
15. **P2 — Settings rows and controls.** The "title + description + trailing control" row is rebuilt by hand ~15 times (spacing already drifts: 5 vs 7, fixed height vs padding); the bordered background is repeated ~9 times; GitHub-username and City fields are identical; the Reminders and Calendar-alert menu labels drifted (height 28 vs 30, chevron colors); `MoonLocationSettingsCard` uses a system `Toggle` that looks different from every other switch. Fix: `SettingsRow<Trailing>`, `settingsBorderedBackground()`, `SettingsTextField`, `SettingsMenuLabel`; rebuild `SettingsToggleRow`, `clipboardPickerRow` and `PermissionRow` on them.
16. **P2 — Translator logic twice.** `TranslatorWidget` and its window both implement `switchLanguages`, `requestTranslation`, `performTranslation`, language setup and copy-to-pasteboard. Fold into the existing `TranslatorWindowModel` (rename `TranslatorModel`) used by both.
17. **P2 — EventKit authorization twice.** `CalendarEventService` and `ReminderService` declare the same `AuthorizationState` and status mapping; `SettingsView` requests calendar access inline in two more places. Share one `EventKitAuthorizationState(EKAuthorizationStatus)` and route Settings through the service.
18. **P3 — Clipboard item views.** `ClipboardTextRow` and `ClipboardHistoryCard` duplicate `copyWithFeedback()`, `elapsedTime(at:)` and the Copy/Pin/Delete context menu. Extract `ClipboardItem.elapsedLabel(at:)`, `ClipboardItemContextMenu` and a small copy-feedback state.
19. **P3 — Application Support folder resolved four ways** (`ClipboardHistoryService` and `AppHealthMonitor` fall back to temp, `DayPlanService` to `~/Library/Application Support`, `CompanionService` returns nil). One `BangBarPaths.applicationSupport(_:)`; decide the fallback once (behavior change for some services).
20. **P3 — Clipboard ignore-shortcut monitors.** Three global monitors plus one local, and two handlers repeating the same guard and grace-period tail. One `[.keyDown, .keyUp]` monitor and a single `handleShortcut(_:)` → `setShortcutPressed(_:)`.
21. **P3 — Accent color lookup** (`@AppStorage(accentColorHex)` + `Color(hex:)`) is repeated in ~28 views; one environment value or property wrapper.
22. **P3 — Day Plans external-storage monitoring.** Each client keeps its own `isMonitoringExternalChanges` flag around `beginExternalStorageMonitoring()` / `end…`; a missed `end` leaks an 8 s timer. Return an `AnyCancellable` whose cancellation ends monitoring.

### Simplification

23. **P3 — `SettingsView` `@State widgetPages` mirrors `widgetPagesRaw`** with a load/persist/`onChange` cycle. Make it a computed property and write through `pageBinding` (keep `widgetOrder` as `@State` — drag reordering animates it).
24. **P3 — Settings tab wrapper.** Each `mainContent` case repeats `singleColumnContent(title:) { … .frame(width: 884) }` with titles duplicating `SettingsTab.title`, plus ~15 copies of `VStack { SettingsSectionLabel; card }`. Use `selectedSettingsTab.title` and a `labeledSection(_:content:)` helper.
25. **P3 — Calendar alert blur applied twice.** The service re-applies blur on settings changes and in `present()`, and the SwiftUI view does the same through `CalendarAlertWindowBlurUpdater` with a duplicated clamp. Keep one mechanism (check the live preview in Settings still updates).

### Behavior changes to decide on

26. ~~Skip concealed / transient pasteboard items in Clipboard History.~~ Done: see "Capture and persistence".
27. ~~`NSAppleScript` → `/usr/bin/osascript`.~~ Done: `AppleScriptRunner`.

### Second pass (October 17, 2026)

Found by a second whole-project `/simplify` review; safe fixes were applied in the same change. Deferred:

28. **P2 — `UserDefaults.didChangeNotification` fan-out.** Every defaults write (habit toggle, countdown save, learned word) reaches every observer: `KeyboardSwitcherService` re-parses up to 500 learned words, `HoverPanel` re-applies its frame, Pomodoro and Calendar alerts diff their own snapshots, and `KeyboardAutoSwitcher.save` avoids writes to limit the damage. Fix: one `BangBarSettings.changes(_ read: () -> T) -> AnyPublisher<T, Never>` (map → `removeDuplicates` → `dropFirst`) so each service subscribes only to the values it reads. Verify: change each setting and confirm its consumer still reacts.
29. **P3 — Ignored words stored twice.** `keyboardSwitcherExceptions` and `keyboardSwitcherUndoCounts` encode one fact ("ignored after 5 undos") kept in sync by hand in `rememberUndo`, `learnManualConversion` and Settings → Clear. Keep only the counts, derive "ignored" from the threshold, migrate old exceptions once as count = threshold; a small pure struct makes it testable in `test_keyboard_switcher.sh`.
30. **P2 — Selection conversion through the pasteboard.** `SelectedTextConverter` relies on a 400 ms sleep before restoring the pasteboard and on ⌘C/⌘V. Where `kAXSelectedTextAttribute` is readable and settable, replace the selection through Accessibility and keep the pasteboard path as a fallback. Verify in native text views, Safari, VS Code and an Electron app.
31. **P3 — Layout switch notice timing.** `KeyboardSwitchNoticeController` uses three cancellation mechanisms (`generation`, `hideWorkItem`, `orderOutWorkItem`) and a timer that repeats `hideAnimationDuration`. One `Task` per show (caret lookup → present → sleep → hide), ordered out in the `withAnimation` completion. Needs a visual check.
32. ~~P3 — Now Playing optimistic toggles.~~ Done: `commandGeneration`.
33. **P2 — Calendar alerts query EventKit on main every 15 s.** Cache the next 1–2 h of candidate events, re-query on `.EKEventStoreChanged`, wake, settings change or window expiry; or schedule a one-shot timer at the next trigger date.
34. **P3 — Keyboard switcher leftovers.** `FocusedTextElement.caret()` could fetch range, position and size in one `AXUIElementCopyMultipleAttributeValues` call; letter patterns (~5 ms) could load off main at launch; the three retype paths in `KeyboardSwitcherService` (manual, auto, undo) could share one helper.
35. ~~P3 — Automation probe.~~ Done: sleeps only after launching the player; the script runs off main.
36. **P3 — `HoverPanel.advancePage`** builds its target frame by hand instead of using `expandedFrame(on:page:)`; take it together with item 1.

## Competitive Roadmap (December 2026)

From a comparison with NotchNook, Alcove, Boring Notch, DynamicLake, Atoll, MewNotch, NotchDrop, Notchy and MacNotch in December 2026. Most comparison sources were written by competing app vendors, so treat their feature claims as indicative. Ordered by priority; the File Shelf (above) is first and in progress.

### Dynamic Island on the OLED MacBook Pro

**Status:** ⬜ Waiting for hardware to measure on.

- The 14- and 16-inch MacBook Pro with the PROLED XDR display (announced October 28, 2026, on sale November 6, macOS 27) replaces the notch with Apple's own Dynamic Island, "the new home for Spotlight, Live Activities, and Siri AI". It shows music, calls and AirDrop requests and reacts to touch.
- Apple has not published the cutout's shape, size or position, how the menu bar wraps it, what `NSScreen.safeAreaInsets` / `auxiliaryTopLeftArea` / `auxiliaryTopRightArea` report there, or an API for third-party content in the island. As of early December 2026 no competitor had announced support.
- Risks today: `PanelLayout.notchRect(on:)` reads the auxiliary areas. If they are nil there, BangBar treats the display as notch-less and opens its panel over the system island; the compact Now Playing strip would duplicate the music the island already shows; `NotchPanelShape`'s ears assume a notch flush with the top edge.
- Plan once a machine is available to measure:
  1. A **pill mode**: the compact strip and the panel grow out of a capsule around the island instead of the eared notch shape. The same mode serves displays without a notch (Alcove does this).
  2. **Yield to the system island**: hide BangBar's compact strip while the system island shows an activity; a setting with Auto / Always / Never.
  3. **Touch**: open the panel with a tap on the island area, not only by hovering.
- First step: a small diagnostic that logs the screen's frame, safe-area insets and auxiliary areas, to be run on the new MacBook Pro.

### Weather

- Replaces the "WeatherWidget" idea in the Potential Widget Backlog with a concrete source: Open-Meteo, public and keyless (WeatherKit needs a paid developer account).
- Location from the Moon widget's location setting (Core Location or the typed city).

### Liquid Glass style

- Part of "Panel Themes" below (the Liquid Glass material).

### Shortcuts (App Intents)

- App Intents for the Shortcuts app and Spotlight: add a Day Plan, start or stop the Focus Timer, add files to the shelf, show the panel, copy a clipboard item. NotchNook, Notchy and MacNotch offer Shortcuts actions.

### Multiple displays

**Status:** ✅ Implemented (December 2026). Boring Notch 2.8 added "follow the active display".

**Setting:** Settings › General › Interaction › **Display** (`panelDisplay`), a segmented picker with a line under it explaining the choice. It only matters with more than one display.
- **Pointer** (default, the behavior before the setting): hovering the top of any display opens the panel there (the notch on the built-in display, a menu-bar-high strip as wide as the panel elsewhere). The compact strip stays on the display where the panel was last open; notices appear on the display with the pointer.
- **Active window**: hovering works the same; the compact strip and notices follow the display with the frontmost app's front window. When another app becomes active, the strip moves after 0.15 s (its windows come forward a moment after the notification). A window dragged to another display without switching apps is noticed the next time the strip appears or an app is activated.
- **Built-in**: the panel, the compact strip and notices stay on the built-in display; hovering or dragging files to the top of another display does nothing. With the lid closed there is no built-in display, and the primary display stands in.

**Choosing the display:** `PanelDisplayChoice.index(for:in:)` works on plain display frames (the pointer's display; the display holding the largest part of the active window, else the pointer's; the built-in display; the primary one as the fallback), so it is tested with simulated displays (`scripts/test_panel_display.sh`). `NSScreen.forPanel()` feeds it the real screens. The built-in display is found with `CGDisplayIsBuiltin`; the frontmost window's frame comes from `CGWindowListCopyWindowInfo` (bounds need no Screen Recording permission, only titles would), read only with Active window and only when something is about to appear, never on mouse moves.

**Used by:** the compact strip, notch notices, the calendar alert, the terminal shortcut (an open panel switches to the terminal where it is), the menu's Show Panel, and restoring a hidden panel after sleep or a display change (a panel on screen is restored on its own display). Hover activation always uses the display under the pointer, gated by the Built-in setting. Changing the setting moves a visible compact strip at once, or once its animation or a notice beside it ends; a strip changing displays, or opened by hovering another display, grows out of the new display's notch instead of sliding across.

**Testing without a second display:** the unit test above; a virtual display from BetterDisplay or Sidecar with an iPad exercises the real path.

### AI agent status in the notch

**Status:** ✅ Implemented (December 2026).

**What:** what Claude Code and Codex sessions are doing, at the notch: working, waiting for you (a permission or an answer), finished.

**Switch:** Settings › Widgets › AI Usage › **Agent status** (`agentStatusEnabled`, **off by default**). Many people already watch their agents in another app (the user does, through claude-robot); two indicators of the same thing would be noise.

**Claude Code: BangBar's own hooks.**
- Turning the switch on writes a hook script, `~/Library/Application Support/BangBar/AgentStatus/bangbar-agent-hook`, and adds one entry per event to `~/.claude/settings.json`: `UserPromptSubmit` (prompt), `PostToolUse` (post-tool), `Notification` (notify), `PermissionRequest` (permission), `Stop` (stop), `StopFailure` (stop-failure), `SessionEnd` (session-end). Other tools' hooks are never touched: Claude Code runs every hook for an event, so BangBar's entries sit next to them. Its entries are recognized by the script's name; turning the switch off removes exactly those. The first write keeps a copy of the file as `settings.json.bangbar-backup`. The file is written only when BangBar's entries are missing or stale, as sorted, pretty-printed JSON. With the switch off, every launch removes entries a previous run left behind. Claude Code reads hooks when a session starts, so sessions already running are not seen until restarted.
- The script does nothing but drop one small JSON file per event into `AgentStatus/inbox/`, next to itself: the event name, the terminal app (`__CFBundleIdentifier`), BangBar's own terminal tab (`BANGBAR_TERMINAL_TAB`, set in BangBar's shells), and `session_id`, `cwd` and `message` taken from the first 4 KB of the hook's JSON. A tool's output is never copied; the rest of stdin is drained. It never blocks Claude: no network, no waiting, always exit 0. Without the inbox folder (the switch is off) it records nothing; turning the switch off removes the folder, which also silences hooks that could not be removed.
- BangBar watches the inbox with FSEvents (no polling) and reads and deletes each file in order, on a background queue; the event time is the file's creation date.

**Codex: its session logs, read only.** Codex has a single `notify` slot and Codex Computer Use holds it, so BangBar does not touch Codex's config. It watches `~/.codex/sessions` with FSEvents and reads, on a background queue, only the lines appended since it started (a log first seen is read from its last 64 KB, and only its latest event counts, with no notice): `session_meta` gives the project folder, `event_msg` `task_started` (and `item_completed`, which also moves a session past an approval) means working, `task_complete` finished, any event whose type mentions approval means waiting. Logs older than the launch are ignored.

**Sessions:** `AgentStatusService` (owned by `HoverPanel`) keeps one entry per session: agent, project (the last component of `cwd`), state, when the state began, the terminal it runs in. Claude: prompt and post-tool → working; permission → waiting; notify → waiting when the message asks for a permission, otherwise it leaves a finished session finished; stop and stop-failure → finished; session-end → gone. Finished sessions drop out after 15 minutes, a working one with no event for 30 minutes too, a waiting one with no event for 4 hours (killed with its terminal window, it never reports its end). A permission request and its Notification are one wait: one notice.

**Notices:** through `NotchNoticeCenter` like the other live activities, with the project as the title:
- waiting → `hand.raised.fill` · "Needs you";
- finished → `checkmark.circle.fill` · "Done", only when the run took at least 20 seconds (a quick answer is no news);
- no notice while the session's terminal app is frontmost (BangBar's own terminal: while it is open in the panel).

**Widget:** with the switch on, the AI Usage widget gets a second column, **Agents** (150 pt; `BangBarWidget.layoutWidth` reads the setting, so the panel widens): up to four sessions, the most urgent first (waiting, working, finished), each a row with the agent, the project and the state; "+N more" beyond four; "No agents running" when empty. Clicking a row brings its terminal to the front: BangBar's own terminal opens the panel on that tab; another app is activated by its bundle identifier. Codex sessions carry no terminal, so their rows do nothing.

**Not included:** approving a permission from the notch, Codex approvals beyond what its log shows, other agents.

### Distribution through Homebrew

- A Homebrew cask, as Boring Notch has. Without a Developer ID the app stays unsigned for Gatekeeper, so the cask must document the first-launch step. Builds on the "Auto-Update" section.

### Lyrics

- Moved to the end of the roadmap by the user (December 13, 2026).
- Synced lyrics for the playing track (NotchNook Pro, Atoll and Notchy have them).
- Source: LRCLIB (`lrclib.net`), a public API without a key. Sends track title, artist, album and duration; add a row to the Privacy table.
- Shown as the current line in the Now Playing widget, and optionally in the compact strip.

### Not feasible under the current constraints

- **Brightness and keyboard-backlight HUD**: setting the built-in display's brightness needs private frameworks (DisplayServices / CoreDisplay).
- **Mirroring notifications** (Messages and others): no public API reads other apps' notifications.
- **Lock-screen widgets and a Face Unlock animation**: drawing over the lock screen needs private window levels.

## Panel Themes

**Status:** ✅ Phase 1 implemented (December 2026): steps 1 and 2 below. Phase 2 (the Island shape) and the other directions are still open.

**The constraint behind every theme:** the hardware notch is always black. A panel around it in any other color or material makes the notch read as a hole in the panel. That is why NotchNook and Alcove default to black, and why glass themes elsewhere (NotchNook Pro, DynamicLake) keep the strip at the notch black and blend into the material below it. Black and graphite do the same: the top strip (`PanelState.topSafeInset`) stays black and the material starts under it with a scrim fade. Liquid Glass takes the other way out (December 13, 2026): no strip at all, and a thin light line around the notch (`NotchFrame`) so the housing reads as framed rather than as a hole (`PanelMaterial.hasNotchStrip`).

**Today:** one look, pure sRGB black (`PanelContentView.panelBlack`, `Color.black` in `NotchNotice` and `PanelTopBar`) and one accent color read directly through `@AppStorage(accentColorHex)` in 23 files.

**Foundation: `PanelTheme`.** One value type that every widget, notice and the top bar read through the SwiftUI environment instead of `@AppStorage` and hard-coded black: background material, top-strip treatment, accent (fixed or adaptive), edge, corner radii, type style, density. Settings store each value on its own; the selected preset is the one whose values match. The notch notices (`NotchNoticeCenter`) and the compact strip use the same theme so nothing at the notch looks different from the panel.

**Directions:**

1. **Background material.**
   - Black: today's look, stays the default.
   - Liquid Glass: `glassEffect` (available on the macOS 26.4 minimum), with the notch framed instead of hidden.
   - Graphite: a dark grey with a faint grain, softer than pure black.
   - Frosted: classic `NSVisualEffectView` blur, without Liquid Glass.
2. **Accent from the artwork.** An accent mode that follows the playing track: the dominant color of the artwork tints the playback bars, progress, page dots and indicators. The artwork is already downsampled on load, so finding its color is cheap. Falls back to the fixed accent when nothing plays or the color is too dark or grey to read. The most visible feature of Alcove and NotchNook.
3. **Edge and glow.**
   - A thin glowing outline in the accent color.
   - A soft drop shadow under the panel.
   - A breathing outline while music plays, on Core Animation like the existing status dot pulse, so it costs no per-frame CPU.
4. **Shape.**
   - Notch with ears: today's `NotchPanelShape`.
   - Island: a capsule detached from the top edge, like the Dynamic Island. The same mode serves the OLED MacBook Pro with Apple's island and Macs without a notch (see "Dynamic Island on the OLED MacBook Pro").
   - A corner radius setting.
5. **Presets**, each with a preview thumbnail in Settings › Appearance:
   - Midnight: black + red, today's look.
   - Ocean: glass + teal.
   - Neon: black + glow + violet.
   - Monochrome: no accent, shades of grey only.
   - Artwork: black + accent from the artwork.
6. **Details.**
   - Type: monospaced (today's labels) or rounded.
   - Density: compact or roomy.
   - Panel opacity in percent (NotchNook has it).

**Step 1 — foundation and accent from the artwork (✅ implemented):**
- `PanelTheme` (for now just the accent color) goes into the SwiftUI environment as `\.panelTheme`. Every view hosted in the panel and the notch notices reads `theme.accent` instead of `@AppStorage(accentColorHex)`. Windows outside the panel (Settings, Tasks, the reminder and countdown editors) keep the fixed accent: the theme dresses the notch, not the app's windows. The terminal's cursor accent comes from the theme when it opens.
- `PanelThemeService` (owned by `HoverPanel`) publishes the theme: the fixed accent, or, when **Accent from artwork** is on (Settings › Appearance, `accentFollowsArtwork`, default off), the artwork color of the current track. It watches the two settings through KVO and the Now Playing artwork; a new color is published only when it changes, and the panel animates between colors.
- `ArtworkPalette` finds the artwork color off the main thread: the artwork drawn at 32×32, pixels too grey or too dark to be an accent skipped, hues binned and weighted by saturation × brightness, the strongest bin averaged. The result is lifted to at least 0.45 saturation and 0.75 brightness so it reads on black. Artwork without such a color (black and white, near-grey) keeps the fixed accent, as does no track or no artwork. A paused track keeps its color.

**Step 2 — materials, glowing outline, presets (✅ implemented):**
- `PanelTheme` gains `material` (`PanelMaterial`: black, Liquid Glass, graphite) and `glowingOutline`. Settings › Appearance stores them as `panelMaterial` (default black) and `panelGlowingOutline` (default off); `PanelThemeService` publishes them with the accent.
- **Materials**, drawn under the panel's content inside `NotchPanelShape`, also while it collapses; the compact strip draws plain black, which also spares it Liquid Glass's backdrop:
  - Black: today's pure black.
  - Liquid Glass: SwiftUI `glassEffect(.regular)` drawn in `NotchPanelShape` itself, over a black fill at 0.45 in the same shape. Tried on a transparent `NSPanel` over the desktop: plain glass is too light for widgets made for a dark surface, a black glass tint (`.tint`) lightens instead of darkening, and the classic HUD blur is light grey. Black under the glass keeps it dark without dimming the system's own edge highlights, which a black layer over it did; glass drawn as a rectangle and clipped to the shape lost those highlights altogether. On top, `GlassRim`: a 1 pt white hairline along the sides and bottom, 35 % at the top to 18 % at the bottom, so the rim reads like the Dock's.
  - Graphite: a dark grey (`#161618`).
  - On black and graphite the notch strip (`PanelState.topSafeInset`) stays black and blends into the material over 40 pt below it along a scrim curve (a linear fade reads as a hard band at both ends). Liquid Glass has no strip: tried that day were a 14 pt linear fade, a 40 pt scrim, a strip cut to the notch's height with a 24 pt fade, one long fade from the top edge (the notch's outline showed through) and a hard black strip; all read as a dark band over glass. Instead `NotchFrame` traces the notch 1 pt outside it, white at 0.32: concave 6 pt flares at the top, straight sides, 10 pt bottom corners (macOS does not report the housing's radii; matched by eye). It is drawn outside the panel's scale effect, in the notch's real size (`PanelState.notchSize`, set with the top inset by `HoverPanel.applyScreenMetrics`), and fades in once the panel is open; inside the scaled panel it grew with the spring and ended up behind the notch.
  - The compact strip draws plain black whatever the material (it lies within the notch strip, and it spares the strip Liquid Glass's backdrop); the notch notices are black too.
  - Tried and rejected on December 13, 2026: glass for the compact strip (the wallpaper's top band blurred once, so it would not re-blur on every frame of the playback bars) and live glass for the notices beside the notch, both with the notch framed. It looked wrong next to the notch; both stay black on every material.
- **Glowing outline**: the panel's sides and bottom (`NotchPanelShape` without its top edge) stroked in the accent, with wider, fainter strokes stacked under it for the glow (not a blur, which would redraw on every frame of the panel's spring), all inside the panel's clip; it fades in over 14 pt from under the notch strip (from the top on glass), so no line runs along the top of the screen. Expanded panel only.
- **Scroll fades**: the Day Plans and Habits lists fade their rows out with a mask instead of painting black over them, so the fade works on any material.
- **Presets** in Settings › Appearance › Theme, each a thumbnail (a small notch panel in its material, accent and outline) that sets all four values at once: Midnight (black, red, no outline; today's look), Ocean (Liquid Glass, teal `#2EC4B6`), Neon (black, violet `#B14EFF`, outline), Monochrome (graphite, light grey `#D1D1D6`), Artwork (black, outline, accent from the artwork; it keeps the user's own accent as the fallback for when nothing plays, so it sets three values, not four). The thumbnail of the preset matching the current values is selected; after changing a single value none is, and the four controls below show the custom choice: Material (segmented), Glowing outline, Accent color, Accent from artwork.

**Phase 1 (proposed):** `PanelTheme` in the environment; materials Black / Liquid Glass / Graphite; the artwork accent mode; the glowing outline; four or five presets with thumbnails in Settings › Appearance. No private API, no third-party code.

**Phase 2:** the Island shape, together with Dynamic Island support once a machine with it is available to measure.

**Not included:** light themes. The widgets and the notch notices are designed for a dark surface; framing the notch, as glass does, would answer the notch problem but not that one.

## Potential Widget Backlog

These are not immediate commitments, but useful directions to consider after Focus Timer (`PomodoroWidget`), settings, and `RemindersWidget`.

### FocusWidget

- Shows current macOS Focus / Do Not Disturb state.
- Offers a compact toggle if the system API allows it.
- Should stay visually quiet; focus status is useful only if it does not become another distraction.

### WeatherWidget

- Shows current temperature and short condition text, e.g. `12° Rain`.
- Requires choosing a data source such as WeatherKit or another provider.
- Should avoid heavy decorative weather art; this panel needs concise glanceable data.

### BatteryWidget

- Shows MacBook battery level and charging state.
- Could later include connected accessory battery levels if available.
- Best display is likely a percentage plus tiny charging/status icon.

### QuickLauncherWidget

- Provides 2-4 icon buttons for frequent actions or apps.
- Candidate actions: open Calendar, Reminders, Music, app settings.
- Should use SF Symbols / familiar icons and avoid text-heavy buttons.

### NetworkWidget

- Shows Wi-Fi / VPN / online status.
- Useful when switching between networks or debugging connectivity.
- Should avoid noisy live throughput unless there is a clear need.

### SystemLoadWidget — Implemented

- Shows live CPU and memory usage, battery/charging state or free disk space, thermal health, and the active local IPv4 address.
- CPU and RAM use compact 24-sample sparkline cards; new samples arrive every two seconds.
- The health dot uses a restrained breathing halo, and graph endpoints use the same subtle pulse.
- System accents follow the user-selected accent color; warning states switch to orange.
- Clicking the IPv4 address copies it to the clipboard.
- Refreshes while visible on a two-second interval and stops polling when removed from the view hierarchy.
- Remains optional and disabled by default for existing users.

### NextAlarmWidget

- Shows the next alarm or timer if a reliable macOS data source is available.
- Feasibility needs investigation; this should not be built until the API path is clear.
