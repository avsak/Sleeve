import SwiftUI

struct ClipRow: View {
    let match: ClipMatch
    let index: Int
    let onCopy: (String) -> Void
    let onSave: () -> Void
    let onPreview: () -> Void

    @EnvironmentObject private var clipboard: ClipboardManager
    @State private var hovering = false
    @State private var icon: NSImage?
    private var item: ClipItem { match.item }

    private var excerpt: AttributedString {
        let text = item.text
        let first = match.ranges.first?.lowerBound ?? text.startIndex
        let start = text.index(first, offsetBy: -18, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(start, offsetBy: 180, limitedBy: text.endIndex) ?? text.endIndex
        func piece(_ range: Range<String.Index>) -> AttributedString {
            AttributedString(text[range].map { $0.isNewline ? " " : String($0) }.joined())
        }
        var result = AttributedString(start == text.startIndex ? "" : "…")
        var cursor = start
        for range in match.ranges where range.lowerBound < end {
            let stop = min(end, range.upperBound)
            var hit = piece(range.lowerBound..<stop)
            hit.backgroundColor = .yellow.opacity(0.35)
            result += piece(cursor..<range.lowerBound)
            result += hit
            cursor = stop
        }
        result += piece(cursor..<end)
        if end != text.endIndex { result += AttributedString("…") }
        return result
    }

    var body: some View {
        let kind = ClipKind(item.text)
        HStack(spacing: 9) {
            Group {
                if case .color(let rgb) = kind {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
                                    blue: Double(rgb & 255) / 255))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.2)))
                } else {
                    Image(systemName: kind.symbol).foregroundStyle(Color.accentColor)
                }
            }.frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(excerpt).font(.callout).lineLimit(2)
                HStack(spacing: 4) {
                    if let icon { Image(nsImage: icon).resizable().frame(width: 13, height: 13) }
                    if let name = item.sourceName { Text(verbatim: name + " ·") }
                    TimelineView(.periodic(from: .now, by: 60)) { ctx in
                        Text(stamp(at: ctx.date))
                    }
                }.lineLimit(1).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if hovering {
                Button(action: onSave) { Image(systemName: "note.text.badge.plus") }.help("Save to Notes")
                Button { clipboard.remove(item) } label: { Image(systemName: "trash") }.help("Delete")
            } else if index < 9 {
                Text("⌘\(index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
            }
            Button { clipboard.togglePin(item) } label: {
                Image(systemName: item.isPinned ? "pin.fill" : "pin")
                    .foregroundStyle(item.isPinned ? Color.accentColor : Color.secondary)
            }.help(item.isPinned ? "Unpin" : "Pin")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(hovering ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { onCopy(item.text) }
        .task(id: item.sourceBundle) {
            icon = item.sourceBundle.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
                .map { NSWorkspace.shared.icon(forFile: $0.path) }
        }
        .contextMenu {
            Button("Copy as Plain Text") { onCopy(item.text) }
            Button("Preview", action: onPreview)
            Button(item.isPinned ? "Unpin" : "Pin") { clipboard.togglePin(item) }
            Button("Save to Notes", action: onSave)
            if case .link(let url) = kind {
                Button("Open Link") { NSWorkspace.shared.open(url) }
            }
            if case .json = kind {
                Button("Copy Formatted JSON") {
                    if let text = ClipKind.formattedJSON(item.text) { onCopy(text) }
                }
            }
            Divider()
            Button("Delete", role: .destructive) { clipboard.remove(item) }
        }
    }

    private func stamp(at now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(item.date) / 60))
        if minutes == 0 { return "Just now" }
        if minutes < 60 { return "\(minutes) min ago" }
        if minutes < 1440 { return "\(minutes / 60) hr ago" }
        return "\(minutes / 1440) d ago"
    }
}
