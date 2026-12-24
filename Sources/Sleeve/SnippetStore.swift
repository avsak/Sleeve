import Foundation
import Combine

enum SnippetColor: String, Codable, CaseIterable, Identifiable {
    case red, orange, yellow, green, blue, purple, gray
    var id: String { rawValue }
}

struct Snippet: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var value: String
    var color: SnippetColor?
}

@MainActor
final class SnippetStore: ObservableObject {

    @Published var snippets: [Snippet] = [] {
        didSet { persist() }
    }

    private let storeURL = Storage.fileURL("snippets.json")
    private var persistTask: Task<Void, Never>?

    init() {
        if let saved = Storage.load([Snippet].self, from: storeURL) {
            snippets = saved
        } else {
            snippets = [
                Snippet(title: "Email", value: "johndoe@gmail.com"),
                Snippet(title: "Phone", value: "+7 900 000-00-00")
            ]
        }
    }

    @discardableResult
    func add(value: String = "") -> Snippet.ID {
        let snippet = Snippet(title: "New note", value: value)
        snippets.append(snippet)
        return snippet.id
    }

    func remove(_ snippet: Snippet) {
        snippets.removeAll { $0.id == snippet.id }
    }

    func move(from source: IndexSet, to destination: Int) {
        snippets.move(fromOffsets: source, toOffset: destination)
    }

    private func persist() {
        persistTask?.cancel()
        persistTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            self.persistTask = nil
            Storage.save(self.snippets, to: self.storeURL)
        }
    }

    func flush() {
        guard persistTask != nil else { return }
        persistTask?.cancel()
        persistTask = nil
        Storage.save(snippets, to: storeURL)
    }
}
