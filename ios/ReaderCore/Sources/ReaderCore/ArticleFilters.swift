import Foundation

/// How Shortcuts filters, sorts and exports articles: the "Get Unread Articles" action, the "Find
/// Articles" filters and the text an article becomes when passed to another app. Pure functions
/// over the local library, so they work offline and are tested without the app.
public enum ArticleFilters {
  /// What an article has beyond its library item: its source as the Library shows it, its word
  /// count once downloaded, and the topics of its saved note. Update, 8 December 2026: and whether
  /// it is a favourite on this device (`LocalStore.favourites`), for the Library's quick filters.
  public struct Facts: Equatable, Sendable {
    public let source: String?
    public let words: Int?
    public let topics: [String]
    public let favourite: Bool
    public init(
      source: String? = nil, words: Int? = nil, topics: [String] = [], favourite: Bool = false
    ) {
      self.source = source
      self.words = words
      self.topics = topics
      self.favourite = favourite
    }
    /// The whole article's reading time, as the Library shows it (about 230 words a minute).
    public var minutes: Int? { ReadingWidget.minutesLeft(words: words, position: 0) }
  }

  /// One condition of a Shortcuts "Find Articles" filter.
  public enum Criterion: Equatable, Sendable {
    case titleContains(String)
    case sourceIs(String)
    case sourceContains(String)
    case inCollection(String)
    case hasTopic(String)
    case minutesAtMost(Int)
    case minutesAtLeast(Int)
    case archived(Bool)
    case doneReading(Bool)
    /// Starred on this device (8 December 2026).
    case favourite(Bool)
    /// Opened and read some way (synced progress above zero), as the Library row's progress bar
    /// shows it (8 December 2026).
    case started(Bool)
  }

  public enum SortKey: Equatable, Sendable { case title, saved, minutes }

  /// The orders "Get Unread Articles" offers.
  public enum Order: String, CaseIterable, Sendable {
    case newest, shortest
    var key: SortKey { self == .newest ? .saved : .minutes }
    var ascending: Bool { self == .shortest }
  }

  /// Done Reading, as the app and the entity's property define it: read to the end and archived.
  public static func isDone(_ item: ReadingItem) -> Bool { item.progress >= 1 && item.archived }

  /// When the article was saved, from the server's ISO 8601 time (`toISOString` adds
  /// milliseconds; older and preview items have none).
  /// Update, 3 December 2026: two shared formatters (`ISO8601DateFormatter` is thread-safe), not
  /// a new one per article.
  public static func savedDate(_ capturedAt: String) -> Date? {
    fractionalFormatter.date(from: capturedAt) ?? wholeSecondFormatter.date(from: capturedAt)
  }
  private static let fractionalFormatter: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
  }()
  private static let wholeSecondFormatter: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter
  }()

  static func fold(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
      .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
  }

  public static func matches(_ criterion: Criterion, _ item: ReadingItem, _ facts: Facts) -> Bool {
    switch criterion {
    case .titleContains(let text):
      return fold(item.title).contains(fold(text))
    case .sourceIs(let text):
      return facts.source.map { fold($0) == fold(text) } ?? false
    case .sourceContains(let text):
      return facts.source.map { fold($0).contains(fold(text)) } ?? false
    case .inCollection(let name):
      return item.collections.contains { fold($0) == fold(name) }
    case .hasTopic(let topic):
      // Plurals and punctuation don't matter, as when the model reuses a tag.
      let key = LibraryTopics.key(topic)
      return !key.isEmpty && facts.topics.contains { LibraryTopics.key($0) == key }
    case .minutesAtMost(let limit):
      return facts.minutes.map { $0 <= limit } ?? false
    case .minutesAtLeast(let limit):
      return facts.minutes.map { $0 >= limit } ?? false
    case .archived(let value):
      return item.archived == value
    case .doneReading(let value):
      return isDone(item) == value
    case .favourite(let value):
      return facts.favourite == value
    case .started(let value):
      return (item.progress > 0) == value
    }
  }

  /// Openable articles meeting all criteria (or any, when `matchAll` is false). No criteria
  /// matches every article.
  public static func find(
    _ items: [ReadingItem], criteria: [Criterion], matchAll: Bool,
    facts: (ReadingItem) -> Facts
  ) -> [ReadingItem] {
    let candidates = LibraryQueries.openable(items)
    guard !criteria.isEmpty else { return candidates }
    return candidates.filter { item in
      let known = facts(item)
      return matchAll
        ? criteria.allSatisfy { matches($0, item, known) }
        : criteria.contains { matches($0, item, known) }
    }
  }

  /// Sorted by title, date saved or reading time. Articles whose reading time isn't known yet (not
  /// downloaded) come last in either direction; ties go newest first.
  public static func sorted(
    _ items: [ReadingItem], by key: SortKey, ascending: Bool, facts: (ReadingItem) -> Facts
  ) -> [ReadingItem] {
    let keyed = items.map { (item: $0, minutes: facts($0).minutes) }
    func newer(_ a: ReadingItem, _ b: ReadingItem) -> Bool {
      a.capturedAt != b.capturedAt ? a.capturedAt > b.capturedAt : a.id < b.id
    }
    return keyed.sorted { a, b in
      switch key {
      case .title:
        let order = a.item.title.localizedStandardCompare(b.item.title)
        if order != .orderedSame { return ascending == (order == .orderedAscending) }
      case .saved:
        if a.item.capturedAt != b.item.capturedAt {
          return ascending == (a.item.capturedAt < b.item.capturedAt)
        }
      case .minutes:
        switch (a.minutes, b.minutes) {
        case let (x?, y?) where x != y: return ascending == (x < y)
        case (.some, nil): return true
        case (nil, .some): return false
        default: break
        }
      }
      return newer(a.item, b.item)
    }.map(\.item)
  }

  /// Unfinished articles in the Library (not archived, not read to the end), optionally only those
  /// in a collection, with a topic or that take at most `maxMinutes`, in the given order. Blank
  /// names are ignored; `limit` keeps the first ones.
  public static func unread(
    _ items: [ReadingItem], collection: String? = nil, topic: String? = nil,
    maxMinutes: Int? = nil, order: Order = .newest, limit: Int? = nil,
    facts: (ReadingItem) -> Facts
  ) -> [ReadingItem] {
    func named(_ text: String?) -> String? {
      guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        return nil
      }
      return text
    }
    var criteria: [Criterion] = [.archived(false)]
    if let collection = named(collection) { criteria.append(.inCollection(collection)) }
    if let topic = named(topic) { criteria.append(.hasTopic(topic)) }
    if let maxMinutes { criteria.append(.minutesAtMost(maxMinutes)) }
    let found = find(items, criteria: criteria, matchAll: true, facts: facts)
      .filter { $0.progress < 1 }
    let ordered = sorted(found, by: order.key, ascending: order.ascending, facts: facts)
    guard let limit else { return ordered }
    return Array(ordered.prefix(max(0, limit)))
  }

  /// An article as plain text for another app (Notes, Mail, a text field): title, source and
  /// author, link, the saved note's summary labelled AI-generated, then the downloaded text.
  public static func plainText(
    title: String, source: String?, author: String?, link: URL?, summary: String?, body: String?
  ) -> String {
    func present(_ text: String?) -> String? {
      guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
      else { return nil }
      return text
    }
    let byline = [present(source), present(author)].compactMap { $0 }.joined(separator: " · ")
    let heading = [title, present(byline), link?.absoluteString].compactMap { $0 }
      .joined(separator: "\n")
    let summaryBlock = present(summary).map { "AI-generated Reading Context: \($0)" }
    return [heading, summaryBlock, present(body)].compactMap { $0 }.joined(separator: "\n\n")
  }
}
