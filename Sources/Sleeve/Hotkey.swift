import AppKit
import Carbon.HIToolbox

/// The global shortcut that shows the panel.
///
/// Built on Carbon (`RegisterEventHotKey`) rather than
/// `NSEvent.addGlobalMonitorForEvents`: the monitor asks the user for the
/// input-monitoring permission — meaning it sees every keystroke — and on top of
/// that cannot swallow the event, which still reaches the active app. A registered
/// hotkey needs no permission and is delivered to us alone.
@MainActor
final class Hotkey {

    struct Combo: Equatable {
        let keyCode: UInt32
        let modifiers: UInt32
        let label: String
    }

    /// ⌥Space. Free as far as the system goes: ⌃Space and ⌃⇧Space switch the input
    /// source, ⌘Space and ⌥⌘Space belong to Spotlight. Launchers do claim it though —
    /// it is Raycast's default — hence the fallback below.
    nonisolated static let primary = Combo(
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(optionKey),
        label: "⌥Space"
    )

    /// ⌥Esc. Types no character (unlike ⌥ with a letter), is pressed with one hand,
    /// and the only system binding on it is "Speak selected text", off by default.
    nonisolated static let fallback = Combo(
        keyCode: UInt32(kVK_Escape),
        modifiers: UInt32(optionKey),
        label: "⌥Esc"
    )

    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    /// The shortcut that was claimed. `nil` means both are taken by someone else and
    /// the panel opens from the menu bar only.
    private(set) var active: Combo?

    @discardableResult
    func registerPreferred(action: @escaping () -> Void) -> Combo? {
        for combo in [Self.primary, Self.fallback] {
            guard register(combo, action: action) else { continue }
            active = combo
            return combo
        }
        NSLog("Sleeve: both \(Self.primary.label) and \(Self.fallback.label) are taken — panel opens from the menu bar only")
        return nil
    }

    private func register(_ combo: Combo, action: @escaping () -> Void) -> Bool {
        unregister()
        hotkeyAction = action

        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(GetApplicationEventTarget(), hotkeyCallback, 1, &spec, nil, &handler)

        // The 'SLVE' signature is just an owner tag; only Carbon ever sees it.
        let id = EventHotKeyID(signature: OSType(0x534C_5645), id: 1)
        let status = RegisterEventHotKey(
            combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &hotKey
        )

        guard status == noErr else {
            NSLog("Sleeve: \(combo.label) is taken (code \(status))")
            // The handler and the action would hang around without a hotkey, and
            // `register` is about to run for the fallback — clean up after ourselves.
            unregister()
            return false
        }
        return true
    }

    func unregister() {
        active = nil
        if let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
        if let handler {
            RemoveEventHandler(handler)
            self.handler = nil
        }
        hotkeyAction = nil
    }
}

/// A Carbon handler is a C function that captures no context, so the action has to
/// live next to it in a file-scope variable.
///
/// `nonisolated(unsafe)` instead of isolation: only `register`/`unregister` write to
/// it, from the main actor, and the only read is inside the `DispatchQueue.main.async`
/// below — also on the main actor. The compiler cannot see that through a C callback.
nonisolated(unsafe) private var hotkeyAction: (() -> Void)?

private let hotkeyCallback: EventHandlerUPP = { _, _, _ in
    DispatchQueue.main.async { hotkeyAction?() }
    return noErr
}
