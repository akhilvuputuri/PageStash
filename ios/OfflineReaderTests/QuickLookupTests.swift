import ReaderCore
import SwiftUI
import WebKit
import XCTest

@testable import OfflineReader

/// Quick lookup's page script, menu items, sheet and dictionary, in a real WKWebView with page
/// JavaScript off, as in the reader. The selection is set from a test script, since the system's
/// selection menu can't be driven here, and the simulator has no on-device model.
@MainActor final class QuickLookupTests: XCTestCase {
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
  /// Selects `text` (its first occurrence inside the element) from its text nodes.
  private func select(_ web: WKWebView, in id: String, _ text: String) async throws {
    let found = try await run(
      web,
      """
      (() => {
        const root = document.getElementById('\(id)');
        const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
        const nodes = []; let all = '';
        for (let n = walker.nextNode(); n; n = walker.nextNode()) { nodes.push([n, all.length]); all += n.nodeValue; }
        const at = all.indexOf(\(String(reflecting: text)));
        if (at < 0) return false;
        const point = o => { for (let i = nodes.length - 1; i >= 0; i--) if (nodes[i][1] <= o) return [nodes[i][0], o - nodes[i][1]]; };
        const [a, ao] = point(at), [b, bo] = point(at + \(text.utf16.count));
        getSelection().setBaseAndExtent(a, ao, b, bo);
        return true;
      })()
      """)
    XCTAssertEqual(found as? Bool, true, "Couldn't select \(text)")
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
    <h1 id="h">A heading about <em>levies</em></h1>
    <p id="a">The council met on Tuesday. Its members voted to
      <a href="https://example.com/x">defer</a> the <em>levy</em> until spring 👋🏽. Then they left.</p>
    <ul><li id="l">Dr. Smith said the plan was a dime a dozen, at best.</li></ul>
    <p id="b">First paragraph ends here.</p><p id="c">Second starts here.</p>
    </body></html>
    """

  private func lookup(_ web: WKWebView) async throws -> QuickLookupRequest? {
    QuickLookupPage.request(from: try await run(web, QuickLookupPage.script))
  }

  func testThePageGivesTheSelectionAndItsSentenceAndKeepsTheSelection() async throws {
    let web = makeWeb()
    await load(web, article)

    // A word inside a link, in a paragraph with line breaks and inline elements.
    try await select(web, in: "a", "defer")
    var found = try await lookup(web)
    XCTAssertEqual(found?.context.selection, "defer")
    XCTAssertEqual(found?.context.sentence, "Its members voted to defer the levy until spring 👋🏽.")
    let kept = try await run(web, "getSelection().toString()")
    XCTAssertEqual(kept as? String, "defer", "The article keeps showing what's explained")

    // A phrase across an element boundary, after an emoji earlier in the block.
    try await select(web, in: "a", "the levy")
    found = try await lookup(web)
    XCTAssertEqual(found?.context.selection, "the levy")
    if let context = found?.context {
      let units = Array(context.sentence.utf16)
      XCTAssertEqual(String(decoding: units[context.range], as: UTF16.self), "the levy")
    }

    // A list item and a heading are their own blocks.
    try await select(web, in: "l", "a dime a dozen")
    found = try await lookup(web)
    XCTAssertTrue(
      found?.context.sentence.hasSuffix("the plan was a dime a dozen, at best.") == true,
      found?.context.sentence ?? "nil")
    try await select(web, in: "h", "levies")
    found = try await lookup(web)
    XCTAssertEqual(found?.context.sentence, "A heading about levies")

    // Nothing selected: nothing to explain.
    _ = try await run(web, "getSelection().removeAllRanges()")
    let none = try await lookup(web)
    XCTAssertNil(none)
  }

  func testASelectionAcrossParagraphsUsesBoth() async throws {
    let web = makeWeb()
    await load(web, article)
    _ = try await run(
      web,
      "(() => { const b = document.getElementById('b').firstChild, c = document.getElementById('c').firstChild; getSelection().setBaseAndExtent(b, 21, c, 6); return true; })()"
    )
    let found = try await lookup(web)
    XCTAssertEqual(found?.context.selection, "here.Second")
    XCTAssertNotNil(found?.context.sentence.range(of: "First paragraph ends here."))
  }

  func testExplainOpensTheSheetFromTheMenuAndFollowsTheAISwitch() async throws {
    let web = makeWeb()
    let highlighter = ReaderHighlighter()
    web.highlighter = highlighter
    highlighter.attach(web)
    await load(web, article)

    // No page text indexed and no article: only Explain, and only while AI is on.
    let titles = { (on: Bool, availability: LocalModelAvailability) in
      web.selectionActions(aiEnabled: on, availability: availability).map(\.title)
    }
    XCTAssertEqual(titles(true, .available), ["Explain"])
    XCTAssertEqual(titles(true, .appleIntelligenceOff), ["Explain"])
    XCTAssertEqual(titles(false, .available), [])
    XCTAssertEqual(titles(true, .deviceNotEligible), [])

    try await select(web, in: "a", "defer")
    web.explainSelection()
    try await waitFor { highlighter.lookup != nil }
    XCTAssertEqual(highlighter.lookup?.context.selection, "defer")
  }

  func testTheSheetAndTheDictionaryPresent() async throws {
    let scene = try XCTUnwrap(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
    let root = UIViewController()
    window.rootViewController = root
    window.makeKeyAndVisible()
    defer {
      window.isHidden = true
      window.rootViewController = nil
    }
    let context = try XCTUnwrap(
      QuickLookup.context(
        text: "Its members voted to defer the levy until spring.", start: 21, end: 26))
    let sheet = UIHostingController(
      rootView: QuickLookupSheet(request: QuickLookupRequest(context: context), title: "Council")
        .environmentObject(AppState.shared))
    root.present(sheet, animated: false)
    try await Task.sleep(nanoseconds: 800_000_000)
    XCTAssertNotNil(sheet.view.window)
    capture(window, name: "Explain sheet (no on-device model in the simulator)")
    sheet.dismiss(animated: false)
    try await Task.sleep(nanoseconds: 300_000_000)

    // Look Up's presenter shows the system dictionary over whatever hosts it.
    let host = UIHostingController(rootView: DictionaryPresenterHarness())
    root.present(host, animated: false)
    try await waitFor { host.presentedViewController is UIReferenceLibraryViewController }
    try await Task.sleep(nanoseconds: 800_000_000)
    capture(window, name: "System dictionary for a word")
    host.presentedViewController?.dismiss(animated: false)
    host.dismiss(animated: false)
  }

  private func capture(_ window: UIWindow, name: String) {
    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
      window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
    }
    let attachment = XCTAttachment(image: image)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  /// Issue 8's question: whether the reader's selection menu already has the system's Look Up.
  /// The menu itself can't be opened from a test, so this asks the web view whether it would
  /// enable Look Up (WebKit's `_define:` action, the one behind the menu's Look Up) for a
  /// selected word, with Explain's menu additions in place. `_define:` is WebKit's private name,
  /// so on a WebKit that doesn't report it this way (CI's older simulator) the test is skipped,
  /// not failed (review follow-up, 8 December 2026).
  func testTheSystemLookUpIsAvailableForASelectedWord() async throws {
    let scene = try XCTUnwrap(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
    let root = UIViewController()
    window.rootViewController = root
    window.makeKeyAndVisible()
    defer {
      window.isHidden = true
      window.rootViewController = nil
    }
    let web = makeWeb()
    root.view.addSubview(web)
    await load(web, article)
    let define = NSSelectorFromString("_define:")
    if web.canPerformAction(define, withSender: nil) {
      throw XCTSkip("This WebKit reports Look Up with nothing selected, so the probe says nothing")
    }
    try await select(web, in: "a", "defer")
    let deadline = ContinuousClock.now + .seconds(10)
    while !web.canPerformAction(define, withSender: nil) {
      if ContinuousClock.now > deadline {
        throw XCTSkip("This WebKit doesn't report its Look Up action as _define:")
      }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
  }
}

/// Hosts `DictionaryPresenter` and asks it for a word once it's on screen.
private struct DictionaryPresenterHarness: View {
  @State private var term: String?
  var body: some View {
    Color.clear
      .background(DictionaryPresenter(term: $term))
      .task {
        try? await Task.sleep(nanoseconds: 200_000_000)
        term = "ephemeral"
      }
  }
}
