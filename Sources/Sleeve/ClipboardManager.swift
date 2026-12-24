import AppKit
import Combine

struct ClipItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String
    var date: Date
    var pinned: Bool?
    var sourceBundle: String?
    var sourceName: String?
    var isPinned: Bool { pinned == true }
}

@MainActor
final class ClipboardManager: ObservableObject {

    @Published private(set) var items: [ClipItem] = [] {
        didSet { lastSearch = nil }
    }
    private var lastSearch: (query: String, matches: [ClipMatch])?

    static let limits = [15, 50, 100, 500]
    @Published var limit = 15 {
        didSet {
            UserDefaults.standard.set(limit, forKey: "clipboardLimit")
            trimAndSave()
        }
    }

    func matches(_ search: String) -> [ClipMatch] {
        let query = search.trimmingCharacters(in: .whitespaces)
        if let lastSearch, lastSearch.query == query { return lastSearch.matches }
        let results = items.compactMap { ClipMatch($0, query: query) }
        let ordered = results.filter { $0.item.isPinned } + results.filter { !$0.item.isPinned }
        lastSearch = (query, ordered)
        return ordered
    }

    private let maxBytes = 256 * 1024

    private var lastChangeCount = NSPasteboard.general.changeCount
    private var timer: Timer?
    private let storeURL = Storage.fileURL("clipboard.json")

    init() {
        let savedLimit = UserDefaults.standard.integer(forKey: "clipboardLimit")
        if Self.limits.contains(savedLimit) { limit = savedLimit }
        items = Storage.load([ClipItem].self, from: storeURL) ?? []
        start()
    }

    private func start() {
        let t = Timer(timeInterval: 0.6, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func poll() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChangeCount else { return }
        lastChangeCount = pb.changeCount

        // Never record passwords: password managers mark such a pasteboard as concealed.
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
        if let types = pb.types, types.contains(concealed) || types.contains(transient) { return }

        guard let text = pb.string(forType: .string) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, text.utf8.count <= maxBytes else { return }

        let source = NSWorkspace.shared.frontmostApplication
        add(text, source: source?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : source)
    }

    private func add(_ text: String, source: NSRunningApplication? = nil) {
        // Copying the same text again moves the existing row up instead of adding
        // a new one: with a fresh `id` the list treats it as a different item and,
        // instead of a move, plays a disappearance below and an appearance above.
        var item = ClipItem(text: text, date: Date())
        if let existing = items.first(where: { $0.text == text }) {
            item = existing
            item.date = Date()
        }
        if let source {
            item.sourceBundle = source.bundleIdentifier
            item.sourceName = source.localizedName
        }
        items.removeAll { $0.text == text }
        items.insert(item, at: 0)
        trimAndSave()
    }

    func togglePin(_ item: ClipItem) {
        items.togglePin(id: item.id)
        trimAndSave()
    }

    private func trimAndSave() {
        items.trimHistory(to: limit)
        persist()
    }

    // MARK: - Actions

    func copy(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        lastChangeCount = pb.changeCount
        add(text)
    }

    func copyImage(_ data: Data) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(data, forType: .png)
        lastChangeCount = pb.changeCount
    }

    func remove(_ item: ClipItem) {
        items.removeAll { $0.id == item.id }
        persist()
    }

    func clear() {
        items.trimHistory(to: 0)
        persist()
    }

    private func persist() {
        Storage.save(items, to: storeURL)
    }
}

extension Array where Element == ClipItem {
    mutating func togglePin(id: UUID) {
        guard let index = firstIndex(where: { $0.id == id }) else { return }
        var item = remove(at: index)
        item.pinned = !item.isPinned
        // An old pin would otherwise fall outside the recent history on unpin.
        insert(item, at: 0)
    }

    mutating func trimHistory(to limit: Int) {
        var remaining = limit
        removeAll { item in
            guard !item.isPinned else { return false }
            remaining -= 1
            return remaining < 0
        }
    }
}
