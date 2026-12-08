import Foundation

/// Long articles, read whole (8 December 2026). Earlier builds read at most 8 evenly spaced parts
/// of a long article and marked the note "excerpted". Now every part gets a note, in order; when
/// the part notes together don't fit the note's final call, consecutive notes are combined into
/// shorter ones (and those again, if needed) until they do. `LocalReadingContext.attempt` drives
/// this; the pieces here are pure, so they are tested directly.
public enum LongArticleNotes {
  /// Notes on a run of consecutive parts: one part (`first == last`) or a combined run.
  public struct Note: Equatable, Sendable {
    public let first: Int
    public let last: Int
    public let text: String
    public init(first: Int, last: Int, text: String) {
      self.first = first
      self.last = last
      self.text = text
    }
    /// "(3) …" for one part, "(1–9) …" for a combined run, as listed to the model.
    public var line: String {
      (first == last ? "(\(first)) " : "(\(first)–\(last)) ") + text
    }
  }

  /// The notes as the final call's material, one per line.
  public static func material(_ notes: [Note]) -> String {
    notes.map(\.line).joined(separator: "\n")
  }

  /// Consecutive notes grouped for one combining call each: as many as fit `budgetTokens`
  /// (estimated), and always at least two per group while two remain, so every round leaves fewer
  /// notes than it started with.
  public static func groups(_ notes: [Note], budgetTokens: Int) -> [[Note]] {
    var groups: [[Note]] = []
    var current: [Note] = []
    for note in notes {
      if current.count >= 2,
        TokenEstimate.tokens(material(current + [note])) > budgetTokens
      {
        groups.append(current)
        current = []
      }
      current.append(note)
    }
    if !current.isEmpty { groups.append(current) }
    return groups
  }

  /// How many combining calls notes of `noteTokens` each would need before `count` of them fit
  /// `materialTokens`, for progress. Part notes are at most about this long, so the real count is
  /// usually no larger.
  public static func estimatedCombines(
    count: Int, noteTokens: Int, materialTokens: Int, budgetTokens: Int
  ) -> Int {
    var notes = (0..<count).map {
      Note(first: $0 + 1, last: $0 + 1, text: String(repeating: "x", count: noteTokens * 3))
    }
    var calls = 0
    while notes.count > 1, TokenEstimate.tokens(material(notes)) > materialTokens {
      let rounds = groups(notes, budgetTokens: budgetTokens)
      calls += rounds.filter { $0.count > 1 }.count
      notes = rounds.map { group in
        Note(first: group[0].first, last: group[group.count - 1].last, text: group[0].text)
      }
    }
    return calls
  }

  public static let combineInstructions = """
    You combine a reader's notes on consecutive parts of one article into a single note. \(LocalPrompts.untrusted)
    Write at most 70 words of plain sentences keeping the main claims, facts and arguments from every part, in order. No preamble, no headings. Write in the notes' language.
    """
  public static func combinePrompt(title: String, first: Int, last: Int, of total: Int, notes: String)
    -> String
  {
    "ARTICLE TITLE: \(LocalPrompts.line(title, 200))\nNOTES ON PARTS \(first) TO \(last) OF \(total):\n\(notes)"
  }
}

/// Part notes already written for an article, so a run that stops part-way (iOS ends background
/// time, rate limits the model, or the reader closes the sheet) resumes from the next unread part
/// instead of reading the article again (8 December 2026). Keyed by the model and the exact
/// request, so a note is reused only for the same text read the same way. The app keeps them in
/// `LocalStore` per article and drops them once the article's note is saved.
public struct PartNoteCheckpoint: Sendable {
  public let load: @Sendable (String) -> String?
  public let save: @Sendable (_ key: String, _ note: String) -> Void
  public init(
    load: @escaping @Sendable (String) -> String?,
    save: @escaping @Sendable (_ key: String, _ note: String) -> Void
  ) {
    self.load = load
    self.save = save
  }

  /// A stable key for one request (FNV-1a, 64 bits, hex): the same across launches, unlike
  /// Swift's `Hasher`. Not a security measure; it only names a cached note.
  public static func key(model: String, instructions: String, prompt: String) -> String {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for part in [model, instructions, prompt] {
      for byte in part.utf8 {
        hash ^= UInt64(byte)
        hash = hash &* 0x0000_0100_0000_01b3
      }
      hash ^= 0
      hash = hash &* 0x0000_0100_0000_01b3
    }
    return String(hash, radix: 16)
  }
}
