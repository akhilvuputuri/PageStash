import XCTest

@testable import ReaderCore

final class ListeningTests: XCTestCase {
  private let text = "First sentence here. Second one!\n\nA new paragraph starts. It ends."

  func testScriptSplitsParagraphsIntoSentencesWithOffsets() {
    let script = ListeningScript(text: text)
    XCTAssertEqual(
      script.sentences.map(\.text),
      ["First sentence here.", "Second one!", "A new paragraph starts.", "It ends."])
    // Offsets count non-whitespace characters only.
    XCTAssertEqual(script.sentences.map(\.offset), [0, 18, 28, 48])
    XCTAssertEqual(script.sentences.map(\.weight), [18, 10, 20, 7])
    XCTAssertEqual(script.weight, 55)
    XCTAssertEqual(script.sentences[0].key, "Firstsentencehere.")
  }

  func testScriptFromPlainTextIgnoresSpacingDifferences() {
    let html = "<p>Read <a href='x'>this</a>. Then <em>that</em>, please.</p><p>&nbsp;</p>"
    let script = ListeningScript(text: ArticleText.plainText(html: html))
    XCTAssertEqual(script.count, 2)
    // The reader's own text has no space before the full stop; the keys match it anyway.
    XCTAssertEqual(script.sentences.map(\.key), ["Readthis.", "Thenthat,please."])
  }

  func testEmptyTextHasNoSentences() {
    let script = ListeningScript(text: "  \n\n  ")
    XCTAssertTrue(script.isEmpty)
    XCTAssertEqual(script.index(atFraction: 0.5), 0)
    XCTAssertEqual(script.fraction(before: 0), 0)
  }

  func testLongSentencesAreCutAtSpaces() {
    let long = Array(repeating: "word", count: 50).joined(separator: " ")  // 249 characters
    let script = ListeningScript(text: long, maxCharacters: 100)
    XCTAssertGreaterThan(script.count, 2)
    XCTAssertTrue(script.sentences.allSatisfy { $0.text.count <= 100 })
    XCTAssertTrue(script.sentences.allSatisfy { !$0.text.hasPrefix(" ") && !$0.text.hasSuffix(" ") })
    XCTAssertEqual(script.weight, 200)
    let unbroken = String(repeating: "x", count: 250)
    XCTAssertEqual(ListeningScript.pieces(unbroken, maxCharacters: 100).map(\.count), [100, 100, 50])
  }

  func testPositionsMapToSentencesAndBack() {
    let script = ListeningScript(text: text)
    XCTAssertEqual(script.index(atFraction: 0), 0)
    XCTAssertEqual(script.index(atFraction: 17.0 / 55), 0)
    XCTAssertEqual(script.index(atFraction: 18.0 / 55), 1)
    XCTAssertEqual(script.index(atFraction: 0.6), 2)
    XCTAssertEqual(script.index(atFraction: 1), 3)
    XCTAssertEqual(script.index(atFraction: .nan), 0)
    XCTAssertEqual(script.fraction(before: 2), 28.0 / 55, accuracy: 1e-9)
    XCTAssertEqual(script.fraction(before: 4), 1)
    for index in 0..<script.count {
      XCTAssertEqual(script.index(atFraction: script.fraction(before: index)), index)
    }
  }

  func testStartIndexRestartsAFinishedArticle() {
    let script = ListeningScript(text: text)
    XCTAssertEqual(script.startIndex(fraction: 0.6), 2)
    XCTAssertEqual(script.startIndex(fraction: 0.995), 0)
    XCTAssertEqual(script.startIndex(fraction: 1), 0)
    XCTAssertEqual(script.startIndex(fraction: .infinity), 0)
  }

  func testLanguageComesFromTheHTMLElement() {
    XCTAssertEqual(
      ListeningScript.language(html: "<!doctype html><html lang=\"en-GB\" dir=\"ltr\"><head>"),
      "en-GB")
    XCTAssertEqual(ListeningScript.language(html: "<html dir='rtl' lang='ar'>"), "ar")
    XCTAssertEqual(ListeningScript.language(html: "<HTML LANG=pt_BR>"), "pt-BR")
    XCTAssertNil(ListeningScript.language(html: "<html><body lang=\"fr\">"))
  }

  func testClockEstimatesThenCalibratesFromMeasuredSentences() {
    let script = ListeningScript(text: text)
    var clock = ListeningClock(script: script)
    XCTAssertEqual(clock.duration, 55.0 / 15, accuracy: 1e-9)
    clock.record(sentence: 0, seconds: 3.6)  // 18 characters: 5 a second
    XCTAssertEqual(clock.charactersPerSecond, 5, accuracy: 1e-9)
    XCTAssertEqual(clock.seconds(of: 0), 3.6, accuracy: 1e-9)
    XCTAssertEqual(clock.seconds(of: 1), 2, accuracy: 1e-9)
    XCTAssertEqual(clock.time(before: 2), 5.6, accuracy: 1e-9)
    XCTAssertEqual(clock.duration, 3.6 + 37.0 / 5, accuracy: 1e-9)
    // Recording a sentence again replaces its measurement.
    clock.record(sentence: 0, seconds: 1.8)
    XCTAssertEqual(clock.charactersPerSecond, 10, accuracy: 1e-9)
    clock.record(sentence: 9, seconds: 1)
    clock.record(sentence: 1, seconds: .nan)
    XCTAssertEqual(clock.charactersPerSecond, 10, accuracy: 1e-9)
  }

  func testClockFindsTheSentenceAtATime() {
    let script = ListeningScript(text: text)
    var clock = ListeningClock(script: script)
    for index in 0..<script.count { clock.record(sentence: index, seconds: 2) }
    XCTAssertEqual(clock.sentence(at: 0), 0)
    XCTAssertEqual(clock.sentence(at: 1.99), 0)
    XCTAssertEqual(clock.sentence(at: 2), 1)
    XCTAssertEqual(clock.sentence(at: 7.5), 3)
    XCTAssertEqual(clock.sentence(at: 100), 3)
  }

  func testSkipMovesBySecondsAndAlwaysMovesForward() {
    let script = ListeningScript(text: (1...20).map { "Sentence number \($0)." }.joined(separator: " "))
    var clock = ListeningClock(script: script)
    for index in 0..<script.count { clock.record(sentence: index, seconds: 5) }
    XCTAssertEqual(clock.skip(from: 4, elapsed: 1, by: 15), 7)
    XCTAssertEqual(clock.skip(from: 4, elapsed: 1, by: -15), 1)
    XCTAssertEqual(clock.skip(from: 4, elapsed: 0, by: 1), 5)  // at least one sentence on
    XCTAssertEqual(clock.skip(from: 4, elapsed: 4, by: -1), 4)  // back to this sentence's start
    XCTAssertEqual(clock.skip(from: 1, elapsed: 0, by: -60), 0)
    XCTAssertEqual(clock.skip(from: 18, elapsed: 0, by: 60), 19)
    XCTAssertEqual(clock.skip(from: 19, elapsed: 0, by: 15), 19)
  }

  func testVoiceChoicePrefersQualityThenRegion() {
    let voices = [
      ListeningVoice(id: "us", name: "Samantha", language: "en-US", quality: .standard),
      ListeningVoice(id: "gb", name: "Daniel", language: "en-GB", quality: .standard),
      ListeningVoice(id: "au-e", name: "Karen", language: "en-AU", quality: .enhanced),
      ListeningVoice(id: "us-p", name: "Zoe", language: "en-US", quality: .premium),
      ListeningVoice(id: "bells", name: "Bells", language: "en-US", quality: .standard, isNovelty: true),
      ListeningVoice(id: "me", name: "Me", language: "en-US", quality: .premium, isPersonal: true),
      ListeningVoice(id: "fr", name: "Thomas", language: "fr-FR", quality: .standard),
    ]
    let english = ListeningVoices.choices(for: "en-GB", among: voices, preferred: ["en-US"])
    XCTAssertEqual(english.map(\.id), ["us-p", "au-e", "gb", "us"])
    // Without a region, the person's own region for the language comes first.
    let plain = ListeningVoices.choices(
      for: "en", among: voices.filter { $0.quality == .standard }, preferred: ["fr-FR", "en-GB"])
    XCTAssertEqual(plain.map(\.id), ["gb", "us"])
    XCTAssertEqual(
      ListeningVoices.best(for: "en", among: voices, preferred: [], saved: "gb")?.id, "gb")
    XCTAssertEqual(
      ListeningVoices.best(for: "en", among: voices, preferred: [], saved: "fr")?.id, "us-p")
    // No article language: the person's first language.
    XCTAssertEqual(
      ListeningVoices.best(for: nil, among: voices, preferred: ["fr-CA"], saved: nil)?.id, "fr")
    XCTAssertNil(ListeningVoices.best(for: "ja", among: voices, preferred: ["en-US"], saved: nil))
    XCTAssertTrue(ListeningVoices.onlyStandard(plain))
    XCTAssertFalse(ListeningVoices.onlyStandard(english))
    XCTAssertEqual(ListeningVoice.Quality.premium.label, "Premium")
    XCTAssertNil(ListeningVoice.Quality.standard.label)
  }

  func testBaseLanguage() {
    XCTAssertEqual(ListeningVoices.baseLanguage("en-GB"), "en")
    XCTAssertEqual(ListeningVoices.baseLanguage("zh_Hant_TW"), "zh")
    XCTAssertEqual(ListeningVoices.region("zh-Hant-TW"), "TW")
    XCTAssertEqual(ListeningVoices.region("es-419"), "419")
    XCTAssertNil(ListeningVoices.region("en"))
  }

  func testSpeedLabelsAndNearest() {
    XCTAssertEqual(ListeningSpeed.options.map(ListeningSpeed.label), [
      "0.8×", "1×", "1.2×", "1.5×", "1.75×", "2×",
    ])
    XCTAssertEqual(ListeningSpeed.nearest(1.3), 1.2)
    XCTAssertEqual(ListeningSpeed.nearest(3), 2)
    XCTAssertEqual(ListeningSpeed.nearest(0.5), 0.8)
  }

  func testElapsedStaysWithinTheSentence() {
    let script = ListeningScript(text: text)
    var clock = ListeningClock(script: script)
    for index in 0..<script.count { clock.record(sentence: index, seconds: 2) }
    XCTAssertEqual(clock.elapsed(at: 1, secondsIntoSentence: nil), 2)
    XCTAssertEqual(clock.elapsed(at: 1, secondsIntoSentence: 0.5), 2.5)
    // Silence before the sentence's audio (negative) or after it never moves the playhead out.
    XCTAssertEqual(clock.elapsed(at: 1, secondsIntoSentence: -3), 2)
    XCTAssertEqual(clock.elapsed(at: 1, secondsIntoSentence: 9), 4)
    XCTAssertEqual(clock.elapsed(at: 1, secondsIntoSentence: .nan), 2)
  }

  func testReaderFollowsOnlyALiveListenOfItsOwnPage() {
    let show = ListeningFollow.action(
      page: "a", listening: "a", cue: "a", playing: true, userScrolling: false,
      secondsSinceUserScroll: 60)
    XCTAssertEqual(show, .show(follow: true))
    // Stopped or finished: the player has no article, whatever cue is left.
    XCTAssertEqual(
      ListeningFollow.action(
        page: "a", listening: nil, cue: "a", playing: true, userScrolling: false,
        secondsSinceUserScroll: 60),
      .clear)
    // Another article is playing, or the cue is stale from another one.
    XCTAssertEqual(
      ListeningFollow.action(
        page: "a", listening: "b", cue: "b", playing: true, userScrolling: false,
        secondsSinceUserScroll: 60),
      .clear)
    XCTAssertEqual(
      ListeningFollow.action(
        page: "a", listening: "a", cue: "b", playing: true, userScrolling: false,
        secondsSinceUserScroll: 60),
      .clear)
    XCTAssertEqual(
      ListeningFollow.action(
        page: "a", listening: "a", cue: nil, playing: true, userScrolling: false,
        secondsSinceUserScroll: 60),
      .clear)
    // The reader is scrolling, or just did: highlight without moving the page.
    XCTAssertEqual(
      ListeningFollow.action(
        page: "a", listening: "a", cue: "a", playing: true, userScrolling: true,
        secondsSinceUserScroll: 60),
      .show(follow: false))
    XCTAssertEqual(
      ListeningFollow.action(
        page: "a", listening: "a", cue: "a", playing: true, userScrolling: false,
        secondsSinceUserScroll: 2),
      .show(follow: false))
  }

  func testASystemCancelResynthesisesOnceThenGivesUp() {
    var synthesis = ListeningSynthesis()
    XCTAssertEqual(synthesis.cancelled(0), .ignore, "Nothing is being synthesised")
    synthesis.started(4)
    XCTAssertEqual(synthesis.cancelled(3), .ignore, "A late cancel for an earlier sentence")
    XCTAssertEqual(synthesis.cancelled(4), .retry)
    synthesis.started(4)
    XCTAssertEqual(synthesis.cancelled(4), .giveUp, "The same sentence cancelled again")
    XCTAssertFalse(synthesis.isSynthesizing)
    // A sentence that synthesised fine lets the next one be retried once too.
    synthesis.started(5)
    XCTAssertEqual(synthesis.cancelled(5), .retry)
    synthesis.started(5)
    synthesis.finished()
    synthesis.started(6)
    XCTAssertEqual(synthesis.cancelled(6), .retry)
    // A seek or pause starts over.
    synthesis.reset()
    synthesis.started(6)
    XCTAssertEqual(synthesis.cancelled(6), .retry)
  }

  func testPausedListenHighlightsWithoutMovingThePage() {
    // Paused: the reader may have read on; reopening must not scroll back to the paused sentence.
    XCTAssertEqual(
      ListeningFollow.action(
        page: "a", listening: "a", cue: "a", playing: false, userScrolling: false,
        secondsSinceUserScroll: 60),
      .show(follow: false))
    // A paused listen of another article still clears the page.
    XCTAssertEqual(
      ListeningFollow.action(
        page: "a", listening: "b", cue: "b", playing: false, userScrolling: false,
        secondsSinceUserScroll: 60),
      .clear)
  }
}
