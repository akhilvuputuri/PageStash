import XCTest

@testable import ReaderCore

final class ArticleTranslationTests: XCTestCase {
  func testOnlyBlocksWithLettersAreSentAndTranslatedOnesAreSkipped() {
    let texts = ["Bonjour le monde.", "", "2026", "— 3 —", "Fin.", "東京"]
    let pending = ArticleTranslation.pending(texts, translated: [4: "End."])
    XCTAssertEqual(pending.map(\.index), [0, 5])
    XCTAssertEqual(pending.first?.text, "Bonjour le monde.")
  }

  func testBatchesKeepOrderAndRespectSizeAndCount() {
    let blocks = (0..<30).map { ArticleTranslation.Block(index: $0, text: String(repeating: "a", count: 300)) }
    let batches = ArticleTranslation.batches(blocks, maxCharacters: 1_000, maxBlocks: 12)
    XCTAssertEqual(batches.flatMap { $0 }.map(\.index), Array(0..<30))
    XCTAssertTrue(batches.allSatisfy { $0.count <= 3 })
    let small = (0..<30).map { ArticleTranslation.Block(index: $0, text: "short") }
    XCTAssertEqual(ArticleTranslation.batches(small, maxBlocks: 12).map(\.count), [12, 12, 6])
    // A block over the limit still goes, alone.
    let huge = [
      ArticleTranslation.Block(index: 0, text: "a"),
      ArticleTranslation.Block(index: 1, text: String(repeating: "b", count: 5_000)),
      ArticleTranslation.Block(index: 2, text: "c"),
    ]
    XCTAssertEqual(ArticleTranslation.batches(huge).map { $0.map(\.index) }, [[0], [1], [2]])
    XCTAssertTrue(ArticleTranslation.batches([]).isEmpty)
  }

  func testFingerprintIsStableAndSeparatesBlocks() {
    XCTAssertEqual(
      ArticleTranslation.fingerprint(["a", "b"]), ArticleTranslation.fingerprint(["a", "b"]))
    XCTAssertNotEqual(
      ArticleTranslation.fingerprint(["ab"]), ArticleTranslation.fingerprint(["a", "b"]))
    XCTAssertNotEqual(
      ArticleTranslation.fingerprint(["a", "b"]), ArticleTranslation.fingerprint(["b", "a"]))
    XCTAssertEqual(ArticleTranslation.fingerprint([]).count, 16)
  }

  func testStoredTranslationAppliesOnlyToTheSameBlocks() throws {
    let texts = ["Un.", "Deux."]
    let stored = ArticleTranslation.Stored(
      source: "fr", target: "en", fingerprint: ArticleTranslation.fingerprint(texts),
      blocks: [0: "One.", 1: "Two."])
    let decoded = try JSONDecoder().decode(
      ArticleTranslation.Stored.self, from: JSONEncoder().encode(stored))
    XCTAssertEqual(decoded.translations(for: texts), [0: "One.", 1: "Two."])
    XCTAssertNil(decoded.translations(for: ["Un.", "Trois."]))
    XCTAssertNil(decoded.translations(for: ["Un."]))
  }

  func testLanguagesAreComparedByLanguageAndScript() {
    XCTAssertTrue(ArticleTranslation.sameLanguage("en-US", "en_GB"))
    XCTAssertTrue(ArticleTranslation.sameLanguage("EN", "en-AU"))
    XCTAssertFalse(ArticleTranslation.sameLanguage("fr", "en-US"))
    XCTAssertFalse(ArticleTranslation.sameLanguage("zh-Hans", "zh-Hant"))
    XCTAssertFalse(ArticleTranslation.sameLanguage("zh-TW", "zh-CN"))
    XCTAssertTrue(ArticleTranslation.sameLanguage("zh-CN", "zh-Hans"))
    XCTAssertEqual(ArticleTranslation.pair(source: "fr_FR", target: "en-US"), "fr-FR>en-US")
  }

  func testOfferNeedsADifferentKnownLanguage() {
    XCTAssertEqual(ArticleTranslation.offer(source: "fr", preferred: ["en-US", "fr"])?.target, "en-US")
    XCTAssertNil(ArticleTranslation.offer(source: "en-GB", preferred: ["en-US"]))
    XCTAssertNil(ArticleTranslation.offer(source: nil, preferred: ["en-US"]))
    XCTAssertNil(ArticleTranslation.offer(source: "fr", preferred: []))
  }

  func testSourceLanguageIsDeclaredElseDetected() {
    XCTAssertEqual(
      ArticleTranslation.sourceLanguage(html: "<html lang=\"de\"><p>Hello</p>", text: "Hello"), "de")
    let french =
      "Le chat dort sur le canapé pendant que la pluie tombe doucement sur la ville. Nous avons mangé ensemble hier soir."
    XCTAssertEqual(ArticleTranslation.sourceLanguage(html: "<html><p>x</p>", text: french), "fr")
    XCTAssertNil(ArticleTranslation.sourceLanguage(html: "<html>", text: "1234 5678"))
  }

  func testAnchorMapsToTheOriginalTextForListening() {
    let texts = ["aaaa", "bb bb", "cccc"]  // 4 + 4 + 4 non-whitespace characters
    XCTAssertEqual(
      ArticleTranslation.originalFraction(.init(block: 0, within: 0), texts: texts), 0)
    XCTAssertEqual(
      ArticleTranslation.originalFraction(.init(block: 1, within: 0.5), texts: texts), 0.5,
      accuracy: 1e-9)
    XCTAssertEqual(
      ArticleTranslation.originalFraction(.init(block: 9, within: 1), texts: texts), 1)
    XCTAssertEqual(
      ArticleTranslation.originalFraction(.init(block: 2, within: 7), texts: texts), 1)
    XCTAssertEqual(ArticleTranslation.originalFraction(.init(block: 0, within: 0.5), texts: []), 0)
  }

  func testRegionalLanguagesFallBackToTheLanguageAlone() {
    XCTAssertEqual(ArticleTranslation.candidates("en-SG"), ["en-SG", "en"])
    XCTAssertEqual(ArticleTranslation.candidates("en_IN"), ["en-IN", "en"])
    XCTAssertEqual(ArticleTranslation.candidates("pt-PT"), ["pt-PT", "pt"])
    XCTAssertEqual(ArticleTranslation.candidates("fr"), ["fr"])
    XCTAssertEqual(ArticleTranslation.candidates("zh-TW"), ["zh-TW", "zh-Hant"])
    XCTAssertEqual(ArticleTranslation.candidates("zh-Hans-CN"), ["zh-Hans-CN", "zh-Hans"])
    XCTAssertEqual(ArticleTranslation.candidates("zh-Hans"), ["zh-Hans"])
    let pairs = ArticleTranslation.pairCandidates(source: "pt-PT", target: "en-SG")
    XCTAssertEqual(pairs.map { "\($0.source)>\($0.target)" }, ["pt-PT>en-SG", "pt-PT>en", "pt>en-SG", "pt>en"])
    XCTAssertEqual(
      ArticleTranslation.pairCandidates(source: "fr", target: "en").map { "\($0.source)>\($0.target)" },
      ["fr>en"])
  }

  func testNotePartsAndOffer() {
    let note = ReadingContext(
      itemId: "a", contentVersion: 1, generatedAt: "", model: "apple-on-device", historyCount: 0,
      summary:
        "Le chat dort sur le canapé pendant que la pluie tombe doucement sur la ville endormie.",
      keyPoints: ["La pluie tombe sur la ville.", "  ", "Le chat dort toujours."],
      gist: "Un chat et la pluie.")
    XCTAssertEqual(
      ArticleTranslation.noteParts(note).map(\.id), ["summary", "point0", "point2", "gist"])
    XCTAssertEqual(ArticleTranslation.noteOffer(note, preferred: ["en-GB"])?.source, "fr")
    XCTAssertEqual(ArticleTranslation.noteOffer(note, preferred: ["en-GB"])?.target, "en-GB")
    XCTAssertNil(ArticleTranslation.noteOffer(note, preferred: ["fr-CA"]))
    let english = ReadingContext(
      itemId: "b", contentVersion: 1, generatedAt: "", model: "apple-on-device", historyCount: 0,
      summary: "The cat sleeps on the sofa while the rain falls gently over the sleeping city.")
    XCTAssertNil(ArticleTranslation.noteOffer(english, preferred: ["en-US"]))
    XCTAssertEqual(ArticleTranslation.noteParts(english).map(\.id), ["summary"])
  }
}
