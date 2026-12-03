import XCTest

@testable import ReaderCore

final class TopicsTests: XCTestCase {
  var root: URL!
  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  }
  override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

  private func note(
    _ id: String, version: Int = 1, summary: String = "First sentence. Second one.",
    gist: String? = nil, topics: [String]? = nil
  ) -> ReadingContext {
    ReadingContext(
      itemId: id, contentVersion: version, generatedAt: "2026-12-03T00:00:00.000Z",
      model: ReadingContext.onDeviceModel, historyCount: 0, summary: summary, gist: gist,
      topics: topics)
  }

  func testNormalizeKeepsShortLowerCaseTags() {
    XCTAssertEqual(LibraryTopics.normalize("  #Machine   Learning! "), "machine learning")
    XCTAssertEqual(LibraryTopics.normalize("C++"), "c++")
    XCTAssertEqual(LibraryTopics.normalize("Node.js."), "node.js")
    XCTAssertEqual(LibraryTopics.normalize("one two three four"), "one two three")
    XCTAssertEqual(LibraryTopics.normalize("Économie"), "économie")
    XCTAssertNil(LibraryTopics.normalize(" ... "))
    let long = LibraryTopics.normalize("extraordinarily long-winded compound-topic")!
    XCTAssertLessThanOrEqual(long.count, 32)
  }

  func testReconcileReusesExistingSpellingsDropsRepeatsAndKeepsFour() {
    XCTAssertEqual(
      LibraryTopics.reconcile(
        ["Language Models", "privacy", "language model", "AI safety", "Energy", "extra"],
        vocabulary: ["language model", "energy"]),
      ["language model", "privacy", "ai safety", "energy"])
    XCTAssertEqual(LibraryTopics.reconcile([], vocabulary: ["x"]), [])
  }

  func testCountsVocabularyAndCurrentNotes() {
    let a = ReadingItem(id: "a", title: "A", contentVersion: 1, assets: [])
    let b = ReadingItem(id: "b", title: "B", contentVersion: 2, assets: [])
    let c = ReadingItem(id: "c", title: "C", contentVersion: 1, assets: [])
    let digests = [
      "a": NoteDigest(note("a", topics: ["energy", "policy"])),
      "b": NoteDigest(note("b", version: 1, topics: ["energy"])),  // older content: not counted
      "c": NoteDigest(note("c", topics: ["energy", "batteries"])),
    ]
    XCTAssertEqual(
      LibraryTopics.counts(digests, items: [a, b, c]),
      [
        TopicCount(topic: "energy", count: 2), TopicCount(topic: "batteries", count: 1),
        TopicCount(topic: "policy", count: 1),
      ])
    XCTAssertEqual(Set(LibraryTopics.current(digests, items: [a, b, c]).keys), ["a", "c"])
    XCTAssertEqual(
      LibraryTopics.vocabulary(["energy", "batteries", "policy"], budgetTokens: 7),
      ["energy", "batteries"])
    XCTAssertEqual(LibraryTopics.vocabulary(["energy"], budgetTokens: 0), [])
  }

  func testSearchMatchesTheStartOfTopicWords() {
    let digests = [
      "a": NoteDigest(note("a", topics: ["machine learning", "énergie"])),
      "b": NoteDigest(note("b", topics: ["gardening"])),
    ]
    XCTAssertEqual(LibraryTopics.matching("learn", notes: digests), ["a"])
    XCTAssertEqual(LibraryTopics.matching("Machine LEARN", notes: digests), ["a"])
    XCTAssertEqual(LibraryTopics.matching("energie", notes: digests), ["a"])
    XCTAssertEqual(LibraryTopics.matching("machine garden", notes: digests), [])
    XCTAssertEqual(LibraryTopics.matching("earning", notes: digests), [], "Prefixes only")
    XCTAssertEqual(LibraryTopics.matching("  ", notes: digests), [])
  }

  func testRemovedTopicsStayRemovedAcrossRegeneration() {
    let first = note("a", topics: ["energy", "policy"]).removing(topic: "Policy")
    XCTAssertEqual(first.topics, ["energy"])
    XCTAssertEqual(first.removedTopics, ["Policy"])
    let regenerated = note("a", topics: ["policy", "batteries"]).keepingTopicChoices(of: first)
    XCTAssertEqual(regenerated.topics, ["batteries"])
    XCTAssertEqual(regenerated.removedTopics, ["Policy"])
    XCTAssertEqual(note("a", topics: ["x"]).keepingTopicChoices(of: nil).topics, ["x"])
    // Other fields survive the edit.
    XCTAssertEqual(first.summary, "First sentence. Second one.")
    XCTAssertEqual(first.with(stale: true).removedTopics, ["Policy"])
  }

  func testRowLineIsTheGistOrTheSummarysFirstSentence() {
    XCTAssertEqual(note("a", gist: "Read it for the data.").rowLine, "Read it for the data.")
    XCTAssertEqual(note("a", gist: "  ").rowLine, "First sentence.")
    XCTAssertNil(note("a", summary: "").rowLine)
  }

  func testOlderNotesDecodeAndNewFieldsRoundTripThroughTheStore() throws {
    // A note saved before 3 December 2026 has no gist or topics.
    let old = """
      {"item_id":"a","content_version":1,"generated_at":"2026-11-12T00:00:00.000Z",
       "model":"apple-on-device","history_count":0,"stale":false,"summary":"Old. Note.",
       "builds_on":[],"covered":[],"new_ideas":[],"key_points":["k"]}
      """
    let decoded = try Wire.decoder().decode(ReadingContext.self, from: Data(old.utf8))
    XCTAssertNil(decoded.gist)
    XCTAssertNil(decoded.topics)
    XCTAssertEqual(decoded.rowLine, "Old.")

    let store = try LocalStore(root: root)
    let (idA, idB) = (UUID().uuidString, UUID().uuidString)
    let items = [
      ReadingItem(id: idA, title: "A", contentVersion: 1, assets: []),
      ReadingItem(id: idB, title: "B", contentVersion: 1, assets: []),
    ]
    try store.apply(LibraryPage(items: items, cursor: 1))
    let saved = note(idA, gist: "Why.", topics: ["energy"]).removing(topic: "policy")
    try store.saveReadingContext(saved)
    try store.saveReadingContext(decoded.withItem(idB))
    XCTAssertEqual(try store.readingContext(items[0]), saved)
    let digests = try store.noteDigests()
    XCTAssertEqual(digests[idA]?.rowLine, "Why.")
    XCTAssertEqual(digests[idA]?.topics, ["energy"])
    XCTAssertEqual(digests[idB]?.rowLine, "Old.")
    XCTAssertEqual(digests[idB]?.topics, [])
  }
}

extension ReadingContext {
  fileprivate func withItem(_ id: String) -> ReadingContext {
    ReadingContext(
      itemId: id, contentVersion: contentVersion, generatedAt: generatedAt, model: model,
      historyCount: historyCount, summary: summary, keyPoints: keyPoints)
  }
}
