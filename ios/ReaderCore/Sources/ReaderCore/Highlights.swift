import Foundation

// Highlights and notes (8 December 2026): passages the reader marks in an article, each with an
// optional note, plus one note on the whole article. Device-only; nothing here is synced.
//
// A highlight is anchored by its text, not by its position: the quoted passage, up to
// `contextLength` UTF-16 units of the page's text on each side, and the fraction through the page
// where it started. Opening the article again finds the quote in the page's text, preferring the
// occurrence whose surroundings match best and then the one nearest the old position, so a
// highlight survives a re-download, a re-extraction that adds or removes text elsewhere, and
// typography changes. The idea (quote plus context, re-found by text) comes from read-later,
// Readium and Pocket; no code was taken from them.
//
// Positions are UTF-16 offsets into the page's indexed text: the reader page's text nodes
// (outside the reader's own header and footer) with every character JavaScript's `\s` matches
// removed, exactly as the page script sends it. Matching also ignores soft hyphens and
// zero-width characters and folds ASCII case, curly quotes and dashes, so small typographic
// differences between extractions don't lose a highlight.

/// A highlighted passage of an article, with an optional note.
public struct Highlight: Codable, Identifiable, Hashable, Sendable {
  public let id: String
  public let itemId: String
  /// The passage as the reader saw it, whitespace collapsed to single spaces.
  public var quote: String
  /// The page's indexed text just before and after the passage (no whitespace).
  public var prefix: String
  public var suffix: String
  /// Where the passage started, as a fraction of the page's indexed text (0 to 1).
  public var position: Double
  public var note: String?
  public var createdAt: Date
  public var updatedAt: Date
  public init(
    id: String, itemId: String, quote: String, prefix: String, suffix: String, position: Double,
    note: String? = nil, createdAt: Date, updatedAt: Date? = nil
  ) {
    self.id = id
    self.itemId = itemId
    self.quote = quote
    self.prefix = prefix
    self.suffix = suffix
    self.position = position
    self.note = note
    self.createdAt = createdAt
    self.updatedAt = updatedAt ?? createdAt
  }
  /// The note, or nil when it is empty or only whitespace.
  public var trimmedNote: String? {
    let text = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return text.isEmpty ? nil : text
  }
}

public enum HighlightAnchoring {
  /// UTF-16 units of context kept on each side of a quote.
  public static let contextLength = 48

  /// A passage in the page's indexed text: UTF-16 offsets, `end` exclusive.
  public struct Span: Hashable, Sendable, Comparable {
    public let start: Int
    public let end: Int
    public init(start: Int, end: Int) {
      self.start = start
      self.end = end
    }
    public static func < (a: Span, b: Span) -> Bool {
      a.start != b.start ? a.start < b.start : a.end < b.end
    }
  }

  /// JavaScript's `\s`: the characters the page script leaves out of its text index.
  public static func isSpace(_ unit: UInt16) -> Bool {
    switch unit {
    case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000,
      0xFEFF:
      return true
    default: return false
    }
  }
  /// Characters that vary between extractions without changing the text: soft hyphen,
  /// zero-width space, joiners and word joiner.
  static func isIgnorable(_ unit: UInt16) -> Bool {
    unit == 0xAD || (0x200B...0x200D).contains(unit) || unit == 0x2060
  }
  static func fold(_ unit: UInt16) -> UInt16 {
    switch unit {
    case 0x41...0x5A: return unit + 0x20
    case 0x2018, 0x2019, 0x201A, 0x201B, 0x2032: return 0x27  // '
    case 0x201C, 0x201D, 0x201E, 0x201F, 0x2033: return 0x22  // "
    case 0x2010...0x2015, 0x2212: return 0x2D  // -
    default: return unit
    }
  }

  /// Text prepared for matching, with each unit's offset in the text it came from.
  struct Folded {
    var units: [UInt16] = []
    var origin: [Int] = []
    init<S: Sequence>(_ source: S) where S.Element == UInt16 {
      for (offset, unit) in source.enumerated() where !isSpace(unit) && !isIgnorable(unit) {
        units.append(fold(unit))
        origin.append(offset)
      }
    }
  }

  /// The passage's text as shown: runs of whitespace become one space, ends trimmed.
  public static func displayQuote(_ text: String) -> String {
    var result = ""
    var pendingSpace = false
    for scalar in text.unicodeScalars {
      if scalar.value <= 0xFFFF, isSpace(UInt16(scalar.value)) {
        pendingSpace = !result.isEmpty
      } else {
        if pendingSpace { result.append(" ") }
        pendingSpace = false
        result.unicodeScalars.append(scalar)
      }
    }
    return result
  }

  /// A new highlight for `span` of the page's indexed text, keeping its context and position.
  /// Context never starts or ends inside a surrogate pair, so an emoji at its edge is dropped
  /// whole rather than stored as a broken character.
  public static func highlight(
    id: String, itemId: String, quote: String, span: Span, page: [UInt16], note: String? = nil,
    createdAt: Date, updatedAt: Date? = nil
  ) -> Highlight {
    let start = min(max(0, span.start), page.count)
    let end = min(max(start, span.end), page.count)
    var before = Array(page[max(0, start - contextLength)..<start])
    if let first = before.first, UTF16.isTrailSurrogate(first) { before.removeFirst() }
    var after = Array(page[end..<min(page.count, end + contextLength)])
    if let last = after.last, UTF16.isLeadSurrogate(last) { after.removeLast() }
    return Highlight(
      id: id, itemId: itemId, quote: displayQuote(quote),
      prefix: String(decoding: before, as: UTF16.self),
      suffix: String(decoding: after, as: UTF16.self),
      position: page.isEmpty ? 0 : Double(start) / Double(page.count), note: note,
      createdAt: createdAt, updatedAt: updatedAt)
  }

  /// Finds each highlight in the page's indexed text. Highlights whose quote isn't in this version
  /// of the article are left out.
  public static func locate(_ highlights: [Highlight], in page: [UInt16]) -> [String: Span] {
    let folded = Folded(page)
    var spans: [String: Span] = [:]
    for highlight in highlights {
      if let span = locate(highlight, folded: folded, length: page.count) {
        spans[highlight.id] = span
      }
    }
    return spans
  }

  public static func locate(_ highlight: Highlight, in page: [UInt16]) -> Span? {
    locate(highlight, folded: Folded(page), length: page.count)
  }

  /// Every occurrence of the quote is scored by how much of the stored context matches around
  /// it; ties go to the occurrence nearest the stored position.
  static func locate(_ highlight: Highlight, folded page: Folded, length: Int) -> Span? {
    let quote = Folded(highlight.quote.utf16).units
    guard !quote.isEmpty, quote.count <= page.units.count else { return nil }
    let prefix = Folded(highlight.prefix.utf16).units
    let suffix = Folded(highlight.suffix.utf16).units
    var best: (index: Int, score: Int, distance: Double)?
    let last = page.units.count - quote.count
    var index = 0
    while index <= last {
      if page.units[index] == quote[0], matches(page.units, at: index, quote) {
        let score =
          commonSuffix(page.units, before: index, prefix)
          + commonPrefix(page.units, from: index + quote.count, suffix)
        let distance = abs(
          Double(page.origin[index]) / Double(max(1, length)) - highlight.position)
        if best == nil || score > best!.score
          || (score == best!.score && distance < best!.distance)
        {
          best = (index, score, distance)
        }
      }
      index += 1
    }
    guard let best else { return nil }
    return Span(
      start: page.origin[best.index], end: page.origin[best.index + quote.count - 1] + 1)
  }
  private static func matches(_ text: [UInt16], at index: Int, _ pattern: [UInt16]) -> Bool {
    for offset in 0..<pattern.count where text[index + offset] != pattern[offset] { return false }
    return true
  }
  private static func commonSuffix(_ text: [UInt16], before end: Int, _ context: [UInt16]) -> Int {
    var count = 0
    while count < context.count, count < end,
      text[end - 1 - count] == context[context.count - 1 - count]
    {
      count += 1
    }
    return count
  }
  private static func commonPrefix(_ text: [UInt16], from start: Int, _ context: [UInt16]) -> Int {
    var count = 0
    while count < context.count, start + count < text.count, text[start + count] == context[count]
    {
      count += 1
    }
    return count
  }

  /// A new highlight joins every located highlight it overlaps or touches; the result covers them
  /// all. Returns the combined span and the IDs of the highlights it replaces.
  public static func merge(_ span: Span, with located: [String: Span]) -> (
    span: Span, replaced: [String]
  ) {
    var combined = span
    var replaced: [String] = []
    var remaining = located
    var grew = true
    while grew {
      grew = false
      for (id, other) in remaining where other.start <= combined.end && other.end >= combined.start
      {
        combined = Span(
          start: min(combined.start, other.start), end: max(combined.end, other.end))
        replaced.append(id)
        remaining[id] = nil
        grew = true
      }
    }
    return (combined, replaced.sorted { located[$0]! < located[$1]! })
  }

  /// The notes of merged highlights, in order, separated by blank lines; nil when none has one.
  public static func combinedNote(_ notes: [String?]) -> String? {
    let parts = notes.compactMap { note -> String? in
      let text = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      return text.isEmpty ? nil : text
    }
    return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
  }

  /// Highlights in reading order: located ones by where they are now, the rest by where they were.
  public static func ordered(_ highlights: [Highlight], spans: [String: Span], length: Int)
    -> [Highlight]
  {
    func key(_ highlight: Highlight) -> Double {
      if let span = spans[highlight.id], length > 0 { return Double(span.start) / Double(length) }
      return highlight.position
    }
    return highlights.sorted {
      key($0) != key($1) ? key($0) < key($1) : $0.createdAt < $1.createdAt
    }
  }
}

/// Markdown for an article's highlights and notes, for the share sheet and Files.
public enum HighlightExport {
  public static let sectionStart = "<!-- pagestash:highlights -->"
  public static let sectionEnd = "<!-- /pagestash:highlights -->"

  /// Title, source link and saved date, then the article note and the highlights (blockquotes,
  /// each followed by its note) between `sectionStart` and `sectionEnd`. The marked section is
  /// what PageStash owns: a later sync into a notes app can replace just that part and keep
  /// whatever the reader wrote around it. Nothing writes over an existing file yet.
  public static func markdown(
    title: String, source: URL?, saved: Date?, note: String?, highlights: [Highlight],
    timeZone: TimeZone = .current
  ) -> String {
    let heading = title.trimmingCharacters(in: .whitespacesAndNewlines)
    var lines = ["# " + (heading.isEmpty ? "Untitled" : oneLine(heading)), ""]
    if let source { lines.append("- Source: <\(source.absoluteString)>") }
    if let saved { lines.append("- Saved: \(day(saved, timeZone))") }
    if source != nil || saved != nil { lines.append("") }
    lines.append(sectionStart)
    let articleNote = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !articleNote.isEmpty {
      lines += ["## Note", "", articleNote, ""]
    }
    lines += ["## Highlights", ""]
    if highlights.isEmpty {
      lines += ["No highlights.", ""]
    }
    for highlight in highlights {
      lines.append("> " + oneLine(highlight.quote))
      lines.append("")
      if let note = highlight.trimmedNote {
        lines += [note, ""]
      }
    }
    lines.append(sectionEnd)
    return lines.joined(separator: "\n") + "\n"
  }

  /// A file name for the export: the title without characters Files or other apps refuse.
  public static func filename(_ title: String) -> String {
    let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines).union(.controlCharacters)
    let cleaned = title.unicodeScalars.map { forbidden.contains($0) ? " " : String($0) }.joined()
    let words = cleaned.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    let name = String(words.prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
    return (name.isEmpty ? "Article" : name) + ".md"
  }

  private static func oneLine(_ text: String) -> String {
    text.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
  }
  private static func day(_ date: Date, _ timeZone: TimeZone) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }
}
