import XCTest

@testable import ReaderCore

/// "Ask Your Library": retrieval, passage budgeting, the prompt and citation checks, with a
/// scripted model standing in for guided generation. Synthetic data only.
final class LibraryQuestionTests: XCTestCase {
  /// Returns scripted cited answers and records each request. Enforces the window like the real
  /// model, using the estimate.
  final class CitedModel: LocalLanguageModel, @unchecked Sendable {
    let label = "apple-on-device"
    let contextTokens: Int
    var availability: LocalModelAvailability = .available
    private let lock = NSLock()
    private var _requests: [CitedAnswerRequest] = []
    var requests: [CitedAnswerRequest] {
      lock.lock()
      defer { lock.unlock() }
      return _requests
    }
    let reply: (CitedAnswerRequest) throws -> CitedAnswerDraft
    /// Thrown after the answer text streamed, before the source list: a cut-off answer.
    var failAfterAnswer: LocalModelError?
    private var _plainRequests = 0
    var plainRequests: Int {
      lock.lock()
      defer { lock.unlock() }
      return _plainRequests
    }
    init(
      contextTokens: Int = 4096, reply: @escaping (CitedAnswerRequest) throws -> CitedAnswerDraft
    ) {
      self.contextTokens = contextTokens
      self.reply = reply
    }
    func respondCitedAnswer(_ request: CitedAnswerRequest) async throws -> CitedAnswerDraft {
      lock.lock()
      _plainRequests += 1
      lock.unlock()
      return try reply(request)
    }
    func respond(instructions: String, prompt: String, maxResponseTokens: Int) async throws
      -> String
    { throw LocalModelError.failed }
    func stream(instructions: String, prompt: String, maxResponseTokens: Int)
      -> AsyncThrowingStream<String, Error>
    { AsyncThrowingStream { $0.finish(throwing: LocalModelError.failed) } }
    func respondNote(_ request: NoteRequest) async throws -> NoteDraft { throw LocalModelError.failed }
    func streamNote(_ request: NoteRequest) -> AsyncThrowingStream<NoteDraft, Error> {
      AsyncThrowingStream { $0.finish(throwing: LocalModelError.failed) }
    }
    func streamCitedAnswer(_ request: CitedAnswerRequest)
      -> AsyncThrowingStream<CitedAnswerDraft, Error>
    {
      lock.lock()
      _requests.append(request)
      lock.unlock()
      return AsyncThrowingStream { continuation in
        do {
          if TokenEstimate.tokens(request.instructions + request.prompt)
            + request.maxResponseTokens > self.contextTokens
          {
            throw LocalModelError.contextTooLong
          }
          let draft = try self.reply(request)
          // Like guided generation: the answer streams first, the source list arrives last.
          continuation.yield(CitedAnswerDraft(answer: draft.answer))
          if let failure = self.failAfterAnswer { throw failure }
          continuation.yield(draft)
          continuation.finish()
        } catch { continuation.finish(throwing: error) }
      }
    }
  }

  private func article(
    _ id: String, _ title: String, text: String?, gist: String? = nil, site: String? = "example.org"
  ) -> LibraryQuestion.Article {
    LibraryQuestion.Article(id: id, title: title, site: site, text: text, gist: gist)
  }
  private func collect(_ stream: AsyncThrowingStream<LibraryQuestion.Answer, Error>) async throws
    -> [LibraryQuestion.Answer]
  {
    var all: [LibraryQuestion.Answer] = []
    for try await answer in stream { all.append(answer) }
    return all
  }
  private let filler =
    "Unrelated filler sentence about weather and gardens that pads the article out a little more."

  // MARK: Retrieval

  func testCandidatesRankFullTextThenNotesAndKeepOnlyEligible() {
    let notes = [
      "c": LibraryQuestion.NoteHint(gist: nil, topics: ["battery chemistry"]),
      "d": LibraryQuestion.NoteHint(gist: "How solid-state battery cells age", topics: []),
      "z": LibraryQuestion.NoteHint(gist: nil, topics: ["battery"]),
    ]
    let ids = LibraryQuestion.candidates(
      question: "Why do battery cells degrade?", searchHits: ["a", "b", "trashed"], notes: notes,
      eligible: ["a", "b", "c", "d", "e"])
    // a: 2.0 (first hit). c: 1 (topic "battery"). b: 1.0 (second hit) ties with c, and c comes
    // later in library order. d: 0.5 + 0.5 (gist "battery", "cells"). "trashed" and "z" aren't
    // eligible; e matches nothing.
    XCTAssertEqual(ids, ["a", "b", "c", "d"])
  }

  func testAnswerableSkipsArticlesWithoutTextOrGistAndStopsAtFour() {
    // Title-only matches (not downloaded, no note) come first in the ranking but can't answer.
    let ranked = ["t1", "t2", "a", "g", "b", "c", "d", "e"]
    var loaded: [String] = []
    let kept = LibraryQuestion.answerable(ranked) { id in
      loaded.append(id)
      if id.hasPrefix("t") { return self.article(id, id, text: nil) }
      if id == "g" { return self.article(id, id, text: nil, gist: "A gist.") }
      return self.article(id, id, text: "Text of \(id).")
    }
    XCTAssertEqual(kept.map(\.id), ["a", "g", "b", "c"])
    XCTAssertEqual(loaded, ["t1", "t2", "a", "g", "b", "c"])
  }

  func testCandidatesAreAllMatchesAndEmptyWithoutAnyMatch() {
    let eligible = (0..<10).map { "a\($0)" }
    XCTAssertEqual(
      LibraryQuestion.candidates(question: "x", searchHits: eligible, notes: [:], eligible: eligible),
      eligible)
    XCTAssertTrue(
      LibraryQuestion.candidates(question: "rockets", searchHits: [], notes: [:], eligible: eligible)
        .isEmpty)
  }

  func testRetrievalTextAddsThePreviousQuestionForFollowUps() {
    XCTAssertEqual(LibraryQuestion.retrievalText("Why?", history: []), "Why?")
    let history = [
      LibraryQuestion.Turn(question: "Old question", answer: "a"),
      LibraryQuestion.Turn(question: "What do my articles say about heat pumps?", answer: "b"),
    ]
    XCTAssertEqual(
      LibraryQuestion.retrievalText("And what about costs?", history: history),
      "And what about costs? What do my articles say about heat pumps?")
  }

  func testWeakWhenNoArticleCoversHalfTheQuestion() {
    let strong = article("a", "Heat pumps in cold climates", text: "Heat pumps work below freezing.")
    let weak = article("b", "Gardening", text: "Tomatoes like heat.")
    XCTAssertFalse(
      LibraryQuestion.isWeak(question: "Do heat pumps work when freezing?", articles: [weak, strong]))
    XCTAssertTrue(
      LibraryQuestion.isWeak(question: "Do heat pumps work when freezing?", articles: [weak]))
    XCTAssertTrue(LibraryQuestion.isWeak(question: "anything", articles: []))
  }

  func testMergePutsPreferredFirstWithoutRepeats() {
    XCTAssertEqual(
      LibraryQuestion.merge(["s1", "a"], ["a", "b", "c", "d"]), ["s1", "a", "b", "c", "d"])
  }

  // MARK: Passages

  func testSourcesGiveEachMatchingArticleItsBestPassageAndKeepTags() {
    let long = Array(repeating: filler, count: 30).joined(separator: "\n\n")
    let a = article("a", "Heat pumps explained", text: long + "\n\nHeat pumps move heat with a refrigerant loop.")
    let b = article("b", "Home energy costs", text: "Running a heat pump costs less than gas.\n\n" + long)
    let c = article("c", "Unrelated", text: long)
    let sources = LibraryQuestion.sources(
      question: "How does a heat pump move heat?", articles: [a, b, c], budgetTokens: 400)
    XCTAssertEqual(sources.map(\.number), [1, 2])
    XCTAssertEqual(sources.map(\.articleID), ["a", "b"])
    XCTAssertTrue(sources[0].passages.contains { $0.contains("refrigerant loop") })
    XCTAssertTrue(sources[1].passages.contains { $0.contains("costs less than gas") })
    // Within budget, headings included.
    let used = sources.reduce(0) { total, source in
      total + LibraryQuestion.headingTokens(
        article(source.articleID, source.title, text: nil))
        + source.passages.reduce(0) { $0 + TokenEstimate.tokens($1) + 4 }
    }
    XCTAssertLessThanOrEqual(used, 400)
  }

  func testSourcesUseOpeningsWhenNothingMatchesAndGistsWithoutText() {
    let a = article("a", "First", text: "Opening of the first article.\n\n" + filler)
    let b = article("b", "Not downloaded", text: nil, gist: "A gist about the second article.")
    let c = article("c", "Neither", text: nil)
    let sources = LibraryQuestion.sources(
      question: "What have I saved lately?", articles: [a, b, c], budgetTokens: 2000)
    XCTAssertEqual(sources.map(\.articleID), ["a", "b"])
    XCTAssertEqual(sources[1].passages, ["A gist about the second article."])
    XCTAssertTrue(sources[0].passages[0].hasPrefix("Opening of the first article."))
    // Only an article's own text can be found in it; a gist can't.
    XCTAssertEqual(sources.map(\.quotable), [true, false])
  }

  func testBudgetArithmeticForTheOnDeviceWindow() {
    let model = CitedModel { _ in CitedAnswerDraft() }
    // (4096 - 500 answer - 450 overhead) * 0.6 = 1887; then * 0.35 = 1101.
    XCTAssertEqual(LibraryQuestion.passageBudget(model, historyTokens: 0, fraction: 0.6), 1887)
    XCTAssertEqual(LibraryQuestion.passageBudget(model, historyTokens: 0, fraction: 0.35), 1101)
    XCTAssertEqual(LibraryQuestion.passageBudget(model, historyTokens: 450, fraction: 0.6), 1617)
  }

  func testRecentTurnsKeepTheNewestWithinBudget() {
    let turns = (1...5).map {
      LibraryQuestion.Turn(question: "Question \($0)", answer: String(repeating: "word ", count: 100))
    }
    let kept = LibraryQuestion.recentTurns(turns)
    // Each turn costs about 175 estimated tokens, so two of the last three fit in 450.
    XCTAssertEqual(kept.map(\.question), ["Question 4", "Question 5"])
    XCTAssertEqual(kept[0].answer.count, 500)
  }

  // MARK: Citations

  func testResolveKeepsOnlySuppliedSourcesOnce() {
    let sources = LibraryQuestion.sources(
      question: "pumps",
      articles: [article("a", "A", text: "Pumps one."), article("b", "B", text: "Pumps two.")],
      budgetTokens: 500)
    let answer = LibraryQuestion.resolve(
      CitedAnswerDraft(answer: " Pumps move heat. ", sources: [2, 7, 0, 2, -1, 1]),
      sources: sources, complete: true)
    XCTAssertEqual(answer.text, "Pumps move heat.")
    XCTAssertEqual(answer.citations.map(\.number), [2, 1])
    XCTAssertEqual(answer.citations.map(\.articleID), ["b", "a"])
    XCTAssertEqual(answer.citations[0].passage, "Pumps two.")
    XCTAssertTrue(answer.citations[0].quotable)
    XCTAssertFalse(answer.isUncited)
  }

  func testACitationCarriesThePassageNearestTheAnswer() {
    let filler = String(repeating: "Unrelated words about gardens and weather. ", count: 20)
    let text = "Heat pumps cost less to run than gas boilers.\n\n" + filler
      + "\n\nGrants pay for part of a heat pump installation."
    let sources = LibraryQuestion.sources(
      question: "heat pumps", articles: [article("a", "A", text: text)], budgetTokens: 2000)
    XCTAssertGreaterThan(sources[0].passages.count, 1)
    let answer = LibraryQuestion.resolve(
      CitedAnswerDraft(answer: "Grants pay for part of the installation.", sources: [1]),
      sources: sources, complete: true)
    XCTAssertTrue(answer.citations[0].passage.contains("Grants pay for part"))
    XCTAssertFalse(answer.citations[0].passage.contains("cost less to run"))
  }

  func testAnswersWithoutValidCitationsAreUncitedAndNotFoundCitesNothing() {
    let sources = LibraryQuestion.sources(
      question: "pumps", articles: [article("a", "A", text: "Pumps.")], budgetTokens: 500)
    let invented = LibraryQuestion.resolve(
      CitedAnswerDraft(answer: "Something.", sources: [3]), sources: sources, complete: true)
    XCTAssertTrue(invented.citations.isEmpty)
    XCTAssertTrue(invented.isUncited)
    let none = LibraryQuestion.resolve(
      CitedAnswerDraft(answer: "Something.", sources: nil), sources: sources, complete: true)
    XCTAssertTrue(none.isUncited)
    let notFound = LibraryQuestion.resolve(
      CitedAnswerDraft(answer: "Your saved articles don't say.", sources: [1]), sources: sources,
      complete: true)
    XCTAssertTrue(notFound.saysNotFound)
    XCTAssertTrue(notFound.citations.isEmpty)
    XCTAssertFalse(notFound.isUncited)
    XCTAssertTrue(
      LibraryQuestion.resolve(
        CitedAnswerDraft(answer: "Your saved articles don\u{2019}t say.", sources: []),
        sources: sources, complete: true
      ).saysNotFound)
    // Still streaming: not yet called uncited.
    XCTAssertFalse(
      LibraryQuestion.resolve(CitedAnswerDraft(answer: "So"), sources: sources, complete: false)
        .isUncited)
  }

  // MARK: Answering

  func testAnswerStreamsAndCitesFromTheNumberedPrompt() async throws {
    let model = CitedModel { request in
      XCTAssertTrue(request.prompt.contains("[1] Heat pumps explained (example.org)"))
      XCTAssertTrue(request.prompt.contains("[2] Home energy costs (example.org)"))
      XCTAssertTrue(request.prompt.hasSuffix("QUESTION: How much does a heat pump cost to run?"))
      XCTAssertEqual(request.instructions, LibraryQuestion.instructions)
      XCTAssertEqual(request.maxResponseTokens, 500)
      return CitedAnswerDraft(answer: "Less than gas.", sources: [2])
    }
    let all = try await collect(
      LibraryQuestion.answer(
        "  How much does a heat pump cost to run?  ", history: [],
        articles: [
          article("a", "Heat pumps explained", text: "Heat pumps move heat."),
          article("b", "Home energy costs", text: "A heat pump costs less to run than gas."),
        ], model: model))
    let last = try XCTUnwrap(all.last)
    XCTAssertTrue(last.complete)
    XCTAssertEqual(last.text, "Less than gas.")
    XCTAssertEqual(last.citations.map(\.articleID), ["b"])
    XCTAssertFalse(all.dropLast().contains { $0.complete })
    XCTAssertEqual(model.requests.count, 1)
  }

  func testFollowUpsCarryEarlierTurnsAsContext() async throws {
    let model = CitedModel { request in
      XCTAssertTrue(request.prompt.contains("EARLIER IN THIS CONVERSATION"))
      XCTAssertTrue(request.prompt.contains("Q: What is a heat pump?\nA: A device that moves heat."))
      return CitedAnswerDraft(answer: "Yes.", sources: [1])
    }
    _ = try await collect(
      LibraryQuestion.answer(
        "Is it efficient?",
        history: [.init(question: "What is a heat pump?", answer: "A device that moves heat.")],
        articles: [article("a", "Heat pumps", text: "Heat pumps are efficient.")], model: model))
    XCTAssertEqual(model.requests.count, 1)
  }

  func testOverflowRetriesWithFewerPassages() async throws {
    // The real tokenizer can count more than the estimate: the first prompt overflows.
    let long = (1...200).map { "Heat pump passage number \($0) about efficiency and cost." }
      .joined(separator: "\n\n")
    let model = CitedModel { request in
      if TokenEstimate.tokens(request.prompt) > 1500 { throw LocalModelError.contextTooLong }
      return CitedAnswerDraft(answer: "Fine.", sources: [1])
    }
    let all = try await collect(
      LibraryQuestion.answer(
        "heat pump efficiency", history: [], articles: [article("a", "Pumps", text: long)],
        model: model))
    XCTAssertEqual(model.requests.count, 2)
    guard model.requests.count == 2 else { return }
    XCTAssertGreaterThan(model.requests[0].prompt.count, model.requests[1].prompt.count)
    XCTAssertEqual(all.last?.citations.count, 1)
  }

  func testCutOffAnswerKeepsWhatStreamedAsUncited() async throws {
    let model = CitedModel { _ in CitedAnswerDraft(answer: "Heat pumps move heat", sources: [1]) }
    model.failAfterAnswer = .malformedAnswer
    let all = try await collect(
      LibraryQuestion.answer(
        "Pumps?", history: [], articles: [article("a", "A", text: "Pumps.")], model: model))
    let last = try XCTUnwrap(all.last)
    XCTAssertTrue(last.complete)
    XCTAssertEqual(last.text, "Heat pumps move heat")
    XCTAssertTrue(last.citations.isEmpty)
    XCTAssertTrue(last.isUncited)
  }

  func testMalformedAnswerWithoutTextIsStillAnError() async {
    let model = CitedModel { _ in CitedAnswerDraft(answer: "", sources: nil) }
    model.failAfterAnswer = .malformedAnswer
    do {
      _ = try await collect(
        LibraryQuestion.answer(
          "Pumps?", history: [], articles: [article("a", "A", text: "Pumps.")], model: model))
      XCTFail("Expected malformedAnswer")
    } catch {
      XCTAssertEqual(error as? LocalModelError, .malformedAnswer)
    }
  }

  func testNonStreamingMakesOnePlainRequestAndYieldsOnce() async throws {
    let model = CitedModel { _ in CitedAnswerDraft(answer: "Less than gas.", sources: [1]) }
    let all = try await collect(
      LibraryQuestion.answer(
        "Pumps?", history: [], articles: [article("a", "A", text: "Pumps.")], model: model,
        streaming: false))
    XCTAssertEqual(all.count, 1)
    XCTAssertEqual(all.first?.complete, true)
    XCTAssertEqual(all.first?.citations.map(\.articleID), ["a"])
    XCTAssertEqual(model.plainRequests, 1)
    XCTAssertTrue(model.requests.isEmpty)
  }

  func testNothingToAnswerFromNeverCallsTheModel() async {
    let model = CitedModel { _ in CitedAnswerDraft(answer: "x", sources: [1]) }
    do {
      _ = try await collect(
        LibraryQuestion.answer(
          "Anything?", history: [], articles: [article("a", "No text", text: nil)], model: model))
      XCTFail("Expected nothingFound")
    } catch {
      XCTAssertEqual(error as? LibraryQuestion.Failure, .nothingFound)
    }
    XCTAssertTrue(model.requests.isEmpty)
  }

  func testEmptyAnswerIsAnError() async {
    let model = CitedModel { _ in CitedAnswerDraft(answer: "  ", sources: [1]) }
    do {
      _ = try await collect(
        LibraryQuestion.answer(
          "Pumps?", history: [], articles: [article("a", "A", text: "Pumps.")], model: model))
      XCTFail("Expected emptyAnswer")
    } catch {
      XCTAssertEqual(error as? LocalModelError, .emptyAnswer)
    }
  }

  func testProvidersWithoutGuidedGenerationAnswerUncited() async throws {
    // FakeModel has no `streamCitedAnswer`, so the protocol's default streams plain text.
    let model = FakeModel { _, _ in "Plain answer." }
    let all = try await collect(
      LibraryQuestion.answer(
        "Pumps?", history: [], articles: [article("a", "A", text: "Pumps.")], model: model))
    XCTAssertEqual(all.last?.text, "Plain answer.")
    XCTAssertEqual(all.last?.isUncited, true)
  }

  // MARK: Full-text candidates

  func testRankedSearchMatchesAnyWordAndPrefersTitles() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try LocalStore(root: root)
    let titled = ReadingItem(id: UUID().uuidString, title: "Battery chemistry basics", assets: [])
    let aged = ReadingItem(id: UUID().uuidString, title: "How wine ages", assets: [])
    let other = ReadingItem(id: UUID().uuidString, title: "Unrelated", assets: [])
    try store.apply(LibraryPage(items: [other, aged, titled], cursor: 1))
    // Either word matches; the title with both ranks first.
    XCTAssertEqual(
      try store.rankedSearch("How do batteries age in the cold battery?", limit: 5),
      [titled.id, aged.id])
    XCTAssertTrue(try store.rankedSearch("the and of", limit: 5).isEmpty)
    XCTAssertEqual(
      LocalStore.anyWordExpression("Batteries batteries \"age\"?"), "\"batter\"* OR \"age\"*")
  }
}
