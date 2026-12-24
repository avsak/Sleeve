# Working on Sleeve

Sleeve is a macOS 14+ menu bar app. Use a Swift 6 toolchain with Swift 5 language mode.

## Making changes

- Add Swift files under `Sources/Sleeve/`. SwiftPM and Xcode's synchronized group both discover them automatically. For bundled resources, update both the Xcode target and the SwiftPM copy steps in `build.sh`.
- Keep window behavior in `PanelController`, SwiftUI layout in `ContentView`, and shared UI state in the `@MainActor` `AppState`. The Notes tab uses `SnippetStore`.
- Read [the architecture notes](docs/ARCHITECTURE.md) before changing focus, Spaces, notch geometry, shortcuts, screenshot detection, or icon generation. They explain the macOS workarounds and their failure modes.
- Check [the README](README.md) for user-facing behavior and update it when controls, settings, or setup change.

## Verification

Run `./build.sh` from the repository root for code changes. CI uses this command. It prefers Xcode and falls back to SwiftPM. Run `./build.sh spm` to exercise the fallback explicitly when changing packaging. Both commands replace the local `Sleeve.app`.

Run `swift test` for clipboard and selection tests. For manual checks, quit any running copy before launching `open ./Sleeve.app`. The single-instance guard can otherwise leave you testing an older build.

- For panel changes, open from the menu bar and the registered shortcut. Check Esc, switching apps, and reopening during fade-out. Confirm the panel stays visible after rapid reopening.
- For clipboard changes, copy disposable text, find it in history, and copy it back. Use synthetic data because history persists locally.
- For screenshot changes, check detection with a fresh screenshot and verify that an unrelated image in a shared folder stays out of the list.
