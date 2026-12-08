import Combine
import ReaderCore
import WebKit
import XCTest

@testable import OfflineReader

/// The highlights page script and `ReaderHighlighter`, run in a real WKWebView with page
/// JavaScript off, as in the reader. The selection is set from a test script, since the system's
/// selection menu can't be driven here.
@MainActor final class HighlightScriptTests: XCTestCase {
  private final class Loader: NSObject, WKNavigationDelegate {
    var loaded: (() -> Void)?
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded?() }
  }
  private let loader = Loader()

  private func makeWeb() -> ReaderWebView {
    let configuration = WKWebViewConfiguration()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = false
    let web = ReaderWebView(
      frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: configuration)
    web.navigationDelegate = loader
    return web
  }
  private func load(_ web: WKWebView, _ html: String) async {
    let done = expectation(description: "loaded")
    loader.loaded = { done.fulfill() }
    web.loadHTMLString(html, baseURL: nil)
    await fulfillment(of: [done], timeout: 30)
    loader.loaded = nil
  }
  private func run(_ web: WKWebView, _ script: String) async throws -> Any? {
    try await withCheckedThrowingContinuation { continuation in
      web.evaluateJavaScript(script) { value, error in
        if let error {
          continuation.resume(throwing: error)
        } else {
          continuation.resume(returning: value)
        }
      }
    }
  }
  private func page(_ web: WKWebView, _ parameters: [String: Any]) async throws -> Any? {
    try await run(web, ReaderHighlighter.script(parameters))
  }
  /// Selects characters `from..<to` of the element's first text node.
  private func select(_ web: WKWebView, _ id: String, _ from: Int, _ to: Int) async throws {
    _ = try await run(
      web,
      "(() => { const t = document.getElementById('\(id)').firstChild; getSelection().setBaseAndExtent(t, \(from), t, \(to)); return true; })()"
    )
  }
  private func waitFor(_ predicate: @escaping @MainActor () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(30)
    while ContinuousClock.now < deadline {
      if predicate() { return }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    XCTFail("Timed out")
  }

  private let article = """
    <html><body>
    <p id="a">Hello 👋🏽 world, the same phrase.</p>
    <p id="b">Then   the same phrase again,
    with a line break.</p>
    <p id="c">Family 👨‍👩‍👧 at the end.</p>
    </body></html>
    """

  func testTheScriptIndexesSelectsPaintsAndHitsInTheSameUTF16TextAsReaderCore() async throws {
    let web = makeWeb()
    await load(web, article)
    let result = try await page(web, ["mode": "text"]) as? [String: Any]
    let text = try XCTUnwrap(result?["text"] as? String)
    XCTAssertEqual(
      text,
      "Hello👋🏽world,thesamephrase.Thenthesamephraseagain,withalinebreak.Family👨‍👩‍👧attheend.")
    XCTAssertEqual(result?["paints"] as? Bool, true, "The iOS 27 simulator has CSS highlights")
    let units = Array(text.utf16)

    // "the same phrase" in the second paragraph (after "Then   ").
    try await select(web, "b", 7, 22)
    let selection = try await page(web, ["mode": "selection"]) as? [String: Any]
    let start = try XCTUnwrap((selection?["start"] as? NSNumber)?.intValue)
    let end = try XCTUnwrap((selection?["end"] as? NSNumber)?.intValue)
    XCTAssertEqual(selection?["text"] as? String, "the same phrase")
    XCTAssertEqual(String(decoding: units[start..<end], as: UTF16.self), "thesamephrase")
    let cleared = try await run(web, "getSelection().isCollapsed || getSelection().rangeCount === 0")
    XCTAssertEqual(cleared as? Bool, true)

    // The anchor finds the second occurrence again, not the first.
    let span = HighlightAnchoring.Span(start: start, end: end)
    let highlight = HighlightAnchoring.highlight(
      id: "h1", itemId: "i", quote: "the same phrase", span: span, page: units, createdAt: Date())
    XCTAssertEqual(HighlightAnchoring.locate(highlight, in: units), span)

    // An emoji selection: offsets agree with Swift's UTF-16 view.
    try await select(web, "c", 0, 15)
    let family = try await page(web, ["mode": "selection"]) as? [String: Any]
    let familyStart = try XCTUnwrap((family?["start"] as? NSNumber)?.intValue)
    let familyEnd = try XCTUnwrap((family?["end"] as? NSNumber)?.intValue)
    XCTAssertEqual(
      String(decoding: units[familyStart..<familyEnd], as: UTF16.self), "Family👨‍👩‍👧")

    let painted = try await page(
      web, ["mode": "paint", "spans": [["h1", start, end], ["h2", familyStart, familyEnd]]])
    XCTAssertEqual(painted as? Int, 2)
    let size = try await run(web, "CSS.highlights.get('reader-highlight').size")
    XCTAssertEqual(size as? Int, 2)
    let quote = try await page(web, ["mode": "textOf", "start": start, "end": end])
    XCTAssertEqual(quote as? String, "the same phrase")

    // A point inside the painted phrase names it; a point in the first paragraph doesn't.
    let box = try await run(
      web,
      "(() => { const t = document.getElementById('b').firstChild; const r = document.createRange(); r.setStart(t, 12); r.setEnd(t, 13); const b = r.getBoundingClientRect(); return [b.left + b.width / 2, b.top + b.height / 2]; })()"
    ) as? [Double]
    let point = try XCTUnwrap(box)
    let hit = try await page(web, ["mode": "hit", "x": point[0], "y": point[1]])
    XCTAssertEqual(hit as? String, "h1")
    let miss = try await page(web, ["mode": "hit", "x": 2, "y": 2])
    XCTAssertTrue(miss == nil || miss is NSNull)
    let scrolled = try await page(
      web, ["mode": "scroll", "id": "h2", "top": 0, "bottom": 0, "smooth": false])
    XCTAssertEqual(scrolled as? Bool, true)

    // Clearing paints nothing.
    _ = try await page(web, ["mode": "paint", "spans": [] as [Any]])
    let none = try await run(web, "CSS.highlights.has('reader-highlight')")
    XCTAssertEqual(none as? Bool, false)
  }

  /// The painted ranges' text, whitespace collapsed; empty ranges are left out.
  private func paintedText(_ web: WKWebView) async throws -> [String] {
    let value = try await run(
      web,
      "Array.from(CSS.highlights.get('reader-highlight') || []).filter(r => !r.collapsed).map(r => r.toString().replace(/\\s+/g, ' ').trim())"
    )
    return value as? [String] ?? []
  }
  private func center(_ web: WKWebView, _ selector: String) async throws -> [Double] {
    let value = try await run(
      web,
      "(() => { const b = document.querySelector('\(selector)').getBoundingClientRect(); return [b.left + b.width / 2, b.top + b.height / 2]; })()"
    )
    return try XCTUnwrap(value as? [Double])
  }

  /// Update after review, 8 December 2026: Show Original sets the phase before it sends the
  /// script that restores the original nodes; a highlight across a link, emphasis and two
  /// paragraphs must be drawn again after that, not before. A tap on the link inside a highlight
  /// never names the highlight.
  func testAHighlightAcrossNodesReturnsAfterShowOriginalAndItsLinkStaysALink() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try LocalStore(root: root)
    let item = ReadingItem(id: UUID().uuidString, title: "Translated", assets: [])
    try store.apply(LibraryPage(items: [item], cursor: 1))
    let web = makeWeb()
    let highlighter = ReaderHighlighter()
    let phases = CurrentValueSubject<ReaderTranslator.Phase, Never>(.original)
    web.highlighter = highlighter
    highlighter.attach(web)
    highlighter.prepare(itemID: item.id, store: store, phases: phases.eraseToAnyPublisher())
    await load(
      web,
      """
      <html><body><p id="t">Read <a id="link" href="https://example.com/x">the linked words</a> and <em id="em">more text</em> here.</p>
      <p id="u">Second paragraph follows.</p></body></html>
      """)
    highlighter.pageLoaded()
    try await waitFor { highlighter.canHighlightSelection }
    _ = try await run(
      web,
      "(() => { getSelection().setBaseAndExtent(document.getElementById('t').firstChild, 0, document.getElementById('u').firstChild, 6); return true; })()"
    )
    highlighter.highlightSelection(addingNote: false)
    try await waitFor { highlighter.highlights.count == 1 }
    let quote = "Read the linked words and more text here. Second"
    XCTAssertEqual(highlighter.highlights.first?.quote, quote)
    let painted = try await paintedText(web)
    XCTAssertEqual(painted, [quote])

    // The link inside the highlight is not a hit; the emphasis inside it is.
    let link = try await center(web, "#link")
    let onLink = try await page(web, ["mode": "hit", "x": link[0], "y": link[1]])
    XCTAssertTrue(onLink == nil || onLink is NSNull)
    let emphasis = try await center(web, "#em")
    let onEmphasis = try await page(web, ["mode": "hit", "x": emphasis[0], "y": emphasis[1]])
    XCTAssertEqual(onEmphasis as? String, highlighter.highlights.first?.id)

    // Translate both paragraphs, then Show Original in the translator's order: phase first,
    // then the restoring script.
    phases.send(.translated)
    _ = try await run(web, ReaderTranslator.script(["mode": "extract"]))
    _ = try await run(
      web,
      ReaderTranslator.script([
        "mode": "apply", "lang": "fr", "top": 0,
        "items": [[0, "Lisez les mots liés et plus de texte ici."], [1, "Le deuxième paragraphe suit."]],
      ]))
    phases.send(.original)
    web.evaluateJavaScript(ReaderTranslator.script(["mode": "original", "top": 0]), completionHandler: nil)
    var restored: [String] = []
    let deadline = ContinuousClock.now + .seconds(10)
    while ContinuousClock.now < deadline {
      restored = try await paintedText(web)
      if restored == [quote] { break }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    XCTAssertEqual(restored, [quote])
  }

  /// Follow-up from review, 8 December 2026: a tap on an image inside a highlight opens the
  /// image viewer, so the script names no highlight there.
  func testATapOnAnImageInsideAHighlightIsNotAHit() async throws {
    let web = makeWeb()
    await load(
      web,
      """
      <html><body><p id="p">Before <img id="pic" style="width:60px;height:60px" src="data:image/gif;base64,R0lGODlhAQABAAAAACw="> after the image.</p></body></html>
      """)
    let result = try await page(web, ["mode": "text"]) as? [String: Any]
    let text = try XCTUnwrap(result?["text"] as? String)
    _ = try await page(web, ["mode": "paint", "spans": [["h", 0, text.utf16.count]]])
    let image = try await center(web, "#pic")
    let onImage = try await page(web, ["mode": "hit", "x": image[0], "y": image[1]])
    XCTAssertTrue(onImage == nil || onImage is NSNull)
    let words = try await run(
      web,
      "(() => { const t = document.getElementById('p').lastChild; const r = document.createRange(); r.setStart(t, 2); r.setEnd(t, 3); const b = r.getBoundingClientRect(); return [b.left + b.width / 2, b.top + b.height / 2]; })()"
    ) as? [Double]
    let point = try XCTUnwrap(words)
    let onText = try await page(web, ["mode": "hit", "x": point[0], "y": point[1]])
    XCTAssertEqual(onText as? String, "h")
  }

  /// Opening an Ask Your Library source at its cited passage (8 December 2026): the highlighter
  /// takes the request for its article, finds the passage once the page's text is in, and draws
  /// and scrolls to it once the saved position is restored; a passage that isn't there leaves a
  /// notice and draws nothing.
  func testACitedPassageIsDrawnAfterTheRestoreAndAMissingOneIsReported() async throws {
    let filler = (1...40).map { "<p>Filler paragraph number \($0) about nothing in particular.</p>" }
      .joined()
    let html =
      "<html><body>\(filler)<p id=\"cited\">Heat pumps move heat with a refrigerant loop.</p>\(filler)</body></html>"

    let web = makeWeb()
    let highlighter = ReaderHighlighter()
    web.highlighter = highlighter
    highlighter.attach(web)
    ReaderHighlighter.requestCitation(
      itemID: "cited-item", passage: "Heat pumps move heat\n\nwith a refrigerant loop.",
      answer: "A refrigerant loop.")
    highlighter.prepare(itemID: "cited-item", store: nil, translator: ReaderTranslator())
    await load(web, html)
    highlighter.pageLoaded()
    try await waitFor { highlighter.canPaint != nil }
    let early = try await run(web, "CSS.highlights.has('reader-cited')")
    XCTAssertEqual(early as? Bool, false, "Nothing is drawn before the saved position is restored")
    highlighter.restoredPosition()
    var drawn: [String] = []
    let deadline = ContinuousClock.now + .seconds(10)
    while ContinuousClock.now < deadline {
      drawn =
        try await run(
          web, "Array.from(CSS.highlights.get('reader-cited') || []).map(r => r.toString())")
        as? [String] ?? []
      if !drawn.isEmpty { break }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    XCTAssertEqual(drawn, ["Heat pumps move heat with a refrigerant loop."])
    XCTAssertNil(highlighter.citationNotice)
    // The scroll may be smooth (Reduce Motion off): wait for it to move.
    var scrolled = 0.0
    let scrollDeadline = ContinuousClock.now + .seconds(5)
    while ContinuousClock.now < scrollDeadline, scrolled == 0 {
      scrolled = try await run(web, "window.scrollY") as? Double ?? 0
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    XCTAssertGreaterThan(scrolled, 0)

    // Another article, whose text doesn't contain the passage.
    let other = makeWeb()
    let missing = ReaderHighlighter()
    other.highlighter = missing
    missing.attach(other)
    ReaderHighlighter.requestCitation(
      itemID: "other-item", passage: "A sentence that is nowhere in this page at all.", answer: "")
    missing.prepare(itemID: "other-item", store: nil, translator: ReaderTranslator())
    await load(other, html)
    missing.pageLoaded()
    try await waitFor { missing.citationNotice != nil }
    missing.restoredPosition()
    let none = try await run(other, "CSS.highlights.has('reader-cited')")
    XCTAssertEqual(none as? Bool, false)
  }

  func testHighlighterSavesMergesAndReFindsAfterReExtraction() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try LocalStore(root: root)
    let item = ReadingItem(id: UUID().uuidString, title: "Highlights", assets: [])
    try store.apply(LibraryPage(items: [item], cursor: 1))

    let web = makeWeb()
    let highlighter = ReaderHighlighter()
    web.highlighter = highlighter
    highlighter.attach(web)
    highlighter.prepare(itemID: item.id, store: store, translator: ReaderTranslator())
    await load(web, article)
    highlighter.pageLoaded()
    try await waitFor { highlighter.canHighlightSelection }

    // "the same" in the second paragraph, with Add Note.
    try await select(web, "b", 7, 15)
    highlighter.highlightSelection(addingNote: true)
    try await waitFor { highlighter.highlights.count == 1 }
    XCTAssertEqual(highlighter.noteEditor?.quote, "the same")
    let first = try XCTUnwrap(highlighter.highlights.first)
    highlighter.saveNote("  A note.  ", for: first.id)
    XCTAssertEqual(try store.highlights(item.id).first?.note, "A note.")

    // "same phrase again" overlaps it: one highlight covering both, keeping the note.
    try await select(web, "b", 11, 29)
    highlighter.highlightSelection(addingNote: false)
    try await waitFor { highlighter.highlights.first?.quote == "the same phrase again," }
    let stored = try store.highlights(item.id)
    XCTAssertEqual(stored.count, 1)
    XCTAssertEqual(stored.first?.note, "A note.")
    XCTAssertEqual(stored.first?.quote, "the same phrase again,")
    let size = try await run(web, "CSS.highlights.get('reader-highlight').size")
    XCTAssertEqual(size as? Int, 1)

    // A re-extracted version: a new paragraph in front, other spacing and markup.
    await load(
      web,
      """
      <html><body><p>A new standfirst.</p><p>Hello 👋🏽 world, <em>the same</em> phrase.</p>
      <div>Then the same phrase again, with a line break.</div><p>Family 👨‍👩‍👧 at the end.</p></body></html>
      """)
    highlighter.pageLoaded()
    let id = try XCTUnwrap(stored.first?.id)
    try await waitFor { highlighter.isLocated(id) }
    let painted = try await run(web, "CSS.highlights.get('reader-highlight').size")
    XCTAssertEqual(painted as? Int, 1)

    let markdown = highlighter.markdown(for: item, note: "Whole article")
    XCTAssertTrue(markdown.contains("> the same phrase again,\n\nA note."))
    XCTAssertTrue(markdown.contains("## Note\n\nWhole article"))

    // Undo puts a removed highlight back, found in the page again.
    let undo = UndoManager()
    highlighter.undoManager = undo
    highlighter.remove(id)
    XCTAssertTrue(try store.highlights(item.id).isEmpty)
    XCTAssertTrue(highlighter.highlights.isEmpty)
    XCTAssertEqual(undo.undoActionName, "Remove Highlight")
    undo.undo()
    XCTAssertEqual(try store.highlights(item.id).map(\.id), [id])
    XCTAssertTrue(highlighter.isLocated(id))
  }
}
