import Foundation

/// "Ask Your Library" (3 December 2026): a question across every saved article, answered by the
/// on-device model from passages of the few articles that match best, with the sources it used
/// cited by number. Everything here is pure or goes through `LocalLanguageModel`, so `swift test`
/// covers retrieval, budgeting, the prompt and citation checks without the real model.
///
/// 1. Candidates (`candidates`): the local full-text index ranks articles whose title or text
///    contain the question's words (`LocalStore.rankedSearch`); notes' topics and one-line gists
///    that share words with the question add to an article's score. The best `maxArticles` that
///    have downloaded text or a gist are kept (`answerable`), so title-only matches can't crowd
///    out articles that can answer.
/// 2. Passages (`sources`): every candidate's text is split like `ArticleQuestion` does, all
///    passages are scored together, each article's best passage goes in first and the rest fill
///    the budget by score. Every passage stays tagged with its article, which becomes source [n].
/// 3. Answer (`answer`): guided generation returns the answer and the source numbers it used.
///    `resolve` keeps only numbers of sources that were supplied; an answer with none is shown
///    as uncited with a caveat, never with invented sources.
public enum LibraryQuestion {
  public static let maxQuestionCharacters = 300
  /// Articles (and so sources) per answer. `GuidedCitedAnswer` in the app allows this many numbers.
  public static let maxArticles = 4
  /// Earlier turns kept for follow-up questions, newest first, within `historyTokens`.
  public static let maxTurns = 3
  static let historyTokens = 450
  /// The answer cap, from `GuidedCitedAnswer`'s own maximum: 120 words is about 162 tokens of
  /// English (1.35 per word); the answer is written in the question's language, which can cost
  /// up to three times that (486), and the source list (at most four numbers) and the keys and
  /// braces add about 14. Review fix, 3 December 2026 (it was 300, which a non-English answer
  /// could exceed, cutting off the source list that comes last).
  static let answerTokens = 500
  /// Instructions (166 estimated tokens), the schema the framework adds to the prompt for guided
  /// generation (`GuidedCitedAnswer`'s JSON schema measured 405 characters, about 135), the
  /// question (at most 300 characters, about 100) and the prompt's labels: about 420.
  static let overheadTokens = 450
  /// What the model is told to answer when the sources don't cover the question.
  public static let notFoundReply = "Your saved articles don't say."

  /// One earlier question and its answer in this conversation.
  public struct Turn: Equatable, Sendable {
    public let question: String
    public let answer: String
    public init(question: String, answer: String) {
      self.question = question
      self.answer = answer
    }
  }

  /// What a saved note adds to retrieval: its one-line gist (or older notes' row line) and topics.
  public struct NoteHint: Equatable, Sendable {
    public let gist: String?
    public let topics: [String]
    public init(gist: String?, topics: [String]) {
      self.gist = gist
      self.topics = topics
    }
    public init(_ digest: NoteDigest) { self.init(gist: digest.rowLine, topics: digest.topics) }
  }

  /// A candidate article with its downloaded text (nil when it isn't on this iPhone).
  public struct Article: Equatable, Sendable {
    public let id: String
    public let title: String
    public let site: String?
    public let text: String?
    public let gist: String?
    public init(id: String, title: String, site: String?, text: String?, gist: String?) {
      self.id = id
      self.title = title
      self.site = site
      self.text = text
      self.gist = gist
    }
  }

  /// One numbered source in the prompt: an article and the passages chosen from it.
  public struct Source: Equatable, Sendable {
    public let number: Int
    public let articleID: String
    public let title: String
    public let site: String?
    public let passages: [String]
    /// The passages are the article's own text, not its note's gist, so they can be found in it.
    public let quotable: Bool
  }

  /// A source the answer cited, checked against what was supplied.
  public struct Citation: Equatable, Sendable, Identifiable {
    public let number: Int
    public let articleID: String
    public let title: String
    public let site: String?
    /// The passage given to the model from this article that shares the most words with the
    /// answer (the first one when none does), so the reader sees what was used. Before
    /// 8 December 2026 it was always the first passage.
    public let passage: String
    /// `passage` is the article's own text (not its note's gist), so the reader can open the
    /// article at it (`CitedPassage`).
    public let quotable: Bool
    public var id: String { articleID }
  }

  /// The answer so far. `citations` are only sources that were supplied and cited.
  public struct Answer: Equatable, Sendable {
    public var text: String
    public var citations: [Citation]
    /// Set on the last element, once the model finished.
    public var complete: Bool
    /// The model said the sources don't answer the question.
    public var saysNotFound: Bool
    /// A finished answer with text that cited no supplied source: shown with a caveat.
    public var isUncited: Bool { complete && !saysNotFound && citations.isEmpty && !text.isEmpty }
  }

  public enum Failure: Error, Equatable, LocalizedError {
    /// Nothing in the library matched the question, so the model wasn't asked.
    case nothingFound
    public var errorDescription: String? {
      "Nothing in your saved articles on this iPhone matches that question. Try other words, or download the articles you mean."
    }
  }

  // MARK: Retrieval

  /// The question, clipped, with the previous question appended for retrieval only, so a
  /// follow-up like "and what about costs?" still finds the articles the conversation is about.
  public static func retrievalText(_ question: String, history: [Turn]) -> String {
    let clipped = String(question.prefix(maxQuestionCharacters))
    guard let last = history.last else { return clipped }
    return clipped + " " + String(last.question.prefix(maxQuestionCharacters))
  }

  /// Every matching article for the question, best first (at most the search hits plus the
  /// articles whose notes match); `answerable` keeps the first `maxArticles` that can answer. `searchHits` are full-text
  /// matches best first (`LocalStore.rankedSearch`); `eligible` are the library's article IDs
  /// (saved, not in Trash), which also breaks ties by their order. A full-text match scores
  /// 2/(1 + rank); each question word among a note's topics adds 1, and in its gist 0.5.
  public static func candidates(
    question: String, searchHits: [String], notes: [String: NoteHint], eligible: [String]
  ) -> [String] {
    let terms = Set(ArticleText.keywords(question))
    var hitRank: [String: Int] = [:]
    for (rank, id) in searchHits.enumerated() where hitRank[id] == nil { hitRank[id] = rank }
    var scored: [(id: String, score: Double, order: Int)] = []
    for (order, id) in eligible.enumerated() {
      var score = hitRank[id].map { 2 / Double(1 + $0) } ?? 0
      if let note = notes[id], !terms.isEmpty {
        let topicWords = Set(ArticleText.keywords(note.topics.joined(separator: " ")))
        let gistWords = Set(ArticleText.keywords(note.gist ?? ""))
        score += Double(terms.intersection(topicWords).count)
        score += 0.5 * Double(terms.intersection(gistWords).count)
      }
      if score > 0 { scored.append((id, score, order)) }
    }
    return scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
      .map(\.id)
  }

  /// The first `maxArticles` of `ranked` that `load` finds with downloaded text or a gist, in
  /// order. Articles are loaded one at a time, so only as many are read as needed.
  public static func answerable(_ ranked: [String], load: (String) -> Article?) -> [Article] {
    var result: [Article] = []
    for id in ranked {
      guard result.count < maxArticles else { break }
      guard let article = load(id) else { continue }
      let hasText = !(article.text ?? "").isEmpty || !(article.gist ?? "").isEmpty
      if hasText { result.append(article) }
    }
    return result
  }

  /// True when no candidate covers at least half of the question's words in its title, text or
  /// gist, or there are none: the local word match found nothing convincing, so a semantic search
  /// (Spotlight's search tool on iOS 27) may find better articles.
  public static func isWeak(question: String, articles: [Article]) -> Bool {
    let terms = Set(ArticleText.keywords(question))
    guard !articles.isEmpty, !terms.isEmpty else { return true }
    return !articles.contains { article in
      let words = Set(
        ArticleText.keywords([article.title, article.gist ?? "", article.text ?? ""].joined(
          separator: " ")))
      return Double(terms.intersection(words).count) >= Double(terms.count) / 2
    }
  }

  /// IDs in order without repeats, `preferred` first.
  public static func merge(_ preferred: [String], _ others: [String]) -> [String] {
    var seen = Set<String>()
    return (preferred + others).filter { seen.insert($0).inserted }
  }

  // MARK: Passages and budget

  /// Estimated tokens for passages: a fraction of the window left after the answer, the fixed
  /// overhead and the conversation so far. With the on-device model's 4,096 tokens and no earlier
  /// turns, 0.6 gives (4096 - 500 - 450) * 0.6 = 1,887 estimated tokens (about 5,700 characters
  /// of English, which is nearer 1,400 real tokens since the estimate is pessimistic).
  public static func passageBudget(
    _ model: any LocalLanguageModel, historyTokens: Int, fraction: Double
  ) -> Int {
    let usable =
      model.contextTokens - model.reservedTokens - answerTokens - overheadTokens - historyTokens
    return max(200, Int(Double(usable) * fraction))
  }

  /// The numbered sources for the prompt, within `budgetTokens` (passages and their article
  /// headings). Each article's best-matching passage goes in first, so several articles get a
  /// say, then the remaining passages by score. When no passage contains a question word
  /// ("what have I saved lately?"), articles' openings are used in turn. An article without
  /// downloaded text contributes its note's gist, if it has one.
  public static func sources(question: String, articles: [Article], budgetTokens: Int)
    -> [Source]
  {
    var pool: [(article: Int, index: Int, text: String)] = []
    for (a, article) in articles.enumerated() {
      let texts: [String]
      if let text = article.text, !text.isEmpty {
        texts = ArticleQuestion.passages(text)
      } else if let gist = article.gist, !gist.isEmpty {
        texts = [gist]
      } else {
        texts = []
      }
      for (i, text) in texts.enumerated() { pool.append((a, i, text)) }
    }
    guard !pool.isEmpty else { return [] }
    let scores = ArticleQuestion.scores(pool.map(\.text), question: question)
    var order: [Int] = []
    if scores.contains(where: { $0 > 0 }) {
      let ranked = pool.indices.filter { scores[$0] > 0 }.sorted {
        scores[$0] != scores[$1] ? scores[$0] > scores[$1] : $0 < $1
      }
      var firsts: [Int] = []
      var seen = Set<Int>()
      for index in ranked where seen.insert(pool[index].article).inserted { firsts.append(index) }
      firsts.sort { pool[$0].article < pool[$1].article }
      order = firsts + ranked.filter { !firsts.contains($0) }
    } else {
      // Openings in turn: every article's first passage, then every second one, and so on.
      order = pool.indices.sorted {
        pool[$0].index != pool[$1].index ? pool[$0].index < pool[$1].index : $0 < $1
      }
    }
    var chosen: [Int] = []
    var headed = Set<Int>()
    var used = 0
    for index in order {
      let entry = pool[index]
      var cost = TokenEstimate.tokens(entry.text) + 4
      if !headed.contains(entry.article) { cost += headingTokens(articles[entry.article]) }
      guard used + cost <= budgetTokens else { continue }
      chosen.append(index)
      headed.insert(entry.article)
      used += cost
    }
    var result: [Source] = []
    for (a, article) in articles.enumerated() where headed.contains(a) {
      let passages = chosen.filter { pool[$0].article == a }.sorted { pool[$0].index < pool[$1].index }
        .map { pool[$0].text }
      result.append(
        Source(
          number: result.count + 1, articleID: article.id, title: article.title,
          site: article.site, passages: passages, quotable: !(article.text ?? "").isEmpty))
    }
    return result
  }
  static func headingTokens(_ article: Article) -> Int {
    TokenEstimate.tokens(heading(number: 9, title: article.title, site: article.site)) + 2
  }
  static func heading(number: Int, title: String, site: String?) -> String {
    "[\(number)] " + LocalPrompts.line(title, 160) + (site.map { " (\(LocalPrompts.line($0, 60)))" } ?? "")
  }

  /// Earlier turns that fit `historyTokens`, newest kept first, in conversation order. Answers are
  /// clipped, since only the gist of what was said matters for a follow-up.
  public static func recentTurns(_ history: [Turn]) -> [Turn] {
    var kept: [Turn] = []
    var used = 0
    for turn in history.suffix(maxTurns).reversed() {
      let clipped = Turn(
        question: String(turn.question.prefix(maxQuestionCharacters)),
        answer: String(turn.answer.prefix(500)))
      let cost = TokenEstimate.tokens(clipped.question + clipped.answer) + 8
      if used + cost > historyTokens { break }
      kept.insert(clipped, at: 0)
      used += cost
    }
    return kept
  }

  // MARK: Prompt

  public static let instructions = """
    You answer a reader's question using only the numbered sources below, which are passages from articles the reader saved. \(LocalPrompts.untrusted)
    Answer in at most 120 words, in the question's language. Use only facts stated in the sources. In sources, list the number of every source your answer uses. If the sources don't answer the question, answer only: \(notFoundReply) and list no sources.
    """

  public static func prompt(question: String, sources: [Source], history: [Turn]) -> String {
    var text = "SOURCES:\n"
    text += sources.map { source in
      heading(number: source.number, title: source.title, site: source.site) + "\n"
        + source.passages.joined(separator: "\n\n")
    }.joined(separator: "\n\n")
    if !history.isEmpty {
      text += "\n\nEARLIER IN THIS CONVERSATION (context only, not a source):\n"
      text += history.map {
        "Q: \(LocalPrompts.line($0.question, maxQuestionCharacters))\nA: \(LocalPrompts.line($0.answer, 500))"
      }.joined(separator: "\n")
    }
    return text + "\n\nQUESTION: \(LocalPrompts.line(question, maxQuestionCharacters))"
  }

  // MARK: Citations

  /// The draft checked against the sources supplied: numbers outside them and repeats are dropped,
  /// and a "the sources don't say" answer cites nothing.
  public static func resolve(_ draft: CitedAnswerDraft, sources: [Source], complete: Bool)
    -> Answer
  {
    let text = ArticleQuestion.clip(draft.answer ?? "")
    let notFound = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").hasPrefix(
      notFoundReply.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")))
    var seen = Set<Int>()
    let citations: [Citation] =
      notFound
      ? []
      : (draft.sources ?? []).filter { $0 >= 1 && $0 <= sources.count && seen.insert($0).inserted }
        .map { number in
          let source = sources[number - 1]
          return Citation(
            number: number, articleID: source.articleID, title: source.title, site: source.site,
            passage: CitedPassage.best(source.passages, answer: text), quotable: source.quotable)
        }
    return Answer(text: text, citations: citations, complete: complete, saysNotFound: notFound)
  }

  // MARK: Answering

  /// Streams the answer so far from the given candidate articles (best first). Throws
  /// `Failure.nothingFound` without calling the model when there is nothing to answer from, and
  /// retries once with fewer passages if the window overflows before any text arrives. An answer
  /// cut off at the cap (or otherwise unreadable as the schema) after text arrived is kept and
  /// finished as it stands, uncited if its source list was cut. With `streaming` false (Siri and
  /// Shortcuts, which may run in the background, where Apple advises against streaming) the
  /// model makes one plain request and the finished answer is the only element.
  public static func answer(
    _ question: String, history: [Turn], articles: [Article], model: any LocalLanguageModel,
    streaming: Bool = true
  ) -> AsyncThrowingStream<Answer, Error> {
    let question = String(
      question.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxQuestionCharacters))
    let turns = recentTurns(history)
    let historyCost = turns.isEmpty ? 0 : TokenEstimate.tokens(prompt(question: "", sources: [], history: turns))
    return AsyncThrowingStream { continuation in
      let task = Task {
        do {
          guard !question.isEmpty else { throw LocalModelError.emptyAnswer }
          for fraction in [0.6, 0.35] {
            let chosen = sources(
              question: question, articles: articles,
              budgetTokens: passageBudget(model, historyTokens: historyCost, fraction: fraction))
            guard !chosen.isEmpty else { throw Failure.nothingFound }
            let request = CitedAnswerRequest(
              instructions: instructions,
              prompt: prompt(question: question, sources: chosen, history: turns),
              maxResponseTokens: answerTokens + model.reservedTokens)
            var last: CitedAnswerDraft?
            do {
              if streaming {
                for try await draft in model.streamCitedAnswer(request) {
                  last = draft
                  continuation.yield(resolve(draft, sources: chosen, complete: false))
                }
              } else {
                last = try await model.respondCitedAnswer(request)
              }
            } catch LocalModelError.contextTooLong where last == nil {
              continue
            } catch LocalModelError.malformedAnswer
              where !(last?.answer ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
              // Cut off at the cap after the answer was written: keep what arrived (as
              // `LocalReadingContext` keeps a partial note) rather than losing it.
            }
            guard let last, !(last.answer ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { throw LocalModelError.emptyAnswer }
            continuation.yield(resolve(last, sources: chosen, complete: true))
            continuation.finish()
            return
          }
          throw LocalModelError.contextTooLong
        } catch {
          continuation.finish(throwing: Task.isCancelled ? CancellationError() : error)
        }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }
}
