import XCTest

@testable import ReaderCore

final class ReaderToolsTests: XCTestCase {
  func testWebLinksOpenInTheBrowserAndOthersDoNothing() {
    let web = URL(string: "https://example.com/a?b=1#c")!
    XCTAssertEqual(ReaderTools.route(web), .browser(web))
    let plain = URL(string: "HTTP://example.com")!
    XCTAssertEqual(ReaderTools.route(plain), .browser(plain))
    for link in [
      "mailto:someone@example.com", "tel:+15555550100", "javascript:alert(1)",
      "file:///etc/hosts", "offline-reader-action:finish", "https:///no-host", "#section",
    ] {
      XCTAssertEqual(ReaderTools.route(URL(string: link)!), .ignore, link)
    }
  }

  func testOnlyTheArticlesOwnImageFilesOpenInTheViewer() throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("reader-tools-\(UUID().uuidString)/item/v1")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
    let article = folder.appendingPathComponent("article.html")
    let image = folder.appendingPathComponent("img1.webp")
    try Data("x".utf8).write(to: image)
    let outside = folder.deletingLastPathComponent().appendingPathComponent("other.webp")
    try Data("x".utf8).write(to: outside)

    XCTAssertEqual(
      ReaderTools.localImage(source: image.absoluteString, article: article)?.path,
      image.standardizedFileURL.path)
    XCTAssertNil(ReaderTools.localImage(source: outside.absoluteString, article: article))
    XCTAssertNil(
      ReaderTools.localImage(
        source: folder.appendingPathComponent("../other.webp").absoluteString, article: article))
    XCTAssertNil(
      ReaderTools.localImage(
        source: folder.appendingPathComponent("missing.webp").absoluteString, article: article))
    XCTAssertNil(ReaderTools.localImage(source: "https://example.com/a.png", article: article))
    XCTAssertNil(ReaderTools.localImage(source: "", article: article))
  }

  func testScreenStaysAwakeOnlyInTheForegroundWhileReadingOrListening() {
    XCTAssertTrue(
      ReaderTools.keepsScreenAwake(enabled: true, foreground: true, readerOpen: true, listening: false))
    XCTAssertTrue(
      ReaderTools.keepsScreenAwake(enabled: true, foreground: true, readerOpen: false, listening: true))
    XCTAssertFalse(
      ReaderTools.keepsScreenAwake(enabled: true, foreground: true, readerOpen: false, listening: false))
    XCTAssertFalse(
      ReaderTools.keepsScreenAwake(enabled: true, foreground: false, readerOpen: true, listening: true))
    XCTAssertFalse(
      ReaderTools.keepsScreenAwake(enabled: false, foreground: true, readerOpen: true, listening: true))
  }

  func testNextArticleIsTheFirstOfUpNextOtherThanTheOpenOne() {
    func item(_ id: String, captured: String, progress: Double = 0, archived: Bool = false)
      -> ReadingItem
    {
      ReadingItem(
        id: id, title: "Synthetic \(id)", status: "ready", capturedAt: captured,
        contentVersion: 1, progress: progress, archived: archived, assets: [])
    }
    let items = [
      item("open", captured: "2026-11-09T00:00:00Z"),
      item("remote", captured: "2026-11-08T00:00:00Z"),
      item("local", captured: "2026-11-01T00:00:00Z"),
      item("archived", captured: "2026-11-10T00:00:00Z", archived: true),
    ]
    let local: Set = ["open", "local", "archived"]
    XCTAssertEqual(
      ReaderTools.nextArticle(
        after: "open", in: items, downloaded: { local.contains($0.id) },
        position: { $0.progress })?.id, "local")
    XCTAssertNil(
      ReaderTools.nextArticle(
        after: "open", in: [items[0], items[3]], downloaded: { _ in true },
        position: { $0.progress }))
  }
}
