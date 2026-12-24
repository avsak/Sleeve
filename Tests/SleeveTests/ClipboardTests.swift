import Foundation
import XCTest
@testable import Sleeve

final class ClipboardTests: XCTestCase {
    func testOlderHistoryLoadsUnpinned() throws {
        let data = Data(#"{"id":"11EE7CA2-7F50-4E0B-913D-D92242F9935D","text":"old","date":"2026-01-02T03:04:05Z"}"#.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let item = try decoder.decode(ClipItem.self, from: data)
        XCTAssertFalse(item.isPinned)
        XCTAssertNil(item.sourceBundle)
    }

    func testPinsSurviveLimitAndClear() {
        var items = (0..<20).map { ClipItem(text: String($0), date: Date(), pinned: $0 == 1 || $0 == 19) }
        items.trimHistory(to: 2)
        XCTAssertEqual(items.map(\.text), ["0", "1", "2", "19"])
        items.trimHistory(to: 0)
        XCTAssertEqual(items.map(\.text), ["1", "19"])
    }

    func testUnpinAtCapacityKeepsTheOldItem() {
        let old = ClipItem(text: "old", date: .distantPast, pinned: true)
        var items = [ClipItem(text: "new", date: Date()), old]
        items.togglePin(id: old.id)
        items.trimHistory(to: 1)
        XCTAssertEqual(items.first?.id, old.id)
        XCTAssertEqual(items.first?.isPinned, false)
    }

    @MainActor
    func testSwitchingTabsResetsSearchAndPreview() {
        let state = AppState()
        state.search = "old"
        state.selected = UUID()
        state.previewing = true
        state.tab = .snippets
        XCTAssertEqual(state.search, "")
        XCTAssertNil(state.selected)
        XCTAssertFalse(state.previewing)
    }

    func testSearchPrefersExactMatch() {
        let item = ClipItem(text: "GitHub gh café", date: Date())
        XCTAssertEqual(ClipMatch(item, query: "GH")?.ranges.map { String(item.text[$0]) }, ["gh"])
        XCTAssertEqual(ClipMatch(item, query: "gtb")?.ranges.count, 3)
        XCTAssertNotNil(ClipMatch(item, query: "cafe"))
        XCTAssertNil(ClipMatch(item, query: "zzz"))
    }

    func testContentKinds() {
        guard case .color(0xAA00FF) = ClipKind("#a0f"),
              case .link = ClipKind("https://example.com"),
              case .email = ClipKind("a@example.com"),
              case .json = ClipKind("[1,2]"),
              case .code = ClipKind("let x = 1"),
              case .text = ClipKind("file:///tmp/test") else { return XCTFail("Unexpected content type") }
        XCTAssertTrue(ClipKind.formattedJSON("[1,2]")?.contains("\n") == true)
        XCTAssertNil(ClipKind.formattedJSON("{bad}"))
    }
}
