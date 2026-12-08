import XCTest

@testable import ReaderCore

final class ReadyNoticesTests: XCTestCase {
  func item(_ id: String, progress: Double = 0, archived: Bool = false, kind: String = "article")
    -> ReadingItem
  {
    ReadingItem(id: id, title: "T \(id)", kind: kind, progress: progress, archived: archived, assets: [])
  }

  func testOnlyUnreadLibraryArticlesFinishedInTheBackgroundAreAnnounced() {
    XCTAssertTrue(ReadyNotices.announces(item("a"), appActive: false, enabled: true))
    XCTAssertFalse(ReadyNotices.announces(item("a"), appActive: true, enabled: true))
    XCTAssertFalse(ReadyNotices.announces(item("a"), appActive: false, enabled: false))
    XCTAssertFalse(ReadyNotices.announces(item("a", progress: 0.2), appActive: false, enabled: true))
    XCTAssertFalse(ReadyNotices.announces(item("a", archived: true), appActive: false, enabled: true))
    XCTAssertFalse(ReadyNotices.announces(item("a", kind: "brief"), appActive: false, enabled: true))
  }

  func testOneArticleOpensItAndSeveralMakeOneSummary() {
    XCTAssertNil(ReadyNotices.notice(for: []))
    let one = ReadyNotices.notice(for: [.init(id: "a", title: "  A   calm\nlibrary ")])
    XCTAssertEqual(
      one, .init(identifier: "ready:a", title: "Ready to read", body: "A calm library", itemID: "a"))
    let two = ReadyNotices.notice(for: [
      .init(id: "a", title: "First"), .init(id: "b", title: "Second"), .init(id: "a", title: "First"),
    ])
    XCTAssertEqual(two?.title, "2 articles ready to read")
    XCTAssertEqual(two?.body, "“First” and “Second”")
    XCTAssertNil(two?.itemID, "A summary opens the Library")
    let many = ReadyNotices.notice(for: (1...5).map { .init(id: "\($0)", title: "Title \($0)") })
    XCTAssertEqual(many?.body, "“Title 1”, “Title 2” and 3 more")
    XCTAssertEqual(many?.identifier, "ready:1+4")
    XCTAssertEqual(ReadyNotices.notice(for: [.init(id: "x", title: " ")])?.body, "Untitled article")
  }
}
