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
}
