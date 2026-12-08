import Foundation

/// What the Home Screen and Lock Screen widgets show, and how they choose it. The app builds a
/// `Snapshot` from the library and writes it to the shared App Group; the widget extension only
/// reads it (it has no access to the library store). Pure values, so the choices are unit tested.
public enum ReadingWidget {
  /// One article as the widget shows it.
  public struct Article: Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let source: String?
    /// Reading position on this device, 0 to 1.
    public let progress: Double
    /// Minutes left at that position (the whole article when not started); nil until downloaded.
    public let minutes: Int?
    public init(id: String, title: String, source: String?, progress: Double, minutes: Int? = nil) {
      self.id = id
      self.title = title
      self.source = source
      self.progress = progress
      self.minutes = minutes
    }
  }

  public struct Snapshot: Codable, Equatable, Sendable {
    /// The article in progress, if any. Stored as `article`, the key earlier builds wrote.
    public var article: Article?
    /// Unfinished Library articles ranked by `LibraryQueries.upNext`, without `article`.
    public var upNext: [Article]
    /// Unfinished articles in the Library, the one in progress included.
    public var toRead: Int
    /// False after signing out.
    public var signedIn: Bool
    public var updated: Date
    /// Added 8 December 2026, for widgets set to show a filter or collection (`WidgetFilter`):
    /// the library's collection names, for the widget editor, and each choice's articles by
    /// `WidgetFilter.key` (All is the fields above). Favourites are this device's stars.
    public var collections: [String]
    public var filtered: [String: ReadingWidget.Selection]

    public init(
      article: Article?, upNext: [Article] = [], toRead: Int? = nil, signedIn: Bool = true,
      updated: Date, collections: [String] = [], filtered: [String: ReadingWidget.Selection] = [:]
    ) {
      self.article = article
      self.upNext = upNext
      self.toRead = toRead ?? (upNext.count + (article == nil ? 0 : 1))
      self.signedIn = signedIn
      self.updated = updated
      self.collections = collections
      self.filtered = filtered
    }
    enum CodingKeys: String, CodingKey {
      case article, upNext, toRead, signedIn, updated, collections, filtered
    }
    /// Snapshots written by earlier builds have only `article` and `updated`.
    public init(from decoder: Decoder) throws {
      let values = try decoder.container(keyedBy: CodingKeys.self)
      article = try values.decodeIfPresent(Article.self, forKey: .article)
      upNext = try values.decodeIfPresent([Article].self, forKey: .upNext) ?? []
      toRead =
        try values.decodeIfPresent(Int.self, forKey: .toRead)
        ?? (upNext.count + (article == nil ? 0 : 1))
      signedIn = try values.decodeIfPresent(Bool.self, forKey: .signedIn) ?? true
      updated = try values.decode(Date.self, forKey: .updated)
      collections = try values.decodeIfPresent([String].self, forKey: .collections) ?? []
      filtered =
        try values.decodeIfPresent([String: ReadingWidget.Selection].self, forKey: .filtered) ?? [:]
    }
    /// The same content, ignoring when it was written, so the app reloads widgets only on change.
    public func sameContent(as other: Snapshot?) -> Bool {
      guard let other else { return false }
      var copy = other
      copy.updated = updated
      return copy == self
    }
    /// What the widget can step through with Next: the article in progress, then Up Next.
    public var candidates: [Article] {
      (article.map { [$0] } ?? []) + upNext.filter { $0.id != article?.id }
    }
  }

  /// The article the widget's Next button moved to, and the lead it moved away from. When the
  /// lead changes (another article was opened, or this one finished) or its progress changes (it
  /// was read further), the cursor no longer applies. The app also clears it whenever an article
  /// is opened, so opening the article in progress again brings the widget back to it.
  public struct Cursor: Codable, Equatable, Sendable {
    public let lead: String
    /// The lead's progress when Next was tapped.
    public let leadProgress: Double
    public let showing: String
    public init(lead: String, leadProgress: Double = 0, showing: String) {
      self.lead = lead
      self.leadProgress = leadProgress
      self.showing = showing
    }
  }

  /// How many Up Next articles a snapshot keeps: enough for the large list and to step with Next.
  public static let upNextLimit = 10

  /// Builds the snapshot from the library. `current` is the article to resume
  /// (`SystemIntegration.continueItem`); `upNext` is `LibraryQueries.upNext` without it.
  /// Update, 8 December 2026: also each `WidgetFilter`'s articles, from `favourites` (this
  /// device's stars) and `collections` (`collectionNames`), ranked the same way.
  public static func snapshot(
    current: ReadingItem?, upNext: [ReadingItem], source: (ReadingItem) -> String?,
    position: (ReadingItem) -> Double, words: [String: Int], favourites: Set<String> = [],
    collections: [String] = [], updated: Date = Date()
  ) -> Snapshot {
    func article(_ item: ReadingItem) -> Article {
      let raw = position(item)
      let at = raw.isFinite ? min(1, max(0, raw)) : 0
      return Article(
        id: item.id, title: item.title, source: source(item), progress: at,
        minutes: minutesLeft(words: words[item.id], position: at))
    }
    let next = upNext.filter { $0.id != current?.id }
    func facts(_ item: ReadingItem) -> ArticleFilters.Facts {
      ArticleFilters.Facts(
        source: source(item), words: words[item.id], favourite: favourites.contains(item.id))
    }
    var filtered: [String: Selection] = [:]
    for filter in WidgetFilter.choices(collections: collections) where filter != .all {
      let lead = current.flatMap { filter.matches($0, facts($0)) ? $0 : nil }
      let matching = next.filter { filter.matches($0, facts($0)) }
      filtered[filter.key] = Selection(
        article: lead.map(article), upNext: matching.prefix(upNextLimit).map(article),
        toRead: matching.count + (lead == nil ? 0 : 1))
    }
    return Snapshot(
      article: current.map(article),
      upNext: next.prefix(upNextLimit).map(article),
      toRead: next.count + (current == nil ? 0 : 1), updated: updated, collections: collections,
      filtered: filtered)
  }

  /// About 230 words a minute, as the Library rows estimate; nil without a word count.
  public static func minutesLeft(words: Int?, position: Double) -> Int? {
    guard let words, words > 0 else { return nil }
    let minutes = max(1, Int((Double(words) / 230).rounded()))
    guard position > 0 && position < 1 else { return minutes }
    return max(1, Int((Double(minutes) * (1 - position)).rounded(.up)))
  }

  /// The finish button marks the article done reading and archives it, as Done Reading does. For
  /// an article not yet started that reads as archiving it, so the label says so.
  public enum Finish: Equatable, Sendable {
    case done, archive
    public var title: String { self == .done ? "Done" : "Archive" }
    public var accessibilityLabel: String {
      self == .done ? "Mark done reading" : "Archive without reading"
    }
    public var systemImage: String { self == .done ? "checkmark" : "archivebox" }
  }

  /// What a widget shows.
  public struct Display: Equatable, Sendable {
    public enum State: Equatable, Sendable {
      /// The app hasn't written a snapshot yet (never opened since installing).
      case notSetUp
      case signedOut
      /// Signed in with nothing unfinished in the Library.
      case empty
      /// The article in progress.
      case continueReading
      /// Nothing in progress, or Next moved past it: an article from Up Next.
      case upNext
      /// Signed in, but nothing unfinished matches the widget's filter (8 December 2026).
      case noMatches
    }
    public let state: State
    public let article: Article?
    /// What the widget's finish button says for `article`.
    public var finish: Finish? { article.map { $0.progress > 0 ? .done : .archive } }
    /// Rows for the Up Next list widget.
    public let list: [Article]
    /// Whether Next has another article to move to.
    public let canAdvance: Bool
    /// The Lock Screen's one-line summary.
    public let inline: String
    /// The widget's filter, or nil for All (8 December 2026).
    public var filter: WidgetFilter? = nil
  }

  /// What to show, given the snapshot and the Next cursor. `listLength` rows for the list widget.
  /// Update, 8 December 2026: `filter` is the widget's choice (`WidgetFilter`); the cursor is the
  /// one kept for that choice.
  public static func display(
    _ snapshot: Snapshot?, cursor: Cursor?, listLength: Int = 4, filter: WidgetFilter = .all
  ) -> Display {
    var display = unfiltered(
      snapshot?.selecting(filter), cursor: cursor, listLength: listLength)
    guard filter != .all else { return display }
    if display.state == .empty {
      display = Display(
        state: .noMatches, article: nil, list: [], canAdvance: false, inline: filter.emptyTitle)
    }
    display.filter = filter
    return display
  }

  private static func unfiltered(_ snapshot: Snapshot?, cursor: Cursor?, listLength: Int)
    -> Display
  {
    guard let snapshot else {
      return Display(
        state: .notSetUp, article: nil, list: [], canAdvance: false, inline: "Open PageStash")
    }
    guard snapshot.signedIn else {
      return Display(
        state: .signedOut, article: nil, list: [], canAdvance: false,
        inline: "Sign in to PageStash")
    }
    let candidates = snapshot.candidates
    guard let lead = candidates.first else {
      return Display(
        state: .empty, article: nil, list: [], canAdvance: false, inline: "Nothing to read")
    }
    let shown = showing(candidates, cursor: cursor) ?? lead
    return Display(
      state: shown.id == snapshot.article?.id ? .continueReading : .upNext, article: shown,
      list: Array(candidates.prefix(listLength)), canAdvance: candidates.count > 1,
      inline: inline(snapshot))
  }

  /// The cursor after Next: the article after the one shown, wrapping to the lead. Nil when there
  /// is nothing to move to.
  public static func advance(
    _ snapshot: Snapshot?, cursor: Cursor?, filter: WidgetFilter = .all
  ) -> Cursor? {
    guard let snapshot = snapshot?.selecting(filter), snapshot.signedIn else { return nil }
    let candidates = snapshot.candidates
    guard candidates.count > 1, let lead = candidates.first else { return nil }
    let shown = showing(candidates, cursor: cursor) ?? lead
    let index = candidates.firstIndex(of: shown) ?? 0
    return Cursor(
      lead: lead.id, leadProgress: lead.progress,
      showing: candidates[(index + 1) % candidates.count].id)
  }

  private static func showing(_ candidates: [Article], cursor: Cursor?) -> Article? {
    guard let cursor, let lead = candidates.first, cursor.lead == lead.id,
      cursor.leadProgress == lead.progress
    else { return nil }
    return candidates.first { $0.id == cursor.showing }
  }

  /// "3 to read · 12 min left": unfinished articles, then the time left in the one in progress
  /// when it is downloaded. Without one in progress, the next article's length.
  static func inline(_ snapshot: Snapshot) -> String {
    let count = "\(snapshot.toRead) to read"
    if let article = snapshot.article {
      return article.minutes.map { "\(count) · \($0) min left" } ?? count
    }
    return snapshot.upNext.first?.minutes.map { "\(count) · next \($0) min" } ?? count
  }
}
