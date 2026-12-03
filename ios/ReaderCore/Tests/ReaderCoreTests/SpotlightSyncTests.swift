import XCTest

@testable import ReaderCore

final class SpotlightSyncTests: XCTestCase {
  func item(_ id: String, title: String = "Synthetic", trashed: Bool = false) -> ReadingItem {
    ReadingItem(
      id: id, title: title, trashedAt: trashed ? "2026-11-01T00:00:00Z" : nil, assets: [])
  }
  func signatures(_ items: [ReadingItem], words: [String: Int] = [:]) -> [String: String] {
    Dictionary(
      uniqueKeysWithValues: SpotlightSync.visible(items).map {
        ($0.id, SpotlightSync.signature($0, words: words[$0.id]))
      })
  }

  func testPlanTouchesOnlyNewChangedAndRemovedArticles() {
    let before = signatures([item("a"), item("b"), item("c")])
    let after = signatures(
      [item("a"), item("b", title: "Renamed"), item("c", trashed: true), item("d")],
      words: ["a": 0])
    let plan = SpotlightSync.plan(after, indexed: before)
    XCTAssertEqual(Set(plan.upsert.keys), ["b", "d"])
    XCTAssertEqual(plan.remove, ["c"])
    XCTAssertTrue(SpotlightSync.plan(after, indexed: after).isEmpty)
  }

  func testADownloadChangesTheSignatureThroughItsWordCount() {
    let a = item("a")
    XCTAssertNotEqual(
      SpotlightSync.signature(a, words: nil), SpotlightSync.signature(a, words: 120))
  }

  func testTheEntityFieldsSpotlightStoresChangeTheSignatureButReadingProgressDoesNot() {
    let a = item("a")
    let base = SpotlightSync.signature(a, words: 120, topics: ["volcanoes"])
    var collected = a
    collected.collections = ["Weekend"]
    XCTAssertNotEqual(SpotlightSync.signature(collected, words: 120, topics: ["volcanoes"]), base)
    XCTAssertNotEqual(SpotlightSync.signature(a, words: 120, topics: ["geology"]), base)
    var done = a
    done.archived = true
    done.progress = 1
    var archived = a
    archived.archived = true
    XCTAssertNotEqual(
      SpotlightSync.signature(done, words: 120, topics: ["volcanoes"]),
      SpotlightSync.signature(archived, words: 120, topics: ["volcanoes"]), "Done Reading")
    var reading = a
    reading.progress = 0.4
    XCTAssertEqual(
      SpotlightSync.signature(reading, words: 120, topics: ["volcanoes"]), base,
      "Scrolling doesn't re-index the article")
  }

  func testAFailedWriteKeepsArticlesRecordedSoTheyAreRetriedOrRemoved() {
    let plan = SpotlightSync.Plan(upsert: ["a": "s1"], remove: ["gone"])
    let failed = SpotlightSync.record(
      plan, onto: ["gone": "old"], upserted: false, removed: false)
    XCTAssertEqual(failed, ["a": "", "gone": "old"])
    // Still visible: retried. Trashed later: removed, with its text.
    XCTAssertEqual(SpotlightSync.plan(["a": "s1"], indexed: failed).upsert, ["a": "s1"])
    XCTAssertEqual(SpotlightSync.plan([:], indexed: failed).remove, ["a", "gone"])
    XCTAssertEqual(
      SpotlightSync.record(plan, onto: ["gone": "old"], upserted: true, removed: true), ["a": "s1"])
  }

  func testTheRecordSavedBeforeAWriteHoldsItsArticlesAsPending() {
    let plan = SpotlightSync.plan(["new": "s1", "kept": "k"], indexed: ["kept": "k", "gone": "g"])
    let ahead = SpotlightSync.pending(plan, onto: ["kept": "k", "gone": "g"])
    XCTAssertEqual(ahead, ["new": "", "kept": "k", "gone": "g"])
    // Killed during the write: the next run rewrites it while it is in the library...
    XCTAssertEqual(
      SpotlightSync.plan(["new": "s1", "kept": "k"], indexed: ahead).upsert, ["new": "s1"])
    // ...and removes it, with its text, once it has been trashed or deleted.
    XCTAssertEqual(SpotlightSync.plan(["kept": "k"], indexed: ahead).remove, ["new", "gone"])
  }

  func testGateRunsOneAtATimeAndOnceMoreForRequestsMeanwhile() {
    var gate = SpotlightSync.Gate()
    XCTAssertTrue(gate.request())
    XCTAssertFalse(gate.request())
    XCTAssertFalse(gate.request())
    XCTAssertTrue(gate.finish(), "requests during a run get one more run")
    XCTAssertFalse(gate.finish())
    XCTAssertFalse(gate.running)
    XCTAssertTrue(gate.request())
    XCTAssertFalse(gate.request())
    gate.reset()
    XCTAssertFalse(gate.finish(), "sign-out drops the queued run")
    XCTAssertTrue(gate.request())
  }

  func testAddedDateParsesCapturedAtWithOrWithoutFractions() {
    let plain = ReadingItem(id: "a", title: "A", capturedAt: "2026-12-01T10:00:00Z", assets: [])
    let fractional = ReadingItem(
      id: "b", title: "B", capturedAt: "2026-12-01T10:00:00.250Z", assets: [])
    XCTAssertEqual(SpotlightSync.addedDate(plain)?.timeIntervalSince1970, 1_796_119_200)
    XCTAssertEqual(SpotlightSync.addedDate(fractional)?.timeIntervalSince1970, 1_796_119_200.25)
    XCTAssertNil(SpotlightSync.addedDate(ReadingItem(id: "c", title: "C", assets: [])))
  }
}
