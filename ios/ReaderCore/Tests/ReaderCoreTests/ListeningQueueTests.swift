import XCTest

@testable import ReaderCore

final class ListeningQueueTests: XCTestCase {
  func testQueueStartsWithTheArticleThenUpNextWithoutRepeats() {
    let queue = ListeningQueue(starting: "b", upNext: ["a", "b", "c", "a"])
    XCTAssertEqual(queue.ids, ["b", "a", "c"])
    XCTAssertEqual(queue.current, "b")
    XCTAssertTrue(queue.hasNext)
    XCTAssertFalse(queue.hasPrevious)
    XCTAssertEqual(queue.candidates(.forward), ["a", "c"])
    XCTAssertEqual(queue.candidates(.backward), [])
  }

  func testMovingThroughTheQueue() {
    var queue = ListeningQueue(starting: "a", upNext: ["b", "c", "d"])
    queue.move(to: "c")
    XCTAssertEqual(queue.current, "c")
    XCTAssertEqual(queue.candidates(.forward), ["d"])
    // Back tries the nearest first, so a failing article is skipped towards the start.
    XCTAssertEqual(queue.candidates(.backward), ["b", "a"])
    queue.move(to: "d")
    XCTAssertFalse(queue.hasNext)
    XCTAssertEqual(queue.candidates(.forward), [])
    queue.move(to: "unknown")
    XCTAssertEqual(queue.current, "d")
  }

  func testOneArticleQueueAndEmptyQueue() {
    let single = ListeningQueue(starting: "a", upNext: [])
    XCTAssertFalse(single.hasNext)
    XCTAssertFalse(single.hasPrevious)
    XCTAssertNil(ListeningQueue.empty.current)
    XCTAssertFalse(ListeningQueue.empty.hasNext)
    XCTAssertFalse(ListeningQueue.empty.hasPrevious)
    XCTAssertEqual(ListeningQueue.empty.candidates(.forward), [])
    XCTAssertEqual(ListeningQueue.empty.candidates(.backward), [])
  }

  func testQueueOrderFollowsUpNextRanking() {
    func item(_ id: String, _ day: Int) -> ReadingItem {
      ReadingItem(
        id: id, title: "Synthetic \(id)", status: "ready", capturedAt: "2026-11-0\(day)T00:00:00Z",
        contentVersion: 1, progress: 0, archived: false, trashedAt: nil, assets: [])
    }
    let items = [item("old", 1), item("new", 3), item("remote", 4), item("playing", 2)]
    let upNext = LibraryQueries.upNext(
      items, excluding: "playing", downloaded: { $0.id != "remote" }, position: { _ in 0 })
    let queue = ListeningQueue(starting: "playing", upNext: upNext.map(\.id))
    // Downloaded first, newest first; the article started leads.
    XCTAssertEqual(queue.ids, ["playing", "new", "old", "remote"])
  }

  func testFinishPlan() {
    XCTAssertEqual(
      ListeningFinish.plan(
        archiveOnFinish: false, alreadyArchived: false, sleepAtEndOfArticle: false, hasNext: true),
      .init(archive: false, advance: true))
    XCTAssertEqual(
      ListeningFinish.plan(
        archiveOnFinish: true, alreadyArchived: false, sleepAtEndOfArticle: false, hasNext: false),
      .init(archive: true, advance: false))
    XCTAssertEqual(
      ListeningFinish.plan(
        archiveOnFinish: true, alreadyArchived: true, sleepAtEndOfArticle: false, hasNext: true),
      .init(archive: false, advance: true))
    // The end-of-article sleep timer stops after this article even when another is queued.
    XCTAssertEqual(
      ListeningFinish.plan(
        archiveOnFinish: false, alreadyArchived: false, sleepAtEndOfArticle: true, hasNext: true),
      .init(archive: false, advance: false))
  }

  func testSleepTimerCountsOnlyPlayingTimeAndFades() {
    let start = Date(timeIntervalSince1970: 1_000)
    var timer = ListeningSleepTimer()
    XCTAssertFalse(timer.isActive)
    timer.set(.minutes(15), now: start, playing: true)
    XCTAssertTrue(timer.isActive)
    XCTAssertEqual(timer.minutesLeft, 15)
    XCTAssertEqual(timer.tick(now: start + 60, playing: true), .init(volume: 1, expired: false))
    XCTAssertEqual(timer.minutesLeft, 14)
    XCTAssertEqual(timer.spokenState, "14 minutes left")
    XCTAssertEqual(timer.summary, "Pauses in 14 min")
    // Paused: only intervals that played throughout count, so neither the interval ending in a
    // pause nor the gap after it (even a long suspended one) runs the timer down.
    _ = timer.tick(now: start + 61, playing: false)
    _ = timer.tick(now: start + 3_000, playing: true)
    XCTAssertEqual(timer.remaining ?? 0, 840, accuracy: 0.001)
    // Into the last ten seconds the volume falls.
    let fading = timer.tick(now: start + 3_000 + 835, playing: true)
    XCTAssertFalse(fading.expired)
    XCTAssertEqual(fading.volume, 0.5, accuracy: 0.001)
    XCTAssertEqual(timer.spokenState, "1 minute left")
    XCTAssertEqual(
      timer.tick(now: start + 3_000 + 840, playing: true), .init(volume: 1, expired: true))
  }

  func testSleepTimerOptions() {
    var timer = ListeningSleepTimer()
    let now = Date()
    timer.set(.endOfArticle, now: now, playing: true)
    XCTAssertTrue(timer.stopsAtEndOfArticle)
    XCTAssertNil(timer.minutesLeft)
    XCTAssertEqual(timer.tick(now: now + 10_000, playing: true), .init(volume: 1, expired: false))
    XCTAssertEqual(timer.spokenState, "At the end of the article")
    XCTAssertEqual(timer.summary, "Stops after this article")
    timer.clear()
    XCTAssertEqual(timer.option, .off)
    XCTAssertEqual(timer.spokenState, "Off")
    XCTAssertEqual(timer.summary, "Sleep Timer")
    XCTAssertEqual(
      ListeningSleepTimer.Option.all.map(\.label),
      ["Off", "15 Minutes", "30 Minutes", "45 Minutes", "60 Minutes", "End of Article"])
  }
}
