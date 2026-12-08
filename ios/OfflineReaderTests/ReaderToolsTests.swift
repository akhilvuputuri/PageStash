import ReaderCore
import SwiftUI
import WebKit
import XCTest

@testable import OfflineReader

/// The reader tools in a real web view: the end-of-article card, find, and the image hit test.
/// Synthetic content only.
@MainActor final class ReaderToolsWebTests: XCTestCase {
  func evaluate(_ web: WKWebView, _ script: String) async throws -> Any? {
    try await withCheckedThrowingContinuation { continuation in
      web.evaluateJavaScript(script) { value, error in
        if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: value) }
      }
    }
  }
  func waitFor(_ predicate: @escaping @MainActor () async throws -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(30)
    while ContinuousClock.now < deadline {
      if try await predicate() { return }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    XCTFail("Reader did not settle before deadline")
    throw CancellationError()
  }
  func findWeb(_ view: UIView) -> WKWebView? {
    if let web = view as? WKWebView { return web }
    return view.subviews.compactMap { findWeb($0) }.first
  }

  func testEndCardFindAndImageHit() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let picture = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).pngData { context in
      UIColor.systemTeal.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
    }
    try picture.write(to: root.appendingPathComponent("pic.png"))
    let file = root.appendingPathComponent("article.html")
    try """
      <html><head><meta name='viewport' content='width=device-width,initial-scale=1'></head><body>
      <p>Synthetic paragraph.</p>
      <img id='plain' src='pic.png' alt='Synthetic chart' style='width:200px;height:100px;display:block'>
      <a href='https://example.com/full'><img id='linked' src='pic.png' alt='' style='width:200px;height:100px;display:block'></a>
      </body></html>
      """.write(to: file, atomically: true, encoding: .utf8)
    let state = ArticleScrollState()
    let header = ArticleHeader(
      title: "Synthetic title", kind: "article", author: nil, source: nil, status: nil, error: nil,
      finishLabel: "Done Reading", next: "Synthetic next article")
    let host = UIHostingController(
      rootView: ArticleWebView(
        url: file, header: header, scrollState: state, progress: 0, fontSize: 20,
        onProgress: { _ in }))
    let scene = try XCTUnwrap(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
    window.rootViewController = host
    window.makeKeyAndVisible()
    defer {
      window.isHidden = true
      window.rootViewController = nil
    }
    try await waitFor { self.findWeb(host.view) != nil }
    let web = try XCTUnwrap(findWeb(host.view))
    let coordinator = try XCTUnwrap(web.navigationDelegate as? ArticleWebView.Coordinator)
    try await waitFor { !web.isLoading && !coordinator.restoring && coordinator.headerHeight > 0 }

    XCTAssertTrue(web.isFindInteractionEnabled)
    XCTAssertNotNil(state.find)

    let footer = try await evaluate(
      web,
      "Array.from(document.querySelectorAll('#reader-footer a')).map(a => [a.getAttribute('href'), a.textContent, a.getAttribute('aria-label') || ''])"
    ) as? [[String]]
    XCTAssertEqual(
      footer,
      [
        ["offline-reader-action:finish", "Done Reading", ""],
        [
          "offline-reader-action:next", "Next ArticleSynthetic next article",
          "Next article: Synthetic next article",
        ],
      ])
    XCTAssertTrue(
      ArticleWebView.isNextAction(ArticleWebView.nextAction, nextShown: true))
    XCTAssertFalse(
      ArticleWebView.isNextAction(ArticleWebView.nextAction, nextShown: false))

    // Bring the images on screen, then hit-test their centres as a tap would.
    _ = try await evaluate(web, "document.getElementById('plain').scrollIntoView(); 0")
    func centre(_ id: String) async throws -> (Double, Double) {
      let rect = try await evaluate(
        web,
        "(() => { const r=document.getElementById('\(id)').getBoundingClientRect(); return [r.left+r.width/2, r.top+r.height/2]; })()"
      ) as? [Double]
      let point = try XCTUnwrap(rect)
      return (point[0], point[1])
    }
    let plain = try await centre("plain")
    let hit = try await evaluate(
      web, ArticleWebView.Coordinator.imageScript(x: plain.0, y: plain.1)) as? [String: String]
    XCTAssertEqual(hit?["alt"], "Synthetic chart")
    let local = ReaderTools.localImage(source: try XCTUnwrap(hit?["src"]), article: file)
    XCTAssertEqual(local?.lastPathComponent, "pic.png")
    XCTAssertNotNil(local.flatMap { UIImage(contentsOfFile: $0.path) })

    let linked = try await centre("linked")
    let linkedHit = try await evaluate(
      web, ArticleWebView.Coordinator.imageScript(x: linked.0, y: linked.1))
    XCTAssertTrue(linkedHit == nil || linkedHit is NSNull)
  }
}
