import AppKit
import Combine
import CryptoKit
import ImageIO

struct ScreenshotItem: Identifiable, Codable, Equatable {
    var id = UUID()
    /// File name inside `Storage.imagesDirectory`.
    var file: String
    var date: Date
    var width: Int
    var height: Int
    /// A short hash of the contents, so the same screenshot is not stored twice.
    var digest: String

    var sizeLabel: String { "\(width)×\(height)" }
}

/// Screenshot history: PNG files on disk, metadata in screenshots.json.
@MainActor
final class ScreenshotStore: ObservableObject {

    @Published private(set) var items: [ScreenshotItem] = []

    /// `nonisolated`: the folder watcher needs the limit too, and it goes through the
    /// folder on a background queue.
    nonisolated static let limit = 6

    private let storeURL = Storage.fileURL("screenshots.json")
    private var thumbnails: [UUID: NSImage] = [:]

    init() {
        items = Storage.load([ScreenshotItem].self, from: storeURL) ?? []
        dropMissingFiles()
        Storage.pruneImages(keeping: Set(items.map(\.file)))
    }

    // MARK: - Adding

    /// `date` is when the screenshot was taken, not when we noticed it.
    func add(png: Data, size: CGSize, date: Date = Date()) {
        let hash = Self.digest(png)

        if let existing = items.firstIndex(where: { $0.digest == hash }) {
            let item = items.remove(at: existing)
            items.insert(item, at: 0)
            persist()
            return
        }

        let name = "shot-\(UUID().uuidString).png"
        guard Storage.writeImage(png, named: name) else { return }

        let item = ScreenshotItem(
            file: name,
            date: date,
            width: Int(size.width),
            height: Int(size.height),
            digest: hash
        )
        items.insert(item, at: 0)

        while items.count > Self.limit {
            discard(items.removeLast())
        }
        // Build the thumbnail right away: the panel is closed now, and by the time it
        // slides out the image is already cached — otherwise the first look at the
        // tab decodes all of them at once.
        _ = thumbnail(for: item)
        persist()
    }

    // MARK: - Reading

    func data(for item: ScreenshotItem) -> Data? {
        try? Data(contentsOf: Storage.imageURL(item.file))
    }

    func thumbnail(for item: ScreenshotItem) -> NSImage? {
        if let cached = thumbnails[item.id] { return cached }
        guard let thumb = Self.makeThumbnail(at: Storage.imageURL(item.file)) else { return nil }
        thumbnails[item.id] = thumb
        return thumb
    }

    /// A copy in the temporary folder under a readable name — that is what gets dragged
    /// into another app. The stored file cannot be handed over directly: a name like
    /// `shot-<uuid>.png` would arrive in the messenger as is, and we may delete the
    /// file ourselves once the limit is reached.
    func dragURL(for item: ScreenshotItem) -> URL? {
        guard let data = data(for: item) else { return nil }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Sleeve", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Self.sweepDragCopies(in: dir)

        let url = dir.appendingPathComponent("Screenshot \(Self.nameFormatter.string(from: item.date)).png")
        guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return url
    }

    // MARK: - Actions

    func remove(_ item: ScreenshotItem) {
        items.removeAll { $0.id == item.id }
        discard(item)
        persist()
    }

    func clear() {
        items.forEach(discard)
        items.removeAll()
        persist()
    }

    func open(_ item: ScreenshotItem) {
        NSWorkspace.shared.open(Storage.imageURL(item.file))
    }

    func revealInFinder(_ item: ScreenshotItem) {
        NSWorkspace.shared.activateFileViewerSelecting([Storage.imageURL(item.file)])
    }

    // MARK: - Housekeeping

    /// The system does not clean up drag copies, and we write one on every drag. Recent
    /// ones are left alone: the file is needed until the receiving app has taken it,
    /// which happens after the drag itself is over.
    private static func sweepDragCopies(in dir: URL) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let cutoff = Date().addingTimeInterval(-600)
        for url in entries {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate
            if let modified, modified > cutoff { continue }
            try? fm.removeItem(at: url)
        }
    }

    private func discard(_ item: ScreenshotItem) {
        thumbnails[item.id] = nil
        Storage.removeImage(named: item.file)
    }

    /// The file may have been deleted behind the app's back — do not show broken rows.
    private func dropMissingFiles() {
        let fm = FileManager.default
        let alive = items.filter { fm.fileExists(atPath: Storage.imageURL($0.file).path) }
        guard alive.count != items.count else { return }
        items = alive
        persist()
    }

    private func persist() {
        Storage.save(items, to: storeURL)
    }

    /// As with system screenshots: colons are not allowed in a file name.
    private static let nameFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return f
    }()

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Through `CGImageSource` rather than `NSImage(data:)` plus a redraw: the latter
    /// first expands the full frame in memory — on a Retina screenshot that is a couple
    /// of dozen megapixels for each of the six cells, and the panel visibly stalls as
    /// it slides out. ImageIO decodes straight to the size we need.
    private static func makeThumbnail(at url: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 480
        ]

        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }

        return NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
    }
}
