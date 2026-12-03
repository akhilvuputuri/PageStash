import Foundation

/// Where a provider runs, so notes and answers can say truthfully where they were produced.
public enum ModelLocation: String, Equatable, Sendable {
  /// On this iPhone: works offline and nothing leaves the device.
  case onDevice
  /// Apple's Private Cloud Compute: needs a connection, and the prompt (article text and the
  /// finished-article list) is sent to Apple's servers, processed there and not retained.
  case privateCloud
}

/// The seam between PageStash's AI features and whichever model runs them. Callers (the reading
/// context pipeline and article questions) depend only on this. The app supplies Apple's
/// on-device model and, on iOS 27 with the entitlement, Apple's Private Cloud Compute model
/// (FoundationModels, in `AppleModel.swift`); tests supply fakes.
public protocol LocalLanguageModel: Sendable {
  /// Stored as a note's `model`, so its source is clear. Apple providers start with "apple-".
  var label: String { get }
  var location: ModelLocation { get }
  /// The provider's context window in tokens, shared by instructions, prompt and answer. Budgets
  /// scale from it, so a larger provider gets larger chunks and fewer steps automatically.
  var contextTokens: Int { get }
  /// Tokens the provider may spend besides the visible answer (reasoning), which also count
  /// against the window. Every budget sets them aside.
  var reservedTokens: Int { get }
  var availability: LocalModelAvailability { get }
  /// The model's own token count for `text` when its SDK can count (on-device, iOS 26.4 or
  /// later). Nil otherwise, and budgets then rely on `TokenEstimate` alone.
  func tokenCount(_ text: String) async -> Int?
  /// One self-contained exchange with a fresh session, so earlier calls never fill the window.
  /// Throws `LocalModelError` (or `CancellationError`).
  func respond(instructions: String, prompt: String, maxResponseTokens: Int) async throws -> String
  /// Like `respond`, but yields the answer so far as it grows (each element is the whole answer
  /// to date, not a delta).
  func stream(instructions: String, prompt: String, maxResponseTokens: Int)
    -> AsyncThrowingStream<String, Error>
  /// The reading-context note as structured fields, by guided generation (Apple's `@Generable`
  /// schema in the app) in a fresh session. Not streamed, so it suits background work, where
  /// Apple advises against streaming. Throws `LocalModelError` (or `CancellationError`).
  func respondNote(_ request: NoteRequest) async throws -> NoteDraft
  /// Like `respondNote`, but yields the note so far as it is generated (each element is the whole
  /// partial note, not a delta), so a sheet can fill in progressively.
  func streamNote(_ request: NoteRequest) -> AsyncThrowingStream<NoteDraft, Error>
  /// "Ask Your Library": an answer and the numbers of the sources it used, by guided generation
  /// (Apple's `@Generable` `GuidedCitedAnswer` in the app) in a fresh session, so citations are
  /// structured rather than read out of prose. Each element is the whole answer so far.
  /// `LibraryQuestion.resolve` checks the numbers against the sources supplied. Added
  /// 3 December 2026; the default (for providers without guided generation) streams plain text
  /// with no source numbers, which is shown as uncited.
  func streamCitedAnswer(_ request: CitedAnswerRequest)
    -> AsyncThrowingStream<CitedAnswerDraft, Error>
  /// Like `streamCitedAnswer`, as one plain request (for Siri and Shortcuts, which may run in the
  /// background, where Apple advises against streaming). The default returns the stream's last
  /// element.
  func respondCitedAnswer(_ request: CitedAnswerRequest) async throws -> CitedAnswerDraft
}

/// One call for a cited answer: instructions, prompt (`LibraryQuestion`) and the answer cap.
public struct CitedAnswerRequest: Equatable, Sendable {
  public let instructions: String
  public let prompt: String
  public let maxResponseTokens: Int
  public init(instructions: String, prompt: String, maxResponseTokens: Int) {
    self.instructions = instructions
    self.prompt = prompt
    self.maxResponseTokens = maxResponseTokens
  }
}

/// A cited answer as generated, before it is checked: `sources` are the prompt's source numbers
/// ([2] is 2). Optional because a streamed answer arrives field by field.
public struct CitedAnswerDraft: Equatable, Sendable {
  public var answer: String?
  public var sources: [Int]?
  public init(answer: String? = nil, sources: [Int]? = nil) {
    self.answer = answer
    self.sources = sources
  }
}

/// The limits of the note's guided-generation schema (`GuidedNote` and `GuidedRelatedNote` in
/// `AppleModel.swift`, whose `@Guide` descriptions and counts must match these), and the answer
/// they can need, so the answer cap always has room for a complete note.
public enum NoteSchema {
  public static let summaryWords = 80
  public static let keyPoints = 5
  public static let pointWords = 20
  /// Per list: Builds On and Already Covered.
  public static let references = 3
  public static let referenceWords = 25
  public static let newHere = 4
  public static let whyReadWords = 20
  public static let topics = 4
  /// The longest complete answer in real tokens: about 1.35 tokens per English word, a few for
  /// each list item's quotes and commas, keys and braces for each reference, about 6 per topic
  /// and 60 for the top-level keys and punctuation. Text in other languages can cost more; a
  /// cut-off stream keeps its last partial note (`LocalReadingContext`).
  public static func maxAnswerTokens(relations: Bool) -> Int {
    func words(_ count: Int) -> Int { (count * 135 + 99) / 100 }
    var total = words(summaryWords) + keyPoints * (words(pointWords) + 3)
      + words(whyReadWords) + topics * 6 + 60
    if relations {
      total += 2 * references * (words(referenceWords) + 10)
      total += newHere * (words(pointWords) + 3)
    }
    return total
  }
}

/// One call for a reading-context note: the instructions and prompt (`LocalPrompts`), whether the
/// prompt lists finished articles (which selects the schema with Builds On, Already Covered and
/// New Here), and the answer cap.
public struct NoteRequest: Equatable, Sendable {
  public let instructions: String
  public let prompt: String
  public let relatesToHistory: Bool
  public let maxResponseTokens: Int
  public init(instructions: String, prompt: String, relatesToHistory: Bool, maxResponseTokens: Int)
  {
    self.instructions = instructions
    self.prompt = prompt
    self.relatesToHistory = relatesToHistory
    self.maxResponseTokens = maxResponseTokens
  }
}

/// A note as the model generated it, before it is checked: references are the finished articles'
/// list numbers (R1 is 1) and nothing is clipped yet. Every field is optional because a streamed
/// note arrives field by field. `LocalNote.resolve` turns it into stored fields.
public struct NoteDraft: Equatable, Sendable {
  public struct Reference: Equatable, Sendable {
    public var article: Int?
    public var note: String?
    public init(article: Int?, note: String?) {
      self.article = article
      self.note = note
    }
  }
  public var summary: String?
  public var keyPoints: [String]?
  public var buildsOn: [Reference]?
  public var alreadyCovered: [Reference]?
  public var newHere: [String]?
  public var whyRead: String?
  public var topics: [String]?
  public init(
    summary: String? = nil, keyPoints: [String]? = nil, buildsOn: [Reference]? = nil,
    alreadyCovered: [Reference]? = nil, newHere: [String]? = nil, whyRead: String? = nil,
    topics: [String]? = nil
  ) {
    self.summary = summary
    self.keyPoints = keyPoints
    self.buildsOn = buildsOn
    self.alreadyCovered = alreadyCovered
    self.newHere = newHere
    self.whyRead = whyRead
    self.topics = topics
  }
}

extension LocalLanguageModel {
  public var location: ModelLocation { .onDevice }
  public var reservedTokens: Int { 0 }
  public func tokenCount(_ text: String) async -> Int? { nil }
  public func respondCitedAnswer(_ request: CitedAnswerRequest) async throws -> CitedAnswerDraft {
    var last = CitedAnswerDraft()
    for try await draft in streamCitedAnswer(request) { last = draft }
    return last
  }
  public func streamCitedAnswer(_ request: CitedAnswerRequest)
    -> AsyncThrowingStream<CitedAnswerDraft, Error>
  {
    let text = stream(
      instructions: request.instructions, prompt: request.prompt,
      maxResponseTokens: request.maxResponseTokens)
    return AsyncThrowingStream { continuation in
      let task = Task {
        do {
          for try await partial in text { continuation.yield(CitedAnswerDraft(answer: partial)) }
          continuation.finish()
        } catch { continuation.finish(throwing: error) }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }
}

/// Whether this device can run the local model now, and if not, why, in words a reader can act on.
public enum LocalModelAvailability: Equatable, Sendable {
  case available
  /// This iPhone can't run Apple Intelligence.
  case deviceNotEligible
  /// The device supports it but Apple Intelligence is turned off in Settings.
  case appleIntelligenceOff
  /// Apple Intelligence is on but its model is still downloading or preparing.
  case modelNotReady
  /// The device's language isn't one the model supports.
  case unsupportedLanguage
  /// iOS older than 26, or an app built without the FoundationModels SDK.
  case requiresNewerSystem
  /// Private Cloud Compute only: this build of the app doesn't carry Apple's managed
  /// Private Cloud Compute entitlement, so it can't use it.
  case notEntitled
  /// Private Cloud Compute only: today's per-person limit is used up.
  case limitReached

  /// The device could run the model, now or once the reader acts (turns it on, waits, changes
  /// language), so the feature is worth showing.
  public var deviceSupportsModel: Bool {
    switch self {
    case .available, .appleIntelligenceOff, .modelNotReady, .unsupportedLanguage: return true
    case .deviceNotEligible, .requiresNewerSystem, .notEntitled, .limitReached: return false
    }
  }
  public var message: String {
    switch self {
    case .available: return "Apple Intelligence is ready on this iPhone."
    case .deviceNotEligible: return "This iPhone can't run Apple Intelligence."
    case .appleIntelligenceOff:
      return "Turn on Apple Intelligence in Settings to write these on this iPhone."
    case .modelNotReady:
      return "Apple Intelligence is still getting ready on this iPhone. Try again later."
    case .unsupportedLanguage:
      return "Apple Intelligence doesn't support this iPhone's language yet."
    case .requiresNewerSystem: return "Writing these on this iPhone needs iOS 26 or later."
    case .notEntitled:
      return "Apple's Private Cloud Compute isn't enabled for this build of PageStash."
    case .limitReached: return "Today's Apple Private Cloud Compute limit is used up."
    }
  }
}

/// Why a local model call produced nothing usable. Providers map their own errors to these.
public enum LocalModelError: Error, Equatable, LocalizedError, Sendable {
  case unavailable(LocalModelAvailability)
  /// The prompt and answer didn't fit the context window, even after shrinking.
  case contextTooLong
  /// Apple's safety guardrails declined the article or the answer.
  case guardrail
  /// The article (or question) is in a language the model doesn't support.
  case unsupportedLanguage
  case refused
  /// The model is busy with another request.
  case busy
  /// The system is limiting requests, as iOS does to background work (update, 3 December 2026:
  /// split from `busy`, so unattended notes stop for now instead of blaming the article).
  case rateLimited
  /// Private Cloud Compute: the per-person daily limit is reached.
  case limitReached
  /// Private Cloud Compute: no connection, or the service is unavailable.
  case offline
  /// The answer was empty or had nothing usable in it.
  case emptyAnswer
  /// A structured answer couldn't be read: cut off at the answer cap or not matching its schema.
  case malformedAnswer
  case failed

  public var errorDescription: String? {
    switch self {
    case .unavailable(let availability): return availability.message
    case .contextTooLong: return "This article is too long for Apple Intelligence on this iPhone."
    case .guardrail:
      return
        "Apple Intelligence declined to process this article. Its safety rules may have flagged the topic."
    case .unsupportedLanguage:
      return "Apple Intelligence doesn't support this article's language yet."
    case .refused: return "Apple Intelligence declined this request."
    case .busy: return "Apple Intelligence is busy. Try again in a moment."
    case .rateLimited: return "Apple Intelligence is limiting requests right now. Try again later."
    case .limitReached: return "Today's Apple Private Cloud Compute limit is used up."
    case .offline: return "Apple's Private Cloud Compute needs an internet connection."
    case .emptyAnswer: return "Apple Intelligence didn't return a usable answer. Try again."
    case .malformedAnswer:
      return "Apple Intelligence's answer was cut off or incomplete. Try again."
    case .failed: return "Apple Intelligence couldn't finish. Try again."
    }
  }
}

/// Rough token counts without the model's tokenizer (iOS 26.0–26.3 have none; Private Cloud
/// Compute has none). Deliberately
/// pessimistic: about three characters per token for ASCII text (English usually averages nearer
/// four) and one token per non-ASCII character (right for CJK, generous for accented Latin), so a
/// budget computed from it should fit. An overflow is still caught and retried smaller.
public enum TokenEstimate {
  public static func tokens(_ text: String) -> Int {
    var ascii = 0
    var other = 0
    for scalar in text.unicodeScalars {
      if scalar.isASCII { ascii += 1 } else { other += 1 }
    }
    return (ascii + 2) / 3 + other
  }
  /// The longest prefix within `tokens`, cut at a word boundary when one is near.
  public static func prefix(_ text: String, tokens limit: Int) -> String {
    guard limit > 0 else { return "" }
    guard tokens(text) > limit else { return text }
    var used = 0
    var end = text.startIndex
    for index in text.unicodeScalars.indices {
      used += text.unicodeScalars[index].isASCII ? 1 : 3
      if used > limit * 3 { break }
      end = text.unicodeScalars.index(after: index)
    }
    var clipped = String(text.unicodeScalars[..<end])
    if let space = clipped.lastIndex(where: { $0.isWhitespace }),
      clipped.distance(from: space, to: clipped.endIndex) < 40
    {
      clipped = String(clipped[..<space])
    }
    return clipped
  }
}

extension TokenEstimate {
  /// Real tokens per estimated token for this text, from the model's own count of a sample when
  /// the provider can count (1 when it can't). Clamped so a bad count can't blow up a budget:
  /// below 1 the estimate was pessimistic and more text fits; above 1 it was optimistic.
  public static func ratio(
    _ text: String, model: any LocalLanguageModel, sampleCharacters: Int = 6000
  )
    async -> Double
  {
    let sample = String(text.prefix(sampleCharacters))
    let estimate = tokens(sample)
    guard estimate >= 50, let real = await model.tokenCount(sample), real > 0 else { return 1 }
    return min(1.5, max(0.4, Double(real) / Double(estimate)))
  }
}
