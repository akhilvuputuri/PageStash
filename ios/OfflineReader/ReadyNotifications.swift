import ReaderCore
import SwiftUI
import UIKit
import UserNotifications

/// "Ready to read" local notifications (added 8 December 2026). When an article saved elsewhere
/// (the share sheet, another device) finishes downloading while PageStash isn't on screen, a
/// notification names it; tapping it opens the article. Downloads that finish together (one
/// background download batch, or within a few seconds of each other) make one summary
/// notification that opens the Library. Off unless turned on in Settings, which is when iOS is
/// asked for permission. Local notifications need no entitlement or Info.plist key. What is
/// announced, and the wording, are decided by `ReadyNotices` in ReaderCore.
@MainActor final class ReadyNotifications: NSObject, UNUserNotificationCenterDelegate {
  static let shared = ReadyNotifications()
  static var enabled: Bool { UserDefaults.standard.bool(forKey: ReadyNotices.settingKey) }
  private var pending: [ReadyNotices.Article] = []
  private var flushTask: Task<Void, Never>?
  /// Keeps a backgrounded app running until the grouping wait ends and the notification is
  /// posted, so it isn't lost when iOS suspends the app (review, 8 December 2026).
  private var keepAlive = UIBackgroundTaskIdentifier.invalid

  /// Makes taps open the article. Called before launch finishes, so a tap that launches the app
  /// is delivered.
  static func register() {
    UNUserNotificationCenter.current().delegate = shared
  }

  /// An article's download just completed (`LocalStore.accept`), from the download delegate.
  nonisolated static func downloadCompleted(_ item: ReadingItem) {
    Task { @MainActor in shared.completed(item) }
  }
  private func completed(_ item: ReadingItem) {
    guard
      ReadyNotices.announces(
        item, appActive: UIApplication.shared.applicationState == .active, enabled: Self.enabled)
    else { return }
    pending.append(.init(id: item.id, title: item.title))
    if keepAlive == .invalid {
      keepAlive = UIApplication.shared.beginBackgroundTask(withName: "Ready to read") {
        // Out of time: iOS needs the task ended now.
        MainActor.assumeIsolated { ReadyNotifications.shared.endKeepAlive() }
      }
    }
    // Downloads that finish close together become one notification.
    flushTask?.cancel()
    flushTask = Task { @MainActor in
      try? await Task.sleep(for: .seconds(3))
      guard !Task.isCancelled else { return }
      await self.flush()
    }
  }

  /// Posts what is pending now. The download delegate calls this at the end of a background
  /// download batch, before iOS suspends the app again.
  func flush() async {
    flushTask?.cancel()
    flushTask = nil
    let articles = pending
    pending = []
    defer { endKeepAlive() }
    // Opened meanwhile: the Library shows them, so no notification.
    guard Self.enabled, UIApplication.shared.applicationState != .active,
      let notice = ReadyNotices.notice(for: articles)
    else { return }
    let content = UNMutableNotificationContent()
    content.title = notice.title
    content.body = notice.body
    content.threadIdentifier = ReadyNotices.thread
    if let id = notice.itemID { content.userInfo = [ReadyNotices.itemKey: id] }
    try? await UNUserNotificationCenter.current().add(
      UNNotificationRequest(identifier: notice.identifier, content: content, trigger: nil))
  }

  private func endKeepAlive() {
    guard keepAlive != .invalid else { return }
    UIApplication.shared.endBackgroundTask(keepAlive)
    keepAlive = .invalid
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let id = response.notification.request.content.userInfo[ReadyNotices.itemKey] as? String
    Task { @MainActor in
      // A summary has no article: the app opens on the Library.
      if let id { AppState.shared.open(id) }
      completionHandler()
    }
  }

  /// Not shown while PageStash is on screen: the Library already shows the article.
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([])
  }
}

/// Settings: the "Ready to read" switch. Turning it on asks iOS for permission (only then); if
/// notifications are off for PageStash, the switch turns back off and says where to change that.
struct ReadyNotificationSettings: View {
  @AppStorage(ReadyNotices.settingKey) private var notify = false
  @State private var denied = false
  @Environment(\.themeTokens) private var tokens

  var body: some View {
    Section {
      Toggle("Notify When Articles Are Ready", isOn: $notify)
        .onChange(of: notify) { _, on in
          if on { Task { await requestPermission() } }
        }
      if denied {
        Button("Open Notification Settings") {
          if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            UIApplication.shared.open(url)
          }
        }
        .frame(minHeight: 44)
      }
    } header: {
      Text("Notifications")
    } footer: {
      Text(
        denied
          ? "Notifications are turned off for PageStash in the Settings app. Turn them on there, then turn this on again."
          : "When an article you saved from another app or device finishes downloading while PageStash is closed, a notification says it's ready to read. Several at once arrive as one."
      ).foregroundStyle(tokens.secondaryInk.color)
    }
    .readerRowBackground()
    .task {
      // Notifications may have been turned off in the Settings app since.
      let status = await UNUserNotificationCenter.current().notificationSettings()
        .authorizationStatus
      if notify, status == .denied {
        notify = false
        denied = true
      }
    }
  }

  private func requestPermission() async {
    let center = UNUserNotificationCenter.current()
    switch await center.notificationSettings().authorizationStatus {
    case .notDetermined:
      let granted = (try? await center.requestAuthorization(options: [.alert])) ?? false
      denied = !granted
      if !granted { notify = false }
    case .denied:
      denied = true
      notify = false
    default:
      denied = false
    }
  }
}
