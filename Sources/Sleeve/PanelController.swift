import AppKit
import SwiftUI

/// A panel that can take input without activating the app.
final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Shows the panel from the shortcut or the menu bar and hides it on Esc, on the
/// same shortcut, and on losing focus — the way Spotlight behaves.
@MainActor
final class PanelController {

    /// The height is picked so two rows of screenshots fit without scrolling: a cell
    /// is 154 (a 128 preview plus caption and padding), two rows with an 8 gap and
    /// 10 grid margins make 336, plus the header, the divider and the status row.
    static let panelSize = CGSize(width: 560, height: 410)

    private let state: AppState
    private let clipboard: ClipboardManager
    private let snippets: SnippetStore
    private let screenshots: ScreenshotStore

    private var panel: NotchPanel?
    private var keyMonitor: Any?
    private var focusObservers: [Any] = []

    /// The number of the most recent hide. The deferred `orderOut` from the fade-out
    /// must only fire for its own hide, or it takes away a panel that was shown
    /// again during those 0.12 s.
    private var hideToken = 0

    private(set) var isVisible = false

    init(
        state: AppState,
        clipboard: ClipboardManager,
        snippets: SnippetStore,
        screenshots: ScreenshotStore
    ) {
        self.state = state
        self.clipboard = clipboard
        self.snippets = snippets
        self.screenshots = screenshots
    }

    // MARK: - Lifecycle

    func start() {
        buildPanel()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible, event.window === self.panel,
                  self.panel?.isKeyWindow == true else { return event }
            return self.handleKey(event) ? nil : event
        }

        observeFocusLoss()
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        if let editor = panel?.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53 {
            if state.previewing { state.previewing = false } else { dismiss() }
            return true
        }
        // Leave field editing, including Tab and Return, to the native note editor.
        guard state.editingSnippet == nil else { return false }
        if flags == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "n": state.commands.send(.newNote)
            case "f":
                state.previewing = false
                if state.tab == .screenshots { state.tab = .clipboard }
                state.focusRequest += 1
            default:
                guard let key = event.charactersIgnoringModifiers, let number = Int(key),
                      (1...9).contains(number) else { return false }
                state.commands.send(.copy(number - 1))
            }
            return true
        }
        if event.keyCode == 48, flags.isEmpty || flags == .shift {
            let tabs = AppState.Tab.allCases
            let i = tabs.firstIndex(of: state.tab) ?? 0
            state.tab = tabs[(i + (flags.isEmpty ? 1 : tabs.count - 1)) % tabs.count]
            return true
        }
        guard flags.isEmpty else { return false }
        let grid = state.tab == .screenshots
        switch event.keyCode {
        case 125: state.commands.send(.move(grid ? 3 : 1))
        case 126: state.commands.send(.move(grid ? -3 : -1))
        case 123 where grid: state.commands.send(.move(-1))
        case 124 where grid: state.commands.send(.move(1))
        case 36, 76: state.commands.send(.copy(nil))
        case 49:
            guard state.search.isEmpty || state.selected != nil || state.previewing else { return false }
            if !event.isARepeat { state.commands.send(.preview) }
        default: return false
        }
        return true
    }

    /// The panel lost focus: a click landed elsewhere, another app came forward, or
    /// the user switched to another Space. The system knows about that sooner and
    /// more reliably than any pointer tracking of our own, which is why the panel
    /// closes for no reasons other than this one, Esc and the shortcut.
    ///
    /// Two notifications are needed. A window resigns key when another window takes
    /// focus, but not when a whole other app takes it: Spotlight comes up on top
    /// while our panel still counts as key in its own app and sits in the way.
    /// That case is caught by the app resigning active.
    private func observeFocusLoss() {
        let center = NotificationCenter.default
        let close: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }

        focusObservers = [
            center.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: panel,
                queue: .main,
                using: close
            ),
            center.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main,
                using: close
            )
        ]
    }

    /// Take the panel away right now, with no fade-out and no focus handback.
    private func hideImmediately() {
        state.editingSnippet = nil
        isVisible = false

        hideToken &+= 1
        guard let panel else { return }
        setAlphaNow(panel, 0)
        panel.orderOut(nil)
    }

    /// Set the alpha at once, cutting off an animation in flight: a plain assignment
    /// is not enough, the animation keeps overwriting the value.
    private func setAlphaNow(_ panel: NSPanel, _ alpha: CGFloat) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            panel.animator().alphaValue = alpha
        }
        panel.alphaValue = alpha
    }

    private func dismiss() {
        state.editingSnippet = nil
        hide()
    }

    /// Picking the screenshot folder.
    ///
    /// It lives here rather than in the view because it runs into the window itself:
    /// the panel sits at the `.statusBar` level while the system dialog sits at its
    /// own, far below, and cannot be raised (`runModal` sets the level itself, over
    /// whatever we ask for). So we move the panel out of the way, not the dialog.
    private func chooseScreenshotFolder() {
        // Not `dismiss`: its fade-out plays on over the open dialog and, at the end,
        // hands focus to another app, taking it away from the dialog.
        hideImmediately()

        NSApp.activate(ignoringOtherApps: true)

        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = false
        picker.canCreateDirectories = true
        picker.directoryURL = ScreenshotFolderWatcher.resolvedFolder()
        picker.message = "Folder where screenshots are saved"
        picker.prompt = "Watch"

        guard picker.runModal() == .OK, let folder = picker.url else { return }
        ScreenshotFolderWatcher.setOverrideFolder(folder)
    }

    private func buildPanel() {
        let panel = NotchPanel(
            contentRect: CGRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        // No shadow: along the rounded corners it shows up as a dark rim right against
        // the glowing outline. The outline alone separates the panel from the background.
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        // The panel has to become key on every show: closing rests on `didResignKey`,
        // and a window that never became key never sends it and would hang around
        // forever.
        panel.becomesKeyOnlyIfNeeded = false
        panel.collectionBehavior = Self.collectionBehavior
        panel.animationBehavior = .none
        panel.alphaValue = 0

        let root = ContentView(
            onCopy: { [weak self] text in self?.handleCopy(text) },
            onCopyImage: { [weak self] item in self?.handleCopyImage(item) },
            onOpenImage: { [weak self] item in self?.handleOpenImage(item) },
            onClose: { [weak self] in self?.dismiss() },
            onChooseFolder: { [weak self] in self?.chooseScreenshotFolder() }
        )
            .environmentObject(state)
            .environmentObject(clipboard)
            .environmentObject(snippets)
            .environmentObject(screenshots)

        let host = NSHostingView(rootView: root)
        host.frame = CGRect(origin: .zero, size: Self.panelSize)
        // The window is taller than its content by the height of the menu bar, and that
        // depends on the screen — the view is resized to the window every time.
        host.autoresizingMask = [.width, .height]
        panel.contentView = host

        self.panel = panel
    }

    // MARK: - Show / hide

    /// `.canJoinAllSpaces` — the panel exists on every Space at once, like Spotlight:
    /// it needs neither moving nor closing when the Space changes.
    /// `.stationary` is deliberately left out: it does not help with Spaces, and it
    /// pins the window in place in Mission Control.
    /// `.fullScreenAuxiliary` lets the panel appear over a full-screen app.
    static let collectionBehavior: NSWindow.CollectionBehavior =
        [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

    private func show(on screen: NSScreen) {
        guard let panel, !isVisible else { return }
        isVisible = true
        state.search = ""
        state.focusRequest += 1

        let notch = NotchGeometry.notchRect(on: screen)
        // The window reaches the very top of the screen and overlaps the menu bar: the
        // content stays below the notch while the panel material rises along its sides.
        let topInset = NotchGeometry.menuBarHeight(of: screen)
        state.topInset = topInset

        let size = CGSize(width: Self.panelSize.width, height: Self.panelSize.height + topInset)
        var x = notch.midX - size.width / 2
        x = min(max(x, screen.frame.minX + 8), screen.frame.maxX - size.width - 8)
        let finalY = screen.frame.maxY - size.height

        state.notchFrame = CGRect(
            x: notch.minX - x,
            y: 0,
            width: notch.width,
            height: topInset
        )

        // Cancel an unfinished fade-out and the `orderOut` it deferred.
        hideToken &+= 1
        setAlphaNow(panel, 0)

        panel.setFrame(CGRect(x: x, y: finalY + 14, width: size.width, height: size.height), display: false)
        // Activate before showing: over a Space with a full-screen app, a window of an
        // inactive app does not come forward however high its level is set. The menu
        // bar stays hidden meanwhile — the activation policy is `.accessory`.
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(
                CGRect(x: x, y: finalY, width: size.width, height: size.height),
                display: true
            )
        }
    }

    func toggle() {
        if isVisible {
            dismiss()
        } else {
            showFromMenu()
        }
    }

    func showFromMenu() {
        guard let screen = NotchGeometry.hostScreen else { return }
        show(on: screen)
    }

    func hide() {
        guard let panel, isVisible else { return }
        isVisible = false

        hideToken &+= 1
        let token = hideToken

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self, weak panel] in
            MainActor.assumeIsolated {
                guard let self, self.hideToken == token else { return }
                panel?.orderOut(nil)
                // We took focus when showing — give it back to whoever had it.
                if NSApp.isActive { NSApp.deactivate() }
            }
        })
    }

    private func handleCopy(_ text: String) {
        clipboard.copy(text)
        if state.hideAfterCopy { hide() }
    }

    /// The panel goes away regardless of "close after copying": a screenshot is taken
    /// to another app, which grabs focus anyway — a panel left on top would only be
    /// in the way. The same holds when opening one.
    private func handleCopyImage(_ item: ScreenshotItem) {
        guard let data = screenshots.data(for: item) else { return }
        clipboard.copyImage(data)
        hide()
    }

    private func handleOpenImage(_ item: ScreenshotItem) {
        screenshots.open(item)
        hide()
    }
}
