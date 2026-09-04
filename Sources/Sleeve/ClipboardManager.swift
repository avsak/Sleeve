import AppKit
import Combine

struct ClipItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String
    var date: Date
}

@MainActor
final class ClipboardManager: ObservableObject {

    @Published private(set) var items: [ClipItem] = []

    let limit = 15

    private let maxBytes = 256 * 1024

    private var lastChangeCount = NSPasteboard.general.changeCount
    private var timer: Timer?
    private let storeURL = Storage.fileURL("clipboard.json")

    init() {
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

        add(text)
    }

    private func add(_ text: String) {
        // Copying the same text again moves the existing row up instead of adding
        // a new one: with a fresh `id` the list treats it as a different item and,
        // instead of a move, plays a disappearance below and an appearance above.
        var item = ClipItem(text: text, date: Date())
        if let existing = items.first(where: { $0.text == text }) {
            item.id = existing.id
        }
        items.removeAll { $0.text == text }
        items.insert(item, at: 0)
        if items.count > limit { items.removeLast(items.count - limit) }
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
        items.removeAll()
        persist()
    }

    private func persist() {
        Storage.save(items, to: storeURL)
    }
}
