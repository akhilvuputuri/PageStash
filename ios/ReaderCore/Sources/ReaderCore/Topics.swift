import Foundation

/// What the Library needs from a saved note without decoding it on every render: the row's
/// one-line gist and the article's topics.
public struct NoteDigest: Equatable, Sendable {
  public let itemId: String
  public let contentVersion: Int
  public let rowLine: String?
  public let topics: [String]
  public init(_ context: ReadingContext) {
    itemId = context.itemId
    contentVersion = context.contentVersion
    rowLine = context.rowLine
    topics = context.topics ?? []
  }
}

/// A topic and how many articles carry it.
public struct TopicCount: Equatable, Sendable, Identifiable {
  public let topic: String
  public let count: Int
  public var id: String { topic }
  public init(topic: String, count: Int) {
    self.topic = topic
    self.count = count
  }
}

/// Topic tags suggested by the on-device model: tidied, matched to the library's existing tags so
/// they stay consistent, counted for the Library's Topics filter and matched by search.
public enum LibraryTopics {
  public static let maxPerArticle = 4
  static let maxWords = 3
  static let maxCharacters = 32

  /// Lower case, at most three words and 32 characters, without surrounding punctuation or a
  /// leading "#". Nil when nothing is left.
  public static func normalize(_ tag: String) -> String? {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-+&.'"))
    let cleaned = String(
      String.UnicodeScalarView(
        tag.lowercased().unicodeScalars.map {
          allowed.contains($0) ? $0 : " "
        }))
    let words = cleaned.split(separator: " ")
      .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-&.'")) }
      .filter { !$0.isEmpty }
      .prefix(maxWords)
    let joined = words.joined(separator: " ")
    guard !joined.isEmpty else { return nil }
    guard joined.count > maxCharacters else { return joined }
    let clipped = joined.prefix(maxCharacters)
    return String(clipped[..<(clipped.lastIndex(of: " ") ?? clipped.endIndex)])
  }
  /// Equal for tags that differ only in case, punctuation or a plural ending, so "language
  /// models" reuses an existing "language model".
  public static func key(_ tag: String) -> String {
    (normalize(tag) ?? "").split(separator: " ").map { ArticleText.stem(String($0)) }
      .joined(separator: " ")
  }
  /// Tags in order without repeats (by `key`).
  public static func unique(_ tags: [String]) -> [String] {
    var seen = Set<String>()
    return tags.filter { seen.insert(key($0)).inserted }
  }
  /// The model's suggestions, tidied: an existing tag's spelling is reused when one matches, and
  /// there are at most four.
  public static func reconcile(_ suggested: [String], vocabulary: [String]) -> [String] {
    var existing: [String: String] = [:]
    for tag in vocabulary where existing[key(tag)] == nil { existing[key(tag)] = tag }
    let tidy = suggested.compactMap(normalize).map { existing[key($0)] ?? $0 }
    return Array(unique(tidy).prefix(maxPerArticle))
  }
  /// Digests of notes for the items' current content, by item ID.
  public static func current(_ digests: [String: NoteDigest], items: [ReadingItem]) -> [String:
    NoteDigest]
  {
    var result: [String: NoteDigest] = [:]
    for item in items {
      if let digest = digests[item.id], digest.contentVersion == item.contentVersion {
        result[item.id] = digest
      }
    }
    return result
  }
  /// Topics across `items`, most used first, then alphabetically.
  public static func counts(_ notes: [String: NoteDigest], items: [ReadingItem]) -> [TopicCount] {
    var counts: [String: Int] = [:]
    for item in items {
      guard let digest = notes[item.id], digest.contentVersion == item.contentVersion else {
        continue
      }
      for topic in unique(digest.topics) { counts[topic, default: 0] += 1 }
    }
    return counts.map { TopicCount(topic: $0.key, count: $0.value) }
      .sorted { $0.count != $1.count ? $0.count > $1.count : $0.topic < $1.topic }
  }
  /// The library's tags for the prompt, in the order given (most used first), within
  /// `budgetTokens`, so new notes reuse them. Empty when the library has none yet.
  public static func vocabulary(_ topics: [String], budgetTokens: Int) -> [String] {
    var chosen: [String] = []
    var used = 0
    for topic in topics {
      let cost = TokenEstimate.tokens(topic) + 1
      if used + cost > budgetTokens { break }
      chosen.append(topic)
      used += cost
    }
    return chosen
  }
  /// Items whose topics match the typed query: every word starts a word of one of its topics,
  /// ignoring case and accents, like the Library's text search.
  public static func matching(_ query: String, notes: [String: NoteDigest]) -> Set<String> {
    let words = query.split(whereSeparator: { $0.isWhitespace })
      .filter { $0.contains { $0.isLetter || $0.isNumber } }.map(String.init)
    guard !words.isEmpty else { return [] }
    func fold(_ text: String) -> String {
      text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
    let wanted = words.map(fold)
    var result = Set<String>()
    for (id, digest) in notes where !digest.topics.isEmpty {
      let topicWords = digest.topics.flatMap { fold($0).split(separator: " ").map(String.init) }
      if wanted.allSatisfy({ word in topicWords.contains { $0.hasPrefix(word) } }) {
        result.insert(id)
      }
    }
    return result
  }
}
