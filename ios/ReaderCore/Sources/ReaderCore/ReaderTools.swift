import Foundation

/// Decisions behind the reader's tools (find, image viewer, links, screen awake, end-of-article
/// card), kept here so they can be tested without the app.
public enum ReaderTools {
  /// Where a tapped link in an article goes.
  public enum LinkRoute: Equatable {
    /// A web page, opened in the in-app browser.
    case browser(URL)
    /// Anything else (mail, phone, app schemes, same-page anchors) does nothing.
    case ignore
  }
  /// Only http(s) links with a host open; the in-app browser accepts nothing else.
  public static func route(_ url: URL) -> LinkRoute {
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
      let host = url.host, !host.isEmpty
    else { return .ignore }
    return .browser(url)
  }

  /// A tapped image's file, only when it is one of the article's own downloaded files: it sits in
  /// the same folder as the article. Remote or missing images return nil.
  public static func localImage(source: String, article: URL) -> URL? {
    guard let url = URL(string: source), url.isFileURL else { return nil }
    let folder = article.deletingLastPathComponent().standardizedFileURL.path
    let file = url.standardizedFileURL
    guard file.deletingLastPathComponent().path == folder,
      FileManager.default.fileExists(atPath: file.path)
    else { return nil }
    return file
  }

  /// The screen stays on while an article is open or Listen is playing, only with the app in the
  /// foreground and the setting on.
  public static func keepsScreenAwake(
    enabled: Bool, foreground: Bool, readerOpen: Bool, listening: Bool
  ) -> Bool {
    enabled && foreground && (readerOpen || listening)
  }

  /// The article the end-of-article card offers next: the first of Up Next (the ranking the
  /// widgets and What to Read Next use) other than the one being read.
  public static func nextArticle(
    after id: String, in items: [ReadingItem], downloaded: (ReadingItem) -> Bool,
    position: (ReadingItem) -> Double
  ) -> ReadingItem? {
    LibraryQueries.upNext(items, excluding: id, downloaded: downloaded, position: position).first
  }
}
