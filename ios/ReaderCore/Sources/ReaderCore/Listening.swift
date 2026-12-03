import Foundation

/// An article read aloud: its sentences in order and where each one sits. Positions count only
/// non-whitespace characters, so they line up with the reader's own text, whose spacing differs
/// from the plain text (an inline link adds a space here and none there). Pure; the app's
/// AVFoundation player speaks the sentences.
public struct ListeningScript: Equatable, Sendable {
  public struct Sentence: Equatable, Sendable {
    public let text: String
    /// Non-whitespace characters before this sentence.
    public let offset: Int
    /// Non-whitespace characters in it.
    public let weight: Int
    /// The text without whitespace, which the reader matches against its own text to highlight it.
    public var key: String { text.filter { !$0.isWhitespace } }
  }
  public let sentences: [Sentence]
  /// Non-whitespace characters in the whole article.
  public let weight: Int
  public var isEmpty: Bool { sentences.isEmpty }
  public var count: Int { sentences.count }

  /// Splits plain text (paragraphs separated by blank lines, as `ArticleText.plainText` gives it)
  /// into sentences. A sentence longer than `maxCharacters` (a list or a run without punctuation)
  /// is cut at spaces, so skipping and the first sound never wait on a whole paragraph.
  public init(text: String, maxCharacters: Int = 400) {
    var sentences: [Sentence] = []
    var offset = 0
    for paragraph in text.components(separatedBy: "\n\n") {
      let trimmed = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      for sentence in ArticleText.sentences(trimmed) {
        for piece in Self.pieces(sentence, maxCharacters: maxCharacters) {
          let weight = piece.reduce(0) { $1.isWhitespace ? $0 : $0 + 1 }
          guard weight > 0 else { continue }
          sentences.append(Sentence(text: piece, offset: offset, weight: weight))
          offset += weight
        }
      }
    }
    self.sentences = sentences
    self.weight = offset
  }

  static func pieces(_ sentence: String, maxCharacters: Int) -> [String] {
    guard sentence.count > maxCharacters, maxCharacters > 0 else { return [sentence] }
    var pieces: [String] = []
    // `rest` never starts with whitespace, so every cut moves forward.
    var rest = Substring(sentence).drop(while: \.isWhitespace)
    while rest.count > maxCharacters {
      let limit = rest.index(rest.startIndex, offsetBy: maxCharacters)
      let cut = rest[..<limit].lastIndex(where: \.isWhitespace) ?? limit
      let piece = rest[..<cut].trimmingCharacters(in: .whitespaces)
      if !piece.isEmpty { pieces.append(piece) }
      rest = rest[cut...].drop(while: \.isWhitespace)
    }
    let last = rest.trimmingCharacters(in: .whitespaces)
    if !last.isEmpty { pieces.append(last) }
    return pieces
  }

  /// How far through the article the start of a sentence is (0 to 1). `count` gives 1.
  public func fraction(before index: Int) -> Double {
    guard weight > 0 else { return 0 }
    guard index < sentences.count else { return 1 }
    return Double(sentences[max(0, index)].offset) / Double(weight)
  }
  /// The sentence that holds a position in the text (0 to 1).
  public func index(atFraction fraction: Double) -> Int {
    guard !sentences.isEmpty else { return 0 }
    // The small allowance keeps `fraction(before:)` round-tripping despite rounding.
    let target = (fraction.isFinite ? min(1, max(0, fraction)) : 0) * Double(weight) + 1e-6
    // The first sentence that ends after the target.
    var low = 0
    var high = sentences.count - 1
    while low < high {
      let mid = (low + high) / 2
      if Double(sentences[mid].offset + sentences[mid].weight) <= target {
        low = mid + 1
      } else {
        high = mid
      }
    }
    return low
  }
  /// Where listening starts for a reading position: the sentence there, or the beginning when the
  /// reader is at the end (a finished article is heard again from the top).
  public func startIndex(fraction: Double) -> Int {
    guard fraction.isFinite, fraction < 0.99 else { return 0 }
    return index(atFraction: fraction)
  }

  /// The article's language from the stored reader HTML's `<html lang>`, which the server writes
  /// when the page declared one.
  public static func language(html: String) -> String? {
    let pattern = "(?i)<html\\b[^>]*?\\slang\\s*=\\s*[\"']?([A-Za-z]{2,3}(?:[-_][A-Za-z0-9]{2,8})*)"
    guard let regex = try? NSRegularExpression(pattern: pattern),
      let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
      let range = Range(match.range(at: 1), in: html)
    else { return nil }
    return String(html[range]).replacingOccurrences(of: "_", with: "-")
  }
}

/// Times for an article read aloud, at normal speed: sentences already synthesised use their real
/// length, the rest an estimate calibrated from those. Speed is applied by the player, so these are
/// positions on the article's own timeline, as Now Playing expects.
public struct ListeningClock: Equatable, Sendable {
  /// Non-whitespace characters a system voice speaks per second at its default rate: about 180
  /// words a minute of about 5 such characters each.
  public static let defaultCharactersPerSecond = 15.0
  private let weights: [Int]
  private var measured: [Int: Double] = [:]
  private var measuredWeight = 0
  private var measuredSeconds = 0.0

  public init(script: ListeningScript) { weights = script.sentences.map(\.weight) }

  public mutating func record(sentence index: Int, seconds: Double) {
    guard weights.indices.contains(index), seconds.isFinite, seconds > 0 else { return }
    if let old = measured[index] {
      measuredSeconds -= old
      measuredWeight -= weights[index]
    }
    measured[index] = seconds
    measuredSeconds += seconds
    measuredWeight += weights[index]
  }
  public var charactersPerSecond: Double {
    measuredSeconds > 0 && measuredWeight > 0
      ? Double(measuredWeight) / measuredSeconds : Self.defaultCharactersPerSecond
  }
  public func seconds(of index: Int) -> Double {
    guard weights.indices.contains(index) else { return 0 }
    return measured[index] ?? Double(weights[index]) / charactersPerSecond
  }
  /// Seconds from the start of the article to the start of a sentence.
  public func time(before index: Int) -> Double {
    (0..<min(max(0, index), weights.count)).reduce(0) { $0 + seconds(of: $1) }
  }
  public var duration: Double { time(before: weights.count) }
  /// The playhead on the article's timeline: the sentence's start plus the time played of it,
  /// held within the sentence. `nil` (nothing of it played yet, or paused) is its start.
  public func elapsed(at index: Int, secondsIntoSentence: Double?) -> Double {
    let into = secondsIntoSentence.map { $0.isFinite ? $0 : 0 } ?? 0
    return time(before: index) + min(max(0, into), seconds(of: index))
  }
  /// The sentence playing at a time; past the end gives the last one.
  public func sentence(at time: Double) -> Int {
    guard !weights.isEmpty else { return 0 }
    var start = 0.0
    for index in weights.indices {
      let end = start + seconds(of: index)
      if time < end { return index }
      start = end
    }
    return weights.count - 1
  }
  /// The sentence to play after skipping `seconds` (negative skips back) from `elapsed` seconds
  /// into sentence `index`. Playback restarts at a sentence's beginning, so a skip forward always
  /// moves at least one sentence on and a skip back never lands later than the current one.
  public func skip(from index: Int, elapsed: Double, by seconds: Double) -> Int {
    guard !weights.isEmpty else { return 0 }
    let target = time(before: index) + max(0, elapsed) + seconds
    var result = sentence(at: max(0, target))
    if seconds > 0 { result = max(result, index + 1) } else { result = min(result, index) }
    return min(max(0, result), weights.count - 1)
  }
}

/// Which sentence is being synthesised, and what to do when the synthesizer cancels one the player
/// didn't (3 December 2026). Only a cancel of the sentence being synthesised counts, so a late
/// cancel for an earlier sentence can't start a second synthesis. A sentence is synthesised again
/// once; a second cancel of it (a voice removed mid-listen, say) gives up, so the player pauses and
/// says audio isn't available instead of retrying forever in silence.
public struct ListeningSynthesis: Equatable, Sendable {
  public enum Action: Equatable, Sendable { case ignore, retry, giveUp }
  /// The sentence being synthesised now, if any.
  public private(set) var current: Int?
  private var retried: Int?
  public init() {}
  public var isSynthesizing: Bool { current != nil }
  public mutating func started(_ sentence: Int) { current = sentence }
  /// Its audio arrived: the next sentence may be retried once in turn.
  public mutating func finished() {
    current = nil
    retried = nil
  }
  /// A seek, pause or stop discarded synthesis.
  public mutating func reset() { self = ListeningSynthesis() }
  public mutating func cancelled(_ sentence: Int) -> Action {
    guard current == sentence else { return .ignore }
    if retried == sentence {
      reset()
      return .giveUp
    }
    retried = sentence
    return .retry
  }
}

/// What the reader does with the sentence being spoken.
public enum ListeningFollow {
  public enum Action: Equatable {
    /// Remove any highlight: nothing is being read from this page.
    case clear
    /// Highlight the sentence; scroll to it only when `follow` is set.
    case show(follow: Bool)
  }
  /// Seconds after the reader's own scrolling during which listening doesn't move the page.
  public static let pauseAfterUserScroll = 4.0
  /// Only an article being read aloud now, on its own page, is highlighted; a stopped or finished
  /// listen, or another article's, clears the page. Scrolling waits while the reader scrolls, and
  /// a paused listen only highlights: the reader may have read on, and reopening the article must
  /// not pull it back to the paused sentence (and save that position).
  public static func action(
    page: String, listening: String?, cue: String?, playing: Bool, userScrolling: Bool,
    secondsSinceUserScroll: Double
  ) -> Action {
    guard let listening, listening == page, cue == page else { return .clear }
    return .show(
      follow: playing && !userScrolling && secondsSinceUserScroll > pauseAfterUserScroll)
  }
}

/// A speech voice as the app lists it, independent of AVFoundation.
public struct ListeningVoice: Equatable, Sendable, Identifiable {
  public enum Quality: Int, Comparable, Sendable {
    case standard = 1, enhanced, premium
    public static func < (a: Quality, b: Quality) -> Bool { a.rawValue < b.rawValue }
    /// Shown beside the name; standard voices carry no label.
    public var label: String? {
      switch self {
      case .standard: return nil
      case .enhanced: return "Enhanced"
      case .premium: return "Premium"
      }
    }
  }
  public let id: String
  public let name: String
  /// BCP 47, for example `en-GB`.
  public let language: String
  public let quality: Quality
  /// Novelty voices (Bells, Bubbles…) and Personal Voice are never offered.
  public let isNovelty: Bool
  public let isPersonal: Bool
  public init(
    id: String, name: String, language: String, quality: Quality, isNovelty: Bool = false,
    isPersonal: Bool = false
  ) {
    self.id = id
    self.name = name
    self.language = language
    self.quality = quality
    self.isNovelty = isNovelty
    self.isPersonal = isPersonal
  }
}

/// Which installed voice reads an article.
public enum ListeningVoices {
  /// `en-GB` → `en`.
  public static func baseLanguage(_ code: String) -> String {
    String(code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "")
  }
  static func region(_ code: String) -> String? {
    code.split(whereSeparator: { $0 == "-" || $0 == "_" }).dropFirst()
      .first { $0.count == 2 || ($0.count == 3 && $0.allSatisfy(\.isNumber)) }
      .map { $0.uppercased() }
  }
  /// The language to read in: the article's own, else the first of the person's languages.
  public static func language(article: String?, preferred: [String]) -> String? {
    if let article, !baseLanguage(article).isEmpty { return article }
    return preferred.first
  }
  /// Installed voices for the language, best first: Premium, then Enhanced, then standard; within
  /// a quality, the article's region (or the person's own region for that language), then by name.
  public static func choices(
    for language: String?, among voices: [ListeningVoice], preferred: [String]
  ) -> [ListeningVoice] {
    guard let language = Self.language(article: language, preferred: preferred) else { return [] }
    let base = baseLanguage(language)
    let regions = ([language] + preferred.filter { baseLanguage($0) == base }).compactMap(region)
    func regionRank(_ voice: ListeningVoice) -> Int {
      guard let region = region(voice.language) else { return regions.count }
      return regions.firstIndex(of: region) ?? regions.count
    }
    return voices.filter { !$0.isNovelty && !$0.isPersonal && baseLanguage($0.language) == base }
      .sorted { a, b in
        if a.quality != b.quality { return a.quality > b.quality }
        let (ra, rb) = (regionRank(a), regionRank(b))
        if ra != rb { return ra < rb }
        if a.name != b.name { return a.name < b.name }
        return a.id < b.id
      }
  }
  /// The saved choice for the language when it is still installed, else the best voice.
  public static func best(
    for language: String?, among voices: [ListeningVoice], preferred: [String], saved: String?
  ) -> ListeningVoice? {
    let choices = choices(for: language, among: voices, preferred: preferred)
    return choices.first { $0.id == saved } ?? choices.first
  }
  /// Whether only standard voices are installed, so the app suggests downloading better ones.
  public static func onlyStandard(_ choices: [ListeningVoice]) -> Bool {
    !choices.contains { $0.quality > .standard }
  }
}

/// Listening speeds offered in the player and to Now Playing.
public enum ListeningSpeed {
  public static let options: [Float] = [0.8, 1, 1.2, 1.5, 1.75, 2]
  public static func label(_ speed: Float) -> String {
    let rounded = (Double(speed) * 100).rounded() / 100
    var text = String(format: "%.2f", rounded)
    while text.hasSuffix("0") { text.removeLast() }
    if text.hasSuffix(".") { text.removeLast() }
    return text + "×"
  }
  /// The offered speed nearest to a requested one, so a remote request lands on a listed speed.
  public static func nearest(_ speed: Float) -> Float {
    options.min { abs($0 - speed) < abs($1 - speed) } ?? 1
  }
}
