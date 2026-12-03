import AppIntents
import ReaderCore
import SwiftUI
import UIKit

// The app's side of the widget buttons and Control Center controls declared in
// WidgetSupport/WidgetIntents.swift. These run in the app's process, where the library store,
// sync and the Save path are.

extension FinishArticleIntent {
  /// The same path as the reader's Done Reading: the local store with its one persisted Undo, then
  /// a sync. WidgetKit reloads the widget when this returns, by which point the app has written the
  /// new snapshot, so the widget shows the next article only once the change is saved.
  @MainActor func perform() async throws -> some IntentResult {
    let state = AppState.shared
    // Signed out, or the article left the library since the widget was drawn: nothing to change.
    // The reload after this intent shows the library as it is.
    guard state.session != nil,
      let item = LibraryQueries.openable(state.items).first(where: { $0.id == articleID }),
      !(item.archived && item.progress >= 1)
    else { return .result() }
    guard state.finishReading(item.id) else {
      // It couldn't be saved here. The widget keeps showing the article, which is still unread.
      // On iOS 26 and later the app opens, where the status line says why.
      #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
          try? await continueInForeground(nil, alwaysConfirm: false)
        }
      #endif
      return .result()
    }
    ArticleDonation.finished(item)
    // Like the in-app action, close the reader if it shows this article.
    if state.readerRoute?.id == item.id { state.readerRoute = nil }
    // Send it now, joining the sync Done Reading started. If it fails (offline), the edit stays
    // queued on this iPhone and the next sync sends it, as it does for the in-app action.
    try? await state.sync()
    return .result()
  }
}

extension ResumeReadingIntent {
  @MainActor func perform() async throws -> some IntentResult {
    let state = AppState.shared
    let items = state.items
    // The article the widget would lead with; with nothing to read, the app opens on the Library.
    if let id = SystemIntegration.continueItem(items)?.id
      ?? SystemIntegration.upNext(items, store: state.store).first?.id
    {
      ArticleDonation.open(id)
    }
    return .result()
  }
}

extension SaveClipboardLinkIntent {
  /// Saves the clipboard's link through the Save sheet's path (`SharedLink.validate`, then
  /// `AppState.save`). Without a link, or if saving fails, the Save sheet opens instead.
  @MainActor func perform() async throws -> some IntentResult {
    let state = AppState.shared
    // Signed out: the app opens on its sign-in screen.
    guard state.session != nil else { return .result() }
    // iOS asks before an app reads what another app copied; that question needs the app on screen.
    await ClipboardLink.waitUntilActive()
    guard let link = await ClipboardLink.read() else {
      SaveSheetRequest.shared.show()
      return .result()
    }
    do {
      try await state.save(link.absoluteString, key: UUID().uuidString)
      ArticleDonation.saved(link)
      state.message = "Saved \(link.host ?? "the link") from the clipboard. PageStash is preparing it."
    } catch {
      SaveSheetRequest.shared.show(link: link.absoluteString, error: error.localizedDescription)
    }
    return .result()
  }
}

/// Reads a web link from the clipboard.
@MainActor enum ClipboardLink {
  /// The first web link on the clipboard, or nil.
  ///
  /// Checking for a probable web link doesn't read the clipboard, so iOS doesn't ask. Only when
  /// there is one is it read, and then iOS shows its standard "PageStash would like to paste from
  /// <app>" alert with Allow Paste and Don't Allow, unless Paste from Other Apps is set to Allow
  /// for PageStash in Settings. Don't Allow reads nothing, which opens the Save sheet.
  static func read() async -> URL? {
    let board = UIPasteboard.general
    guard board.hasURLs || board.hasStrings,
      let patterns = try? await board.detectedPatterns(for: [
        \UIPasteboard.DetectedValues.probableWebURL
      ]),
      patterns.contains(\UIPasteboard.DetectedValues.probableWebURL)
    else { return nil }
    if let url = board.url, let link = try? SharedLink.validate(url.absoluteString) { return link }
    return board.string.flatMap(SaveView.firstLink(in:))
  }
  /// Returns once the app is active (an intent that opens the app can start while it launches).
  static func waitUntilActive() async {
    guard UIApplication.shared.applicationState != .active else { return }
    for await _ in NotificationCenter.default.notifications(
      named: UIApplication.didBecomeActiveNotification)
    {
      return
    }
  }
}

/// A request from a widget, control or deep link to open the Library's Save sheet, optionally with
/// a link already filled in and the reason saving it failed.
@MainActor final class SaveSheetRequest: ObservableObject {
  static let shared = SaveSheetRequest()
  struct Request: Equatable {
    let id = UUID()
    var link = ""
    var error: String?
  }
  @Published private(set) var pending: Request?
  func show(link: String = "", error: String? = nil) {
    pending = Request(link: link, error: error)
  }
  func take() -> Request? {
    defer { pending = nil }
    return pending
  }
}
