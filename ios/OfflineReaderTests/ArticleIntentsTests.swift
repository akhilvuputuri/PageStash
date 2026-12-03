import AppIntents
import ReaderCore
import XCTest

@testable import OfflineReader

@MainActor final class ArticleIntentsTests: XCTestCase {
  func testEntityMirrorsTheSpotlightItem() {
    let item = ReadingItem(
      id: "4f1c-item", title: "Synthetic title", sourceUrl: "https://www.example.com/a",
      author: "A. Writer", progress: 1, archived: true, assets: [])
    let entity = ArticleEntity(item)
    XCTAssertEqual(entity.id, item.id)
    XCTAssertEqual(entity.title, "Synthetic title")
    XCTAssertEqual(entity.source, "example.com")
    XCTAssertEqual(entity.author, "A. Writer")
    XCTAssertEqual(entity.link, URL(string: "https://www.example.com/a"))
    XCTAssertTrue(entity.isFinished)
    XCTAssertEqual(entity.details, "example.com · A. Writer · Archived")
    if #available(iOS 18, *) {
      XCTAssertEqual(entity.attributeSet.title, "Synthetic title")
      XCTAssertEqual(entity.attributeSet.contentDescription, entity.details)
    }
    let indexed = entity.spotlightAttributes(excerpt: "Synthetic opening text")
    XCTAssertEqual(indexed.title, "Synthetic title")
    XCTAssertEqual(indexed.authorNames, ["A. Writer"])
    XCTAssertEqual(indexed.publishers, ["example.com"])
    XCTAssertEqual(indexed.url, URL(string: "https://www.example.com/a"))
    XCTAssertEqual(indexed.textContent, "Synthetic opening text")
    XCTAssertNil(entity.spotlightAttributes(excerpt: nil).textContent)
  }

  func testUnfinishedBriefWithoutLinkHasNoDetailsBeyondItsKind() {
    let item = ReadingItem(
      id: "b", title: "Brief", kind: "brief", progress: 1, archived: false, assets: [])
    let entity = ArticleEntity(item)
    XCTAssertFalse(entity.isFinished)
    XCTAssertNil(entity.link)
    XCTAssertEqual(entity.details, "Agent brief")
  }

  func testEntityCarriesShortcutsFilterProperties() {
    let item = ReadingItem(
      id: "4f1c-item", title: "Synthetic title", sourceUrl: "https://example.com/a",
      capturedAt: "2026-12-03T10:00:00.250Z", progress: 0.426, collections: ["AI", "Later"],
      assets: [])
    let entity = ArticleEntity(item, words: 230 * 7, topics: ["language models"])
    XCTAssertEqual(entity.readingMinutes, 7)
    XCTAssertEqual(entity.percentRead, 43)
    XCTAssertFalse(entity.isArchived)
    XCTAssertFalse(entity.isFinished)
    XCTAssertEqual(entity.collections, ["AI", "Later"])
    XCTAssertEqual(entity.topics, ["language models"])
    XCTAssertEqual(
      entity.dateSaved?.timeIntervalSince1970 ?? 0, 1_796_292_000.25, accuracy: 0.001)
    // Not downloaded: no reading time, so a time filter leaves it out.
    XCTAssertNil(ArticleEntity(item, words: nil, topics: []).readingMinutes)
  }

  func testExportOfAnArticleNotOnThisIPhoneUsesTheEntity() async {
    let item = ReadingItem(
      id: "not-in-library", title: "Synthetic title", sourceUrl: "https://example.com/a",
      author: "A. Writer", assets: [])
    let entity = ArticleEntity(item, words: nil, topics: [])
    let exported = await ArticleLibrary.exportText(entity)
    XCTAssertEqual(
      exported,
      "Synthetic title\nexample.com · A. Writer\nhttps://example.com/a")
  }

  func testOpenArticleActivityNamesTheEntityAndStaysOnDevice() {
    let activity = NSUserActivity(activityType: ArticleActivity.type)
    ArticleActivity.describe(activity, id: "4f1c-item", title: "Synthetic title")
    XCTAssertEqual(activity.title, "Synthetic title")
    XCTAssertFalse(activity.isEligibleForHandoff)
    XCTAssertFalse(activity.isEligibleForSearch)
    XCTAssertFalse(activity.isEligibleForPrediction)
    if #available(iOS 18.2, *) {
      XCTAssertEqual(
        activity.appEntityIdentifier,
        EntityIdentifier(for: ArticleEntity.self, identifier: "4f1c-item"))
    }
  }
}
