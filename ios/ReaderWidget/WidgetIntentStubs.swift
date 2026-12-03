import AppIntents

// The widget extension's side of the intents that run in the app (see
// WidgetSupport/WidgetIntents.swift). The system runs these in the app's process; the extension has
// no library store, so its copies change nothing.

extension FinishArticleIntent {
  func perform() async throws -> some IntentResult { .result() }
}
extension ResumeReadingIntent {
  func perform() async throws -> some IntentResult { .result() }
}
extension SaveClipboardLinkIntent {
  func perform() async throws -> some IntentResult { .result() }
}
