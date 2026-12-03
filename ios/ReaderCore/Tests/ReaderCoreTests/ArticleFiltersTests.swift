import XCTest

@testable import ReaderCore

final class ArticleFiltersTests: XCTestCase {
  private func item(
    _ id: String, _ title: String, saved: String, progress: Double = 0, archived: Bool = false,
    collections: [String] = [], status: String = "ready", trashed: Bool = false
  ) -> ReadingItem {
    ReadingItem(
      id: id, title: title, status: status, capturedAt: saved, progress: progress,
      collections: collections, archived: archived,
      trashedAt: trashed ? "2026-12-01T00:00:00Z" : nil, assets: [])
  }
  // 230 words is a minute.
  private let facts: [String: ArticleFilters.Facts] = [
    "a": .init(source: "Example.com", words: 230 * 5, topics: ["language models"]),
    "b": .init(source: "news.test", words: 230 * 20, topics: ["Swift"]),
    "c": .init(source: nil, words: nil, topics: ["language model"]),
    "d": .init(source: "example.com", words: 230 * 8),
  ]
  private func lookup(_ item: ReadingItem) -> ArticleFilters.Facts { facts[item.id] ?? .init() }
  private var library: [ReadingItem] {
    [
      item("a", "Attention, Explained", saved: "2026-12-03", collections: ["AI"]),
      item("b", "Swift Concurrency", saved: "2026-12-02", progress: 0.4),
      item("c", "Économie des modèles", saved: "2026-12-04", collections: ["ai"]),
      item("d", "Done one", saved: "2026-12-01", progress: 1, archived: true),
      item("e", "Archived unread", saved: "2026-11-30", archived: true),
      item("f", "Read to the end, still in Library", saved: "2026-11-29", progress: 1),
      item("g", "Trashed", saved: "2026-12-05", trashed: true),
      item("h", "Still importing", saved: "2026-12-06", status: "processing"),
    ]
  }

  func testUnreadIsUnfinishedLibraryArticlesNewestFirst() {
    let ids = ArticleFilters.unread(library, facts: lookup).map(\.id)
    // Not archived, not read to the end, not trashed, prepared.
    XCTAssertEqual(ids, ["c", "a", "b"])
  }

  func testUnreadFiltersByCollectionTopicAndMinutes() {
    // Collection names ignore case.
    XCTAssertEqual(
      ArticleFilters.unread(library, collection: "ai", facts: lookup).map(\.id), ["c", "a"])
    // Topics match plurals: "language model" finds "language models" too.
    XCTAssertEqual(
      ArticleFilters.unread(library, topic: "Language Model", facts: lookup).map(\.id), ["c", "a"])
    // An unknown reading time (not downloaded) never passes a time limit.
    XCTAssertEqual(
      ArticleFilters.unread(library, maxMinutes: 10, facts: lookup).map(\.id), ["a"])
    // Blank names are no filter.
    XCTAssertEqual(
      ArticleFilters.unread(library, collection: "  ", topic: "", facts: lookup).map(\.id),
      ["c", "a", "b"])
  }

  func testUnreadShortestFirstPutsUnknownLengthsLastAndLimits() {
    XCTAssertEqual(
      ArticleFilters.unread(library, order: .shortest, facts: lookup).map(\.id), ["a", "b", "c"])
    XCTAssertEqual(
      ArticleFilters.unread(library, order: .shortest, limit: 2, facts: lookup).map(\.id),
      ["a", "b"])
    XCTAssertTrue(ArticleFilters.unread(library, limit: 0, facts: lookup).isEmpty)
  }

  func testFindCombinesCriteriaWithAllOrAny() {
    let short: [ArticleFilters.Criterion] = [.minutesAtMost(10), .sourceIs("EXAMPLE.COM")]
    XCTAssertEqual(
      ArticleFilters.find(library, criteria: short, matchAll: true, facts: lookup).map(\.id),
      ["a", "d"])
    let either: [ArticleFilters.Criterion] = [.titleContains("economie"), .doneReading(true)]
    XCTAssertEqual(
      ArticleFilters.find(library, criteria: either, matchAll: false, facts: lookup).map(\.id),
      ["c", "d"])
    // No criteria: every openable article.
    XCTAssertEqual(
      ArticleFilters.find(library, criteria: [], matchAll: true, facts: lookup).count, 6)
  }

  func testEachCriterion() {
    let a = library[0]
    let known = lookup(a)
    func check(_ criterion: ArticleFilters.Criterion) -> Bool {
      ArticleFilters.matches(criterion, a, known)
    }
    XCTAssertTrue(check(.titleContains("attention")))
    XCTAssertFalse(check(.titleContains("swift")))
    XCTAssertTrue(check(.sourceContains("example")))
    XCTAssertFalse(check(.sourceIs("example")))
    XCTAssertTrue(check(.inCollection("AI")))
    XCTAssertFalse(check(.inCollection("A")))
    XCTAssertTrue(check(.hasTopic("Language Models!")))
    XCTAssertFalse(check(.hasTopic("")))
    XCTAssertTrue(check(.minutesAtMost(5)))
    XCTAssertFalse(check(.minutesAtMost(4)))
    XCTAssertTrue(check(.minutesAtLeast(5)))
    XCTAssertFalse(check(.minutesAtLeast(6)))
    XCTAssertTrue(check(.archived(false)))
    XCTAssertTrue(check(.doneReading(false)))
    // Read to the end but still in the Library isn't Done Reading.
    XCTAssertFalse(ArticleFilters.isDone(library[5]))
    XCTAssertTrue(ArticleFilters.isDone(library[3]))
  }

  func testSortByTitleAndSavedBothWays() {
    let items = Array(library.prefix(3))
    XCTAssertEqual(
      ArticleFilters.sorted(items, by: .title, ascending: true, facts: lookup).map(\.id),
      ["a", "c", "b"])
    XCTAssertEqual(
      ArticleFilters.sorted(items, by: .title, ascending: false, facts: lookup).map(\.id),
      ["b", "c", "a"])
    XCTAssertEqual(
      ArticleFilters.sorted(items, by: .saved, ascending: true, facts: lookup).map(\.id),
      ["b", "a", "c"])
    // Unknown reading times stay last even longest first.
    XCTAssertEqual(
      ArticleFilters.sorted(items, by: .minutes, ascending: false, facts: lookup).map(\.id),
      ["b", "a", "c"])
  }

  func testSavedDateReadsServerTimesWithAndWithoutMilliseconds() {
    let whole = ArticleFilters.savedDate("2026-12-03T10:00:00Z")
    XCTAssertEqual(whole, Date(timeIntervalSince1970: 1_796_292_000))
    XCTAssertEqual(
      ArticleFilters.savedDate("2026-12-03T10:00:00.250Z"), whole?.addingTimeInterval(0.25))
    XCTAssertNil(ArticleFilters.savedDate(""))
  }

  func testPlainTextExport() {
    let text = ArticleFilters.plainText(
      title: "Synthetic title", source: "example.com", author: "A. Writer",
      link: URL(string: "https://example.com/a"), summary: " A short note. ",
      body: "First paragraph.\n\nSecond paragraph.")
    XCTAssertEqual(
      text,
      """
      Synthetic title
      example.com · A. Writer
      https://example.com/a

      AI-generated Reading Context: A short note.

      First paragraph.

      Second paragraph.
      """)
    // Nothing but a title: no empty lines or labels.
    XCTAssertEqual(
      ArticleFilters.plainText(
        title: "Brief", source: nil, author: " ", link: nil, summary: nil, body: "  "),
      "Brief")
  }
}
