import XCTest

@testable import ReaderCore

final class ReadyNoticesTests: XCTestCase {
  func item(
    _ id: String, progress: Double = 0, archived: Bool = false, kind: String = "article",
    captured: String = "2026-12-08T09:00:00.000Z"
  ) -> ReadingItem {
    ReadingItem(
      id: id, title: "T \(id)", kind: kind, capturedAt: captured, progress: progress,
      archived: archived, assets: [])
  }
  let now = ISO8601DateFormatter().date(from: "2026-12-08T12:00:00Z")!

  func testOnlyNewlySavedArticlesAreAnnounced() {
    XCTAssertTrue(ReadyNotices.announces(item("a"), appActive: false, enabled: true, now: now))
    // An older unread article downloaded only now (room freed, download restored) isn't news.
    XCTAssertFalse(
      ReadyNotices.announces(
        item("a", captured: "2026-12-06T09:00:00Z"), appActive: false, enabled: true, now: now))
    XCTAssertFalse(
      ReadyNotices.announces(item("a", captured: ""), appActive: false, enabled: true, now: now))
  }

  func testOnlyUnreadLibraryArticlesFinishedInTheBackgroundAreAnnounced() {
    XCTAssertTrue(ReadyNotices.announces(item("a"), appActive: false, enabled: true, now: now))
    XCTAssertFalse(ReadyNotices.announces(item("a"), appActive: true, enabled: true, now: now))
    XCTAssertFalse(ReadyNotices.announces(item("a"), appActive: false, enabled: false, now: now))
    XCTAssertFalse(ReadyNotices.announces(item("a", progress: 0.2), appActive: false, enabled: true, now: now))
    XCTAssertFalse(ReadyNotices.announces(item("a", archived: true), appActive: false, enabled: true, now: now))
    XCTAssertFalse(ReadyNotices.announces(item("a", kind: "brief"), appActive: false, enabled: true, now: now))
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
