import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private var state: AppState!
    private var clipboard: ClipboardManager!
    private var snippets: SnippetStore!
    private var screenshots: ScreenshotStore!
    private var shotWatcher: ScreenshotFolderWatcher!
    private var controller: PanelController!
    private var statusItem: NSStatusItem?
    private let hotkey = Hotkey()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if SingleInstance.resolve() == .yieldToRunning {
            NSApp.terminate(nil)
            return
        }

        state = AppState()
        screenshots = ScreenshotStore()
        clipboard = ClipboardManager()
        snippets = SnippetStore()

        // A screenshot taken without the clipboard (plain Cmd+Shift+4) lands as a file.
        shotWatcher = ScreenshotFolderWatcher(store: screenshots)
        shotWatcher.start()

        controller = PanelController(
            state: state,
            clipboard: clipboard,
            snippets: snippets,
            screenshots: screenshots
        )
        controller.start()

        state.hotkeyLabel = hotkey.registerPreferred { [weak self] in
            self?.controller.toggle()
        }?.label

        setupStatusItem()
        observeShowPanelRequests()
    }

    /// On launch a second copy asks us to show the panel and then quits itself.
    private func observeShowPanelRequests() {
        DistributedNotificationCenter.default().addObserver(
            forName: SingleInstance.showPanelNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.showPanel() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        snippets?.flush()
        Storage.flush()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(named: "MenuIcon") ?? NSImage(
            systemSymbolName: "list.clipboard",
            accessibilityDescription: "Sleeve"
        )
        icon?.isTemplate = true
        icon?.accessibilityDescription = "Sleeve"
        item.button?.image = icon

        let menu = NSMenu()
        let shortcut = hotkey.active.map { "  (\($0.label))" } ?? ""
        menu.addItem(
            withTitle: "Show panel\(shortcut)",
            action: #selector(showPanel),
            keyEquivalent: ""
        )
    
        if hotkey.active == nil {
            let note = NSMenuItem(
                title: "Shortcut taken by another app",
                action: nil,
                keyEquivalent: ""
            )
            note.isEnabled = false
            menu.addItem(note)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(quit), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }
        item.menu = menu

        statusItem = item
    }

    @objc private func showPanel() {
        controller.showFromMenu()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
