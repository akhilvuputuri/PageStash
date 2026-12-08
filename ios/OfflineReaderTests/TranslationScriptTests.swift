import ReaderCore
import WebKit
import XCTest

@testable import OfflineReader

/// The reader's translation page script, run in a real WKWebView with page JavaScript off, as in
/// the reader. Apple's translation itself can't run here; these check the block swapping.
@MainActor final class TranslationScriptTests: XCTestCase {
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
  private func evaluate(_ web: WKWebView, _ parameters: [String: Any]) async throws -> Any? {
    try await run(web, ReaderTranslator.script(parameters))
  }
  private func html(_ web: WKWebView, _ selector: String) async throws -> String? {
    try await run(web, "document.querySelector('\(selector)').innerHTML") as? String
  }

  func testBlocksSwapToTranslationAndBackWithoutCodeOrLosingImages() async throws {
    let configuration = WKWebViewConfiguration()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = false
    let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), configuration: configuration)
    let page = """
      <html lang="fr"><body>
      <h2>Titre</h2>
      <p id="link">Un <a href="https://example.com">lien</a> ici.</p>
      <pre><code>let x = 1</code></pre>
      <div id="bare"><pre>plain   preformatted</pre></div>
      <p>Du <code>code</code> en ligne.</p>
      <p id="br">Ligne   un<br>Ligne deux</p>
      <p><code>npm install reader</code> :</p>
      <ul><li><p>Premier</p></li><li>Second</li></ul>
      <figure><img id="pic" src="data:image/gif;base64,R0lGODlhAQABAAAAACw="><figcaption>Légende</figcaption></figure>
      <p id="mixed"><img src="data:image/gif;base64,R0lGODlhAQABAAAAACw=">Avec image</p>
      <table><tr><td>Cellule</td><td>42</td></tr></table>
      </body></html>
      """
    let loaded = expectation(description: "loaded")
    final class Delegate: NSObject, WKNavigationDelegate {
      let done: () -> Void
      init(_ done: @escaping () -> Void) { self.done = done }
      func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done() }
    }
    let delegate = Delegate { loaded.fulfill() }
    web.navigationDelegate = delegate
    web.loadHTMLString(page, baseURL: nil)
    await fulfillment(of: [loaded], timeout: 30)

    let texts = try await evaluate(web, ["mode": "extract"]) as? [String]
    XCTAssertEqual(
      texts,
      [
        "Titre", "Un lien ici.", "Du code en ligne.", "Ligne un\nLigne deux", "Premier", "Second",
        "Légende",
        "Avec image", "Cellule", "42",
      ])
    let originalLink = try await html(web, "#link")
    let applied = try await evaluate(
      web,
      ["mode": "apply", "lang": "en", "top": 0, "items": [[1, "A link here."], [7, "With image"], [3, "Line one\nLine two"]]])
    XCTAssertEqual(applied as? Bool, true)
    let translatedLink = try await html(web, "#link")
    XCTAssertEqual(translatedLink, "A link here.")
    let lang = try await run(web, "document.querySelector('#link').lang") as? String
    XCTAssertEqual(lang, "en")
    let lines = try await run(
      web, "[document.querySelector('#br').textContent, document.querySelector('#br').style.whiteSpace]")
      as? [String]
    XCTAssertEqual(lines, ["Line one\nLine two", "pre-line"])
    let mixed = try await html(web, "#mixed")
    XCTAssertTrue(mixed?.hasPrefix("<img") == true && mixed?.hasSuffix("With image") == true)
    // Extracting again still gives the original text, for the cache fingerprint.
    let again = try await evaluate(web, ["mode": "extract"]) as? [String]
    XCTAssertEqual(again, texts)
    let anchor = try await evaluate(web, ["mode": "position", "top": 0]) as? [String: Any]
    XCTAssertEqual(anchor?["block"] as? Int, 0)

    _ = try await evaluate(web, ["mode": "original", "top": 0])
    let restoredLink = try await html(web, "#link")
    XCTAssertEqual(restoredLink, originalLink)
    let restoredLang = try await run(
      web, "document.querySelector('#link').hasAttribute('lang')") as? Bool
    XCTAssertEqual(restoredLang, false)
    let restoredBreak = try await run(
      web, "[document.querySelector('#br').innerHTML, document.querySelector('#br').style.whiteSpace]")
      as? [String]
    XCTAssertEqual(restoredBreak, ["Ligne   un<br>Ligne deux", ""])
    let code = try await html(web, "pre")
    XCTAssertEqual(code, "<code>let x = 1</code>")
    // A block wrapping a bare pre is never a translation block, so it is never flattened.
    let bare = try await html(web, "#bare")
    XCTAssertEqual(bare, "<pre>plain   preformatted</pre>")
  }

  /// 8 December 2026: the bilingual view keeps each original paragraph and adds its translation
  /// under it; the page reads a block's runs (links, bold, italic) from its original nodes, and a
  /// formatted translation is rebuilt with its web links and emphasis. Show Original removes all
  /// of it.
  func testBilingualViewAndFormattedTranslationsAndBack() async throws {
    let configuration = WKWebViewConfiguration()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = false
    let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), configuration: configuration)
    let page = """
      <html lang="fr"><body>
      <p id="a">Un <a href="https://example.com/x">lien   utile</a> et du <strong>gras</strong>.</p>
      <p id="b">Ligne <em>un</em><br>deux</p>
      </body></html>
      """
    let loaded = expectation(description: "loaded")
    final class Delegate: NSObject, WKNavigationDelegate {
      let done: () -> Void
      init(_ done: @escaping () -> Void) { self.done = done }
      func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done() }
    }
    let delegate = Delegate { loaded.fulfill() }
    web.navigationDelegate = delegate
    web.loadHTMLString(page, baseURL: nil)
    await fulfillment(of: [loaded], timeout: 30)

    let texts = try await evaluate(web, ["mode": "extract"]) as? [String]
    XCTAssertEqual(texts, ["Un lien utile et du gras.", "Ligne un\ndeux"])
    let runs = ReaderTranslator.runs(fromPage: try await evaluate(web, ["mode": "runs"]))
    typealias Run = ArticleTranslation.Run
    XCTAssertEqual(runs[0], [
      Run("Un "), Run("lien utile", link: "https://example.com/x"), Run(" et du "),
      Run("gras", bold: true), Run("."),
    ])
    XCTAssertEqual(runs[1], [Run("Ligne "), Run("un", italic: true), Run("\ndeux")])
    XCTAssertEqual(runs[0]?.map(\.text).joined(), texts?[0])

    let original = try await html(web, "#a")
    // Bilingual, with a formatted translation of the first block and plain text for the second.
    _ = try await evaluate(
      web,
      [
        "mode": "apply", "lang": "en", "top": 0, "both": true,
        "items": [
          [0, [["A ", "", false, false], ["useful link", "https://example.com/x", false, false],
               [" and ", "", false, false], ["bold", "", true, false], [" ", "javascript:x", false, false]]],
          [1, "Line one\ntwo"],
        ],
      ])
    let first = try await html(web, "#a")
    XCTAssertTrue(first?.hasPrefix(original ?? "-") == true, "The original stays first")
    let translation = try await run(
      web,
      "(() => { const s = document.querySelector('#a .reader-translation'); return [s.lang, s.innerHTML]; })()"
    ) as? [String]
    XCTAssertEqual(
      translation,
      ["en", #"A <a href="https://example.com/x">useful link</a> and <strong>bold</strong> "#])
    let second = try await run(
      web, "document.querySelector('#b .reader-translation').textContent") as? String
    XCTAssertEqual(second, "Line one\ntwo")
    let blockLang = try await run(web, "document.querySelector('#a').hasAttribute('lang')") as? Bool
    XCTAssertEqual(blockLang, false, "In the bilingual view the block keeps its own language")

    // Switching to the translation alone replaces the original, keeping the formatting.
    _ = try await evaluate(
      web,
      [
        "mode": "apply", "lang": "en", "top": 0, "both": false,
        "items": [[0, [["A ", "", false, false], ["link", "https://example.com/x", false, false]]]],
      ])
    let alone = try await html(web, "#a")
    XCTAssertEqual(alone, #"A <a href="https://example.com/x">link</a>"#)

    _ = try await evaluate(web, ["mode": "original", "top": 0])
    let restored = try await html(web, "#a")
    XCTAssertEqual(restored, original)
    let leftovers = try await run(web, "document.querySelectorAll('.reader-translation').length")
    XCTAssertEqual(leftovers as? Int, 0)
  }

  /// Review fix, 8 December 2026: a batch sent for the previous target language that returns
  /// after Translate Into changed is dropped: not merged into the new language's translations,
  /// not shown and not saved under either pair. A run in the current language is kept and saved.
  func testABatchForThePreviousLanguageIsNeitherMergedNorSaved() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let html = Data(
      #"<html lang="fr"><body><p id="a">Bonjour tout le monde.</p><p>Au revoir et merci.</p></body></html>"#.utf8)
    let asset = Asset(
      id: UUID().uuidString.lowercased(), role: "content", mime: "text/html", size: html.count,
      sha256: digest(html), filename: "article.html",
      url: URL(string: "https://reader.example/v1/downloads/test")!)
    let item = ReadingItem(id: UUID().uuidString, title: "Article", assets: [asset])
    let store = try LocalStore(root: root.appendingPathComponent("store"))
    try store.apply(LibraryPage(items: [item], cursor: 1))
    let download = root.appendingPathComponent("download")
    try html.write(to: download)
    try store.accept(download, itemID: item.id, version: item.contentVersion, asset: asset)
    let url = try XCTUnwrap(store.readerURL(item.id))

    let configuration = WKWebViewConfiguration()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = false
    let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), configuration: configuration)
    let loaded = expectation(description: "loaded")
    final class Delegate: NSObject, WKNavigationDelegate {
      let done: () -> Void
      init(_ done: @escaping () -> Void) { self.done = done }
      func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done() }
    }
    let delegate = Delegate { loaded.fulfill() }
    web.navigationDelegate = delegate
    web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    await fulfillment(of: [loaded], timeout: 30)
    let scrollState = ArticleScrollState()
    scrollState.evaluate = { script, done in web.evaluateJavaScript(script) { value, _ in done(value) } }

    let translator = ReaderTranslator()
    await translator.prepare(
      itemID: item.id, url: url, store: store, scrollState: scrollState, target: "")
    // The simulator reports every pair unsupported, so stand in for Apple's availability check.
    translator.offer = .init(source: "fr", target: "en", installed: true)
    translator.translate()
    try await waitFor { translator.isTranslating }

    // While the English batch is out, the reader chooses German.
    await translator.runBatches(
      translate: { batch, _ in
        await translator.prepare(
          itemID: item.id, url: url, store: store, scrollState: scrollState, target: "de")
        translator.offer = .init(source: "fr", target: "de", installed: true)
        return Dictionary(uniqueKeysWithValues: batch.map { ($0.index, (text: "EN", runs: nil)) })
      },
      message: { _, _ in "failed" })
    XCTAssertTrue(translator.translations.isEmpty)
    XCTAssertEqual(translator.phase, .original)
    XCTAssertNil(try store.translation(item.id, source: "fr", target: "en"))
    XCTAssertNil(try store.translation(item.id, source: "fr", target: "de"))
    let shown = try await run(web, "document.getElementById('a').textContent") as? String
    XCTAssertEqual(shown, "Bonjour tout le monde.")

    // Translating into German now keeps and saves only German.
    translator.translate()
    try await waitFor { translator.isTranslating }
    await translator.runBatches(
      translate: { batch, _ in
        Dictionary(uniqueKeysWithValues: batch.map { ($0.index, (text: "DE \($0.index)", runs: nil)) })
      },
      message: { _, _ in "failed" })
    XCTAssertEqual(translator.phase, .translated)
    XCTAssertEqual(translator.translations, [0: "DE 0", 1: "DE 1"])
    let saved = try store.translation(item.id, source: "fr", target: "de")
    XCTAssertEqual(saved?.blocks, ["0": "DE 0", "1": "DE 1"])
    XCTAssertNil(try store.translation(item.id, source: "fr", target: "en"))
  }

  private func waitFor(_ predicate: @escaping @MainActor () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(30)
    while ContinuousClock.now < deadline {
      if predicate() { return }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    XCTFail("Timed out")
  }
}
