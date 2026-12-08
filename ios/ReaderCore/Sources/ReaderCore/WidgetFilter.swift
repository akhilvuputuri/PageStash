import Foundation

/// Which articles one widget shows (8 December 2026): everything in Up Next, a Library quick
/// filter or a collection, chosen per widget when editing it. The app works out every choice's
/// articles when it writes the snapshot (`ReadingWidget.snapshot`), so the widget extension only
/// picks the list for its own choice.
public enum WidgetFilter: Hashable, Sendable {
  case all
  case quick(LibraryArrangement.QuickFilter)
  case collection(String)

  /// The choices offered when editing a widget: All, the Library's quick filters, then the
  /// library's collections.
  public static func choices(collections: [String]) -> [WidgetFilter] {
    [.all] + LibraryArrangement.QuickFilter.allCases.map { .quick($0) }
      + collections.map { .collection($0) }
  }

  /// Stable text for storage: the widget's configuration and the snapshot's lists use it.
  public var key: String {
    switch self {
    case .all: return "all"
    case .quick(let filter): return filter.rawValue
    case .collection(let name): return "collection:" + name
    }
  }
  public init?(key: String) {
    if key == "all" {
      self = .all
    } else if let quick = LibraryArrangement.QuickFilter(rawValue: key) {
      self = .quick(quick)
    } else if key.hasPrefix("collection:"), key.count > "collection:".count {
      self = .collection(String(key.dropFirst("collection:".count)))
    } else {
      return nil
    }
  }

  /// The name in the widget's editor, and beside its heading.
  public var title: String {
    switch self {
    case .all: return "All Articles"
    case .quick(let filter): return filter.title
    case .collection(let name): return name
    }
  }

  /// What the widget says when nothing in the Library matches.
  public var emptyTitle: String {
    switch self {
    case .all: return "Nothing to read"
    case .quick(.favourites): return "No favourites to read"
    case .quick(.unread): return "No unread articles"
    case .quick(.short): return "Nothing under 10 minutes"
    case .collection(let name): return "Nothing to read in \(name)"
    }
  }

  /// Whether an article belongs, by the same rules as the Library's quick filters and Shortcuts'
  /// collection filter.
  func matches(_ item: ReadingItem, _ facts: ArticleFilters.Facts) -> Bool {
    switch self {
    case .all: return true
    case .quick(let filter): return ArticleFilters.matches(filter.criterion, item, facts)
    case .collection(let name): return ArticleFilters.matches(.inCollection(name), item, facts)
    }
  }
}

extension ReadingWidget {
  /// One filter's articles, ranked as Up Next is.
  public struct Selection: Codable, Equatable, Sendable {
    /// The article in progress, when it matches the filter.
    public var article: Article?
    public var upNext: [Article]
    /// Unfinished Library articles that match, the one in progress included.
    public var toRead: Int
    public init(article: Article?, upNext: [Article], toRead: Int) {
      self.article = article
      self.upNext = upNext
      self.toRead = toRead
    }
  }

  /// Collection names for the widget editor: those of articles still in the Library or Archive
  /// (not in Trash), as Shortcuts lists them.
  public static func collectionNames(_ items: [ReadingItem]) -> [String] {
    Array(Set(LibraryQueries.openable(items).flatMap(\.collections)))
      .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  }
}

extension ReadingWidget.Snapshot {
  /// The snapshot as a widget with `filter` shows it. All is the snapshot itself; any other
  /// choice uses its list, or nothing when the app didn't write one (a collection since
  /// removed, or a snapshot from a build before 8 December 2026).
  public func selecting(_ filter: WidgetFilter) -> ReadingWidget.Snapshot {
    guard filter != .all else { return self }
    let selection = filtered[filter.key]
    return ReadingWidget.Snapshot(
      article: selection?.article, upNext: selection?.upNext ?? [], toRead: selection?.toRead ?? 0,
      signedIn: signedIn, updated: updated)
  }
}
