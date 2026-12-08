import Foundation
import NaturalLanguage

/// Decisions for translating a downloaded article on the device. The reader's page script splits
/// the article into text blocks (paragraphs, headings, list items, quotes, captions, table cells;
/// never code) and returns their plain text in page order; this chooses what to send, groups it
/// into batches, keys the local cache, picks the languages and maps reading positions between the
/// original and the translation. Pure, so `swift test` covers it without Apple's Translation
/// framework.
public enum ArticleTranslation {
  /// One block of the page, by its position among the page's blocks.
  public struct Block: Equatable, Sendable {
    public let index: Int
    public let text: String
    public init(index: Int, text: String) {
      self.index = index
      self.text = text
    }
  }

  /// A block is worth translating when it has letters; numbers, symbols and empty cells stay.
  public static func needsTranslation(_ text: String) -> Bool {
    text.unicodeScalars.contains { $0.properties.isAlphabetic }
  }

  /// The blocks still to translate, in page order.
  public static func pending(_ texts: [String], translated: [Int: String]) -> [Block] {
    texts.enumerated().compactMap { index, text in
      translated[index] == nil && needsTranslation(text) ? Block(index: index, text: text) : nil
    }
  }

  /// Consecutive blocks grouped so the page fills in a few paragraphs at a time instead of after
  /// the whole article. A block longer than `maxCharacters` goes in a batch of its own.
  public static func batches(_ blocks: [Block], maxCharacters: Int = 2_000, maxBlocks: Int = 12)
    -> [[Block]]
  {
    var result: [[Block]] = []
    var current: [Block] = []
    var size = 0
    for block in blocks {
      if !current.isEmpty, size + block.text.count > maxCharacters || current.count >= maxBlocks {
        result.append(current)
        current = []
        size = 0
      }
      current.append(block)
      size += block.text.count
    }
    if !current.isEmpty { result.append(current) }
    return result
  }

  /// A stable fingerprint of the page's blocks (FNV-1a, 64-bit), so a cached translation is used
  /// only for the same blocks in the same order.
  public static func fingerprint(_ texts: [String]) -> String {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for text in texts {
      for byte in text.utf8 {
        hash ^= UInt64(byte)
        hash = hash &* 0x0000_0100_0000_01b3
      }
      // A separator byte that can't appear in UTF-8 keeps ["ab"] and ["a", "b"] apart.
      hash ^= 0xff
      hash = hash &* 0x0000_0100_0000_01b3
    }
    return String(format: "%016llx", hash)
  }

  /// A finished translation of one article version into one language, kept on this device.
  public struct Stored: Codable, Equatable, Sendable {
    public let source: String
    public let target: String
    /// `fingerprint` of the page's block texts when it was translated.
    public let fingerprint: String
    /// Translated text by block index (as strings, for JSON).
    public let blocks: [String: String]
    /// Translations that kept their links and emphasis, by block index, alongside their plain
    /// text in `blocks`. Absent in translations saved before 8 December 2026.
    public let runs: [String: [Run]]?
    public init(
      source: String, target: String, fingerprint: String, blocks: [Int: String],
      runs: [Int: [Run]] = [:]
    ) {
      self.source = source
      self.target = target
      self.fingerprint = fingerprint
      self.blocks = Dictionary(uniqueKeysWithValues: blocks.map { (String($0.key), $0.value) })
      self.runs =
        runs.isEmpty
        ? nil : Dictionary(uniqueKeysWithValues: runs.map { (String($0.key), $0.value) })
    }
    /// The formatted translations by block index, if they were made for these blocks.
    public func formatted(for texts: [String]) -> [Int: [Run]]? {
      guard fingerprint == ArticleTranslation.fingerprint(texts) else { return nil }
      var result: [Int: [Run]] = [:]
      for (key, value) in runs ?? [:] {
        guard let index = Int(key), texts.indices.contains(index) else { return nil }
        result[index] = value
      }
      return result
    }
    /// The translations by block index, if they were made for these blocks.
    public func translations(for texts: [String]) -> [Int: String]? {
      guard fingerprint == ArticleTranslation.fingerprint(texts) else { return nil }
      var result: [Int: String] = [:]
      for (key, value) in blocks {
        guard let index = Int(key), texts.indices.contains(index) else { return nil }
        result[index] = value
      }
      return result
    }
  }

  /// The cache's language-pair key, e.g. "fr>en".
  public static func pair(source: String, target: String) -> String {
    "\(normalized(source))>\(normalized(target))"
  }

  // MARK: Languages

  /// BCP 47 form ("en_US" becomes "en-US").
  public static func normalized(_ identifier: String) -> String {
    identifier.replacingOccurrences(of: "_", with: "-")
  }

  /// Language and script, filled in from the language when absent ("zh-TW" is "zh-Hant", "en-GB"
  /// is "en-Latn"), so regional variants count as the same language and Chinese scripts don't.
  static func languageAndScript(_ identifier: String) -> (String, String?) {
    let language = Locale.Language(identifier: normalized(identifier))
    let code = language.languageCode?.identifier.lowercased()
      ?? ListeningVoices.baseLanguage(identifier)
    let maximal = Locale.Language(identifier: language.maximalIdentifier)
    return (code, (language.script ?? maximal.script)?.identifier)
  }

  /// Whether two language identifiers name the same written language.
  public static func sameLanguage(_ a: String, _ b: String) -> Bool {
    let (codeA, scriptA) = languageAndScript(a)
    let (codeB, scriptB) = languageAndScript(b)
    guard codeA == codeB else { return false }
    guard let scriptA, let scriptB else { return true }
    return scriptA == scriptB
  }

  /// The language most of the text is written in, or nil when it can't tell.
  public static func detectLanguage(_ text: String) -> String? {
    let sample = String(text.prefix(2_000))
    guard needsTranslation(sample) else { return nil }
    return NLLanguageRecognizer.dominantLanguage(for: sample)
      .flatMap { $0 == .undetermined ? nil : $0.rawValue }
  }

  /// The article's language: its `<html lang>` (as Listen reads it), else detected from the text.
  public static func sourceLanguage(html: String, text: String) -> String? {
    if let declared = ListeningScript.language(html: html),
      !ListeningVoices.baseLanguage(declared).isEmpty
    {
      return declared
    }
    return detectLanguage(text)
  }

  /// What to offer with a Translate Into choice (8 December 2026): into the chosen language,
  /// unless there is none or the text is already in it; then into the first of the person's
  /// languages, as without a choice. So with Spanish chosen, a Spanish article still offers the
  /// iPhone's language (review fix, same day; before, it offered nothing).
  public static func offer(source: String?, chosen: String?, preferred: [String]) -> (
    source: String, target: String
  )? {
    let chosen = chosen?.trimmingCharacters(in: .whitespaces) ?? ""
    if !chosen.isEmpty, let pair = offer(source: source, preferred: [chosen]) { return pair }
    return offer(source: source, preferred: preferred)
  }

  /// A language the reader can translate into, for the Translation Language menu.
  public struct LanguageChoice: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public init(id: String, name: String) {
      self.id = id
      self.name = name
    }
  }

  /// Apple's supported languages as menu choices: normalized, without repeats (by identifier and
  /// by name, keeping the first), sorted by name in the given locale.
  public static func choices(_ identifiers: [String], locale: Locale = .current) -> [LanguageChoice] {
    var ids = Set<String>()
    var names = Set<String>()
    var result: [LanguageChoice] = []
    for identifier in identifiers {
      let id = normalized(identifier)
      let label = name(id, locale: locale)
      guard !id.isEmpty, ids.insert(id).inserted, names.insert(label).inserted else { continue }
      result.append(LanguageChoice(id: id, name: label))
    }
    return result.sorted {
      $0.name.compare($1.name, options: [.caseInsensitive], locale: locale) == .orderedAscending
    }
  }

  // MARK: Formatting

  /// A stretch of a block's text with the same formatting: the link it is in, and bold and
  /// italic. The page script reads a block's runs; `attributed` and `runs(_:)` convert them to and
  /// from the `AttributedString` Apple's formatting-preserving translation takes (iOS 26.4).
  public struct Run: Codable, Equatable, Sendable {
    public var text: String
    public var link: String?
    public var bold: Bool
    public var italic: Bool
    public init(_ text: String, link: String? = nil, bold: Bool = false, italic: Bool = false) {
      self.text = text
      self.link = link
      self.bold = bold
      self.italic = italic
    }
    var isPlain: Bool { link == nil && !bold && !italic }
    func sameFormat(as other: Run) -> Bool {
      link == other.link && bold == other.bold && italic == other.italic
    }
  }

  /// Runs with whitespace collapsed as the page script's block text collapses it: line breaks
  /// kept, other whitespace one space, no spaces at line ends, nothing at either end. Adjacent
  /// runs with the same formatting are joined and empty runs dropped, so the text of the result
  /// is the block's text.
  public static func normalizedRuns(_ runs: [Run]) -> [Run] {
    var result: [Run] = []
    // Whitespace waits for the next visible character and then goes out with the formatting of
    // the run it came from, so a space between a link and plain text isn't part of the link.
    var pendingSpace: Run?
    var pendingBreaks: [Run] = []
    var started = false
    func emit(_ character: Character, _ run: Run) {
      if let last = result.last, last.sameFormat(as: run) {
        result[result.count - 1].text.append(character)
      } else {
        var piece = run
        piece.text = String(character)
        result.append(piece)
      }
    }
    for run in runs {
      for character in run.text {
        if character == "\n" {
          pendingSpace = nil
          if started { pendingBreaks.append(run) }
        } else if character.isWhitespace {
          if started, pendingBreaks.isEmpty, pendingSpace == nil { pendingSpace = run }
        } else {
          for origin in pendingBreaks { emit("\n", origin) }
          if pendingBreaks.isEmpty, let origin = pendingSpace { emit(" ", origin) }
          pendingBreaks = []
          pendingSpace = nil
          started = true
          emit(character, run)
        }
      }
    }
    return result
  }

  /// Whether any run is a link or emphasised, so translating the block's runs can keep something.
  public static func isFormatted(_ runs: [Run]) -> Bool { runs.contains { !$0.isPlain } }

  /// The runs as an attributed string: links as `.link`, bold and italic as inline presentation
  /// intents.
  public static func attributed(_ runs: [Run]) -> AttributedString {
    var result = AttributedString()
    for run in runs {
      var piece = AttributedString(run.text)
      if let link = run.link, let url = URL(string: link) { piece.link = url }
      var intent: InlinePresentationIntent = []
      if run.bold { intent.insert(.stronglyEmphasized) }
      if run.italic { intent.insert(.emphasized) }
      if !intent.isEmpty { piece.inlinePresentationIntent = intent }
      result += piece
    }
    return result
  }

  /// An attributed string's runs, keeping only web links (http and https), bold and italic.
  public static func runs(_ text: AttributedString) -> [Run] {
    var result: [Run] = []
    for run in text.runs {
      let link = run.link.flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0.absoluteString : nil }
      let intent = run.inlinePresentationIntent ?? []
      let piece = Run(
        String(text[run.range].characters), link: link,
        bold: intent.contains(.stronglyEmphasized), italic: intent.contains(.emphasized))
      if let last = result.last, last.sameFormat(as: piece) {
        result[result.count - 1].text += piece.text
      } else if !piece.text.isEmpty {
        result.append(piece)
      }
    }
    return result
  }

  /// What to offer: translating from `source` into the first of the person's languages, unless
  /// they are the same language or either is unknown.
  public static func offer(source: String?, preferred: [String]) -> (source: String, target: String)? {
    guard let source, let target = preferred.first else { return nil }
    guard !sameLanguage(source, target) else { return nil }
    return (normalized(source), normalized(target))
  }

  /// Identifiers to try for a language, most specific first: as given ("en-SG", "pt-PT",
  /// "zh-TW"), then the language alone, with its script only where the language is written in
  /// more than one ("en", "pt", "zh-Hant"). Apple's availability check may know only the latter.
  public static func candidates(_ identifier: String) -> [String] {
    let full = normalized(identifier)
    let (code, script) = languageAndScript(full)
    guard !code.isEmpty else { return [full] }
    // A four-letter subtag is a script ("zh-Hans-CN").
    let explicitScript = full.split(separator: "-").dropFirst().contains {
      $0.count == 4 && $0.allSatisfy(\.isLetter)
    }
    let multiScript: Set<String> = ["zh", "sr", "uz", "pa", "az", "bs", "mn"]
    let base = (explicitScript || multiScript.contains(code)) && script != nil
      ? "\(code)-\(script!)" : code
    return base.caseInsensitiveCompare(full) == .orderedSame ? [full] : [full, base]
  }

  /// Source and target identifiers to try with the availability check, in order: both as given
  /// first, then the target's language alone (a phone set to a regional English), then the
  /// source's, then both. The first pair Apple doesn't report unsupported is used.
  public static func pairCandidates(source: String, target: String) -> [(source: String, target: String)] {
    var result: [(source: String, target: String)] = []
    for s in candidates(source) {
      for t in candidates(target) where !result.contains(where: { $0.source == s && $0.target == t }) {
        result.append((s, t))
      }
    }
    // Order: (full, full), (full, base), (base, full), (base, base).
    return result
  }

  /// The parts of a Reading Context note that the sheet's Translate button translates, with
  /// stable identifiers: the summary, each key point and the one-line gist, when they have text.
  public static func noteParts(_ note: ReadingContext) -> [(id: String, text: String)] {
    var parts: [(id: String, text: String)] = [("summary", note.summary)]
    for (index, point) in (note.keyPoints ?? []).enumerated() { parts.append(("point\(index)", point)) }
    if let gist = note.gist { parts.append(("gist", gist)) }
    return parts.filter { needsTranslation($0.text) }
  }

  /// What the sheet offers for a note: from the note's detected language into the first of the
  /// person's languages, or nil when they match or the language can't be told.
  public static func noteOffer(_ note: ReadingContext, chosen: String? = nil, preferred: [String])
    -> (source: String, target: String)?
  {
    offer(
      source: detectLanguage(noteParts(note).map(\.text).joined(separator: "\n")),
      chosen: chosen, preferred: preferred)
  }

  /// A language's name for display ("French"), in the given locale.
  public static func name(_ identifier: String, locale: Locale = .current) -> String {
    let normalized = normalized(identifier)
    return locale.localizedString(forIdentifier: normalized)
      ?? locale.localizedString(forLanguageCode: ListeningVoices.baseLanguage(normalized))
      ?? normalized
  }

  // MARK: Reading position

  /// Where the reader is, by block: the block at the top of the screen and how far through it
  /// (0 to 1). Unlike a scroll offset, it means the same in the original and the translation.
  public struct Anchor: Equatable, Sendable {
    public let block: Int
    public let within: Double
    public init(block: Int, within: Double) {
      self.block = block
      self.within = within.isFinite ? min(1, max(0, within)) : 0
    }
  }

  /// How far through the original text an anchor is (0 to 1), by the original blocks' length in
  /// non-whitespace characters, as Listen counts positions. Listen reads the original, so this is
  /// where it starts when the translation is showing.
  public static func originalFraction(_ anchor: Anchor, texts: [String]) -> Double {
    let weights = texts.map { $0.reduce(0) { $1.isWhitespace ? $0 : $0 + 1 } }
    let total = weights.reduce(0, +)
    guard total > 0, !weights.isEmpty else { return 0 }
    let block = min(max(0, anchor.block), weights.count - 1)
    let before = weights[..<block].reduce(0, +)
    return min(1, (Double(before) + anchor.within * Double(weights[block])) / Double(total))
  }
}
