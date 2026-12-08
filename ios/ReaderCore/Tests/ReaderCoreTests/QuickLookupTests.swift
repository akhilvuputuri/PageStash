import XCTest

@testable import ReaderCore

/// Quick lookup: the sentence around a selection, phrase length, the prompt, the answer cap and
/// cleaning the answer. Synthetic text only.
final class QuickLookupTests: XCTestCase {
  /// `context` for the first occurrence of `selection` in `text`, offsets in UTF-16.
  private func context(_ text: String, _ selection: String, occurrence: Int = 0)
    -> QuickLookup.Context?
  {
    let units = Array(text.utf16)
    let needle = Array(selection.utf16)
    var found: [Int] = []
    if units.count >= needle.count {
      for start in 0...(units.count - needle.count)
      where Array(units[start..<(start + needle.count)]) == needle {
        found.append(start)
      }
    }
    guard occurrence < found.count else { return nil }
    return QuickLookup.context(
      text: text, start: found[occurrence], end: found[occurrence] + needle.count)
  }
  private func selected(_ context: QuickLookup.Context?) -> String? {
    guard let context else { return nil }
    let units = Array(context.sentence.utf16)
    return String(decoding: units[context.range], as: UTF16.self)
  }

  func testTheSentenceAroundAWordIsFoundInItsParagraph() {
    let text = "The council met on Tuesday. Its members voted to defer the levy until spring. Then they left."
    let found = context(text, "defer")
    XCTAssertEqual(found?.selection, "defer")
    XCTAssertEqual(found?.sentence, "Its members voted to defer the levy until spring.")
    XCTAssertEqual(selected(found), "defer")
  }

  func testWhitespaceIsCollapsedAndTheOffsetsFollow() {
    let text = "  First   line.\n\tThe   quick\n brown fox   jumps.  "
    let found = context(text, "quick\n brown")
    XCTAssertEqual(found?.selection, "quick brown")
    XCTAssertEqual(found?.sentence, "The quick brown fox jumps.")
    XCTAssertEqual(selected(found), "quick brown")
  }

  func testSpacesAtTheSelectionsEndsAreLeftOut() {
    let text = "We saw a heron at dawn."
    let units = Array(text.utf16)
    // " heron " with the spaces either side.
    let start = 8
    let found = QuickLookup.context(text: text, start: start, end: start + 7)
    XCTAssertEqual(String(decoding: units[start..<(start + 7)], as: UTF16.self), " heron ")
    XCTAssertEqual(found?.selection, "heron")
    XCTAssertEqual(selected(found), "heron")
    XCTAssertNil(QuickLookup.context(text: "a   b", start: 1, end: 4), "Only whitespace")
  }

  func testTheRightOccurrenceIsUsedAndEmojiKeepTheOffsets() {
    let text = "A bank 👋🏽 held cash. We sat on the bank 👨‍👩‍👧 of the river."
    let found = context(text, "bank", occurrence: 1)
    XCTAssertEqual(found?.sentence, "We sat on the bank 👨‍👩‍👧 of the river.")
    XCTAssertEqual(selected(found), "bank")
    XCTAssertEqual(found?.range.lowerBound, 14)
  }

  func testASelectionAcrossSentencesKeepsBoth() {
    let text = "One. It ended here. And started there. Two."
    let found = context(text, "here. And")
    XCTAssertEqual(found?.sentence, "It ended here. And started there.")
    XCTAssertEqual(selected(found), "here. And")
  }

  func testAnUnpunctuatedBlockKeepsTheNearestWords() {
    let words = (1...200).map { "w\($0)" }
    let text = words.joined(separator: " ")
    let found = context(text, "w100 ")
    let sentence = found?.sentence
    XCTAssertEqual(found?.selection, "w100")
    XCTAssertEqual(selected(found), "w100")
    XCTAssertTrue(sentence?.hasPrefix("… w60 ") == true, sentence ?? "")
    XCTAssertTrue(sentence?.hasSuffix(" w140 …") == true, sentence ?? "")
    // A short block is kept whole.
    XCTAssertEqual(context("no punctuation here at all", "here")?.sentence, "no punctuation here at all")
  }

  func testInvalidRangesGiveNothing() {
    XCTAssertNil(QuickLookup.context(text: "abc", start: 2, end: 2))
    XCTAssertNil(QuickLookup.context(text: "abc", start: -1, end: 2))
    XCTAssertNil(QuickLookup.context(text: "abc", start: 1, end: 4))
    XCTAssertEqual(QuickLookup.context(text: "abc", start: 0, end: 3)?.sentence, "abc")
  }

  func testExplainIsForAWordOrShortPhrase() {
    XCTAssertTrue(QuickLookup.isPhrase("ephemeral"))
    XCTAssertTrue(QuickLookup.isPhrase("the straw that broke the camel's back"))
    XCTAssertTrue(QuickLookup.isPhrase("物理学"))
    XCTAssertFalse(QuickLookup.isPhrase("one two three four five six seven eight nine"))
    XCTAssertFalse(QuickLookup.isPhrase(" … "))
  }

  func testExplainFollowsTheAISwitchAndTheDevice() {
    XCTAssertTrue(QuickLookup.offersExplain(aiEnabled: true, availability: .available))
    XCTAssertTrue(QuickLookup.offersExplain(aiEnabled: true, availability: .appleIntelligenceOff))
    XCTAssertTrue(QuickLookup.offersExplain(aiEnabled: true, availability: .modelNotReady))
    XCTAssertFalse(QuickLookup.offersExplain(aiEnabled: false, availability: .available))
    XCTAssertFalse(QuickLookup.offersExplain(aiEnabled: true, availability: .deviceNotEligible))
    XCTAssertFalse(QuickLookup.offersExplain(aiEnabled: true, availability: .requiresNewerSystem))
    XCTAssertEqual(
      QuickLookup.unavailableMessage(.deviceNotEligible),
      "Explanations need Apple Intelligence on this iPhone.")
    XCTAssertTrue(QuickLookup.unavailableMessage(.appleIntelligenceOff).contains("Turn it on"))
    XCTAssertEqual(
      QuickLookup.unavailableMessage(.modelNotReady), LocalModelAvailability.modelNotReady.message)
  }

  func testThePromptCarriesTheSentenceAndTheCapFitsTheWordsAsked() {
    let found = context("Its members voted to defer the levy.", "defer")!
    XCTAssertEqual(
      QuickLookup.prompt(found, title: " Council news "),
      """
      Article: Council news
      Sentence: Its members voted to defer the levy.
      Selected: defer
      What does the selected text mean in this sentence?
      """)
    XCTAssertFalse(QuickLookup.prompt(found, title: "").contains("Article:"))
    XCTAssertTrue(QuickLookup.instructions.contains("at most \(QuickLookup.explanationWords) words"))
    // 50 words at about 1.35 tokens each (68), up to three times that in other languages,
    // plus room for punctuation.
    XCTAssertEqual(QuickLookup.maxAnswerTokens, 224)
  }

  func testTheAnswerIsCleanedAndACutOffAnswerSaysSo() {
    XCTAssertEqual(QuickLookup.cleaned("  **Explanation:** To put off until later. \n"), "To put off until later.")
    XCTAssertEqual(QuickLookup.finished("To put off until later."), "To put off until later.")
    XCTAssertEqual(QuickLookup.finished("To put off until"), "To put off until…")
    XCTAssertEqual(QuickLookup.finished("“Later.”"), "“Later.”")
    XCTAssertEqual(QuickLookup.finished("  "), "")
  }
}
