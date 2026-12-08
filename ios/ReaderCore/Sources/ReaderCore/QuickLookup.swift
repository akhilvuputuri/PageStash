import Foundation

/// Quick lookup in the reader (8 December 2026): the selection menu's Explain asks Apple's
/// on-device model what a selected word or short phrase means in the sentence it's in, and the
/// sheet's Look Up opens the system dictionary for it. This is the testable part: the sentence
/// around a selection, whether a selection is short enough, the prompt and its answer cap, and
/// cleaning the answer. The page script and the sheet are in the app (ReaderLookup.swift).
public enum QuickLookup {
  /// The selection and the sentence it's in, whitespace collapsed. `range` is where the selection
  /// is in `sentence`, in UTF-16 offsets.
  public struct Context: Equatable, Sendable {
    public let selection: String
    public let sentence: String
    public let range: Range<Int>
    public init(selection: String, sentence: String, range: Range<Int>) {
      self.selection = selection
      self.sentence = sentence
      self.range = range
    }
  }

  /// Explain is for a word or short phrase: "a dime a dozen", "the straw that broke the camel's
  /// back". Longer selections get a note asking for fewer words.
  public static let phraseWords = 8
  /// Words of context kept on each side of the selection when its "sentence" is longer than a
  /// sentence can sensibly be (a block with no sentence punctuation, such as a list or a table).
  public static let contextWords = 40
  /// The explanation's length in words; the instructions ask for this, and the answer cap is
  /// sized from it.
  public static let explanationWords = 50

  /// The sentence (or sentences) around `start..<end` of `text`, offsets in UTF-16 as the page
  /// script measures them. `text` is the selection's block of the page: a paragraph, list item
  /// or heading. Nil when the range isn't a non-empty selection of `text` or is only whitespace.
  public static func context(text: String, start: Int, end: Int) -> Context? {
    let units = Array(text.utf16)
    guard start >= 0, end <= units.count, start < end else { return nil }
    // Collapse whitespace, carrying the selection's offsets across.
    var out: [UInt16] = []
    var newStart = 0
    var newEnd = 0
    var pendingSpace = false
    for (index, unit) in units.enumerated() {
      if index == start { newStart = out.count + (pendingSpace && !out.isEmpty ? 1 : 0) }
      if index == end { newEnd = out.count }
      if isSpace(unit) {
        pendingSpace = true
        continue
      }
      if pendingSpace && !out.isEmpty { out.append(0x20) }
      pendingSpace = false
      out.append(unit)
    }
    if end == units.count { newEnd = out.count }
    // The selection without whitespace at its ends.
    newStart = min(newStart, out.count)
    while newStart < newEnd, isSpace(out[newStart]) { newStart += 1 }
    while newEnd > newStart, isSpace(out[newEnd - 1]) { newEnd -= 1 }
    guard newStart < newEnd else { return nil }

    let normal = String(decoding: out, as: UTF16.self) as NSString
    var first: NSRange?
    var last: NSRange?
    normal.enumerateSubstrings(
      in: NSRange(location: 0, length: normal.length), options: [.bySentences, .substringNotRequired]
    ) { _, range, _, stop in
      guard range.location < newEnd else {
        stop.pointee = true
        return
      }
      if range.location + range.length > newStart {
        if first == nil { first = range }
        last = range
      }
    }
    var lower = first?.location ?? 0
    var upper = last.map { $0.location + $0.length } ?? out.count
    lower = min(lower, newStart)
    upper = max(upper, newEnd)
    // An unpunctuated block: keep the words nearest the selection.
    let (clippedLower, before) = wordsBefore(out, from: newStart, floor: lower)
    let (clippedUpper, after) = wordsAfter(out, from: newEnd, ceiling: upper)
    var sentence = Array(out[clippedLower..<clippedUpper])
    var offset = newStart - clippedLower
    // Trim, keeping the selection's offset right.
    while let firstUnit = sentence.first, isSpace(firstUnit) {
      sentence.removeFirst()
      offset -= 1
    }
    while let lastUnit = sentence.last, isSpace(lastUnit) { sentence.removeLast() }
    if before {
      sentence = Array("… ".utf16) + sentence
      offset += 2
    }
    if after { sentence += Array(" …".utf16) }
    let selection = String(decoding: out[newStart..<newEnd], as: UTF16.self)
    return Context(
      selection: selection, sentence: String(decoding: sentence, as: UTF16.self),
      range: offset..<(offset + newEnd - newStart))
  }

  /// Where to start so at most `contextWords` words come before `from`, and whether that cut
  /// anything off (back to `floor`).
  private static func wordsBefore(_ units: [UInt16], from: Int, floor: Int) -> (Int, Bool) {
    var index = from
    var words = 0
    while index > floor {
      if isSpace(units[index - 1]) {
        words += 1
        if words > contextWords { return (index, true) }
      }
      index -= 1
    }
    return (floor, false)
  }

  private static func wordsAfter(_ units: [UInt16], from: Int, ceiling: Int) -> (Int, Bool) {
    var index = from
    var words = 0
    while index < ceiling {
      if isSpace(units[index]) {
        words += 1
        if words > contextWords { return (index, true) }
      }
      index += 1
    }
    return (ceiling, false)
  }

  static func isSpace(_ unit: UInt16) -> Bool {
    guard let scalar = Unicode.Scalar(unit) else { return false }
    return scalar.properties.isWhitespace
  }

  /// Whether `selection` is a word or short phrase (at most `phraseWords` words).
  public static func isPhrase(_ selection: String) -> Bool {
    var words = 0
    selection.enumerateSubstrings(in: selection.startIndex..., options: .byWords) { _, _, _, stop in
      words += 1
      if words > phraseWords { stop = true }
    }
    return words > 0 && words <= phraseWords
  }

  /// Whether the selection menu offers Explain: AI features on, and a device that can run Apple's
  /// model now or once the reader acts (the sheet then says what to do). Look Up stays either way.
  public static func offersExplain(aiEnabled: Bool, availability: LocalModelAvailability) -> Bool {
    aiEnabled && availability.deviceSupportsModel
  }

  /// What the sheet says instead of an explanation when the model can't run.
  public static func unavailableMessage(_ availability: LocalModelAvailability) -> String {
    switch availability {
    case .appleIntelligenceOff:
      return "Explanations need Apple Intelligence. Turn it on in Settings to use Explain."
    case .modelNotReady, .unsupportedLanguage: return availability.message
    default: return "Explanations need Apple Intelligence on this iPhone."
    }
  }

  public static let instructions = """
    You explain a word or short phrase that a reader selected in an article. Give the meaning it \
    has in the sentence it appears in. Write at most \(explanationWords) words of plain prose, in \
    the language of the sentence. Start with the meaning; don't repeat the sentence.
    """

  public static func prompt(_ context: Context, title: String) -> String {
    var lines: [String] = []
    let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if !title.isEmpty { lines.append("Article: \(title)") }
    lines.append("Sentence: \(context.sentence)")
    lines.append("Selected: \(context.selection)")
    lines.append("What does the selected text mean in this sentence?")
    return lines.joined(separator: "\n")
  }

  /// The answer cap: about 1.35 tokens per English word for the words the instructions ask for
  /// (68 for 50 words), three times that because the answer is written in the sentence's
  /// language, which can cost up to three times English (the rule `LibraryQuestion.answerTokens`
  /// uses), and room for punctuation: 224. A cut-off answer is still kept. Review fix,
  /// 8 December 2026 (it was 88, which a French, German or CJK answer could exceed).
  public static var maxAnswerTokens: Int { (explanationWords * 135 + 99) / 100 * 3 + 20 }

  /// The answer as shown while it streams: no surrounding whitespace, Markdown emphasis or label.
  public static func cleaned(_ answer: String) -> String {
    var text = answer.replacingOccurrences(of: "**", with: "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    for label in ["Explanation:", "Meaning:", "Answer:"]
    where text.lowercased().hasPrefix(label.lowercased()) {
      text = String(text.dropFirst(label.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return text
  }

  /// The finished answer: cleaned, with an ellipsis when it stops mid-sentence (cut off at the
  /// cap or by an error), so a partial answer doesn't read as complete.
  public static func finished(_ answer: String) -> String {
    let text = cleaned(answer)
    guard let last = text.last else { return text }
    return ".!?。！？…\"'”’»)".contains(last) ? text : text + "…"
  }
}
