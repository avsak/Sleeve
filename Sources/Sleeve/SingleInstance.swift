import AppKit

enum SingleInstance {

    static let showPanelNotification = Notification.Name("io.github.avsak.sleeve.showPanel")

    enum Decision {
        case proceed
        case yieldToRunning
    }

    @MainActor
    static func resolve() -> Decision {
        guard let bundleID = Bundle.main.bundleIdentifier else { return .proceed }

        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != me }
        guard !others.isEmpty else { return .proceed }

        let myURL = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let sameBuild = others.contains { other in
            guard let url = other.bundleURL?.resolvingSymlinksInPath() else { return false }
            return url == myURL
        }

        if sameBuild {
            DistributedNotificationCenter.default().postNotificationName(
                showPanelNotification, object: nil, userInfo: nil, deliverImmediately: true
            )
            return .yieldToRunning
        }

        for other in others {
            other.terminate()
        }
        waitForExit(of: others, timeout: 3)
        return .proceed
    }

    private static func waitForExit(of apps: [NSRunningApplication], timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let alive = apps.filter { !$0.isTerminated }
            if alive.isEmpty { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }

        apps.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    }
}
