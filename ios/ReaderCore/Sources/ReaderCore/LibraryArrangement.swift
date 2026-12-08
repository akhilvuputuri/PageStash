import Foundation

/// How the Library and Archive lists order and narrow what they show (8 December 2026): a sort
/// order and quick filters (Favourites, Unread, Under 10 min). Built on `ArticleFilters`, the
/// same criteria and sorting Shortcuts uses, so the list and Shortcuts agree on what "10 minutes"
/// or "newest" mean. Device-only: nothing here is synced.
public enum LibraryArrangement {
  /// The list's order. Newest saved is the default, as the list was ordered before.
  public enum Sort: String, CaseIterable, Identifiable, Sendable {
    case newest, oldest, shortest, longest
    public var id: String { rawValue }
    public static let `default` = Sort.newest
    public var title: String {
      switch self {
      case .newest: return "Newest Saved"
      case .oldest: return "Oldest Saved"
      case .shortest: return "Shortest First"
      case .longest: return "Longest First"
      }
    }
    var key: ArticleFilters.SortKey { self == .newest || self == .oldest ? .saved : .minutes }
    var ascending: Bool { self == .oldest || self == .shortest }
  }

  /// A quick filter chip. Several chips narrow together (all must match).
  public enum QuickFilter: String, CaseIterable, Identifiable, Sendable {
    case favourites, unread, short
    public var id: String { rawValue }
    public var title: String {
      switch self {
      case .favourites: return "Favourites"
      case .unread: return "Unread"
      case .short: return "Under 10 min"
      }
    }
    /// Under 10 minutes is at most 9 whole minutes, as the row rounds them. Articles not yet
    /// downloaded have no reading time, so this chip leaves them out (as Shortcuts' filter does).
    var criterion: ArticleFilters.Criterion {
      switch self {
      case .favourites: return .favourite(true)
      case .unread: return .started(false)
      case .short: return .minutesAtMost(9)
      }
    }
  }

  /// The items that pass every chosen filter, in the chosen order. Articles whose reading time
  /// isn't known yet come last in both length orders; ties go newest first.
  public static func arrange(
    _ items: [ReadingItem], sort: Sort, filters: Set<QuickFilter>,
    facts: (ReadingItem) -> ArticleFilters.Facts
  ) -> [ReadingItem] {
    let criteria = QuickFilter.allCases.filter(filters.contains).map(\.criterion)
    let kept =
      criteria.isEmpty
      ? items
      : items.filter { item in
        let known = facts(item)
        return criteria.allSatisfy { ArticleFilters.matches($0, item, known) }
      }
    return ArticleFilters.sorted(kept, by: sort.key, ascending: sort.ascending, facts: facts)
  }

  /// Whether a bulk Favourite stars the selection (true) or removes their stars (false): it stars
  /// them all unless every one is already a favourite.
  public static func bulkFavouriteStars(selected: Set<String>, favourites: Set<String>) -> Bool {
    !selected.isEmpty && !selected.isSubset(of: favourites)
  }

  /// An article's collections with `name` added for a bulk Add to Collection, by the rules the
  /// single-article prompt follows (`AppState.addToCollection`): trimmed, stored at most 60
  /// characters, at most 20 per article, sorted. Unchanged when it's already there; nil when the
  /// name is blank or the article is already in 20 others.
  public static func adding(collection name: String, to existing: [String]) -> [String]? {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let stored = String(trimmed.prefix(60))
    if existing.contains(stored) { return existing }
    guard existing.count < 20 else { return nil }
    return Array(Set(existing + [stored])).sorted()
  }
}
