import XCTest

@testable import ReaderCore

/// Opening a cited article at the cited passage: which passage a citation carries and finding it
/// in the page's indexed text with the highlights' matching. Synthetic text only.
final class CitedPassageTests: XCTestCase {
  /// The page's indexed text as the reader's page script sends it: whitespace removed.
  private func page(_ text: String) -> [UInt16] {
    Array(text.utf16.filter { !HighlightAnchoring.isSpace($0) })
  }
  private func text(_ span: HighlightAnchoring.Span?, _ page: [UInt16]) -> String? {
    span.map { String(decoding: page[$0.start..<$0.end], as: UTF16.self) }
  }

  func testTheCitationCarriesThePassageThatSharesMostWithTheAnswer() {
    let passages = [
      "The museum opened in 1901 and moved twice.",
      "Heat pumps move heat with a refrigerant loop instead of burning fuel.",
    ]
    XCTAssertEqual(
      CitedPassage.best(passages, answer: "They use a refrigerant loop to move heat."), passages[1])
    XCTAssertEqual(CitedPassage.best(passages, answer: "Nothing in common."), passages[0])
    XCTAssertEqual(CitedPassage.best(["Only one."], answer: "x"), "Only one.")
    XCTAssertEqual(CitedPassage.best([], answer: "x"), "")
  }

  func testTheWholePassageIsFoundAcrossOtherSpacingAndTypography() {
    let article = page(
      "Intro words.\n\nHeat pumps don\u{2019}t burn fuel \u{2014} they move   heat.\n\nA refrigerant loop does it. Outro.")
    let passage = "Heat pumps don't burn fuel - they move heat.\n\nA refrigerant loop does it."
    let span = CitedPassage.locate(passage: passage, answer: "", in: article)
    XCTAssertEqual(
      text(span, article), "Heatpumpsdon\u{2019}tburnfuel\u{2014}theymoveheat.Arefrigerantloopdoesit.")
  }

  func testASentenceIsFoundWhenTheWholePassageDiffersFromThePage() {
    // The plain text kept an entity the page shows decoded, so the whole passage isn't there.
    let article = page(
      "Caf\u{E9} owners said the new heat pumps halved their bills. Others waited for grants to arrive.")
    let passage =
      "Caf&eacute; owners said the new heat pumps halved their bills. Others waited for grants to arrive."
    let texts = CitedPassage.searchTexts(passage: passage, answer: "Grants were slow to arrive.")
    XCTAssertEqual(texts.first, passage)
    XCTAssertEqual(texts[1], "Others waited for grants to arrive.")
    let span = CitedPassage.locate(passage: passage, answer: "Grants were slow to arrive.", in: article)
    XCTAssertEqual(text(span, article), "Otherswaitedforgrantstoarrive.")
  }

  func testShortSentencesAreNotTriedAloneAndMissingPassagesAreNil() {
    let texts = CitedPassage.searchTexts(
      passage: "Yes. The long sentence about heat pumps is here.", answer: "")
    XCTAssertEqual(
      texts, ["Yes. The long sentence about heat pumps is here.", "The long sentence about heat pumps is here."])
    XCTAssertNil(
      CitedPassage.locate(passage: "Yes. Nothing like this is in it.", answer: "", in: page("Yes. Other text.")))
    XCTAssertNil(CitedPassage.locate(passage: "  ", answer: "", in: page("Anything.")))
  }
}
