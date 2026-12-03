import BackgroundTasks
import ReaderCore
import UIKit

/// Notes written without the reader watching (added 3 December 2026):
/// - **While charging.** A background processing task (external power required, no network
///   needed) writes notes for downloaded, unfinished articles in the Library that have none,
///   newest first, until iOS ends it or the work runs out. Scheduled whenever the app goes to the
///   background with such articles, and again after a run that stopped early.
/// - **Prepare for Offline.** A user-started run that downloads unread articles and writes their
///   missing notes. On iOS 26 it continues in the background as a continued processing task, with
///   "N of M articles" in the system's progress UI and a system Cancel; on iOS 17–25 it runs only
///   while PageStash is open.
/// Both use `NoteBackfill.run` with `LocalAI`'s one job, so they never run alongside other model
/// work, never use Private Cloud Compute, stop for Low Power Mode and heat, never replace a note
/// and save each note whole as it completes.
@MainActor final class BackgroundNotes: ObservableObject {
  static let shared = BackgroundNotes()
  nonisolated static let chargingID = "com.akhilvuputuri.offlinereader.notes"
  /// Continued processing identifiers are this plus a unique suffix (`prepare.*` in Info.plist).
  nonisolated static let preparePrefix = "com.akhilvuputuri.offlinereader.prepare"
  /// Settings' Write Notes While Charging. On unless turned off.
  nonisolated static let settingKey = "writeNotesWhileCharging"
  nonisolated static var enabled: Bool {
    UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true
  }

  /// Prepare for Offline's state, for the Library menu and Settings.
  struct Preparation: Equatable {
    var running = true
    var done = 0
    var total = 0
    /// iOS accepted the continued processing task, so it goes on in the background.
    var continuesInBackground = false
    /// What happened, once finished.
    var result: String?
  }
  @Published private(set) var preparation: Preparation?
  private var prepareTask: Task<Void, Never>?
  private var state: AppState { AppState.shared }

  private init() {
    NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { _ in
      Task { @MainActor in BackgroundNotes.shared.enteredBackground() }
    }
  }

  // MARK: Library checks

  private func isDownloaded(_ item: ReadingItem) -> Bool {
    (try? state.store?.readerURL(item.id)) != nil
  }
  private func hasNote(_ item: ReadingItem) -> Bool {
    state.store?.hasReadingContext(item) == true
  }
  private var hasChargingWork: Bool {
    NoteBackfill.next(state.items, isDownloaded: isDownloaded, hasNote: hasNote) != nil
  }

  // MARK: While charging

  /// Registers the charging task's handler. Must run before launch finishes.
  static func registerCharging() {
    let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: chargingID, using: nil)
    { task in
      guard let task = task as? BGProcessingTask else {
        task.setTaskCompleted(success: false)
        return
      }
      Task { @MainActor in BackgroundNotes.shared.runCharging(task) }
    }
    BackgroundDiagnostics.shared.record(
      "notes_registered", fields: ["notesRegistrationAccepted": registered])
  }

  /// Asks iOS for a charging run when there are articles to write notes for, or withdraws the
  /// request when there aren't (or the switch is off). Called when the app goes to the background.
  func schedule() {
    guard Self.enabled, state.session != nil, !state.previewMode, state.store != nil,
      state.localAI.availability.deviceSupportsModel, hasChargingWork
    else {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.chargingID)
      BackgroundDiagnostics.shared.notesScheduled(false)
      return
    }
    Self.submitCharging(after: 0)
  }
  func cancelCharging() {
    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.chargingID)
    BackgroundDiagnostics.shared.notesScheduled(false)
  }
  /// Thread-safe, so the expiration handler can reschedule before the app is suspended.
  nonisolated static func submitCharging(after delay: TimeInterval) {
    let request = BGProcessingTaskRequest(identifier: chargingID)
    request.requiresExternalPower = true
    request.requiresNetworkConnectivity = false
    if delay > 0 { request.earliestBeginDate = Date(timeIntervalSinceNow: delay) }
    do {
      try BGTaskScheduler.shared.submit(request)
      BackgroundDiagnostics.shared.notesScheduled(true)
    } catch {
      BackgroundDiagnostics.shared.record(
        "notes_schedule_failed", fields: ["notesScheduled": false, "notesScheduleErrorCode": (error as NSError).code])
    }
  }

  func runCharging(_ task: BGProcessingTask) {
    let completion = TaskCompletion(task)
    guard Self.enabled, !state.previewMode else {
      completion.finish(success: true)
      return
    }
    let diagnostics = BackgroundDiagnostics.shared
    diagnostics.notesBegan()
    let operation = Task { @MainActor in
      var written = 0
      let summary = await NoteBackfill.run(
        gate: { @MainActor in
          Self.enabled ? self.state.localAI.unattendedGate() : .stop(.turnedOff)
        },
        next: { @MainActor handled, allowed in
          guard allowed,
            let item = NoteBackfill.next(
              self.state.items, excluding: handled, isDownloaded: self.isDownloaded,
              hasNote: self.hasNote)
          else { return .done }
          return .item(item)
        },
        write: { @MainActor item in
          let saved = try await self.state.localAI.writeUnattended(item)
          if saved {
            written += 1
            diagnostics.notesProgress(written: written, failed: 0)
          }
          return saved
        })
      // After expiry the handler has already recorded, rescheduled and completed.
      guard !completion.isFinished else { return }
      diagnostics.notesFinished(summary.stop, written: summary.written, failed: summary.failed)
      if Self.enabled,
        let delay = NoteBackfill.rescheduleDelay(after: summary.stop, workRemains: self.hasChargingWork)
      {
        Self.submitCharging(after: delay)
      }
      completion.finish(success: true)
    }
    // iOS ends the time (or the charger was unplugged): stop the note at once; nothing half
    // written is saved, and the next run continues from the next article without a note.
    task.expirationHandler = {
      diagnostics.notesFinished(.expired)
      if BackgroundNotes.enabled { BackgroundNotes.submitCharging(after: 0) }
      operation.cancel()
      completion.finish(success: false)
    }
  }

  // MARK: Prepare for Offline

  /// Downloads unread articles and writes their missing notes. Continues in the background on
  /// iOS 26 when iOS accepts the task; otherwise runs while PageStash is open.
  func prepareForOffline() {
    guard preparation?.running != true, state.session != nil, !state.previewMode else { return }
    preparation = Preparation()
    #if compiler(>=6.2)
      if #available(iOS 26.0, *), submitContinued() { return }
    #endif
    prepareTask = Task { @MainActor in
      let result = await self.runPreparation(report: nil)
      self.finishPreparation(result)
    }
  }
  func cancelPreparation() {
    prepareTask?.cancel()
  }

  private func enteredBackground() {
    // Without a continued processing task, preparing needs the app on screen.
    if let preparation, preparation.running, !preparation.continuesInBackground {
      prepareTask?.cancel()
    }
  }

  #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private func submitContinued() -> Bool {
      let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "")
      let identifier = "\(Self.preparePrefix).\(suffix)"
      // Continued processing handlers may be registered after launch, so each run gets its own.
      let registered = BGTaskScheduler.shared.register(
        forTaskWithIdentifier: identifier, using: nil
      ) { task in
        guard let task = task as? BGContinuedProcessingTask else {
          task.setTaskCompleted(success: false)
          return
        }
        Task { @MainActor in BackgroundNotes.shared.runContinued(task) }
      }
      guard registered else { return false }
      let request = BGContinuedProcessingTaskRequest(
        identifier: identifier, title: "Preparing for Offline", subtitle: "Starting")
      // Start now or not at all: a queued start could come long after the tap.
      request.strategy = .fail
      do {
        try BGTaskScheduler.shared.submit(request)
      } catch {
        return false
      }
      preparation?.continuesInBackground = true
      return true
    }

    @available(iOS 26.0, *)
    private func runContinued(_ task: BGContinuedProcessingTask) {
      let completion = TaskCompletion(task)
      task.progress.totalUnitCount = 1
      task.progress.completedUnitCount = 0
      let operation = Task { @MainActor in
        let result = await self.runPreparation { done, total in
          task.progress.totalUnitCount = Int64(max(total, 1))
          task.progress.completedUnitCount = Int64(min(done, total))
          task.updateTitle(
            "Preparing for Offline", subtitle: "\(done) of \(total) \(total == 1 ? "article" : "articles")")
        }
        self.finishPreparation(result)
        completion.finish(success: result.summary.stop == .noMoreWork)
      }
      prepareTask = operation
      // The reader tapped Cancel in the system UI, or iOS ended the task.
      task.expirationHandler = {
        operation.cancel()
        completion.finish(success: false)
      }
    }
  #endif

  private struct PreparationResult {
    let summary: NoteBackfill.Summary
    let tally: NoteBackfill.Tally
    let total: Int
    let wroteNotes: Bool
  }

  /// The run behind Prepare for Offline: a sync queues downloads (and refreshes the library), then
  /// notes are written as articles arrive, until every target is handled.
  private func runPreparation(report: ((Int, Int) -> Void)?) async -> PreparationResult {
    try? await state.sync()
    // After the sync, which resets the status line.
    if preparation?.continuesInBackground == false {
      state.message = "Preparing for offline. Keep PageStash open until it finishes."
    }
    let writesNotes: Bool
    if case .stop = state.localAI.unattendedGate() { writesNotes = false } else { writesNotes = true }
    let targets = NoteBackfill.offlineTargets(
      state.items, writesNotes: writesNotes,
      isPaused: { [store = state.store] in store?.isPaused($0.id) == true },
      isDownloaded: isDownloaded, hasNote: hasNote)
    let targetSet = Set(targets)
    var tally = NoteBackfill.Tally()
    func count(_ handled: Set<String>, notesActive: Bool) async {
      let transferring = await Downloads.shared.transferringItemIDs()
      tally = NoteBackfill.tally(
        targets, items: state.items, notesActive: notesActive, handledNotes: handled,
        isDownloaded: isDownloaded, isDownloading: { transferring.contains($0) }, hasNote: hasNote)
      preparation?.done = tally.handled
      preparation?.total = targets.count
      report?(tally.handled, targets.count)
    }
    var lastHandled: Set<String> = []
    let summary = await NoteBackfill.run(
      gate: { @MainActor in self.state.localAI.unattendedGate() },
      next: { @MainActor handled, allowed in
        lastHandled = handled
        await count(handled, notesActive: allowed && writesNotes)
        if allowed, writesNotes,
          let item = NoteBackfill.next(
            self.state.items.filter { targetSet.contains($0.id) }, excluding: handled,
            isDownloaded: self.isDownloaded, hasNote: self.hasNote)
        {
          return .item(item)
        }
        return tally.downloading > 0 ? .wait : .done
      },
      write: { @MainActor item in try await self.state.localAI.writeUnattended(item) })
    await count(lastHandled, notesActive: false)
    return PreparationResult(
      summary: summary, tally: tally, total: targets.count, wroteNotes: writesNotes)
  }

  private func finishPreparation(_ result: PreparationResult) {
    var parts: [String] = []
    if result.total == 0 {
      parts.append("Every unread article is already downloaded with a note.")
    } else {
      parts.append(
        "\(result.tally.downloaded) of \(result.total) \(result.total == 1 ? "article" : "articles") downloaded")
      if result.wroteNotes {
        parts.append("\(result.summary.written) \(result.summary.written == 1 ? "note" : "notes") written")
      }
    }
    switch result.summary.stop {
    case .noMoreWork: break
    case .cancelled, .expired:
      parts.append(
        preparation?.continuesInBackground == true
          ? "Stopped before finishing; downloads continue"
          : "Stopped when PageStash left the screen; downloads continue")
    default: parts.append(result.summary.stop.message)
    }
    let result =
      parts.map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }.joined(separator: ". ") + "."
    preparation?.running = false
    preparation?.result = result
    state.message = result
    prepareTask = nil
  }
}

/// Completes a background task exactly once, from the run or its expiration handler.
final class TaskCompletion: @unchecked Sendable {
  private let task: BGTask
  private let lock = NSLock()
  private var done = false
  init(_ task: BGTask) { self.task = task }
  var isFinished: Bool {
    lock.lock()
    defer { lock.unlock() }
    return done
  }
  func finish(success: Bool) {
    lock.lock()
    let first = !done
    done = true
    lock.unlock()
    if first { task.setTaskCompleted(success: success) }
  }
}
