import Foundation
import ReaderCore

/// Where the widgets' data lives. The app writes a `ReadingWidget.Snapshot` to the shared App Group
/// whenever the library changes; the widget extension only reads it, so it never touches the
/// library store. Compiled into the app and the widget extension.
enum ContinueReading {
  static let key = "continueReading"
  /// The Next button's position, written by the widget's Next intent.
  static let cursorKey = "continueReadingCursor"
  static let widgetKind = "ContinueReading"
  static let upNextKind = "UpNext"
  /// Every widget kind that shows the snapshot, for reloads.
  static let kinds = [widgetKind, upNextKind]
  /// Deep link that opens an article in the reader.
  static func link(_ id: String) -> URL {
    var components = URLComponents()
    components.scheme = "offlinereader"
    components.host = "item"
    components.path = "/" + id
    return components.url!
  }
  /// Deep link that opens the Save sheet.
  static let saveLink = URL(string: "offlinereader://save")!
  /// Deep link that just opens the app.
  static let appLink = URL(string: "offlinereader://library")!
  /// The article id in a link made by `link(_:)`, or nil for any other URL.
  static func itemID(from url: URL) -> String? {
    guard url.scheme == "offlinereader", url.host == "item" else { return nil }
    let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    return id.isEmpty || id.contains("/") ? nil : id
  }
  private static var shared: UserDefaults? {
    (Bundle.main.object(forInfoDictionaryKey: "ReaderAppGroup") as? String).flatMap {
      UserDefaults(suiteName: $0)
    }
  }
  static func load() -> ReadingWidget.Snapshot? {
    guard let data = shared?.data(forKey: key) else { return nil }
    return try? JSONDecoder().decode(ReadingWidget.Snapshot.self, from: data)
  }
  static func save(_ snapshot: ReadingWidget.Snapshot) {
    if let data = try? JSONEncoder().encode(snapshot) { shared?.set(data, forKey: key) }
  }
  static var cursor: ReadingWidget.Cursor? {
    get {
      shared?.data(forKey: cursorKey).flatMap {
        try? JSONDecoder().decode(ReadingWidget.Cursor.self, from: $0)
      }
    }
    set {
      if let newValue, let data = try? JSONEncoder().encode(newValue) {
        shared?.set(data, forKey: cursorKey)
      } else {
        shared?.removeObject(forKey: cursorKey)
      }
    }
  }
  /// What the widgets show now.
  static func display(listLength: Int = 4) -> ReadingWidget.Display {
    ReadingWidget.display(load(), cursor: cursor, listLength: listLength)
  }
}
