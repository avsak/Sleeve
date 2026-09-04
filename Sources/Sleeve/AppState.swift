import Foundation
import Combine

@MainActor
final class AppState: ObservableObject {

    enum Tab: String, CaseIterable, Identifiable {
        case clipboard, screenshots, snippets
        var id: String { rawValue }
        var title: String {
            switch self {
            case .clipboard:   return "Clipboard"
            case .screenshots: return "Screenshots"
            case .snippets:    return "Notes"
            }
        }
    }

    @Published var tab: Tab = .clipboard {
        didSet { if oldValue != tab { search = "" } }
    }

    @Published var search = ""

    /// Top inset the height of the menu bar: the panel window reaches the screen
    /// edge, while its content has to stay below the notch.
    @Published var topInset: CGFloat = 0

    /// The notch in panel coordinates (origin at the top left, as in SwiftUI):
    /// it cuts the top edge of the window and carries the outline.
    @Published var notchFrame: CGRect = .zero

    /// Which shortcut was claimed: ⌥Space, the ⌥Esc fallback, or neither.
    @Published var hotkeyLabel: String?

    @Published var editingSnippet: Snippet.ID?

    @Published var hideAfterCopy = true {
        didSet { UserDefaults.standard.set(hideAfterCopy, forKey: "hideAfterCopy") }
    }

    init() {
        if UserDefaults.standard.object(forKey: "hideAfterCopy") != nil {
            hideAfterCopy = UserDefaults.standard.bool(forKey: "hideAfterCopy")
        }
    }
}
