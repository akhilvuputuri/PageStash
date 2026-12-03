import XCTest

@testable import ReaderCore

final class NoteBackfillTests: XCTestCase {
  private func item(
    _ id: String, captured: String, progress: Double = 0, archived: Bool = false,
    trashed: Bool = false, kind: String = "article", status: String = "ready"
  ) -> ReadingItem {
    ReadingItem(
      id: id, title: "Article \(id)", kind: kind, status: status, capturedAt: captured,
      progress: progress, archived: archived, trashedAt: trashed ? "2026-12-01T00:00:00Z" : nil,
      assets: [])
  }

  func testSelectsNewestDownloadedUnfinishedLibraryArticleWithoutANote() {
    let items = [
      item("old", captured: "2026-11-01T00:00:00Z"),
      item("noted", captured: "2026-12-03T00:00:00Z"),
      item("finished", captured: "2026-12-02T00:00:00Z", progress: 1),
      item("archived", captured: "2026-12-02T01:00:00Z", archived: true),
      item("trashed", captured: "2026-12-02T02:00:00Z", trashed: true),
      item("brief", captured: "2026-12-02T03:00:00Z", kind: "brief"),
      item("queued", captured: "2026-12-02T04:00:00Z", status: "queued"),
      item("missing", captured: "2026-12-02T05:00:00Z"),
      item("new", captured: "2026-11-20T00:00:00Z"),
    ]
    let downloaded: (ReadingItem) -> Bool = { $0.id != "missing" }
    let noted: (ReadingItem) -> Bool = { $0.id == "noted" }
    XCTAssertEqual(
      NoteBackfill.next(items, isDownloaded: downloaded, hasNote: noted)?.id, "new")
    XCTAssertEqual(
      NoteBackfill.next(items, excluding: ["new"], isDownloaded: downloaded, hasNote: noted)?.id,
      "old")
    XCTAssertNil(
      NoteBackfill.next(items, excluding: ["new", "old"], isDownloaded: downloaded, hasNote: noted))
  }

  func testThrottlingStopsForNowWithoutBlamingTheArticle() {
    XCTAssertEqual(NoteBackfill.disposition(of: LocalModelError.rateLimited), .stop(.throttled))
    XCTAssertEqual(NoteBackfill.disposition(of: LocalModelError.busy), .stop(.throttled))
    XCTAssertEqual(
      NoteBackfill.disposition(of: LocalModelError.unavailable(.modelNotReady)),
      .stop(.modelUnavailable))
    XCTAssertEqual(NoteBackfill.disposition(of: CancellationError()), .retry)
    XCTAssertEqual(NoteBackfill.disposition(of: NoteBackfill.ModelBusy()), .retry)
    for error in [
      LocalModelError.guardrail, .contextTooLong, .malformedAnswer, .emptyAnswer, .refused,
    ] {
      XCTAssertEqual(NoteBackfill.disposition(of: error), .failed)
    }
  }

  func testReschedulesOnlyWhenWorkRemainsAndWaitsAfterThrottling() {
    XCTAssertNil(NoteBackfill.rescheduleDelay(after: .expired, workRemains: false))
    XCTAssertEqual(NoteBackfill.rescheduleDelay(after: .expired, workRemains: true), 0)
    XCTAssertEqual(NoteBackfill.rescheduleDelay(after: .lowPower, workRemains: true), 1800)
    XCTAssertEqual(NoteBackfill.rescheduleDelay(after: .throttled, workRemains: true), 1800)
    XCTAssertEqual(NoteBackfill.rescheduleDelay(after: .tooHot, workRemains: true), 1800)
    for stop in [NoteBackfill.StopReason.noMoreWork, .cancelled, .modelUnavailable, .turnedOff] {
      XCTAssertNil(NoteBackfill.rescheduleDelay(after: stop, workRemains: true))
    }
    for stop in NoteBackfill.StopReason.allCases {
      XCTAssertEqual(NoteBackfill.StopReason(rawValue: stop.rawValue), stop)
      XCTAssertFalse(stop.message.isEmpty)
    }
  }

  /// A library in memory: notes are "saved" by `write`, so each run sees the last one's notes.
  @MainActor private final class Library {
    var items: [ReadingItem]
    var notes: Set<String> = []
    var gate: NoteBackfill.Gate = .go
    init(_ items: [ReadingItem]) { self.items = items }
    func next(_ handled: Set<String>, _ allowed: Bool) -> NoteBackfill.Next {
      guard allowed,
        let item = NoteBackfill.next(
          items, excluding: handled, isDownloaded: { _ in true },
          hasNote: { self.notes.contains($0.id) })
      else { return .done }
      return .item(item)
    }
  }

  @MainActor func testWritesNewestFirstWithPlainRequestsAndResumesWithoutRewriting() async {
    let library = Library(
      (1...4).map { item("a\($0)", captured: "2026-12-0\($0)T00:00:00Z") })
    let model = FakeModel { _, _ in "SUMMARY: A short note about the article." }
    var order: [String] = []
    func write(_ item: ReadingItem) async throws -> Bool {
      order.append(item.id)
      let outcome = try await LocalReadingContext.write(
        article: LocalArticle(
          id: item.id, contentVersion: 1, title: item.title, site: nil, text: "Body text."),
        history: [], finishedTotal: 0, onDevice: model, privateCloud: nil)
      XCTAssertFalse(outcome.context.summary.isEmpty)
      library.notes.insert(item.id)
      return true
    }
    // The second note is rate limited: the run stops there and the article isn't marked failed.
    var calls = 0
    let first = await NoteBackfill.run(
      gate: { library.gate },
      next: { library.next($0, $1) },
      write: { item in
        calls += 1
        if calls == 2 { throw LocalModelError.rateLimited }
        return try await write(item)
      },
      pause: {})
    XCTAssertEqual(first, NoteBackfill.Summary(written: 1, failed: 0, stop: .throttled))
    XCTAssertEqual(order, ["a4"])
    // The next run continues from the next article without a note, never rewriting a4.
    let second = await NoteBackfill.run(
      gate: { library.gate }, next: { library.next($0, $1) }, write: write, pause: {})
    XCTAssertEqual(second, NoteBackfill.Summary(written: 3, stop: .noMoreWork))
    XCTAssertEqual(order, ["a4", "a3", "a2", "a1"])
    // Non-streaming path: every note was a plain guided request.
    XCTAssertEqual(model.streamedNotes, 0)
    XCTAssertEqual(model.noteRequests.count, 4)
  }

  @MainActor func testFailedArticleIsSkippedAndBusyModelIsWaitedFor() async {
    let library = Library([
      item("declined", captured: "2026-12-03T00:00:00Z"),
      item("fine", captured: "2026-12-02T00:00:00Z"),
    ])
    var pauses = 0
    var busyOnce = true
    let summary = await NoteBackfill.run(
      gate: {
        // A foreground job holds the model for the first look.
        if busyOnce {
          busyOnce = false
          return .wait
        }
        return .go
      },
      next: { library.next($0, $1) },
      write: { item in
        if item.id == "declined" { throw LocalModelError.guardrail }
        library.notes.insert(item.id)
        return true
      },
      pause: { pauses += 1 })
    XCTAssertEqual(summary, NoteBackfill.Summary(written: 1, failed: 1, stop: .noMoreWork))
    XCTAssertEqual(pauses, 1)
    XCTAssertEqual(library.notes, ["fine"])
  }

  @MainActor func testGateStopsForLowPowerHeatOrUnavailableModel() async {
    for reason in [NoteBackfill.StopReason.lowPower, .tooHot, .modelUnavailable, .turnedOff] {
      let library = Library([item("a", captured: "2026-12-03T00:00:00Z")])
      library.gate = .stop(reason)
      let summary = await NoteBackfill.run(
        gate: { library.gate }, next: { library.next($0, $1) },
        write: { _ in
          XCTFail("No note while stopped")
          return true
        }, pause: {})
      XCTAssertEqual(summary, NoteBackfill.Summary(stop: reason))
    }
  }

  func testCancellationEndsTheRunPromptlyWithoutCountingTheNote() async {
    let started = expectation(description: "note started")
    let task = Task {
      await NoteBackfill.run(
        gate: { .go },
        next: { handled, _ in
          handled.isEmpty ? .item(ReadingItem(id: "a", title: "A", assets: [])) : .done
        },
        write: { _ in
          started.fulfill()
          // Stands in for a model call that honours cancellation.
          try await Task.sleep(nanoseconds: 60_000_000_000)
          return true
        })
    }
    await fulfillment(of: [started], timeout: 5)
    task.cancel()
    let summary = await task.value
    XCTAssertEqual(summary, NoteBackfill.Summary(stop: .cancelled))
  }

  func testPreparationWaitsForDownloadsAfterNotesStop() async {
    // Notes stop (throttled) while one target is still downloading: the run keeps waiting for the
    // download, then finishes with the notes' stop reason.
    var downloading = true
    var pauses = 0
    let summary = await NoteBackfill.run(
      gate: { .stop(.throttled) },
      next: { _, allowed in
        XCTAssertFalse(allowed)
        return downloading ? .wait : .done
      },
      write: { _ in true },
      pause: {
        pauses += 1
        if pauses == 3 { downloading = false }
      })
    XCTAssertEqual(summary, NoteBackfill.Summary(stop: .throttled))
    XCTAssertEqual(pauses, 3)
  }

  func testOfflineTargetsAndTally() {
    let items = [
      item("needs-download", captured: "2026-12-03T00:00:00Z"),
      item("paused", captured: "2026-12-02T00:00:00Z"),
      item("needs-note", captured: "2026-12-01T00:00:00Z"),
      item("complete", captured: "2026-11-30T00:00:00Z"),
      item("finished", captured: "2026-11-29T00:00:00Z", progress: 1),
    ]
    let downloaded: Set<String> = ["needs-note", "complete", "finished"]
    let noted: Set<String> = ["complete"]
    let targets = NoteBackfill.offlineTargets(
      items, writesNotes: true, isPaused: { $0.id == "paused" },
      isDownloaded: { downloaded.contains($0.id) }, hasNote: { noted.contains($0.id) })
    XCTAssertEqual(targets, ["needs-download", "needs-note"])
    XCTAssertEqual(
      NoteBackfill.offlineTargets(
        items, writesNotes: false, isPaused: { $0.id == "paused" },
        isDownloaded: { downloaded.contains($0.id) }, hasNote: { noted.contains($0.id) }),
      ["needs-download"])

    // Start: one downloading, one waiting for its note.
    var tally = NoteBackfill.tally(
      targets, items: items, notesActive: true, handledNotes: [],
      isDownloaded: { downloaded.contains($0.id) }, isDownloading: { $0 == "needs-download" },
      hasNote: { noted.contains($0.id) })
    XCTAssertEqual(tally, NoteBackfill.Tally(handled: 0, downloaded: 1, downloading: 1))
    // The note was tried and the download stopped (for example storage full): all handled.
    tally = NoteBackfill.tally(
      targets, items: items, notesActive: true, handledNotes: ["needs-note"],
      isDownloaded: { downloaded.contains($0.id) }, isDownloading: { _ in false },
      hasNote: { noted.contains($0.id) })
    XCTAssertEqual(tally, NoteBackfill.Tally(handled: 2, downloaded: 1, downloading: 0))
    // An article archived meanwhile counts as handled.
    var archived = items
    archived[0].archived = true
    tally = NoteBackfill.tally(
      targets, items: archived, notesActive: false, handledNotes: [],
      isDownloaded: { downloaded.contains($0.id) }, isDownloading: { _ in true },
      hasNote: { noted.contains($0.id) })
    XCTAssertEqual(tally, NoteBackfill.Tally(handled: 2, downloaded: 1, downloading: 0))
  }

  func testLongArticlesWaitForThePrivateCloudOnlyWhileItIsAllowedAndAvailable() {
    let left: Set<String> = ["a:1"]
    XCTAssertTrue(
      NoteBackfill.isLeftForPrivateCloud("a:1", left: left, allowed: true, cloudAvailable: true))
    XCTAssertFalse(
      NoteBackfill.isLeftForPrivateCloud("a:1", left: left, allowed: true, cloudAvailable: false),
      "Not entitled or not eligible: write it on the device")
    XCTAssertFalse(
      NoteBackfill.isLeftForPrivateCloud("a:1", left: left, allowed: false, cloudAvailable: true))
    XCTAssertFalse(
      NoteBackfill.isLeftForPrivateCloud("a:2", left: left, allowed: true, cloudAvailable: true),
      "New content")
  }

  func testPreparationProgressNeverStepsBack() {
    var shown = 0
    func step(_ done: Int, _ fraction: Double) -> Int {
      let units = NoteBackfill.progressUnits(done: done, total: 3, noteFraction: fraction, shown: shown)
      XCTAssertEqual(units.total, 300)
      shown = units.completed
      return shown
    }
    XCTAssertEqual(step(0, 0.5), 50)
    XCTAssertEqual(step(0, 0.9), 90)
    // The note finished: its fraction is 0 before the count goes up.
    XCTAssertEqual(step(0, 0), 90)
    XCTAssertEqual(step(1, 0), 100)
    XCTAssertEqual(step(1, 0.4), 140)
    XCTAssertEqual(step(3, 0), 300)
    XCTAssertEqual(step(5, 1), 300, "Never past the total")
    XCTAssertEqual(
      NoteBackfill.progressUnits(done: 0, total: 0, noteFraction: .nan, shown: 0).total, 100)
  }
}
