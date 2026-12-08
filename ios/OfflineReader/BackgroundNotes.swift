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
  /// Settings' Write Notes While Charging. On unless turned off. Update, 8 December 2026: and
  /// off while Settings' AI switch is off, so no charging run is requested or runs.
  nonisolated static let settingKey = "writeNotesWhileCharging"
  nonisolated static var enabled: Bool {
    (UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true) && AIFeatures.isEnabled()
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
  /// The continued processing request submitted for this preparation, until its handler starts.
  private var prepareIdentifier: String?
  private enum CancelCause { case person, leftApp }
  /// Why a foreground preparation was cancelled, for its result.
  private var cancelCause: CancelCause?
  /// Bumped by every Prepare tap, so a submission that returns late acts only on its own run.
  private var preparationRun = 0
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
  /// No note needed: one exists, or quiet work left this long article for the private cloud (so
  /// `writeUnattended` would pass over it). Shared by the runs and the "is there work" check.
  private func noteNotNeeded(_ item: ReadingItem) -> Bool {
    hasNote(item) || state.localAI.isLeftForPrivateCloud(item)
  }
  private func nextChargingItem(excluding handled: Set<String> = []) -> ReadingItem? {
    NoteBackfill.next(
      state.items, excluding: handled, isDownloaded: isDownloaded, hasNote: noteNotNeeded)
  }
  private var hasChargingWork: Bool { nextChargingItem() != nil }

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
    if state.session != nil, !state.previewMode, state.store != nil {
      state.localAI.pruneLeftForPrivateCloud(state.items)
    }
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
          guard allowed, let item = self.nextChargingItem(excluding: handled) else { return .done }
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
    cancelCause = nil
    preparationRun += 1
    #if compiler(>=6.2)
      if #available(iOS 26.0, *) {
        let run = preparationRun
        Task { @MainActor in
          if await self.submitContinued(run: run) { return }
          // iOS won't run it now (or it was cancelled meanwhile): run in the foreground instead,
          // unless Cancel and a new Prepare replaced this run while it was submitting.
          guard self.preparationRun == run, self.preparation?.running == true else { return }
          self.startForegroundPreparation()
        }
        return
      }
    #endif
    startForegroundPreparation()
  }
  private func startForegroundPreparation() {
    preparation?.continuesInBackground = false
    prepareTask = Task { @MainActor in
      let result = await self.runPreparation(report: nil)
      self.finishPreparation(result)
    }
  }
  func cancelPreparation() {
    guard preparation?.running == true else { return }
    cancelCause = .person
    if let prepareTask {
      prepareTask.cancel()
      return
    }
    // Submitted (or being submitted) but not started by iOS: withdraw the request and finish.
    if let identifier = prepareIdentifier {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }
    prepareIdentifier = nil
    preparation?.running = false
    preparation?.result = "Cancelled before it started."
    state.message = preparation?.result
  }

  private func enteredBackground() {
    // Without a continued processing task, preparing needs the app on screen.
    if let preparation, preparation.running, !preparation.continuesInBackground {
      cancelCause = .leftApp
      prepareTask?.cancel()
    }
  }

  #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private func submitContinued(run: Int) async -> Bool {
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
      // Set before submitting: the handler may start before the submission returns.
      prepareIdentifier = identifier
      preparation?.continuesInBackground = true
      do {
        #if compiler(>=6.4)
          if #available(iOS 27.0, *) {
            // iOS 27 deprecates the synchronous submit in favour of this one, which reports every
            // error condition (Apple: don't call it on the main thread).
            try await Task.detached { try await BGTaskScheduler.shared.submitTaskRequest(request) }
              .value
          } else {
            try BGTaskScheduler.shared.submit(request)
          }
        #else
          try BGTaskScheduler.shared.submit(request)
        #endif
      } catch {
        // Only this run's state: a newer preparation may have started while this one submitted.
        guard preparationRun == run else { return false }
        if prepareIdentifier == identifier { prepareIdentifier = nil }
        preparation?.continuesInBackground = false
        return false
      }
      if preparationRun != run || preparation?.running != true {
        // Cancelled (and perhaps replaced by a new preparation) while submitting.
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
      }
      return true
    }

    @available(iOS 26.0, *)
    private func runContinued(_ task: BGContinuedProcessingTask) {
      let completion = TaskCompletion(task)
      // A request withdrawn by Cancel (or from an earlier preparation) does nothing.
      guard preparation?.running == true, prepareIdentifier == task.identifier else {
        completion.finish(success: false)
        return
      }
      prepareIdentifier = nil
      task.progress.totalUnitCount = 100
      task.progress.completedUnitCount = 0
      // Progress in hundredths of an article, so the current note's model calls (parts of a long
      // article) move it too, not only finished articles.
      let count = ArticleCount()
      let ai = state.localAI
      func publish() {
        let job = ai.job
        let fraction = job?.unattended == true ? job?.progress?.fraction ?? 0 : 0
        // Never backwards (3 December 2026): see `NoteBackfill.progressUnits`.
        let units = NoteBackfill.progressUnits(
          done: count.done, total: count.total, noteFraction: fraction, shown: count.shown)
        count.shown = units.completed
        task.progress.totalUnitCount = Int64(units.total)
        task.progress.completedUnitCount = Int64(units.completed)
      }
      let ticker = Task { @MainActor in
        while !Task.isCancelled {
          publish()
          try? await Task.sleep(for: .seconds(1))
        }
      }
      let operation = Task { @MainActor in
        let result = await self.runPreparation { handled, targets in
          count.done = handled
          count.total = targets
          publish()
          task.updateTitle(
            "Preparing for Offline", subtitle: "\(handled) of \(targets) \(targets == 1 ? "article" : "articles")")
        }
        ticker.cancel()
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
      isDownloaded: isDownloaded, hasNote: noteNotNeeded)
    let targetSet = Set(targets)
    var tally = NoteBackfill.Tally()
    func count(_ handled: Set<String>, notesActive: Bool) async {
      let transferring = await Downloads.shared.transferringItemIDs()
      tally = NoteBackfill.tally(
        targets, items: state.items, notesActive: notesActive, handledNotes: handled,
        isDownloaded: isDownloaded, isDownloading: { transferring.contains($0) }, hasNote: noteNotNeeded)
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
            isDownloaded: self.isDownloaded, hasNote: self.noteNotNeeded)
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
      switch cancelCause {
      case .person?: parts.append("Cancelled; downloads already started continue")
      case .leftApp?: parts.append("Stopped when PageStash left the screen; downloads continue")
      // The continued task's expiration: the system's Cancel or iOS ending it look the same.
      case nil: parts.append("Stopped before finishing; downloads continue")
      }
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

/// Prepare for Offline's "N of M", for the continued task's progress.
@MainActor private final class ArticleCount {
  var done = 0
  var total = 0
  /// The completed units last shown, so progress never steps back.
  var shown = 0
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
