import AppKit

/// `NSApplication.delegate` is a weak reference, so the delegate is kept here.
enum DelegateHolder {
    nonisolated(unsafe) static var shared: AppDelegate?
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    DelegateHolder.shared = delegate
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
