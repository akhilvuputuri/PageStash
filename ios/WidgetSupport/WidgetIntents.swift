import AppIntents
import ReaderCore

// Intents behind the widgets' buttons and the Control Center controls. They are compiled into the
// app and the widget extension, because a widget can only show a button for an intent type it
// knows. Which process runs them matters: the library store, sync and the Save path live in the
// app, so every intent that touches them runs there.
//
// - Show Next Article changes only what the widget shows (a cursor in the App Group), so it runs
//   wherever the system runs it, by default the widget extension.
// - Mark Article Done Reading is a `LiveActivityIntent`: WidgetKit documents that it runs a widget
//   button's `LiveActivityIntent` in the app's process, in the background, without opening the
//   app. (PageStash has no Live Activities; this is the documented way, on iOS 17 to 26, to run a
//   widget button in the app. iOS 27 adds `allowedExecutionTargets`, which says the same.)
// - The two controls open the app (`openAppWhenRun`), so they run in the app too.
//
// The app's `perform()` for those three is in OfflineReader/WidgetActions.swift. The widget
// extension's copies (ReaderWidget/WidgetIntentStubs.swift) change nothing, so if the system ever
// ran one there, the widget would show the library unchanged rather than a state that didn't happen.
//
// None of these is discoverable in Shortcuts or Siri: the App Shortcuts (Continue Reading, Mark
// Done Reading, Save Link) already offer the same actions there.

/// Moves the Continue Reading widget to the next Up Next article. Only the widget changes.
/// Update, 8 December 2026: within the widget's own filter or collection (`list`, a
/// `WidgetFilter.key`; absent means All).
struct ShowNextArticleIntent: AppIntent {
  static let title: LocalizedStringResource = "Show Next Article"
  static let isDiscoverable = false
  @Parameter(title: "List") var list: String?
  init() {}
  init(filter: WidgetFilter) { list = filter == .all ? nil : filter.key }
  func perform() async throws -> some IntentResult {
    let filter = list.flatMap(WidgetFilter.init(key:)) ?? .all
    ContinueReading.setCursor(
      ReadingWidget.advance(
        ContinueReading.load(), cursor: ContinueReading.cursor(for: filter), filter: filter),
      for: filter)
    // WidgetKit reloads the widget's timeline when a button's intent returns.
    return .result()
  }
}

/// The widget's Done button: Done Reading for the article it shows, in the app's process.
struct FinishArticleIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Mark Article Done Reading"
  static let isDiscoverable = false
  /// It changes the library. Widget buttons don't run on a locked iPhone anyway.
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  @Parameter(title: "Article ID") var articleID: String
  init() {}
  init(articleID: String) { self.articleID = articleID }
  #if compiler(>=6.4)
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { [.main] }
  #endif
  #if compiler(>=6.2)
    /// Background first; it may continue in the foreground when it couldn't finish (iOS 26).
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }
  #endif
}

/// The Continue Reading control: opens the article in progress, else the top of Up Next, else the
/// Library.
struct ResumeReadingIntent: AppIntent {
  static let title: LocalizedStringResource = "Continue Reading"
  static let isDiscoverable = false
  static let openAppWhenRun = true
}

/// The Save Link from Clipboard control. It opens the app, which reads the clipboard there.
struct SaveClipboardLinkIntent: AppIntent {
  static let title: LocalizedStringResource = "Save Link from Clipboard"
  static let isDiscoverable = false
  static let openAppWhenRun = true
}
