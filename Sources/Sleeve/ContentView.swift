import SwiftUI
import ServiceManagement

// MARK: - Motion vocabulary

private extension Animation {
    /// The response to hover and press. One curve for the whole panel: different
    /// durations on neighbouring elements read as being out of sync, a shared one
    /// reads as a single physical property of the surface.
    static let hover = Animation.easeOut(duration: 0.12)

    /// List rearrangements: travelling a distance needs noticeably more time than a
    /// highlight, which goes nowhere.
    static let list = Animation.easeOut(duration: 0.2)
}

private extension AnyTransition {
    /// A row arrives from above and leaves by simply fading: the list closes the gap
    /// on its own, and a second downward pass would read as counter-motion.
    static let row = AnyTransition.asymmetric(
        insertion: .move(edge: .top).combined(with: .opacity),
        removal: .opacity
    )

    /// In a grid there is no "above" to arrive from — a cell appears in its own place.
    static let cell = AnyTransition.opacity.combined(with: .scale(scale: 0.94))
}

struct ContentView: View {
    let onCopy: (String) -> Void
    let onCopyImage: (ScreenshotItem) -> Void
    let onOpenImage: (ScreenshotItem) -> Void
    let onClose: () -> Void
    let onChooseFolder: () -> Void

    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var clipboard: ClipboardManager
    @EnvironmentObject private var snippets: SnippetStore
    @EnvironmentObject private var screenshots: ScreenshotStore

    @State private var toast: String?
    @State private var toastToken = 0
    @State private var menuHovering = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            header
            Divider().opacity(0.4)

            Group {
                switch state.tab {
                case .clipboard:   clipboardList
                case .screenshots: screenshotGrid
                case .snippets:    snippetList
                }
            }
            .frame(maxHeight: .infinity)

            footer
        }
        .background(.ultraThinMaterial)
        // The material ends exactly under the outer edge of the line (the outline inset
        // minus half its width). Clip deeper and the window shadow shows through the
        // transparent rim as a dark border; clip less and the material spills past the
        // line on the rounded corners.
        .clipShape(PanelShape(notch: state.notchFrame, inset: 0.2))
        .overlay(
            // Half the line would fall outside the window and be clipped — inset it.
            // The glow is two layers: the near one gives a bright halo right at the
            // line, the far one a soft spread. With a single shadow a thin line
            // either dims or smears.
            PanelShape(notch: state.notchFrame, inset: 0.5)
                .stroke(Color.white, lineWidth: 0.6)
                .shadow(color: .white.opacity(0.9), radius: 2.5)
                .shadow(color: .white.opacity(0.5), radius: 9)
        )
        .overlay(alignment: .top) {
            if let toast {
                Text(toast)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(Color.accentColor))
                    .foregroundStyle(.white)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.15), value: toast)
    }

    // MARK: - Header

    /// A strip the height of the menu bar on either side of the notch: it is empty
    /// there, so the buttons take no room away from the content.
    private var topBar: some View {
        HStack(spacing: 8) {
            CloseButton(action: onClose)
            Spacer(minLength: 0)
            settingsMenu
        }
        .padding(.horizontal, 10)
        .frame(height: state.topInset)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 8)

            TabPicker(selection: $state.tab)
                .frame(width: 260)

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var settingsMenu: some View {
        Menu {
            Toggle("Close after copying", isOn: $state.hideAfterCopy)
            Toggle("Launch at login", isOn: launchAtLoginBinding)

            Divider()

            Text("Screenshots: \(screenshotFolderLabel)")
            Button("Choose screenshot folder…", action: onChooseFolder)
            if ScreenshotFolderWatcher.overrideFolder != nil {
                Button("Use system folder") {
                    ScreenshotFolderWatcher.setOverrideFolder(nil)
                }
            }
        } label: {
            // Like a button in the Finder toolbar: the icon alone, no border, with the
            // background showing only under the pointer.
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(menuHovering ? Color.primary.opacity(0.11) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .animation(.hover, value: menuHovering)
        .onHover { menuHovering = $0 }
    }

    /// The tab's action in the bottom-right corner. The lists fill up by themselves
    /// and need clearing; notes are made by hand and need an add button.
    private var footerAction: (title: String, disabled: Bool, run: () -> Void) {
        switch state.tab {
        case .clipboard:
            return ("Clear clipboard history", clipboard.items.isEmpty, clipboard.clear)
        case .screenshots:
            return ("Clear screenshots", screenshots.items.isEmpty, screenshots.clear)
        case .snippets:
            return ("Add note", false, addSnippet)
        }
    }

    // MARK: - Clipboard

    private var filteredClips: [ClipItem] {
        let q = state.search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return clipboard.items }
        return clipboard.items.filter { $0.text.localizedCaseInsensitiveContains(q) }
    }

    private var clipboardList: some View {
        // Computed once: `filteredClips` is a computed property, and reaching for it
        // from inside `ForEach` would go over the whole history for every row.
        let clips = filteredClips
        let latest = clips.first?.id

        return VStack(spacing: 0) {
            searchField

            if clips.isEmpty {
                emptyState(
                    icon: "doc.on.clipboard",
                    text: clipboard.items.isEmpty ? "History is empty.\nCopy something." : "Nothing found"
                )
            } else {
                ScrollView {
                    // Not `LazyVStack`: lazily created rows play their transitions
                    // only half the time, and the history is capped at 15 anyway.
                    VStack(spacing: 2) {
                        ForEach(clips) { item in
                            ClipRow(item: item, isLatest: item.id == latest) {
                                copy(item.text)
                            } onDelete: {
                                clipboard.remove(item)
                            }
                            .transition(.row)
                        }
                    }
                    .animation(.list, value: clips)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            }
        }
    }

    private var searchField: some View {
        NativeSearchField(text: $state.search)
            .frame(height: 22)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
    }

    // MARK: - Screenshots

    private var screenshotGrid: some View {
        Group {
            if screenshots.items.isEmpty {
                emptyState(
                    icon: "camera.viewfinder",
                    text: "No screenshots yet.\n⇧⌘4 saves a screenshot to the folder — it will show up here."
                )
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 168), spacing: 8)],
                        spacing: 8
                    ) {
                        ForEach(screenshots.items) { item in
                            ShotCell(item: item, isLatest: item.id == screenshots.items.first?.id) {
                                onOpenImage(item)
                            } onCopy: {
                                copyImage(item)
                            } onDelete: {
                                screenshots.remove(item)
                            } onReveal: {
                                screenshots.revealInFinder(item)
                            }
                            .transition(.cell)
                        }
                    }
                    .animation(.list, value: screenshots.items.map(\.id))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    // MARK: - Notes

    /// Search covers both title and value: "email" and "@gmail" are equally sensible.
    private var matchingSnippetIDs: Set<Snippet.ID> {
        let q = state.search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return Set(snippets.snippets.map(\.id)) }
        return Set(
            snippets.snippets
                .filter {
                    $0.title.localizedCaseInsensitiveContains(q)
                        || $0.value.localizedCaseInsensitiveContains(q)
                }
                .map(\.id)
        )
    }

    private var snippetList: some View {
        // Exactly once per redraw: the property is computed and the `contains` below is
        // called from inside `ForEach` — otherwise the set, with its string search over
        // every note, would be rebuilt for each row.
        let matching = matchingSnippetIDs

        return VStack(spacing: 0) {
            searchField

            if snippets.snippets.isEmpty {
                emptyState(icon: "text.badge.plus", text: "No notes yet.\n“Add note” is in the bottom right.")
            } else if matching.isEmpty {
                emptyState(icon: "text.badge.plus", text: "Nothing found")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(snippets.snippets.filter { matching.contains($0.id) }) { snippet in
                                SnippetRow(snippet: binding(for: snippet)) {
                                    copy(snippet.value)
                                } onDelete: {
                                    if state.editingSnippet == snippet.id {
                                        state.editingSnippet = nil
                                    }
                                    snippets.remove(snippet)
                                }
                                .id(snippet.id)
                                .transition(.row)
                            }
                        }
                        // Keyed on the membership, not the notes themselves: otherwise the
                        // list would twitch on every letter typed while editing.
                        .animation(.list, value: snippets.snippets.map(\.id))
                        .animation(.list, value: matching)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                    }
                    // A new note goes to the end of the list and, in a long list, ends up
                    // out of sight — there would be nothing to edit.
                    .onChange(of: state.editingSnippet) { _, id in
                        guard let id else { return }
                        withAnimation(.list) { proxy.scrollTo(id, anchor: .bottom) }
                    }
                }
            }
        }
    }

    /// The binding looks the note up by `id` rather than by position: the row with the
    /// text fields reads it even after a delete, and by then an index-based binding is
    /// already looking past the end of the array and crashes the app.
    private func binding(for snippet: Snippet) -> Binding<Snippet> {
        Binding(
            get: { snippets.snippets.first { $0.id == snippet.id } ?? snippet },
            set: { edited in
                guard let i = snippets.snippets.firstIndex(where: { $0.id == edited.id }) else { return }
                snippets.snippets[i] = edited
            }
        )
    }

    private func addSnippet() {
        // Otherwise the new note fails the query and is created out of sight.
        state.search = ""
        state.editingSnippet = snippets.add()
    }

    // MARK: - Footer

    private var countLabel: String {
        switch state.tab {
        case .clipboard:   return count(clipboard.items.count, "item")
        case .screenshots: return count(screenshots.items.count, "screenshot")
        case .snippets:    return count(snippets.snippets.count, "note")
        }
    }

    private func count(_ n: Int, _ noun: String) -> String {
        "\(n) \(noun)\(n == 1 ? "" : "s")"
    }

    /// A status bar like the Finder's: the count in the middle, the action at the edge.
    private var footer: some View {
        HStack {
            Spacer()
            if state.editingSnippet != nil {
                FooterButton(title: "Done", tint: .accentColor) { state.editingSnippet = nil }
            } else {
                let action = footerAction
                FooterButton(title: action.title, disabled: action.disabled, action: action.run)
            }
        }
        .overlay(Text(countLabel))
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.04))
    }

    private func emptyState(icon: String, text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 26)).foregroundStyle(.tertiary)
            Text(text)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private func copy(_ text: String) {
        guard !text.isEmpty else { return }
        onCopy(text)
        showCopiedToast()
    }

    private func copyImage(_ item: ScreenshotItem) {
        onCopyImage(item)
        showCopiedToast()
    }

    private func showCopiedToast() {
        toast = "Copied"
        toastToken &+= 1
        let token = toastToken
        Task {
            try? await Task.sleep(for: .seconds(1))
            guard toastToken == token else { return }
            toast = nil
        }
    }

    // MARK: - Launch at login

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { SMAppService.mainApp.status == .enabled },
            set: { enabled in
                do {
                    if enabled { try SMAppService.mainApp.register() }
                    else { try SMAppService.mainApp.unregister() }
                } catch {
                    NSLog("Sleeve: failed to change launch-at-login: \(error)")
                }
            }
        )
    }

    // MARK: - Screenshot folder

    private var screenshotFolderLabel: String {
        let path = ScreenshotFolderWatcher.resolvedFolder().path
        return (path as NSString).abbreviatingWithTildeInPath
    }
}

// MARK: - Tab picker

/// A control of our own instead of `.pickerStyle(.segmented)`: the system one paints
/// the selected segment in the accent colour, and that cannot be changed from outside —
/// neither `tint` nor `foregroundStyle` reaches the segment's own layer.
private struct TabPicker: View {
    @Binding var selection: AppState.Tab

    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppState.Tab.allCases) { tab in
                TabPickerItem(tab: tab, selected: selection == tab, pill: pill) {
                    selection = tab
                }
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .animation(.hover, value: selection)
    }
}

private struct TabPickerItem: View {
    let tab: AppState.Tab
    let selected: Bool
    let pill: Namespace.ID
    let select: () -> Void

    @State private var hovering = false

    var body: some View {
        Text(tab.title)
            // Weight rather than colour: the segments are equally wide, so changing
            // the label's weight does not shift the layout.
            .font(.system(size: 12, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.14))
                        .matchedGeometryEffect(id: "pill", in: pill)
                } else if hovering {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                }
            }
            .contentShape(Rectangle())
            .animation(.hover, value: hovering)
            .onHover { hovering = $0 }
            .pointingHand()
            .onTapGesture(perform: select)
    }
}

// MARK: - Search

/// A real `NSSearchField` — the very one from the Finder toolbar: the system rounded
/// background, the magnifier and the clear button, with all their behaviour (Esc,
/// history, focus) for free.
private struct NativeSearchField: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "Search"
        field.delegate = context.coordinator
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.focusRingType = .none
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        // Only write when the values really diverged, or the insertion point jumps.
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        private let text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}

// MARK: - Pointer over something clickable

/// A hand over a row makes it plain the row can be clicked at all.
/// The state is kept here because unbalanced push/pop leaves the cursor stuck as a
/// hand over the whole app.
private struct PointingHand: ViewModifier {
    let enabled: Bool

    @State private var pushed = false

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                let wanted = inside && enabled
                guard wanted != pushed else { return }
                pushed = wanted
                if wanted { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            // The row may have switched into editing right under the pointer — a hand
            // over text fields is out of place.
            .onChange(of: enabled) { _, on in
                guard !on, pushed else { return }
                pushed = false
                NSCursor.pop()
            }
            // The tab may have switched out from under the pointer — restore the arrow.
            .onDisappear {
                guard pushed else { return }
                pushed = false
                NSCursor.pop()
            }
    }
}

private extension View {
    func pointingHand(enabled: Bool = true) -> some View { modifier(PointingHand(enabled: enabled)) }
}

// MARK: - Clipboard history row

private struct ClipRow: View {
    let item: ClipItem
    let isLatest: Bool
    let onCopy: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false

    private var preview: String {
        item.text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(preview)
                    .lineLimit(2)
                    .font(.callout)
                // Recomputed on a timer rather than with `Text(style: .relative)`: that
                // one ticks every second and the digits jitter under the pointer.
                TimelineView(.periodic(from: .now, by: isLatest ? 60 : 600)) { ctx in
                    Text(RelativeStamp.text(for: item.date, now: ctx.date))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 4)
            // The buttons always hold their place and merely fade in: if they appeared
            // only on hover, the preview would jump between two widths.
            HStack(spacing: 8) {
                RowButton(icon: "doc.on.doc", title: "Copy", tint: .accentColor, action: onCopy)
                RowButton(icon: "xmark.circle.fill", title: "Delete", tint: .red, action: onDelete)
            }
            .opacity(hovering ? 1 : 0)
            .allowsHitTesting(hovering)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .rowSurface(hovering: hovering)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .pointingHand()
        .onTapGesture(perform: onCopy)
        .contextMenu {
            Button("Copy", action: onCopy)
            Button("Delete", role: .destructive, action: onDelete)
        }
    }
}

// MARK: - List row surface

/// The highlight on hover and the dip on press. One for every tab: let the response
/// drift apart between them and the panel falls into three different apps.
///
/// The gesture only tracks state, the action itself stays on `onTapGesture`: a
/// `DragGesture` with a zero threshold coexists with it, while a `Button` would take
/// dragging away from the screenshot cell.
private struct RowSurface: ViewModifier {
    let hovering: Bool
    let enabled: Bool

    @GestureState private var pressed = false

    private var fill: Color {
        guard enabled else { return .clear }
        if pressed { return .accentColor.opacity(0.28) }
        if hovering { return .accentColor.opacity(0.16) }
        return .clear
    }

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 8).fill(fill))
            .scaleEffect(pressed ? 0.98 : 1)
            .animation(.hover, value: hovering)
            .animation(.hover, value: pressed)
            .simultaneousGesture(
                DragGesture(minimumDistance: 0).updating($pressed) { _, state, _ in
                    state = true
                },
                including: enabled ? .all : .subviews
            )
    }
}

private extension View {
    func rowSurface(hovering: Bool, enabled: Bool = true) -> some View {
        modifier(RowSurface(hovering: hovering, enabled: enabled))
    }
}

// MARK: - List row button

/// Copy and delete look the same on every tab: they fade in when the row is hovered.
/// Under the pointer a button takes on its own colour — the red on delete says at once
/// that the button is not harmless.
private struct RowButton: View {
    let icon: String
    let title: String
    var tint: Color = .secondary
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(hovering ? tint : Color.secondary)
                .padding(3)
                .background(Circle().fill(hovering ? tint.opacity(0.15) : Color.clear))
        }
        .buttonStyle(.plain)
        .help(title)
        .animation(.hover, value: hovering)
        .onHover { hovering = $0 }
    }
}

// MARK: - Footer text button

/// The footer is set in small grey type, so the text does not look like a button on
/// its own. Hovering underlines it, brings it to the primary colour and changes the
/// pointer.
private struct FooterButton: View {
    let title: String
    var tint: Color = .secondary
    var disabled = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .underline(hovering)
                .foregroundStyle(disabled ? Color.secondary : (hovering ? Color.primary : tint))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
        .onHover { inside in
            guard !disabled else { return }
            hovering = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        // The tab may have switched out from under the pointer — restore the arrow.
        .onDisappear {
            if hovering {
                hovering = false
                NSCursor.pop()
            }
        }
    }
}

// MARK: - Close button

/// A red dot as in system windows: the cross fades in on hover.
private struct CloseButton: View {
    let action: () -> Void

    @State private var hovering = false

    private static let red = Color(red: 1.00, green: 0.37, blue: 0.34)

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(Self.red)
                    .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
                if hovering {
                    Image(systemName: "xmark")
                        .font(.system(size: 7, weight: .black))
                        .foregroundStyle(.black.opacity(0.55))
                }
            }
            .frame(width: 12, height: 12)
        }
        .buttonStyle(.plain)
        .animation(.hover, value: hovering)
        .onHover { hovering = $0 }
        .help("Close")
    }
}

// MARK: - Button over a screenshot

/// The same as `RowButton` but over an image: grey is lost there, so the icon is white
/// on a dark disc, and on hover the disc takes the colour of the action.
private struct ShotButton: View {
    let icon: String
    let title: String
    let tint: Color
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .foregroundStyle(.white, hovering ? AnyShapeStyle(tint) : AnyShapeStyle(.black.opacity(0.55)))
        }
        .buttonStyle(.plain)
        .help(title)
        .animation(.hover, value: hovering)
        .onHover { hovering = $0 }
    }
}

// MARK: - Screenshot cell

private struct ShotCell: View {
    let item: ScreenshotItem
    let isLatest: Bool
    let onOpen: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void
    let onReveal: () -> Void

    @EnvironmentObject private var screenshots: ScreenshotStore
    @EnvironmentObject private var state: AppState
    @State private var hovering = false

    private var captionStyle: AnyShapeStyle {
        if hovering || isLatest { return AnyShapeStyle(Color.primary) }
        return AnyShapeStyle(.tertiary)
    }

    /// "Today at 22:45"; yesterday's and older ones carry the date. A longer format
    /// would not fit under a cell 168 wide.
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = .current
        f.dateStyle = .short
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    /// The full date for the tooltip. Through a formatter of its own rather than
    /// `Date.formatted`, which builds one anew on every redraw of the cell.
    private static let fullStamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = .current
        f.dateStyle = .medium
        f.timeStyle = .medium
        return f
    }()

    var body: some View {
        VStack(spacing: 3) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let thumb = screenshots.thumbnail(for: item) {
                        Image(nsImage: thumb)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: "photo")
                            .font(.title3)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 128)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                // The radius is fixed: animating it rebuilds the blur every frame and
                // visibly stutters — the colour and the offset move instead.
                .shadow(color: .black.opacity(hovering ? 0.28 : 0), radius: 8, y: hovering ? 3 : 0)
                .overlay {
                    if isLatest {
                        // The same white line that outlines the notch on the open
                        // panel, but without its glow: the halo and the lift
                        // shadow shine into each other and both go muddy.
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.white, lineWidth: 0.6)
                    }
                }

                // A click opens and a drag copies — no gesture is left for delete,
                // which is why it lives as an icon.
                ShotButton(icon: "xmark.circle.fill", title: "Delete",
                           tint: .red, action: onDelete)
                    .padding(3)
                    .opacity(hovering ? 1 : 0)
                    .allowsHitTesting(hovering)
            }

            // The caption only gains contrast: the cell's lift has already said it is
            // under the pointer, and a fill on top of that signals nothing new.
            Text(Self.stamp.string(from: item.date))
                .font(.caption2)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .foregroundStyle(captionStyle)
        }
        .padding(4)
        // The same highlight as under a clipboard row: the tabs have to respond to the
        // pointer alike. The cell has no press state of its own — `RowSurface` does not
        // fit here, its gesture would take dragging away.
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(hovering ? Color.accentColor.opacity(0.16) : Color.clear)
        )
        .scaleEffect(hovering ? 1.03 : 1)
        .animation(.hover, value: hovering)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .pointingHand()
        .onTapGesture(perform: onOpen)
        .onDrag {
            guard let url = screenshots.dragURL(for: item),
                  let provider = NSItemProvider(contentsOf: url)
            else { return NSItemProvider() }
            return provider
        } preview: {
            if let thumb = screenshots.thumbnail(for: item) {
                Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fit).frame(width: 160)
            } else {
                Image(systemName: "photo")
            }
        }
        // The size left the caption — let it live on at least in the tooltip.
        // Copying by click was obvious, dragging was not, so it is spelled out.
        .help("\(item.sizeLabel) · \(Self.fullStamp.string(from: item.date))\nClick to open · drag to copy")
        .contextMenu {
            Button("Open") { onOpen() }
            Button("Copy") { onCopy() }
            Button("Reveal in Finder") { onReveal() }
            Divider()
            Button("Delete", role: .destructive, action: onDelete)
        }
    }
}

// MARK: - Note row

extension SnippetColor {
    /// System colours adapt to the light and dark themes on their own.
    var tint: Color {
        switch self {
        case .red:    return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green:  return .green
        case .blue:   return .blue
        case .purple: return .purple
        case .gray:   return .gray
        }
    }
}

private struct SnippetRow: View {
    @Binding var snippet: Snippet
    let onCopy: () -> Void
    let onDelete: () -> Void

    @EnvironmentObject private var state: AppState
    @State private var hovering = false
    @FocusState private var titleFocused: Bool

    private var isEditing: Bool { state.editingSnippet == snippet.id }

    var body: some View {
        HStack(spacing: 8) {
            if isEditing {
                VStack(alignment: .leading, spacing: 4) {
                    TextField("Title", text: $snippet.title)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .focused($titleFocused)
                    TextField("Value", text: $snippet.value)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout)

                    HStack(spacing: 5) {
                        ForEach(SnippetColor.allCases) { swatch in
                            Circle()
                                .fill(swatch.tint)
                                .frame(width: 13, height: 13)
                                .overlay(
                                    Circle().strokeBorder(
                                        Color.primary.opacity(snippet.color == swatch ? 0.85 : 0.15),
                                        lineWidth: snippet.color == swatch ? 2 : 0.5
                                    )
                                )
                                .contentShape(Circle())
                                .onTapGesture {
                                    // Tapping the selected swatch again clears the colour, so
                                    // no separate "no colour" button is needed.
                                    snippet.color = snippet.color == swatch ? nil : swatch
                                }
                        }
                    }
                    .help("Badge color")
                }
                .onAppear { titleFocused = true }
                .onSubmit { state.editingSnippet = nil }
                RowButton(icon: "checkmark.circle.fill", title: "Save", tint: .accentColor) {
                    state.editingSnippet = nil
                }
                RowButton(icon: "trash", title: "Delete", tint: .red, action: onDelete)
            } else {
                // The badge keeps its place even with no colour: otherwise notes with and
                // without one drift apart along the left edge and the list looks ragged.
                Circle()
                    .fill(snippet.color?.tint ?? .clear)
                    .frame(width: 7, height: 7)

                VStack(alignment: .leading, spacing: 2) {
                    Text(snippet.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(snippet.value.isEmpty ? "—" : snippet.value)
                        .font(.callout)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    RowButton(icon: "doc.on.doc", title: "Copy", tint: .accentColor, action: onCopy)
                    RowButton(icon: "pencil", title: "Edit", tint: .accentColor) {
                        state.editingSnippet = snippet.id
                    }
                    RowButton(icon: "xmark.circle.fill", title: "Delete", tint: .red, action: onDelete)
                }
                .opacity(hovering ? 1 : 0)
                .allowsHitTesting(hovering)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .rowSurface(hovering: hovering, enabled: !isEditing)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .pointingHand(enabled: !isEditing)
        .onTapGesture {
            guard !isEditing else { return }
            onCopy()
        }
        .contextMenu {
            Button("Copy", action: onCopy)
            Button("Edit") { state.editingSnippet = snippet.id }
            Button("Delete", role: .destructive, action: onDelete)
        }
    }
}

/// The panel outline: a rounded rectangle with the notch cut out of its top edge.
/// One single shape, so that the outline around the window and around the notch is
/// one continuous line.
struct PanelShape: Shape, InsettableShape {

    /// The notch in panel coordinates. When empty the shape degenerates into a plain
    /// rounded rectangle (the panel has not been shown yet, the size is unknown).
    var notch: CGRect
    var inset: CGFloat = 0

    private let corner: CGFloat = 14
    /// The rounding of the notch's bottom corners matches the system one by eye.
    private let notchCorner: CGFloat = 10

    /// The radii shrink along with the inset: otherwise the outline with an `inset` and
    /// the fill without one stop being concentric and the fill spills out at the corners.
    private var cornerInset: CGFloat { max(corner - inset, 0) }
    private var notchCornerInset: CGFloat { max(notchCorner - inset, 0) }

    func inset(by amount: CGFloat) -> PanelShape {
        PanelShape(notch: notch, inset: inset + amount)
    }

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: inset, dy: inset)

        // The cut-out has to fit entirely within the top edge: the panel is clamped to the
        // screen edge, and then the notch slides past its boundary — there is nothing to
        // draw from such a cut-out, the arcs would turn inside out.
        guard notch.width > 0, notch.height > 0,
              notch.minX > box.minX, notch.maxX < box.maxX
        else {
            return Path(roundedRect: box, cornerRadius: cornerInset, style: .continuous)
        }

        let topLeft = CGPoint(x: box.minX, y: box.minY)
        let notchTopLeft = CGPoint(x: notch.minX, y: box.minY)
        let notchBottomLeft = CGPoint(x: notch.minX, y: notch.maxY)
        let notchBottomRight = CGPoint(x: notch.maxX, y: notch.maxY)
        let notchTopRight = CGPoint(x: notch.maxX, y: box.minY)
        let topRight = CGPoint(x: box.maxX, y: box.minY)
        let bottomRight = CGPoint(x: box.maxX, y: box.maxY)
        let bottomLeft = CGPoint(x: box.minX, y: box.maxY)

        var path = Path()
        path.move(to: notchTopLeft)
        path.addArc(tangent1End: notchBottomLeft, tangent2End: notchBottomRight, radius: notchCornerInset)
        path.addArc(tangent1End: notchBottomRight, tangent2End: notchTopRight, radius: notchCornerInset)
        path.addLine(to: notchTopRight)
        path.addArc(tangent1End: topRight, tangent2End: bottomRight, radius: cornerInset)
        path.addArc(tangent1End: bottomRight, tangent2End: bottomLeft, radius: cornerInset)
        path.addArc(tangent1End: bottomLeft, tangent2End: topLeft, radius: cornerInset)
        path.addArc(tangent1End: topLeft, tangent2End: notchTopLeft, radius: cornerInset)
        path.closeSubpath()
        return path
    }
}

/// The timestamp in the clipboard list: "just now", "5 min. ago", "3 hr. ago".
enum RelativeStamp {

    static func text(for date: Date, now: Date) -> String {
        // Within the first minute the formatter would say "0 sec. ago" and change every second.
        guard now.timeIntervalSince(date) >= 60 else { return "just now" }
        return formatter.localizedString(for: date, relativeTo: now)
    }

    private static let formatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()
}
