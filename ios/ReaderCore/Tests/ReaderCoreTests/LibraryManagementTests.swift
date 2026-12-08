import XCTest

@testable import ReaderCore

/// Library management (sort, quick filters, favourites) and the AI settings (8 December 2026).
final class LibraryManagementTests: XCTestCase {
  private func item(_ id: String, saved: String, progress: Double = 0) -> ReadingItem {
    ReadingItem(id: id, title: id, capturedAt: saved, progress: progress, assets: [])
  }
  private let library: [ReadingItem] = [
    ReadingItem(id: "a", title: "a", capturedAt: "2026-12-03", assets: []),
    ReadingItem(id: "b", title: "b", capturedAt: "2026-12-05", progress: 0.4, assets: []),
    ReadingItem(id: "c", title: "c", capturedAt: "2026-12-01", assets: []),
    ReadingItem(id: "d", title: "d", capturedAt: "2026-12-04", assets: []),
  ]
  // 230 words is a minute: a 9, b 25, c unknown (not downloaded), d 10.
  private let words: [String: Int] = ["a": 230 * 9, "b": 230 * 25, "d": 230 * 10]
  private func facts(favourites: Set<String> = []) -> (ReadingItem) -> ArticleFilters.Facts {
    { [words] in .init(words: words[$0.id], favourite: favourites.contains($0.id)) }
  }
  private func ids(
    _ sort: LibraryArrangement.Sort, _ filters: Set<LibraryArrangement.QuickFilter> = [],
    favourites: Set<String> = []
  ) -> [String] {
    LibraryArrangement.arrange(
      library, sort: sort, filters: filters, facts: facts(favourites: favourites)
    ).map(\.id)
  }

  func testDefaultSortIsNewestSavedAsBefore() {
    XCTAssertEqual(LibraryArrangement.Sort.default, .newest)
    XCTAssertEqual(ids(.newest), ["b", "d", "a", "c"])
    XCTAssertEqual(ids(.oldest), ["c", "a", "d", "b"])
  }

  func testLengthOrdersPutUnknownReadingTimeLast() {
    XCTAssertEqual(ids(.shortest), ["a", "d", "b", "c"])
    XCTAssertEqual(ids(.longest), ["b", "d", "a", "c"])
  }

  func testQuickFiltersNarrowTogether() {
    // Under 10 min is at most 9 whole minutes; c has no reading time yet, so it's left out.
    XCTAssertEqual(ids(.newest, [.short]), ["a"])
    // Unread means not started: b is partly read.
    XCTAssertEqual(ids(.newest, [.unread]), ["d", "a", "c"])
    XCTAssertEqual(ids(.newest, [.favourites], favourites: ["c", "b"]), ["b", "c"])
    XCTAssertEqual(ids(.oldest, [.favourites, .unread], favourites: ["c", "b"]), ["c"])
    XCTAssertEqual(ids(.newest, [.favourites]), [])
  }

  func testCriteriaMatchFavouriteAndStarted() {
    let started = item("x", saved: "2026-12-01", progress: 0.2)
    XCTAssertTrue(ArticleFilters.matches(.started(true), started, .init()))
    XCTAssertFalse(ArticleFilters.matches(.started(false), started, .init()))
    XCTAssertTrue(ArticleFilters.matches(.favourite(true), started, .init(favourite: true)))
    XCTAssertTrue(ArticleFilters.matches(.favourite(false), started, .init()))
  }

  func testBulkFavouriteStarsUnlessAllAreFavourites() {
    XCTAssertTrue(LibraryArrangement.bulkFavouriteStars(selected: ["a", "b"], favourites: ["a"]))
    XCTAssertFalse(
      LibraryArrangement.bulkFavouriteStars(selected: ["a", "b"], favourites: ["a", "b", "c"]))
    XCTAssertFalse(LibraryArrangement.bulkFavouriteStars(selected: [], favourites: []))
  }

  func testBulkCollectionFollowsTheSingleArticleRules() {
    XCTAssertEqual(LibraryArrangement.adding(collection: "  Work ", to: ["b"]), ["Work", "b"])
    XCTAssertEqual(LibraryArrangement.adding(collection: "b", to: ["b"]), ["b"])
    XCTAssertNil(LibraryArrangement.adding(collection: "  ", to: []))
    let full = (1...20).map { "c\($0)" }
    XCTAssertNil(LibraryArrangement.adding(collection: "new", to: full))
    XCTAssertEqual(LibraryArrangement.adding(collection: "c3", to: full), full)
    let long = String(repeating: "x", count: 80)
    XCTAssertEqual(LibraryArrangement.adding(collection: long, to: [])?.first?.count, 60)
  }

  func testFavouritesPersistOnThisDevice() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var store: LocalStore? = try LocalStore(root: root)
    XCTAssertEqual(store!.favourites(), [])
    try store!.setFavourite(["a", "b", "c"], true)
    try store!.pinDownload("a")
    try store!.setFavourite(["b"], false)
    XCTAssertEqual(store!.favourites(), ["a", "c"])
    // Pins share the table but not the key.
    XCTAssertEqual(store!.pinnedDownloads(), ["a"])
    // Never part of the synced edits.
    XCTAssertTrue(try store!.pendingEdits().isEmpty)
    store = nil
    XCTAssertEqual(try LocalStore(root: root).favourites(), ["a", "c"])
  }

  func testPermanentDeleteDropsTheFavourite() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try LocalStore(root: root)
    let local = ReadingItem(id: UUID().uuidString, title: "Local", assets: [])
    let synced = ReadingItem(id: UUID().uuidString, title: "Synced", assets: [])
    let kept = ReadingItem(id: UUID().uuidString, title: "Kept", assets: [])
    try store.apply(LibraryPage(items: [local, synced, kept], cursor: 1))
    try store.setFavourite([local.id, synced.id, kept.id], true)
    // Moving to Trash keeps the star, so Restore brings it back.
    try store.edit(kept.id, ItemPatch(trashed: true))
    // Deleted here (Delete Permanently), and deleted elsewhere (a synced tombstone).
    try store.edit(local.id, ItemPatch(deleted: true))
    var tombstone = synced
    tombstone.deleted = true
    try store.apply(LibraryPage(items: [tombstone], cursor: 2))
    XCTAssertEqual(store.favourites(), [kept.id])
  }

  // MARK: AI settings

  func testAIFeaturesAreOnUnlessTurnedOff() throws {
    let defaults = try XCTUnwrap(UserDefaults(suiteName: "ai-\(UUID().uuidString)"))
    XCTAssertTrue(AIFeatures.isEnabled(defaults))
    defaults.set(false, forKey: AIFeatures.enabledKey)
    XCTAssertFalse(AIFeatures.isEnabled(defaults))
  }

  func testLanguageChoicesFoldRegionsButKeepChineseScripts() {
    let english = Locale(identifier: "en_US")
    let choices = AIFeatures.choices(
      supported: ["en-US", "en-GB", "fr-FR", "fr-CA", "pt-BR", "zh-Hans", "zh-Hant", "ja-JP"],
      locale: english)
    XCTAssertEqual(choices.map(\.id), ["zh-Hans", "zh-Hant", "en", "fr", "ja", "pt"])
    XCTAssertEqual(choices.first(where: { $0.id == "fr" })?.name, "French")
  }

  func testNoteLanguageFallsBackToTheArticleWhenUnsupported() {
    let supported = ["en-US", "fr-FR"]
    XCTAssertNil(AIFeatures.noteLanguage(saved: nil, supported: supported))
    XCTAssertNil(AIFeatures.noteLanguage(saved: "", supported: supported))
    XCTAssertEqual(AIFeatures.noteLanguage(saved: "fr", supported: supported), "fr")
    XCTAssertNil(AIFeatures.noteLanguage(saved: "de", supported: supported))
  }

  func testNotePromptNamesTheChosenLanguage() async throws {
    XCTAssertTrue(
      LocalPrompts.noteInstructions(hasHistory: false).contains(
        "Write every field in the article's language"))
    XCTAssertTrue(
      LocalPrompts.noteInstructions(hasHistory: true, language: "fr").contains(
        "Write every field in French"))
    XCTAssertEqual(AIFeatures.instruction(language: "zh-Hans"), "Chinese (Simplified Han)")
    XCTAssertEqual(AIFeatures.instruction(language: "en"), "English")
    let model = FakeModel { _, _ in "SUMMARY: Un résumé." }
    _ = try await LocalReadingContext.write(
      article: LocalArticle(id: "i", contentVersion: 1, title: "T", site: nil, text: "Text."),
      history: [], finishedTotal: 0, language: "fr", onDevice: model, privateCloud: nil)
    XCTAssertEqual(model.noteRequests.count, 1)
    XCTAssertTrue(model.noteRequests[0].instructions.contains("Write every field in French"))
  }
}
