# Sleeve

A macOS panel that slides out of the notch. Clipboard history, recent screenshots and
pinned notes — one shortcut away, no window to manage.

Press ⌥Space and the panel drops down. Press it again, hit Esc, or click anywhere else
and it's gone.

[![Sleeve demo showing how to open the panel with ⌥Space, copy a link from clipboard history and drag out a screenshot](docs/sleeve.webp)](docs/sleeve.mp4)

[Watch the demo in MP4](docs/sleeve.mp4) · [Clipboard screenshot](docs/screenshot.png) · [Screenshots tab](docs/screenshots-tab.png)

> **Status:** works, used daily by its author. macOS 14+, Apple silicon and Intel.

## Why

The things you copy, screenshot and retype all day have no home on macOS. They end up in
a notes file, a chat with yourself, or nowhere. Sleeve puts them where your pointer already
goes — the strip of screen nobody uses.

## Features

- **Clipboard** — 15 recent text copies by default, plus any pinned entries.
  Search highlights exact and fuzzy matches. Click to copy plain text, or right-click
  to preview, pin, save to Notes, open an HTTP(S) link or copy formatted JSON.
  Color swatches show three- and six-digit hex values such as `#abc` and `#7C5CFC`.
  Anything marked confidential by password managers (`org.nspasteboard.ConcealedType`)
  is never recorded.
- **Screenshots** — the last 6 screenshots, picked up from wherever macOS saves them
  (⇧⌘4). Click to open, press Return to copy, or drag straight into another app. The newest one is outlined.
- **Notes** — the values you retype constantly: email, phone, addresses. Searchable by
  title and body, each with an optional colour tag.
- **Stays out of the way** — no Dock icon, no window, no menu bar clutter beyond one
  optional icon. The panel appears on ⌥Space and goes away the moment you look elsewhere.

The highlighted item is the keyboard selection. Right-click any entry for its actions.

## Install

Requires macOS 14 (Sonoma) or newer.

Download `Sleeve.zip` from [Releases](https://github.com/avsak/Sleeve/releases), unpack
it and move `Sleeve.app` to `/Applications`. The build is signed ad-hoc rather than with an
Apple Developer ID, so a downloaded copy carries the quarantine flag — strip it once:

```bash
xattr -dr com.apple.quarantine /Applications/Sleeve.app
open /Applications/Sleeve.app
```

Or build it yourself:

```bash
git clone https://github.com/avsak/Sleeve.git
cd Sleeve
./build.sh
cp -R Sleeve.app /Applications/
open /Applications/Sleeve.app
```

A locally built copy is not quarantined, but the first launch may still need
**System Settings → Privacy & Security → Open Anyway**.

To launch Sleeve at login, enable it from the panel's **…** menu — this works once the
app lives in `/Applications`.

## Usage

| Action | Result |
|---|---|
| <kbd>⌥</kbd><kbd>Space</kbd> | Toggle the panel from anywhere |
| <kbd>⌥</kbd><kbd>Esc</kbd> | Same, if ⌥Space is taken by another app |
| Click anywhere outside | Panel hides |
| Esc | Leave preview, otherwise close the panel |
| Tab / ⇧Tab | Cycle through tabs outside the note editor |
| ↑ / ↓ | Select an item or move between screenshot rows. Use ← / → within a row |
| Return | Copy the selected item |
| ⌘1 … ⌘9 | Copy by position in the current results, counting pinned items first |
| Space | Toggle preview. While typing a query, use an arrow first to select a result |
| ⌘F | Focus search. From Screenshots, switch to Clipboard |
| ⌘N | Create a note |
| Click a clipboard entry or note | Copy plain text |
| Drag a screenshot | Drops the image into another app; the panel closes on drop |
| Menu bar icon | Opens the panel — handy on external displays |

⌥Space is the default. If another app already owns it — Raycast uses it out of the box —
Sleeve falls back to ⌥Esc, and the menu bar item shows which one is live.

The panel stays up until you dismiss it — ⌥Space again, Esc, or a click anywhere outside
it, exactly like Spotlight. It never closes under your pointer while you are reading it.

On Macs without a notch, that notch area is a ~190 px strip in the middle of the menu bar.

### Settings

All of them live in the **…** menu in the panel:

| Setting | Effect |
|---|---|
| Close after copying | Hide the panel as soon as you click a text entry (screenshots always close it) |
| Clipboard history | Keep 15, 50, 100 or 500 recent entries. Reducing the limit immediately removes older unpinned entries |
| Launch at login | Start Sleeve automatically |
| Choose screenshot folder… | Watch your own folder instead of the system one |
| Use system folder | Appears once a custom folder is set |

**Clear unpinned** keeps pinned entries. Unpinning puts an item at the top of Recent.
Deleting a pinned item explicitly removes it.

### Your data

Everything stays on your Mac, in `~/Library/Application Support/Sleeve/`:
`clipboard.json`, `snippets.json`, `screenshots.json` and an `images/` folder.
Sleeve records the name and bundle ID of the foreground app when it detects a text
copy, if available. This is a best guess and can be inaccurate if you switch apps
quickly. History stays local. Opening a link explicitly sends it to your browser.

The global shortcut is registered through Carbon (`RegisterEventHotKey`), so Sleeve needs
**no accessibility or input-monitoring permission**.

## Build from source

```bash
./build.sh          # Xcode if present, SwiftPM otherwise
./build.sh spm      # force SwiftPM (Command Line Tools are enough)
open Sleeve.app
```

Run `swift test` for clipboard and selection tests.

In Xcode: `open Sleeve.xcodeproj`, scheme `Sleeve`, ⌘R. `Package.swift` is kept as a
fallback path — both targets build the same sources from `Sources/Sleeve/`.

How the app is put together, and the platform quirks behind its odder decisions, are in
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Contributing

Issues and pull requests are welcome. A few things worth knowing before you start:

- Comments explain *why*, not *what*: why a non-obvious approach was taken and what is
  wrong with the obvious one, a platform quirk worth knowing, the meaning of a magic
  number, an invariant the caller has to keep. A comment that restates the name below it
  or narrates the next line is noise — by design there are none in this codebase.
- The platform quirks that shaped this app — window levels, Space and full-screen
  behaviour, screenshot detection, the single-instance dance — are explained in comments
  next to the code that depends on them, and gathered in
  [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). Read those before changing that code.

## License

[MIT](LICENSE) — do what you like, keep the copyright notice, no warranty.
