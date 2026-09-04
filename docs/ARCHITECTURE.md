# How Sleeve is built

Notes for whoever edits the code: what the app is made of and which platform quirks it
tripped over along the way. The user-facing half is in the [README](../README.md).

## Files

| File | Role |
|---|---|
| `main.swift` | entry point, brings up `NSApplication` |
| `AppDelegate.swift` | launch, menu bar icon, global shortcut |
| `NotchGeometry.swift` | the notch rectangle and the menu bar height |
| `PanelController.swift` | showing and hiding the `NSPanel`, picking the folder |
| `ContentView.swift` | the SwiftUI interface and the panel outline (`PanelShape`) |
| `AppState.swift` | tab, search, settings, panel geometry |
| `Hotkey.swift` | the global ⌥Space through Carbon |
| `ClipboardManager.swift` | polling `NSPasteboard`, the text history |
| `ScreenshotFolderWatcher.swift` | watching the screenshot folder, telling ours from the rest |
| `ScreenshotStore.swift` | screenshots: PNGs on disk, thumbnails, deduplication |
| `SnippetStore.swift` | notes and badge colours |
| `Storage.swift` | reading and writing JSON in Application Support |
| `SingleInstance.swift` | guarding against a second copy |

The panel size is a single constant, `PanelController.panelSize` (560×410). The height is
picked so that two rows of screenshots — their entire limit — fit without scrolling.

## The panel

The window is an `NSPanel` styled `.borderless, .nonactivatingPanel` at the `.statusBar`
level: it takes input without activating the app and without stealing focus from the
current one.

The top of the window reaches the screen edge and overlaps the menu bar, while the content
is pushed down by the height of the menu bar (`AppState.topInset`). The outline comes from
`PanelShape` — a rounded rectangle with the notch cut out of its top edge. One shape both
clips the background and draws the glowing stroke, which is why the line around the window
and around the notch is one continuous curve. The corner radii shrink along with `inset`:
otherwise the stroke and the fill stop being concentric and the material spills out at the
corners.

The window shadow is off: on the rounded corners it shows up as a dark rim right against
the stroke.

### Opening and closing

The panel opens on ⌥Space (a Carbon hotkey) or from the menu bar icon. There is no
hover-over-the-notch trigger: the pointer travels to the notch on its way to the menu bar,
and a panel that slid out on every such pass got in the way more than it helped.

`RegisterEventHotKey` returns an error when the shortcut is already taken by another app —
⌥Space is Raycast's default. `Hotkey.registerPreferred` then claims the ⌥Esc fallback; the
shortcut that was actually claimed goes into `AppState.hotkeyLabel` and into the menu bar
item. When both are taken, the menu bar says so: a keyboard that silently does nothing is
the one way to never find the panel at all.

There are exactly three ways it closes, and none of them tracks the pointer:

- **⌥Space** — the same shortcut works as a toggle (`toggle`);
- **Esc** — a local `keyDown` monitor; it receives the event because the panel is key;
- **losing focus** — two observers: `NSWindow.didResignKeyNotification` for this window
  specifically, and `NSApplication.didResignActiveNotification`. That covers a click
  outside the panel, a switch to another app, Mission Control and a move to another Space
  all at once: the system knows about them sooner and more reliably than any pointer
  tracking of our own.

`didResignKey` alone is not enough: a window resigns key when another window takes focus,
but not when a whole other app takes it. Spotlight opened over the panel is exactly that
case: the panel is still key within its own app, no notification arrives, and it sits in
Spotlight's way. That one is caught by the app resigning active.

Hence a requirement on the window: `becomesKeyOnlyIfNeeded = false`. A window that never
became key never sends `didResignKey` and would hang around forever.

Showing goes through `NSApp.activate(ignoringOtherApps:)` before `makeKeyAndOrderFront`.
Without activating, a window of an inactive app does not come forward over a full-screen
app, however high its level is set. The menu bar stays hidden meanwhile: the app's
activation policy is `.accessory`. On hiding, focus goes back to the previous app
(`NSApp.deactivate`), so the panel leaves no "dead" activation behind.

Copying text closes the panel when "Close after copying" is on. A screenshot — opened,
copied or dragged — closes it always, regardless of that setting: a screenshot is taken to
another app, and the panel on top of it is only in the way. The end of a drag is not
tracked separately: the app the file was dropped on takes focus, and the usual
`didResignKey` close follows.

### Spaces

`collectionBehavior` is `[.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]`. With
`.canJoinAllSpaces` the window exists on every Space at once, so it never has to be moved
between them, and `isOnActiveSpace` — unreliable for such a window — is never checked.
`.stationary` is deliberately left out: it does not help with Spaces, and it pins the
window in place in Mission Control.

The `orderOut` deferred from the fade-out carries a number (`hideToken`): without it, it
takes away a panel that was shown again during those 0.12 s.

### The system dialog

Picking the screenshot folder lives in `PanelController` rather than in the view because it
runs into the window itself: the panel sits at the `.statusBar` level while `NSOpenPanel`
sits at its own, far below, and cannot be raised (`runModal` sets the level itself). So the
panel is moved out of the way, not the dialog.

## The shortcut

⌥Space is claimed through Carbon (`RegisterEventHotKey`) rather than an `NSEvent` monitor:
the monitor would ask for the input-monitoring permission, while a Carbon hotkey is
intercepted by the system and never reaches other apps. To change it, edit the constants in
`Hotkey.swift`. When a shortcut is already taken, the app says so in the system log.

## Screenshots

They come from a folder, not from the clipboard: the path is a custom folder from the "…"
menu, otherwise the system one (`defaults read com.apple.screencapture location`),
otherwise the desktop. The path is re-read at launch and once a minute, so changing the
folder in System Settings is picked up on the fly.

In a shared folder — the desktop, Downloads and the like — other people's images are
filtered out: first by file name (the "Screenshot" prefix, localized, plus a custom one
from the `name` key in `com.apple.screencapture`), then by the Spotlight attribute
`kMDItemIsScreenCapture`. A dedicated screenshots folder is trusted whole. Waiting for the
Spotlight attribute is bounded by a budget for the whole scan rather than per file:
otherwise an archive of images unpacked there would hold the queue for minutes.

Files older than the launch are left alone, and the date comes from the file itself — that
is when the shot was taken, not when the app noticed it. From there the mark moves to the
date of the newest scanned file, rejected ones included: the folder delivers more events
than files, and without the mark each of them would go over the folder again. By the same
date, only the last `ScreenshotStore.limit` files are read — the rest would be dropped by
the limit right away, so there is no point in reading them from disk.

Images are never taken from the clipboard, so ⌃⇧⌘4 (a shot straight to the clipboard) never
reaches the panel — such a shot is not saved to disk anywhere.

## A single instance

Two copies writing to the same JSON files overwrite each other's history, so at startup
`SingleInstance.resolve()` — called before the stores are created — deals with other
processes by bundle id:

- **the same copy is already running** — the new process asks it to show the panel and
  quits;
- **a copy from somewhere else** (a fresh build while an installed one runs) — the one
  launched last wins and the older one is terminated. That way `⌘R` in Xcode always gives
  you the build you just made.

## Building

`build.sh` takes the exit code from `xcodebuild` and checks that the bundle holds an
executable: the `Sleeve.app` folder survives a failed build, and without that check an
empty bundle would travel to `/Applications`.

The project uses a synchronized group — new files in `Sources/Sleeve/` are picked up
automatically and `project.pbxproj` needs no editing. Images and other resources dropped in
the project root, however, are written into `project.pbxproj` by hand; delete such a file
from disk and the build stops with "Build input file cannot be found".

The app icon is signed together with the bundle, so after replacing `AppIcon.icns` an
incremental build may end up with a signature that disagrees with the resource ("a sealed
resource is missing or invalid"). Cured by a clean: `rm -rf .build/xcode`.

If `xcode-select -p` points at `CommandLineTools`, `build.sh` still uses Xcode through
`DEVELOPER_DIR`. To switch globally:
`sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`.

Signing is ad-hoc "Sign to Run Locally" plus the hardened runtime. To sign with your own
Apple ID: Xcode → target Sleeve → Signing & Capabilities → Automatic + your team.

## The icon

The source is `Tools/AppLogo.png`: a dark mark on a white sheet. Rebuild after replacing it:

```bash
swift Tools/makeicon.swift Tools/AppLogo.png Resources/AppIcon.icns Resources
```

The script finds the mark (everything noticeably darker than the background at the edges),
takes a square around it so that the mark fills 64 % of the tile, and lays it out at sizes
16…1024 on an opaque backing in the background colour. The backing is required: without it
macOS 26 puts its own glass plate under a legacy icon and shrinks the image, giving a
square inside a square. The system rounds the corners itself, so the drawing fills the whole
canvas.

Given a third argument, the script also writes `MenuIcon.png` and `MenuIcon@2x.png` there —
the same mark for the menu bar. Of a template image macOS keeps only the alpha and colours
it itself for the dark and the light menu bar, so the transparency comes from how much
darker than the background a pixel is: the grey parts of the mark stay halftone. The alpha
is lifted with a gamma of 0.75 — scaled down to 18 pt the lines sit in the halftones, and
without it the icon looks washed out next to the system ones. `AppDelegate` loads the image
through `NSImage(named:)` and sets `isTemplate`; if it is missing from the bundle, the
system symbol `list.clipboard` is used instead.
