import Foundation

/// "Ready to read" notifications (8 December 2026): when an article saved elsewhere (the share
/// sheet, another device) finishes downloading while PageStash isn't on screen, a local
/// notification says so; tapping it opens the article. Off unless turned on in Settings. Several
/// finishing together (one background download batch) make one summary notification. The app
/// posts them (ReadyNotifications.swift); the choices are made here.
public enum ReadyNotices {
  /// Settings' switch. Absent means off.
  public static let settingKey = "notifyWhenReady"
  /// Groups the notifications in Notification Center.
  public static let thread = "ready-to-read"
  /// The user-info key holding the article ID to open.
  public static let itemKey = "item"

  /// How recently an article must have been saved to be announced: a newly saved article, not
  /// an older one whose download only now had room or was restored (review, 8 December 2026).
  public static let recentlySaved: TimeInterval = 24 * 60 * 60

  /// Whether a download that just completed is worth announcing: an unread, unarchived article
  /// in the Library, saved within `recentlySaved`, finished while the app isn't on screen, with
  /// the switch on.
  public static func announces(
    _ item: ReadingItem, appActive: Bool, enabled: Bool, now: Date = Date()
  ) -> Bool {
    guard enabled, !appActive, item.kind == "article", !item.archived, !item.isTrashed,
      !item.deleted, item.progress == 0,
      let saved = ArticleFilters.savedDate(item.capturedAt)
    else { return false }
    return now.timeIntervalSince(saved) <= recentlySaved
  }

  public struct Notice: Equatable, Sendable {
    /// One per article (a repeat replaces it), or one for a batch.
    public let identifier: String
    public let title: String
    public let body: String
    /// The article to open on a tap; nil opens the Library.
    public let itemID: String?
  }

  public struct Article: Equatable, Sendable {
    public let id: String
    public let title: String
    public init(id: String, title: String) {
      self.id = id
      self.title = title
    }
  }

  /// The notification for articles that finished together, or nil for none.
  public static func notice(for articles: [Article]) -> Notice? {
    var seen = Set<String>()
    let unique = articles.filter { seen.insert($0.id).inserted }
    guard let first = unique.first else { return nil }
    if unique.count == 1 {
      return Notice(
        identifier: "ready:\(first.id)", title: "Ready to read", body: title(first), itemID: first.id)
    }
    let names = unique.prefix(2).map { "“\(title($0))”" }
    let rest = unique.count - names.count
    let body =
      rest == 0
      ? names.joined(separator: " and ")
      : names.joined(separator: ", ") + " and \(rest) more"
    return Notice(
      identifier: "ready:\(first.id)+\(unique.count - 1)",
      title: "\(unique.count) articles ready to read", body: body, itemID: nil)
  }

  static func title(_ article: Article) -> String {
    let flat = article.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return flat.isEmpty ? "Untitled article" : flat
  }
}
