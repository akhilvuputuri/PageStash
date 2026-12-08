import XCTest

@testable import ReaderCore

/// Snapshot-style checks of what the widgets show. The views themselves aren't rendered here.
final class ReadingWidgetTests: XCTestCase {
  typealias Article = ReadingWidget.Article
  func item(_ id: String, captured: String = "2026-11-01T00:00:00Z", progress: Double = 0)
    -> ReadingItem
  {
    ReadingItem(
      id: id, title: "Synthetic \(id)", status: "ready", capturedAt: captured, contentVersion: 1,
      progress: progress, archived: false, trashedAt: nil, assets: [])
  }
  func article(_ id: String, progress: Double = 0, minutes: Int? = nil) -> Article {
    Article(id: id, title: "Synthetic \(id)", source: "example.com", progress: progress,
      minutes: minutes)
  }
  let date = Date(timeIntervalSince1970: 1_000)

  func testSnapshotTakesPositionsWordCountsAndDropsTheCurrentFromUpNext() {
    let current = item("current", progress: 0.1)
    let upNext = [item("a"), item("current"), item("b")]
    let snapshot = ReadingWidget.snapshot(
      current: current, upNext: upNext, source: { _ in "example.com" },
      position: { $0.id == "current" ? 0.5 : 0 }, words: ["current": 2300, "a": 690],
      updated: date)
    XCTAssertEqual(snapshot.article, article("current", progress: 0.5, minutes: 5))
    XCTAssertEqual(snapshot.upNext, [article("a", minutes: 3), article("b")])
    XCTAssertEqual(snapshot.toRead, 3)
    XCTAssertTrue(snapshot.signedIn)
  }

  func testSnapshotKeepsAtMostTheUpNextLimitButCountsEverything() {
    let many = (0..<25).map { item("i\($0)") }
    let snapshot = ReadingWidget.snapshot(
      current: nil, upNext: many, source: { _ in nil }, position: { _ in 0 }, words: [:],
      updated: date)
    XCTAssertEqual(snapshot.upNext.count, ReadingWidget.upNextLimit)
    XCTAssertEqual(snapshot.toRead, 25)
  }

  func testMinutesMatchTheLibraryRowEstimate() {
    XCTAssertNil(ReadingWidget.minutesLeft(words: nil, position: 0))
    XCTAssertNil(ReadingWidget.minutesLeft(words: 0, position: 0))
    XCTAssertEqual(ReadingWidget.minutesLeft(words: 100, position: 0), 1)
    XCTAssertEqual(ReadingWidget.minutesLeft(words: 2300, position: 0), 10)
    XCTAssertEqual(ReadingWidget.minutesLeft(words: 2300, position: 0.75), 3)
    XCTAssertEqual(ReadingWidget.minutesLeft(words: 2300, position: 1), 10)
  }

  func testInProgressArticleLeadsAndNextStepsThroughUpNextThenWraps() {
    let snapshot = ReadingWidget.Snapshot(
      article: article("current", progress: 0.4, minutes: 12),
      upNext: [article("a", minutes: 4), article("b")], updated: date)
    let first = ReadingWidget.display(snapshot, cursor: nil)
    XCTAssertEqual(first.state, .continueReading)
    XCTAssertEqual(first.article?.id, "current")
    XCTAssertEqual(first.list.map(\.id), ["current", "a", "b"])
    XCTAssertTrue(first.canAdvance)
    XCTAssertEqual(first.inline, "3 to read · 12 min left")

    var cursor = ReadingWidget.advance(snapshot, cursor: nil)
    XCTAssertEqual(
      cursor, ReadingWidget.Cursor(lead: "current", leadProgress: 0.4, showing: "a"))
    let second = ReadingWidget.display(snapshot, cursor: cursor)
    XCTAssertEqual(second.state, .upNext)
    XCTAssertEqual(second.article?.id, "a")
    XCTAssertEqual(second.inline, first.inline, "Next changes only the article shown")
    cursor = ReadingWidget.advance(snapshot, cursor: cursor)
    XCTAssertEqual(ReadingWidget.display(snapshot, cursor: cursor).article?.id, "b")
    cursor = ReadingWidget.advance(snapshot, cursor: cursor)
    XCTAssertEqual(ReadingWidget.display(snapshot, cursor: cursor).article?.id, "current")
  }

  func testCursorIsIgnoredOnceTheLeadChangesOrItsArticleLeaves() {
    let before = ReadingWidget.Snapshot(
      article: article("current"), upNext: [article("a"), article("b")], updated: date)
    let cursor = ReadingWidget.advance(before, cursor: nil)
    // Another article was opened in the app: it leads again, whatever Next showed.
    let reopened = ReadingWidget.Snapshot(
      article: article("b"), upNext: [article("current"), article("a")], updated: date)
    XCTAssertEqual(ReadingWidget.display(reopened, cursor: cursor).article?.id, "b")
    // The article Next showed was finished: back to the lead.
    let finished = ReadingWidget.Snapshot(
      article: article("current"), upNext: [article("b")], updated: date)
    XCTAssertEqual(ReadingWidget.display(finished, cursor: cursor).article?.id, "current")
  }

  func testCursorIsIgnoredOnceTheSameLeadIsReadFurther() {
    let before = ReadingWidget.Snapshot(
      article: article("current", progress: 0.2), upNext: [article("a")], updated: date)
    let cursor = ReadingWidget.advance(before, cursor: nil)
    XCTAssertEqual(ReadingWidget.display(before, cursor: cursor).article?.id, "a")
    // The owner opened the same article in the app and read on: the widget returns to it.
    let readOn = ReadingWidget.Snapshot(
      article: article("current", progress: 0.5), upNext: [article("a")], updated: date)
    let display = ReadingWidget.display(readOn, cursor: cursor)
    XCTAssertEqual(display.article?.id, "current")
    XCTAssertEqual(display.state, .continueReading)
  }

  func testFinishButtonSaysArchiveForAnArticleNotStarted() {
    let snapshot = ReadingWidget.Snapshot(
      article: article("current", progress: 0.3), upNext: [article("a")], updated: date)
    XCTAssertEqual(ReadingWidget.display(snapshot, cursor: nil).finish, .done)
    let next = ReadingWidget.advance(snapshot, cursor: nil)
    let shown = ReadingWidget.display(snapshot, cursor: next)
    XCTAssertEqual(shown.article?.id, "a")
    XCTAssertEqual(shown.finish, .archive)
    XCTAssertEqual(shown.finish?.title, "Archive")
    XCTAssertEqual(shown.finish?.accessibilityLabel, "Archive without reading")
    XCTAssertEqual(ReadingWidget.Finish.done.title, "Done")
    XCTAssertNil(
      ReadingWidget.display(ReadingWidget.Snapshot(article: nil, updated: date), cursor: nil)
        .finish)
  }

  func testNothingInProgressShowsTheTopUpNextArticle() {
    let snapshot = ReadingWidget.Snapshot(
      article: nil, upNext: [article("a", minutes: 7)], updated: date)
    let display = ReadingWidget.display(snapshot, cursor: nil)
    XCTAssertEqual(display.state, .upNext)
    XCTAssertEqual(display.article?.id, "a")
    XCTAssertFalse(display.canAdvance)
    XCTAssertNil(ReadingWidget.advance(snapshot, cursor: nil))
    XCTAssertEqual(display.inline, "1 to read · next 7 min")
    let unknownLength = ReadingWidget.Snapshot(article: nil, upNext: [article("a")], updated: date)
    XCTAssertEqual(ReadingWidget.display(unknownLength, cursor: nil).inline, "1 to read")
  }

  func testEmptySignedOutAndNotSetUpStates() {
    let empty = ReadingWidget.display(
      ReadingWidget.Snapshot(article: nil, updated: date), cursor: nil)
    XCTAssertEqual(empty.state, .empty)
    XCTAssertNil(empty.article)
    XCTAssertEqual(empty.inline, "Nothing to read")
    let signedOut = ReadingWidget.display(
      ReadingWidget.Snapshot(article: nil, signedIn: false, updated: date), cursor: nil)
    XCTAssertEqual(signedOut.state, .signedOut)
    XCTAssertEqual(signedOut.inline, "Sign in to PageStash")
    XCTAssertNil(
      ReadingWidget.advance(
        ReadingWidget.Snapshot(
          article: article("x"), upNext: [article("y")], signedIn: false, updated: date),
        cursor: nil))
    XCTAssertEqual(ReadingWidget.display(nil, cursor: nil).state, .notSetUp)
  }

  func testListIsLimitedToTheRowsAsked() {
    let snapshot = ReadingWidget.Snapshot(
      article: nil, upNext: (0..<6).map { article("i\($0)") }, updated: date)
    XCTAssertEqual(
      ReadingWidget.display(snapshot, cursor: nil, listLength: 2).list.map(\.id), ["i0", "i1"])
    XCTAssertEqual(ReadingWidget.display(snapshot, cursor: nil).list.count, 4)
  }

  func testSnapshotsFromEarlierBuildsStillDecode() throws {
    let legacy = #"{"article":{"id":"x","title":"T","source":"s","progress":0.3},"updated":0}"#
    let snapshot = try JSONDecoder().decode(
      ReadingWidget.Snapshot.self, from: Data(legacy.utf8))
    XCTAssertEqual(snapshot.article?.id, "x")
    XCTAssertNil(snapshot.article?.minutes)
    XCTAssertEqual(snapshot.upNext, [])
    XCTAssertEqual(snapshot.toRead, 1)
    XCTAssertTrue(snapshot.signedIn)
    let roundTrip = try JSONDecoder().decode(
      ReadingWidget.Snapshot.self, from: JSONEncoder().encode(snapshot))
    XCTAssertEqual(roundTrip, snapshot)
  }

  func testSameContentIgnoresTheWriteTime() {
    let a = ReadingWidget.Snapshot(article: article("x"), updated: date)
    var b = a
    b.updated = Date(timeIntervalSince1970: 9_999)
    XCTAssertTrue(a.sameContent(as: b))
    XCTAssertFalse(a.sameContent(as: nil))
    b.upNext = [article("y")]
    XCTAssertFalse(a.sameContent(as: b))
  }
}

/// Widgets set to a filter or collection (8 December 2026).
final class WidgetFilterTests: XCTestCase {
  let date = Date(timeIntervalSince1970: 1_000)
  func item(_ id: String, progress: Double = 0, collections: [String] = []) -> ReadingItem {
    ReadingItem(
      id: id, title: "Synthetic \(id)", status: "ready", capturedAt: "2026-11-01T00:00:00Z",
      contentVersion: 1, progress: progress, collections: collections, archived: false,
      trashedAt: nil, assets: [])
  }

  func snapshot() -> ReadingWidget.Snapshot {
    let current = item("current", progress: 0.3, collections: ["Work"])
    let upNext = [
      item("fav", collections: ["Home"]), item("short"), item("work", collections: ["Work"]),
      item("started", progress: 0.2),
    ]
    return ReadingWidget.snapshot(
      current: current, upNext: upNext, source: { _ in "example.com" },
      position: { $0.progress }, words: ["short": 690, "current": 9000, "work": 9000],
      favourites: ["fav", "started"], collections: ["Home", "Work"], updated: date)
  }

  func testEachChoiceGetsItsOwnRankedList() {
    let snapshot = snapshot()
    XCTAssertEqual(snapshot.collections, ["Home", "Work"])
    let favourites = snapshot.selecting(.quick(.favourites))
    XCTAssertNil(favourites.article, "The article in progress isn't a favourite")
    XCTAssertEqual(favourites.upNext.map(\.id), ["fav", "started"])
    XCTAssertEqual(favourites.toRead, 2)
    // Unread means not started (synced progress), as the Library chip has it.
    XCTAssertEqual(snapshot.selecting(.quick(.unread)).upNext.map(\.id), ["fav", "short", "work"])
    // Under 10 minutes needs a known length.
    XCTAssertEqual(snapshot.selecting(.quick(.short)).upNext.map(\.id), ["short"])
    let work = snapshot.selecting(.collection("Work"))
    XCTAssertEqual(work.article?.id, "current", "The article in progress leads its collection")
    XCTAssertEqual(work.upNext.map(\.id), ["work"])
    XCTAssertEqual(work.toRead, 2)
    XCTAssertEqual(snapshot.selecting(.all), snapshot)
  }

  func testDisplayUsesTheFilterAndSaysWhenNothingMatches() {
    let snapshot = snapshot()
    let work = ReadingWidget.display(snapshot, cursor: nil, filter: .collection("Work"))
    XCTAssertEqual(work.state, .continueReading)
    XCTAssertEqual(work.list.map(\.id), ["current", "work"])
    XCTAssertEqual(work.filter, .collection("Work"))
    XCTAssertEqual(work.inline, "2 to read · 28 min left")
    let gone = ReadingWidget.display(snapshot, cursor: nil, filter: .collection("Removed"))
    XCTAssertEqual(gone.state, .noMatches)
    XCTAssertEqual(gone.inline, "Nothing to read in Removed")
    XCTAssertNil(ReadingWidget.display(snapshot, cursor: nil).filter)
    let signedOut = ReadingWidget.Snapshot(article: nil, signedIn: false, updated: date)
    XCTAssertEqual(
      ReadingWidget.display(signedOut, cursor: nil, filter: .quick(.unread)).state, .signedOut)
  }

  func testNextStepsThroughTheFilteredList() {
    let snapshot = snapshot()
    let cursor = ReadingWidget.advance(snapshot, cursor: nil, filter: .quick(.favourites))
    XCTAssertEqual(cursor?.showing, "started")
    let shown = ReadingWidget.display(snapshot, cursor: cursor, filter: .quick(.favourites))
    XCTAssertEqual(shown.article?.id, "started")
  }

  func testKeysRoundTripAndChoicesListCollectionsLast() {
    for filter in WidgetFilter.choices(collections: ["Home", "A: B"]) {
      XCTAssertEqual(WidgetFilter(key: filter.key), filter)
    }
    XCTAssertNil(WidgetFilter(key: "collection:"))
    XCTAssertNil(WidgetFilter(key: "bogus"))
    XCTAssertEqual(
      WidgetFilter.choices(collections: ["Home"]).map(\.title),
      ["All Articles", "Favourites", "Unread", "Under 10 min", "Home"])
    XCTAssertEqual(
      ReadingWidget.collectionNames([
        item("a", collections: ["b", "A"]), item("c", collections: ["b"]),
      ]), ["A", "b"])
  }

  func testFilteredListsRoundTripAndOlderSnapshotsHaveNone() throws {
    let snapshot = snapshot()
    let decoded = try JSONDecoder().decode(
      ReadingWidget.Snapshot.self, from: JSONEncoder().encode(snapshot))
    XCTAssertEqual(decoded, snapshot)
    let legacy = #"{"article":{"id":"x","title":"T","source":"s","progress":0.3},"updated":0}"#
    let old = try JSONDecoder().decode(ReadingWidget.Snapshot.self, from: Data(legacy.utf8))
    XCTAssertEqual(old.filtered, [:])
    XCTAssertEqual(ReadingWidget.display(old, cursor: nil, filter: .quick(.favourites)).state, .noMatches)
  }
}
