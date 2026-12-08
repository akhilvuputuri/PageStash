import XCTest

@testable import ReaderCore

final class HighlightsTests: XCTestCase {
  typealias Span = HighlightAnchoring.Span
  private let created = Date(timeIntervalSince1970: 1_800_000_000)

  /// The page's indexed text as the page script sends it: no whitespace, UTF-16.
  private func page(_ text: String) -> [UInt16] {
    Array(text.utf16).filter { !HighlightAnchoring.isSpace($0) }
  }
  /// The span of the `occurrence`-th (0-based) appearance of `quote` in the indexed page.
  private func span(of quote: String, in page: [UInt16], occurrence: Int = 0) -> Span {
    let needle = self.page(quote)
    var found = -1
    var index = 0
    while index + needle.count <= page.count {
      if Array(page[index..<index + needle.count]) == needle {
        found += 1
        if found == occurrence { return Span(start: index, end: index + needle.count) }
      }
      index += 1
    }
    XCTFail("\(quote) not found")
    return Span(start: 0, end: 0)
  }
  private func slice(_ span: Span?, _ page: [UInt16]) -> String? {
    span.map { String(decoding: page[$0.start..<$0.end], as: UTF16.self) }
  }
  private func make(_ quote: String, _ span: Span, _ page: [UInt16], id: String = "h") -> Highlight
  {
    HighlightAnchoring.highlight(
      id: id, itemId: "item", quote: quote, span: span, page: page, createdAt: created)
  }

  func testAHighlightIsFoundAgainAfterReExtractionChangesTheTextAroundIt() {
    let before = page(
      "Intro paragraph.\n\nThe “quick” brown fox jumps over the lazy dog — twice.\n\nOutro.")
    let quote = "The “quick” brown fox jumps"
    let highlight = make(quote + "\n", span(of: quote, in: before), before)
    XCTAssertEqual(highlight.quote, "The “quick” brown fox jumps")
    XCTAssertEqual(highlight.prefix, "Introparagraph.")
    XCTAssertTrue(highlight.suffix.hasPrefix("overthelazydog"))
    // A new extraction: a paragraph added in front, different spacing, straight quotes, a soft
    // hyphen and a zero-width space inside the passage, and a different dash after it.
    let after = page(
      "A new standfirst the server now keeps.\n\nIntro  paragraph.\n<p>The \"quick\" brown fo\u{AD}x\u{200B} jumps over the lazy dog - twice.</p>"
    )
    let found = HighlightAnchoring.locate(highlight, in: after)
    XCTAssertEqual(slice(found, after), "The\"quick\"brownfo\u{AD}x\u{200B}jumps")
  }

  func testTypographyChangesDoNotMoveAHighlight() {
    // Font size, theme and width don't change the text, so the span is identical.
    let text = page("One two three. Four five six.")
    let highlight = make("Four five", span(of: "Four five", in: text), text)
    XCTAssertEqual(HighlightAnchoring.locate(highlight, in: text), span(of: "Four five", in: text))
    XCTAssertEqual(highlight.position, Double(span(of: "Four five", in: text).start) / Double(text.count))
  }

  func testARepeatedQuoteIsToldApartByItsContext() {
    let original = page(
      "Chapter one ends here. The end. Chapter two ends there. The end. Chapter three. The end.")
    let second = span(of: "The end.", in: original, occurrence: 1)
    let highlight = make("The end.", second, original)
    // Text added at the top moves every occurrence; position alone would pick the wrong one.
    let edited = page(
      "A very long new introduction that pushes everything down by quite a lot of characters indeed. "
        + "Chapter one ends here. The end. Chapter two ends there. The end. Chapter three. The end.")
    XCTAssertEqual(
      HighlightAnchoring.locate(highlight, in: edited),
      span(of: "The end.", in: edited, occurrence: 1))
  }

  func testIdenticalRepeatsFallBackToTheNearestPosition() {
    let text = page(String(repeating: "Same words again. ", count: 40))
    let target = span(of: "Same words again.", in: text, occurrence: 25)
    let highlight = make("Same words again.", target, text)
    XCTAssertEqual(HighlightAnchoring.locate(highlight, in: text), target)
  }

  func testEmojiInTheQuoteAndAtTheEdgeOfTheContext() {
    // 47 ASCII units then an emoji (two units): 48 units back from the quote starts inside it.
    let lead = String(repeating: "a", count: 46) + "👋🏽"
    let raw = lead + "Hello 👨‍👩‍👧 family, welcome. " + "😀" + String(repeating: "z", count: 47) + "🎉"
    let text = page(raw)
    let quote = "Hello 👨‍👩‍👧 family"
    let target = span(of: quote, in: text)
    let highlight = make(quote, target, text)
    XCTAssertFalse(highlight.prefix.contains("\u{FFFD}"))
    XCTAssertFalse(highlight.suffix.contains("\u{FFFD}"))
    XCTAssertTrue(highlight.prefix.hasSuffix("👋🏽"))
    XCTAssertLessThanOrEqual(highlight.prefix.utf16.count, HighlightAnchoring.contextLength)
    XCTAssertEqual(slice(HighlightAnchoring.locate(highlight, in: text), text), "Hello👨‍👩‍👧family")
    // Re-extracted with the emoji in front of it removed: still found.
    let edited = page("Hello 👨‍👩‍👧 family, welcome. 😀")
    XCTAssertEqual(slice(HighlightAnchoring.locate(highlight, in: edited), edited), "Hello👨‍👩‍👧family")
  }

  func testAQuoteNoLongerInTheArticleIsNotFound() {
    let text = page("Only this text.")
    let highlight = make("Only this", span(of: "Only this", in: text), text)
    XCTAssertNil(HighlightAnchoring.locate(highlight, in: page("Completely different now.")))
    let spans = HighlightAnchoring.locate([highlight], in: page("Completely different now."))
    XCTAssertTrue(spans.isEmpty)
  }

  func testOverlappingAndTouchingHighlightsMerge() {
    let located = [
      "a": Span(start: 10, end: 20), "b": Span(start: 25, end: 30), "c": Span(start: 40, end: 50),
      "d": Span(start: 60, end: 70),
    ]
    // Overlaps a, touches b's start; c and d stay.
    var result = HighlightAnchoring.merge(Span(start: 15, end: 25), with: located)
    XCTAssertEqual(result.span, Span(start: 10, end: 30))
    XCTAssertEqual(result.replaced, ["a", "b"])
    // Inside c only.
    result = HighlightAnchoring.merge(Span(start: 42, end: 44), with: located)
    XCTAssertEqual(result.span, Span(start: 40, end: 50))
    XCTAssertEqual(result.replaced, ["c"])
    // Clear of everything.
    result = HighlightAnchoring.merge(Span(start: 52, end: 55), with: located)
    XCTAssertEqual(result.span, Span(start: 52, end: 55))
    XCTAssertTrue(result.replaced.isEmpty)
    // Spanning c and d.
    result = HighlightAnchoring.merge(Span(start: 45, end: 65), with: located)
    XCTAssertEqual(result.span, Span(start: 40, end: 70))
    XCTAssertEqual(result.replaced, ["c", "d"])
  }

  func testMergedNotesKeepEveryNoteInOrder() {
    XCTAssertEqual(HighlightAnchoring.combinedNote(["First", nil, "  ", "Second\n"]), "First\n\nSecond")
    XCTAssertNil(HighlightAnchoring.combinedNote([nil, " "]))
  }

  func testHighlightsAreListedInReadingOrder() {
    let early = Highlight(
      id: "early", itemId: "i", quote: "x", prefix: "", suffix: "", position: 0.1, createdAt: created)
    let moved = Highlight(
      id: "moved", itemId: "i", quote: "y", prefix: "", suffix: "", position: 0.05,
      createdAt: created)
    let missing = Highlight(
      id: "missing", itemId: "i", quote: "z", prefix: "", suffix: "", position: 0.5,
      createdAt: created)
    // "moved" is now at 80 % of the page; "early" at 10 %; "missing" sorts by its old position.
    let ordered = HighlightAnchoring.ordered(
      [moved, missing, early],
      spans: ["early": Span(start: 10, end: 12), "moved": Span(start: 80, end: 81)], length: 100)
    XCTAssertEqual(ordered.map(\.id), ["early", "missing", "moved"])
  }

  func testMarkdownExportHasTheArticleNoteAndQuotesBetweenMarkers() {
    var withNote = Highlight(
      id: "1", itemId: "i", quote: "The first passage.", prefix: "", suffix: "", position: 0.1,
      createdAt: created)
    withNote.note = "Why it matters.\nSecond line."
    let plain = Highlight(
      id: "2", itemId: "i", quote: "Another one", prefix: "", suffix: "", position: 0.5,
      createdAt: created)
    let markdown = HighlightExport.markdown(
      title: "A Title\nOn Two Lines", source: URL(string: "https://example.com/a?b=1"),
      saved: Date(timeIntervalSince1970: 1_796_000_000), note: "  My view of it.  ",
      highlights: [withNote, plain], timeZone: TimeZone(identifier: "UTC")!)
    XCTAssertEqual(
      markdown,
      """
      # A Title On Two Lines

      - Source: <https://example.com/a?b=1>
      - Saved: 2026-11-30

      <!-- pagestash:highlights -->
      ## Note

      My view of it.

      ## Highlights

      > The first passage.

      Why it matters.
      Second line.

      > Another one

      <!-- /pagestash:highlights -->

      """)
    let empty = HighlightExport.markdown(
      title: "", source: nil, saved: nil, note: nil, highlights: [])
    XCTAssertEqual(
      empty,
      "# Untitled\n\n\(HighlightExport.sectionStart)\n## Highlights\n\nNo highlights.\n\n\(HighlightExport.sectionEnd)\n"
    )
  }

  func testExportFileNamesAreSafe() {
    XCTAssertEqual(HighlightExport.filename("What: a/b \"test\"?"), "What a b test.md")
    XCTAssertEqual(HighlightExport.filename("  ...  "), "Article.md")
    XCTAssertEqual(HighlightExport.filename(String(repeating: "x", count: 200)).count, 83)
  }

  // MARK: Storage

  private func store(_ items: [ReadingItem]) throws -> (LocalStore, URL) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = try LocalStore(root: root)
    try store.apply(LibraryPage(items: items, cursor: 1))
    return (store, root)
  }

  func testHighlightsAndArticleNotesAreStoredMergedAndRemovedWithTheArticle() throws {
    let item = ReadingItem(id: UUID().uuidString, title: "Noted", assets: [])
    let (store, root) = try store([item])
    defer { try? FileManager.default.removeItem(at: root) }
    let first = Highlight(
      id: "a", itemId: item.id, quote: "one", prefix: "", suffix: "", position: 0.1,
      note: "first note", createdAt: created)
    let second = Highlight(
      id: "b", itemId: item.id, quote: "two", prefix: "", suffix: "", position: 0.2,
      createdAt: created.addingTimeInterval(1))
    try store.saveHighlight(first)
    try store.saveHighlight(second)
    XCTAssertEqual(try store.highlights(item.id).map(\.id), ["a", "b"])
    // A merge replaces both in one save.
    let merged = Highlight(
      id: "c", itemId: item.id, quote: "one two", prefix: "", suffix: "", position: 0.1,
      note: "first note", createdAt: created)
    try store.saveHighlight(merged, replacing: ["a", "b"])
    XCTAssertEqual(try store.highlights(item.id), [merged])
    // Editing the note keeps the same highlight.
    var edited = merged
    edited.note = "changed"
    try store.saveHighlight(edited)
    XCTAssertEqual(try store.highlights(item.id).first?.note, "changed")
    try store.saveArticleNote("Whole article", for: item.id)
    XCTAssertEqual(try store.articleNote(item.id), "Whole article")
    try store.saveArticleNote("  \n", for: item.id)
    XCTAssertNil(try store.articleNote(item.id))
    try store.saveArticleNote("Again", for: item.id)
    // Survive removing the download and reopening the store.
    try store.removeDownload(item.id)
    let reopened = try LocalStore(root: root)
    XCTAssertEqual(try reopened.highlights(item.id).count, 1)
    XCTAssertEqual(try reopened.articleNote(item.id), "Again")
    try reopened.deleteHighlight("c")
    XCTAssertTrue(try reopened.highlights(item.id).isEmpty)
    try reopened.saveHighlight(edited)
    // Deleting the article removes them.
    try reopened.edit(item.id, ItemPatch(deleted: true))
    XCTAssertTrue(try reopened.highlights(item.id).isEmpty)
    XCTAssertNil(try reopened.articleNote(item.id))
    XCTAssertThrowsError(try reopened.saveHighlight(edited))
  }

  func testAServerDeletionRemovesHighlights() throws {
    var item = ReadingItem(id: UUID().uuidString, title: "Gone", assets: [])
    let (store, root) = try store([item])
    defer { try? FileManager.default.removeItem(at: root) }
    try store.saveHighlight(
      Highlight(
        id: "x", itemId: item.id, quote: "q", prefix: "", suffix: "", position: 0,
        createdAt: created))
    try store.saveArticleNote("note", for: item.id)
    item.deleted = true
    try store.apply(LibraryPage(items: [item], cursor: 2))
    XCTAssertTrue(try store.highlights(item.id).isEmpty)
    XCTAssertNil(try store.articleNote(item.id))
  }
}
