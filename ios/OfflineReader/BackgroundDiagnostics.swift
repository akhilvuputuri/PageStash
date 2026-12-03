import BackgroundTasks
import Foundation
import ReaderCore
import UIKit

/// Bounded local diagnostics. Never include URLs, credentials, item IDs or raw error messages.
final class BackgroundDiagnostics: @unchecked Sendable {
  static let shared = BackgroundDiagnostics()
  private let defaults: UserDefaults
  private let lock = NSLock()
  private let key = "backgroundDiagnostics"
  init(defaults: UserDefaults = .standard) { self.defaults = defaults }
  func launch(probeActive: Bool) {
    lock.lock()
    var report = defaults.dictionary(forKey: key) ?? [:]
    if report["backgroundOutcome"] as? String == "running" {
      report["backgroundOutcome"] = "previous_run_incomplete"
    }
    if report["notesOutcome"] as? String == "running" {
      report["notesOutcome"] = "previous_run_incomplete"
    }
    report["diagnosticProbeActive"] = probeActive
    defaults.set(report, forKey: key)
    lock.unlock()
    record("launch")
  }
  func record(_ event: String, fields: [String: Any] = [:]) {
    lock.lock()
    defer { lock.unlock() }
    var report = defaults.dictionary(forKey: key) ?? [:]
    for (name, value) in fields { report[name] = value }
    var events = report["events"] as? [[String: Any]] ?? []
    events.append(["event": event, "at": Date().timeIntervalSince1970])
    report["events"] = Array(events.suffix(40))
    defaults.set(report, forKey: key)
  }
  func begin() -> String {
    let run = UUID().uuidString
    record(
      "background_started",
      fields: [
        "run": run, "backgroundStartedAt": Date().timeIntervalSince1970,
        "backgroundOutcome": "running", "backgroundFinishedAt": 0,
      ])
    return run
  }
  func finish(_ run: String, outcome: String) {
    lock.lock()
    defer { lock.unlock() }
    var report = defaults.dictionary(forKey: key) ?? [:]
    guard report["run"] as? String == run,
      report["backgroundOutcome"] as? String == "running"
    else { return }
    report["backgroundOutcome"] = outcome
    report["backgroundFinishedAt"] = Date().timeIntervalSince1970
    defaults.set(report, forKey: key)
  }
  // MARK: Notes while charging

  /// The latest charging run, for Settings.
  struct NotesRun: Equatable {
    var startedAt: Date?
    var finishedAt: Date?
    var written = 0
    var failed = 0
    /// A `NoteBackfill.StopReason` raw value, "running" or "previous_run_incomplete".
    var outcome: String?
    var scheduled = false
  }
  func notesBegan() {
    record(
      "notes_started",
      fields: [
        "notesStartedAt": Date().timeIntervalSince1970, "notesOutcome": "running",
        "notesWritten": 0, "notesFailed": 0, "notesFinishedAt": 0,
        // iOS consumed the request by starting this run; a resubmit sets it again.
        "notesScheduled": false,
      ])
  }
  /// Called after each saved note too, so an interrupted run still shows what it wrote.
  func notesProgress(written: Int, failed: Int) {
    record("note_written", fields: ["notesWritten": written, "notesFailed": failed])
  }
  /// Records how the running charging run ended. Counts are kept from `notesProgress` when not
  /// given (the expiration handler doesn't have them). Only the first call for a run counts.
  func notesFinished(_ stop: NoteBackfill.StopReason, written: Int? = nil, failed: Int? = nil) {
    lock.lock()
    defer { lock.unlock() }
    var report = defaults.dictionary(forKey: key) ?? [:]
    guard report["notesOutcome"] as? String == "running" else { return }
    report["notesOutcome"] = stop.rawValue
    if let written { report["notesWritten"] = written }
    if let failed { report["notesFailed"] = failed }
    report["notesFinishedAt"] = Date().timeIntervalSince1970
    defaults.set(report, forKey: key)
  }
  func notesScheduled(_ scheduled: Bool) {
    record("notes_scheduled", fields: ["notesScheduled": scheduled])
  }
  var notesRun: NotesRun {
    lock.lock()
    defer { lock.unlock() }
    let report = defaults.dictionary(forKey: key) ?? [:]
    func date(_ name: String) -> Date? {
      guard let seconds = report[name] as? Double, seconds > 0 else { return nil }
      return Date(timeIntervalSince1970: seconds)
    }
    return NotesRun(
      startedAt: date("notesStartedAt"), finishedAt: date("notesFinishedAt"),
      written: report["notesWritten"] as? Int ?? 0, failed: report["notesFailed"] as? Int ?? 0,
      outcome: report["notesOutcome"] as? String,
      scheduled: report["notesScheduled"] as? Bool ?? false)
  }

  func clear() {
    lock.lock()
    defer { lock.unlock() }
    defaults.removeObject(forKey: key)
  }
  static func errorCode(_ error: Error) -> String {
    if error is CancellationError { return "cancelled" }
    if let error = error as? APIError, let status = error.status { return "http_\(status)" }
    let error = error as NSError
    if error.domain == NSURLErrorDomain { return "network_\(error.code)" }
    return "other_error"
  }
  @MainActor static func snapshot() {
    shared.record(
      "environment",
      fields: [
        "refreshPermission": UIApplication.shared.backgroundRefreshStatus.rawValue,
        "lowPowerMode": ProcessInfo.processInfo.isLowPowerModeEnabled,
        "applicationState": UIApplication.shared.applicationState.rawValue,
      ])
    BGTaskScheduler.shared.getPendingTaskRequests { requests in
      let refresh = requests.first { $0.identifier == AppDelegate.refreshID }
      shared.record(
        "pending_requests",
        fields: [
          "pendingRefresh": refresh != nil,
          "pendingEarliestAt": refresh?.earliestBeginDate?.timeIntervalSince1970 ?? 0,
          "pendingCheckedAt": Date().timeIntervalSince1970,
          "pendingNotes": requests.contains { $0.identifier == BackgroundNotes.chargingID },
        ])
    }
  }
}
