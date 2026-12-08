import ReaderCore
import SwiftUI
import WebKit
import XCTest

@testable import OfflineReader

@MainActor final class ArticleWebViewTests: XCTestCase {
  final class Controls: ObservableObject {
    @Published var font = 20.0
    @Published var dark = false
    @Published var typeSize = DynamicTypeSize.large
    @Published var bold = false
  }
  struct Harness: View {
    @ObservedObject var controls: Controls
    let file: URL
    let header: ArticleHeader
    let state: ArticleScrollState
    var progress = 0.0
    var anchor: ReadingAnchor? = nil
    var onAnchor: ((ReadingAnchor) -> Void)? = nil
    var body: some View {
      ArticleWebView(
        url: file, header: header, scrollState: state, progress: progress, fontSize: controls.font,
        anchor: anchor, onAnchor: onAnchor, onProgress: { _ in }
      )
      .readerTypography()
      .environment(\.colorScheme, controls.dark ? .dark : .light)
      .environment(\.dynamicTypeSize, controls.typeSize)
      .environment(\.legibilityWeight, controls.bold ? .bold : .regular)
    }
  }
  func evaluate(_ web: WKWebView, _ script: String) async throws -> Any? {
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
  /// The reader under test, so a timeout can report what it was waiting for.
  weak var coordinator: ArticleWebView.Coordinator?
  weak var web: WKWebView?
  /// Waits for a condition, returning as soon as it holds. Passing CI runs take this whole test
  /// 10–16 s against about 1.5 s locally, and one CI run timed out on the first-load wait with a
  /// 10 s budget, so each wait allows 30 s.
  func waitFor(
    file: StaticString = #filePath, line: UInt = #line,
    _ predicate: @escaping @MainActor () async throws -> Bool
  ) async throws {
    let deadline = ContinuousClock.now + .seconds(30)
    while ContinuousClock.now < deadline {
      if try await predicate() { return }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    if try await predicate() { return }
    var state = "the reader is gone"
    if let coordinator, let web {
      let scroll = web.scrollView
      state =
        "restoring=\(coordinator.restoring) fontSize=\(coordinator.fontSize) appearance=\(coordinator.appearance ?? "nil") headerHeight=\(coordinator.headerHeight) measuredContentHeight=\(coordinator.measuredContentHeight) contentSize=\(scroll.contentSize) zoomScale=\(scroll.zoomScale) bounds=\(scroll.bounds.size) loading=\(web.isLoading)"
    } else if coordinator == nil {
      state = "no coordinator yet"
    }
    let message = "Reader did not settle before deadline: \(state)"
    XCTFail(message, file: file, line: line)
    throw NSError(
      domain: "ReaderUITest", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
  }
  /// Queues a script without waiting for it, so the next call queues behind it.
  func send(_ web: WKWebView, _ script: String) {
    web.evaluateJavaScript(script)
  }
  /// The number of the first synthetic paragraph still showing at the top of the viewport.
  /// Measured in document coordinates from the native offset: the page's own scroll position can
  /// lag a programmatic `setContentOffset`.
  func topParagraph(_ web: WKWebView) async throws -> String? {
    let line = web.scrollView.contentOffset.y / web.scrollView.zoomScale
    return try await evaluate(
      web,
      "(() => { const p = Array.from(document.querySelectorAll('p')).find(p => p.textContent.startsWith('Paragraph') && p.getBoundingClientRect().bottom + window.scrollY > \(line) + 1); return p ? p.textContent.split('.')[0] : null; })()"
    ) as? String
  }
  func findWeb(_ view: UIView) -> WKWebView? {
    if let web = view as? WKWebView { return web }
    return view.subviews.compactMap { findWeb($0) }.first
  }
  func testLongHeaderScrollAndFontThemeRestoration() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("article.html")
    let title =
      "A long article title that must leave the viewport when the reader scrolls into the body"
    let paragraphs = (1...40).map {
      "<p>Paragraph \($0). Synthetic cached article content validates scrolling, text sizing and reading position without using an account.</p>"
    }.joined()
    try
      "<html><head><meta name='viewport' content='width=device-width,initial-scale=1'></head><body><h1>\(title)</h1><p id='reader-header'>Synthetic publisher text with a coincidentally matching ID.</p>\(paragraphs)</body></html>"
      .write(to: file, atomically: true, encoding: .utf8)
    let defaults = UserDefaults.standard
    let previousAppearance = defaults.object(forKey: "appearance")
    defaults.set("light", forKey: "appearance")
    defer { defaults.set(previousAppearance, forKey: "appearance") }
    let controls = Controls()
    let state = ArticleScrollState()
    let header = ArticleHeader(
      title: title, kind: "article", author: "Synthetic author",
      source: URL(string: "https://example.com/article"), status: "Available offline", error: nil)
    let host = UIHostingController(
      rootView: Harness(controls: controls, file: file, header: header, state: state))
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
    self.coordinator = coordinator
    self.web = web
    try await waitFor { !web.isLoading && !coordinator.restoring && coordinator.headerHeight > 0 }
    let headingCount = try await evaluate(web, "document.querySelectorAll('h1').length") as? Int
    XCTAssertEqual(headingCount, 1)
    let headingText =
      try await evaluate(web, "document.querySelector('#reader-header h1').textContent") as? String
    XCTAssertEqual(headingText, title)
    let preservedPublisherText =
      try await evaluate(web, "document.querySelector('p#reader-header').textContent") as? String
    XCTAssertEqual(
      preservedPublisherText, "Synthetic publisher text with a coincidentally matching ID.")
    let desired = 0.45
    let offset = ReadingScrollPosition.offset(
      progress: desired, contentHeight: web.scrollView.contentSize.height,
      viewportHeight: web.scrollView.bounds.height, headerHeight: coordinator.headerHeight)
    web.scrollView.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
    state.flush?()
    XCTAssertEqual(coordinator.currentProgress(web.scrollView), desired, accuracy: 0.01)
    let paragraph = try await topParagraph(web)
    let headerPosition =
      try await evaluate(web, "getComputedStyle(document.getElementById('reader-header')).position")
      as? String
    XCTAssertEqual(
      headerPosition, "static", "Metadata must stay in the article's scrolling document")
    XCTAssertLessThan(
      coordinator.headerHeight - web.scrollView.contentOffset.y, 0,
      "The long title must leave WKWebView's native scroll viewport")
    for size in [30.0, 14.0, 26.0, 20.0, 30.0] {
      controls.font = size
      try await waitFor { coordinator.fontSize == size && !coordinator.restoring }
      let bodyFont = try await evaluate(web, "document.body.style.fontSize") as? String
      XCTAssertEqual(bodyFont, "\(Int(size))px")
      // The text anchor keeps the paragraph; the scroll fraction moves with the new layout.
      let top = try await topParagraph(web)
      XCTAssertEqual(top, paragraph, "Text resizing must keep the paragraph at \(size) points")
    }
    // The system text size scales the reader setting and must keep the same reading position.
    controls.typeSize = .accessibility3
    try await waitFor { coordinator.fontSize > 40 && !coordinator.restoring }
    let compactHeading =
      try await evaluate(
        web, "getComputedStyle(document.querySelector('#reader-header h1')).fontSize") as? String
    XCTAssertNotNil(compactHeading)
    let accessibilityTop = try await topParagraph(web)
    XCTAssertEqual(
      accessibilityTop, paragraph, "An accessibility text size must keep the paragraph")
    controls.typeSize = .large
    try await waitFor { coordinator.fontSize == 30 && !coordinator.restoring }
    let largeTop = try await topParagraph(web)
    XCTAssertEqual(largeTop, paragraph)
    // From here on nothing reflows the text much; the fraction is checked against this one.
    let settled = coordinator.currentProgress(web.scrollView)
    controls.bold = true
    try await waitFor { coordinator.presentation?.boldText == true && !coordinator.restoring }
    let weight = try await evaluate(web, "document.body.style.fontWeight") as? String
    XCTAssertEqual(weight, "600", "Bold Text must thicken article text")
    let boldTop = try await topParagraph(web)
    XCTAssertEqual(boldTop, paragraph)
    controls.bold = false
    try await waitFor { coordinator.presentation?.boldText == false && !coordinator.restoring }
    controls.dark = true
    try await waitFor { coordinator.appearance == "dark" && !coordinator.restoring }
    let scheme = try await evaluate(web, "document.documentElement.style.colorScheme") as? String
    XCTAssertEqual(scheme, "dark")
    XCTAssertEqual(coordinator.currentProgress(web.scrollView), settled, accuracy: 0.02)
    let image = try await withCheckedThrowingContinuation {
      (continuation: CheckedContinuation<UIImage, Error>) in
      web.takeSnapshot(with: nil) { image, error in
        if let image {
          continuation.resume(returning: image)
        } else {
          continuation.resume(throwing: error ?? NSError(domain: "ReaderUITest", code: 2))
        }
      }
    }
    let attachment = XCTAttachment(image: image)
    attachment.name = "Synthetic large-text reader after header scroll"
    attachment.lifetime = .keepAlways
    add(attachment)
    for (theme, dark, expected) in [
      ("sepia", true, "sepia"), ("light", false, "light"),
      ("system", true, "dark"), ("system", false, "light"), ("black", false, "black"),
      ("light", false, "light"),
    ] {
      defaults.set(theme, forKey: "appearance")
      controls.dark = dark
      try await waitFor { coordinator.appearance == expected && !coordinator.restoring }
      XCTAssertEqual(
        coordinator.currentProgress(web.scrollView), settled, accuracy: 0.02,
        "Changing to \(theme) must retain article position")
      let background = try await evaluate(web, "document.body.style.backgroundColor") as? String
      XCTAssertEqual(
        background,
        expected == "sepia"
          ? "rgb(246, 240, 228)"
          : expected == "dark"
            ? "rgb(17, 17, 17)" : expected == "black" ? "rgb(0, 0, 0)" : "rgb(255, 255, 255)")
    }
    // The document can lay out again after the style script measured it. Here content is added
    // just before and just after the measurement, in one queue of scripts, so the native size
    // skips the measured height. Restoring must still finish (by measuring again), or the
    // reader stops saving its position.
    let grow = "document.body.insertAdjacentHTML('beforeend', '\(paragraphs)'); 0"
    send(web, grow)
    coordinator.present(web, progress: desired)
    _ = try await evaluate(web, grow)
    try await waitFor { !coordinator.restoring }
    XCTAssertEqual(
      coordinator.measuredContentHeight * web.scrollView.zoomScale,
      web.scrollView.contentSize.height, accuracy: 2 * web.scrollView.zoomScale)
    XCTAssertEqual(coordinator.currentProgress(web.scrollView), desired, accuracy: 0.02)
  }
  /// Typography changes apply in place and keep the paragraph; the saved text anchor brings the
  /// same paragraph back when the article opens again, after the layout changed.
  func testTypographyAppliesLiveAndTextAnchorRestoresOnReopen() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("article.html")
    let blocks = (1...40).map {
      $0 % 5 == 0
        ? "<h2>Heading \($0)</h2><ul><li>Paragraph \($0) list item that wraps over a couple of lines on a phone.</li></ul>"
        : "<p>Paragraph \($0). " + String(repeating: "Synthetic words for reflowing text. ", count: $0 % 4 + 2)
          + "</p>"
    }.joined()
    try "<html><head><meta name='viewport' content='width=device-width,initial-scale=1'></head><body>\(blocks)</body></html>"
      .write(to: file, atomically: true, encoding: .utf8)
    let defaults = UserDefaults.standard
    let keys = [
      "appearance", ReaderTypographyKeys.font, ReaderTypographyKeys.lineSpacing,
      ReaderTypographyKeys.width, ReaderTypographyKeys.justified,
    ]
    let previous = keys.map { defaults.object(forKey: $0) }
    defaults.set("light", forKey: "appearance")
    keys.dropFirst().forEach { defaults.removeObject(forKey: $0) }
    defer { zip(keys, previous).forEach { defaults.set($1, forKey: $0) } }
    let header = ArticleHeader(
      title: "Typography", kind: "article", author: nil, source: nil, status: nil, error: nil)
    var recorded: ReadingAnchor?
    func open(_ harness: Harness) async throws -> (UIWindow, WKWebView, ArticleWebView.Coordinator) {
      let host = UIHostingController(rootView: harness)
      let scene = try XCTUnwrap(
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
      let window = UIWindow(windowScene: scene)
      window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
      window.rootViewController = host
      window.makeKeyAndVisible()
      try await waitFor { self.findWeb(host.view) != nil }
      let web = try XCTUnwrap(findWeb(host.view))
      let coordinator = try XCTUnwrap(web.navigationDelegate as? ArticleWebView.Coordinator)
      self.coordinator = coordinator
      self.web = web
      try await waitFor { !web.isLoading && !coordinator.restoring && coordinator.headerHeight > 0 }
      return (window, web, coordinator)
    }
    let state = ArticleScrollState()
    let (window, web, coordinator) = try await open(
      Harness(
        controls: Controls(), file: file, header: header, state: state,
        onAnchor: { recorded = $0 }))
    let offset = ReadingScrollPosition.offset(
      progress: 0.5, contentHeight: web.scrollView.contentSize.height,
      viewportHeight: web.scrollView.bounds.height, headerHeight: coordinator.headerHeight)
    web.scrollView.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
    let paragraph = try await topParagraph(web)
    XCTAssertNotNil(paragraph)
    defaults.set(ReaderFont.sans.rawValue, forKey: ReaderTypographyKeys.font)
    defaults.set(ReaderLineSpacing.relaxed.rawValue, forKey: ReaderTypographyKeys.lineSpacing)
    defaults.set(ReaderTextWidth.narrow.rawValue, forKey: ReaderTypographyKeys.width)
    defaults.set(true, forKey: ReaderTypographyKeys.justified)
    try await waitFor {
      coordinator.presentation?.typography
        == ReaderTypography(font: .sans, lineSpacing: .relaxed, width: .narrow, justified: true)
        && !coordinator.restoring
    }
    let style =
      try await evaluate(
        web,
        "[document.body.style.fontFamily, document.body.style.lineHeight, document.body.style.paddingLeft, document.body.style.textAlign, getComputedStyle(document.querySelector('h2')).textAlign].join('|')"
      ) as? String
    XCTAssertEqual(style, "-apple-system, system-ui, sans-serif|1.85|32px|justify|start")
    let afterTypography = try await topParagraph(web)
    XCTAssertEqual(afterTypography, paragraph, "Typography changes must keep the paragraph")
    XCTAssertFalse(web.isLoading, "Typography applies without reloading the page")
    // Saving records the anchor with the fraction saved at the same moment.
    state.flush?()
    try await waitFor { recorded != nil }
    let anchor = try XCTUnwrap(recorded)
    XCTAssertEqual(anchor.progress, coordinator.position, accuracy: 0.0001)
    window.isHidden = true
    window.rootViewController = nil
    // Reopen at a different layout (larger text, wider, tighter): the fraction alone would land
    // elsewhere, the anchor doesn't.
    defaults.set(ReaderTextWidth.wide.rawValue, forKey: ReaderTypographyKeys.width)
    defaults.set(ReaderLineSpacing.compact.rawValue, forKey: ReaderTypographyKeys.lineSpacing)
    let reopenedControls = Controls()
    reopenedControls.font = 32
    let (reopenedWindow, reopenedWeb, reopenedCoordinator) = try await open(
      Harness(
        controls: reopenedControls, file: file, header: header, state: ArticleScrollState(),
        progress: anchor.progress, anchor: anchor))
    defer {
      reopenedWindow.isHidden = true
      reopenedWindow.rootViewController = nil
    }
    let afterReopen = try await topParagraph(reopenedWeb)
    XCTAssertEqual(afterReopen, paragraph, "Reopening must return to the anchored paragraph")
    XCTAssertNotNil(reopenedCoordinator.measuredAnchorY, "The open must restore by the anchor")
    let scroll = reopenedWeb.scrollView
    let byFraction = ReadingScrollPosition.offset(
      progress: anchor.progress, contentHeight: scroll.contentSize.height,
      viewportHeight: scroll.bounds.height, headerHeight: reopenedCoordinator.headerHeight)
    XCTAssertGreaterThan(
      abs(byFraction - scroll.contentOffset.y), 50,
      "This layout must be one where the fraction alone lands somewhere else")
    // Two restyles in quick succession (a slider dragged across steps): the second starts before
    // the first one's reply, and must keep the paragraph being read now, not the anchor the
    // article was opened at.
    let elsewhere = ReadingScrollPosition.offset(
      progress: 0.2, contentHeight: scroll.contentSize.height,
      viewportHeight: scroll.bounds.height, headerHeight: reopenedCoordinator.headerHeight)
    scroll.setContentOffset(CGPoint(x: 0, y: elsewhere), animated: false)
    let reading = try await topParagraph(reopenedWeb)
    XCTAssertNotEqual(reading, paragraph)
    reopenedControls.font = 24
    // Both calls run before any reply can arrive on the main thread, so the second always overlaps.
    reopenedCoordinator.represent(reopenedWeb)
    XCTAssertTrue(reopenedCoordinator.restoring)
    reopenedCoordinator.represent(reopenedWeb)
    try await waitFor { reopenedCoordinator.fontSize == 24 && !reopenedCoordinator.restoring }
    let afterOverlap = try await topParagraph(reopenedWeb)
    XCTAssertEqual(afterOverlap, reading, "Overlapping restyles must keep the current paragraph")
  }
}
