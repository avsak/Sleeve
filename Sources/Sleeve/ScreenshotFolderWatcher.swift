import AppKit
import CoreServices

@MainActor
final class ScreenshotFolderWatcher {

    static let folderChanged = Notification.Name("SleeveScreenshotFolderChanged")

    private static let overrideKey = "screenshotFolder"

    private let store: ScreenshotStore
    private let queue = DispatchQueue(label: "io.github.avsak.sleeve.screenshots", qos: .utility)

    private var source: DispatchSourceFileSystemObject?
    private var watched: URL?
    private var recheck: Timer?
    private var pending: DispatchWorkItem?
    private var folderObserver: Any?

    /// How far the folder has been scanned. It starts at app launch: files older than
    /// that are left alone, or the very first look at the panel would be packed with
    /// old screenshots from the desktop. From there the mark moves to the date of the
    /// newest scanned file — the folder delivers more events than files, and without
    /// the mark each of them would go over the same ones again.
    private var since = Date()

    init(store: ScreenshotStore) {
        self.store = store
    }

    func start() {
        rearmIfNeeded()

        // The folder may have been reassigned in System Settings after launch.
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.rearmIfNeeded() }
        }
        RunLoop.main.add(t, forMode: .common)
        recheck = t

        folderObserver = NotificationCenter.default.addObserver(
            forName: Self.folderChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rearmIfNeeded() }
        }
    }

    func stop() {
        // By token specifically: a block-based observer is not tied to `self`, and
        // `removeObserver(self)` does not remove it.
        if let folderObserver {
            NotificationCenter.default.removeObserver(folderObserver)
            self.folderObserver = nil
        }
        recheck?.invalidate()
        recheck = nil
        pending?.cancel()
        pending = nil
        source?.cancel()
        source = nil
        watched = nil
    }

    // MARK: - Which folder to watch

    static var overrideFolder: URL? {
        guard let path = UserDefaults.standard.string(forKey: overrideKey), !path.isEmpty
        else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// `nil` returns the app to the system folder.
    static func setOverrideFolder(_ url: URL?) {
        if let url {
            UserDefaults.standard.set(url.path, forKey: overrideKey)
        } else {
            UserDefaults.standard.removeObject(forKey: overrideKey)
        }
        NotificationCenter.default.post(name: folderChanged, object: nil)
    }

    /// The same as `defaults read com.apple.screencapture location`.
    /// The key is usually absent, and then the system writes to the desktop.
    static func systemFolder() -> URL {
        let desktop = FileManager.default
            .homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop", isDirectory: true)

        guard let raw = UserDefaults(suiteName: "com.apple.screencapture")?
            .string(forKey: "location"), !raw.isEmpty else { return desktop }

        let url: URL = raw.hasPrefix("file://")
            ? (URL(string: raw) ?? desktop)
            : URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)

        return isReadableDirectory(url) ? url.standardizedFileURL : desktop
    }

    static func resolvedFolder() -> URL {
        if let custom = overrideFolder, isReadableDirectory(custom) {
            return custom.standardizedFileURL
        }
        return systemFolder()
    }

    private static func isReadableDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        return exists && isDirectory.boolValue
    }

    private func rearmIfNeeded() {
        let folder = Self.resolvedFolder()
        guard folder != watched else { return }
        watch(folder)
    }

    private func watch(_ folder: URL) {
        source?.cancel()
        source = nil
        watched = nil

        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else {
            // Most likely access to the folder was not granted — retry on the next tick.
            NSLog("Sleeve: could not open \(folder.path) for watching")
            return
        }

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .delete, .rename],
            queue: queue
        )

        src.setEventHandler { [weak self] in
            let gone = src.data.contains(.delete) || src.data.contains(.rename)
            Task { @MainActor in
                guard let self else { return }
                // The folder was replaced — the descriptor no longer points at it, reopen.
                if gone {
                    self.watched = nil
                    self.rearmIfNeeded()
                } else {
                    self.scheduleScan()
                }
            }
        }
        src.setCancelHandler { close(descriptor) }

        source = src
        watched = folder
        src.resume()

        NSLog("Sleeve: watching screenshots in \(folder.path)")
        scheduleScan()
    }

    // MARK: - Scanning the folder

    /// A screenshot arrives as several writes in a row — wait for the file to finish.
    private func scheduleScan() {
        guard let folder = watched else { return }
        pending?.cancel()

        let since = self.since

        let work = DispatchWorkItem {
            let batch = Self.newImages(in: folder, after: since)
            guard let mark = batch.mark else { return }

            Task { @MainActor [weak self] in
                guard let self, self.watched == folder else { return }
                // The mark moves past rejected files too: otherwise every following
                // event would go through someone else's images all over again.
                self.since = max(self.since, mark)
                for shot in batch.found {
                    self.store.add(png: shot.png, size: shot.size, date: shot.date)
                }
            }
        }

        pending = work
        queue.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    nonisolated private static let extensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff"]

    /// How long to wait for the Spotlight attribute across one scan of the folder. The
    /// budget covers the whole batch rather than a single file: waiting on each one
    /// would stretch a scan of a dozen images into minutes and hold the queue all that
    /// time.
    nonisolated private static let spotlightBudget: TimeInterval = 6

    /// `mark` is the date of the newest file considered, rejected ones included: the
    /// caller moves the scanned mark to it. `nil` means there was nothing to look at.
    nonisolated private static func newImages(
        in folder: URL,
        after since: Date
    ) -> (found: [Found], mark: Date?) {
        let keys: [URLResourceKey] = [.creationDateKey, .isRegularFileKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        ) else { return ([], nil) }

        let candidates = entries.compactMap { url -> (URL, Date)? in
            guard extensions.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  let created = values.creationDate,
                  created > since
            else { return nil }
            return (url, created)
        }

        guard !candidates.isEmpty else { return ([], nil) }

        // Oldest to newest, so the last one added ends up first in the history.
        let sorted = candidates.sorted { $0.1 < $1.1 }
        let mark = sorted.last?.1

        // Only the last `limit` make it into the history anyway — there is no point in
        // reading the rest from disk. Otherwise an archive of images unpacked into the
        // folder would be pulled into memory whole, only to be dropped right away.
        let recent = sorted.suffix(ScreenshotStore.limit)

        // In a dedicated screenshots folder there is nothing to sort out — it is all ours.
        let strict = isSharedFolder(folder)
        let deadline = Date().addingTimeInterval(spotlightBudget)

        var found: [Found] = []
        for (url, created) in recent {
            guard !strict || isScreenshot(url, deadline: deadline),
                  let shot = read(url, created: created)
            else { continue }
            found.append(shot)
        }

        return (found, mark)
    }

    // MARK: - Telling a screenshot from someone else's image

    /// A shared folder — the desktop, Downloads — holds anything at all, so screenshots
    /// have to be told apart there. A dedicated screenshots folder is trusted whole.
    nonisolated private static func isSharedFolder(_ folder: URL) -> Bool {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.standardizedFileURL
        let shared = ["Desktop", "Downloads", "Documents", "Pictures", "Movies", "Music", "Public"]
            .map { home.appendingPathComponent($0, isDirectory: true) }

        let target = folder.standardizedFileURL
        return target == home || shared.contains(target)
    }

    nonisolated private static func isScreenshot(_ url: URL, deadline: Date) -> Bool {
        looksLikeScreenshotName(url.lastPathComponent) || isScreenCapture(url, deadline: deadline)
    }

    /// The localized name prefix is asked of the system itself: `screencaptureui` keeps
    /// it under the `Screenshot` key in its loctable, which covers every language at
    /// once rather than the three that came to mind.
    ///
    /// The plist is read by hand instead of through `Bundle.localizedString`: CFBundle
    /// picks the language from the main bundle's localizations, and Sleeve has none —
    /// so the answer is always English.
    nonisolated private static let systemPrefixes: [String] = {
        // "Screen Shot" with a space is the pre-Catalina name; the loctable no longer has it.
        let known = ["Screenshot", "Screen Shot", "Снимок экрана"]

        let url = URL(fileURLWithPath:
            "/System/Library/CoreServices/screencaptureui.app/Contents/Resources/Localizable.loctable")

        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let table = plist as? [String: Any],
              let lang = Bundle.preferredLocalizations(
                  from: Array(table.keys), forPreferences: Locale.preferredLanguages
              ).first,
              let localized = (table[lang] as? [String: Any])?["Screenshot"] as? String,
              !known.contains(localized)
        else { return known }

        return known + [localized]
    }()

    /// On top of the system prefix comes `name` from com.apple.screencapture, which
    /// overrides the name by hand. macOS then appends the date, so digits in the name
    /// are required too: a file called plainly "Screenshot.png" does not count.
    nonisolated private static func looksLikeScreenshotName(_ name: String) -> Bool {
        var prefixes = systemPrefixes
        if let custom = UserDefaults(suiteName: "com.apple.screencapture")?
            .string(forKey: "name"), !custom.isEmpty {
            prefixes.append(custom)
        }

        let base = (name as NSString).deletingPathExtension
        guard base.rangeOfCharacter(from: .decimalDigits) != nil else { return false }
        return prefixes.contains { base.range(of: $0, options: [.caseInsensitive, .anchored]) != nil }
    }

    /// Spotlight marks system screenshots. The attribute appears not when the file is
    /// written but when the indexer reaches it, so an empty answer means nothing on its
    /// own and we wait: the content type is set before the attribute, so "type present,
    /// attribute missing" is not yet a verdict. The verdict is the attribute failing to
    /// appear within the time allowed. When the type is silent too (Spotlight off, the
    /// folder not indexed), the name decides.
    /// `deadline` is shared across the whole scan — see `spotlightBudget`.
    nonisolated private static func isScreenCapture(_ url: URL, deadline: Date) -> Bool {
        while true {
            guard let item = MDItemCreate(nil, url.path as CFString) else { return false }

            if let value = MDItemCopyAttribute(item, "kMDItemIsScreenCapture" as CFString) {
                return (value as? NSNumber)?.boolValue ?? false
            }
            if MDItemCopyAttribute(item, kMDItemContentType) == nil { return false }
            if Date() >= deadline { return false }

            Thread.sleep(forTimeInterval: 0.25)
        }
    }

    nonisolated private static func read(_ url: URL, created: Date) -> Found? {
        guard let data = try? Data(contentsOf: url),
              let rep = NSBitmapImageRep(data: data) else { return nil }

        let size = CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        if url.pathExtension.lowercased() == "png" {
            return Found(file: url.lastPathComponent, png: data, size: size, date: created)
        }

        // The screenshot format is switched by the `type` key — convert to PNG, which is
        // what the store expects.
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return Found(file: url.lastPathComponent, png: png, size: size, date: created)
    }
}

/// A file scanned out of the folder. It lives outside `ScreenshotFolderWatcher`:
/// a type nested in a `@MainActor` class inherits that isolation, and scanning
/// happens on a background queue.
private struct Found: Sendable {
    let file: String
    let png: Data
    let size: CGSize
    /// When the file was created, which is when the shot was taken.
    let date: Date
}
