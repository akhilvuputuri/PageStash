import Foundation

/// Unattended note writing: overnight while the iPhone charges (a background processing task) and
/// Prepare for Offline (a user-started task that continues in the background on iOS 26). Both
/// write notes one article at a time, newest first, with plain (non-streamed) model requests, and
/// save each note as it completes, so stopping at any point leaves only whole notes behind and the
/// next run picks up where this one stopped. The app supplies the model job (`LocalAI`, which runs
/// one job at a time), the library and the background-task glue; the choices are made here.
public enum NoteBackfill {
  /// Why a run stopped. Stored as the raw value in diagnostics.
  public enum StopReason: String, Equatable, Sendable, CaseIterable {
    /// Every eligible article has a note (or nothing more could be done).
    case noMoreWork = "done"
    /// iOS ended the background time (or the charger was unplugged).
    case expired
    /// The person cancelled, or the app left the foreground where a run needs it.
    case cancelled
    /// Apple Intelligence was rate limited or busy; notes continue on a later run.
    case throttled
    case lowPower
    case tooHot
    /// Apple Intelligence isn't available on this iPhone right now.
    case modelUnavailable
    /// Writing notes while charging is turned off in Settings, or this is preview mode.
    case turnedOff

    public var message: String {
      switch self {
      case .noMoreWork: return "Nothing more to write for now."
      case .expired: return "iOS ended the background time. It continues on a later charge."
      case .cancelled: return "Stopped before finishing."
      case .throttled:
        return "Apple Intelligence was limited by iOS or busy. It continues later."
      case .lowPower: return "Paused for Low Power Mode."
      case .tooHot: return "Paused while the iPhone was warm."
      case .modelUnavailable: return "Apple Intelligence wasn't available."
      case .turnedOff: return "Turned off."
      }
    }
  }

  /// Whether the next note may start now.
  public enum Gate: Equatable, Sendable {
    case go
    /// The model is doing other work (an open sheet, a question, a foreground note); try shortly.
    case wait
    /// Notes stop for this run.
    case stop(StopReason)
  }

  /// What the run does next.
  public enum Next: Sendable {
    case item(ReadingItem)
    /// Nothing to write yet, but more may come (Prepare for Offline waits for downloads).
    case wait
    case done
  }

  /// What a failed note means for the run.
  public enum Disposition: Equatable, Sendable {
    /// Not this article's fault (the job was paused for something else); try it again shortly.
    case retry
    /// The model couldn't write this article's note; skip it for this run.
    case failed
    /// Notes stop for this run; the article isn't blamed.
    case stop(StopReason)
  }

  /// The model was in use when an unattended note was about to start; the run waits and retries.
  public struct ModelBusy: Error, Equatable, Sendable {
    public init() {}
  }

  public struct Summary: Equatable, Sendable {
    public var written = 0
    public var failed = 0
    /// Articles passed over without a note or a failure (long ones left for Private Cloud Compute,
    /// or one that got a note from elsewhere meanwhile).
    public var skipped = 0
    public var stop: StopReason = .noMoreWork
    public init(written: Int = 0, failed: Int = 0, skipped: Int = 0, stop: StopReason = .noMoreWork)
    {
      self.written = written
      self.failed = failed
      self.skipped = skipped
      self.stop = stop
    }
  }

  /// The articles unattended work cares about: ready articles in the Library (not archived, in
  /// Trash or deleted) that aren't finished.
  public static func isEligible(_ item: ReadingItem) -> Bool {
    item.kind == "article" && item.status == "ready" && !item.archived && !item.isTrashed
      && !item.deleted && item.progress < 1
  }

  /// The newest eligible, downloaded article without a note, skipping those this run already
  /// handled. Existing notes are never replaced.
  public static func next(
    _ items: [ReadingItem], excluding: Set<String> = [], isDownloaded: (ReadingItem) -> Bool,
    hasNote: (ReadingItem) -> Bool
  ) -> ReadingItem? {
    items.sorted { $0.capturedAt > $1.capturedAt }.first {
      isEligible($0) && !excluding.contains($0.id) && isDownloaded($0) && !hasNote($0)
    }
  }

  /// Whether unattended runs pass over an article that quiet work left for the private cloud
  /// (3 December 2026): only while the reader still allows the private cloud and it is available
  /// (this build is entitled and the iPhone eligible). Otherwise the long article is written on the
  /// device like any other.
  public static func isLeftForPrivateCloud(
    _ key: String, left: Set<String>, allowed: Bool, cloudAvailable: Bool
  ) -> Bool {
    allowed && cloudAvailable && left.contains(key)
  }

  /// Prepare for Offline's progress in hundredths of an article: finished articles plus the
  /// current note's fraction. Never lower than what was shown, because the note's fraction drops
  /// to 0 when it finishes, a moment before the finished count goes up.
  public static func progressUnits(done: Int, total: Int, noteFraction: Double, shown: Int)
    -> (completed: Int, total: Int)
  {
    let units = max(total, 1) * 100
    let fraction = noteFraction.isFinite ? min(1, max(0, noteFraction)) : 0
    let now = min(done * 100 + Int(fraction * 100), units)
    return (min(max(now, shown), units), units)
  }

  /// How a model error affects the run. Rate limiting (which iOS applies to background work) and
  /// a busy model stop notes for now without blaming the article; an unavailable model stops them
  /// too. Errors about the article itself (too long, declined, unreadable) skip only it.
  public static func disposition(of error: Error) -> Disposition {
    if error is CancellationError || error is ModelBusy { return .retry }
    switch error as? LocalModelError {
    case .rateLimited?, .busy?: return .stop(.throttled)
    case .unavailable?: return .stop(.modelUnavailable)
    default: return .failed
    }
  }

  /// When to ask iOS for another charging run, or nil to wait until the app next goes to the
  /// background (which schedules one when there's work). Throttling, heat and Low Power Mode get a
  /// gap first.
  public static func rescheduleDelay(after stop: StopReason, workRemains: Bool) -> TimeInterval? {
    guard workRemains else { return nil }
    switch stop {
    case .expired: return 0
    case .throttled, .tooHot, .lowPower: return 30 * 60
    case .noMoreWork, .cancelled, .modelUnavailable, .turnedOff: return nil
    }
  }

  /// Runs notes until there's nothing left to write, the task is cancelled (expiry or the person),
  /// or `gate` or an error stops them. `next` gets the articles already handled this run and
  /// whether notes may still be written; when they may not, it can still return `.wait` (for
  /// downloads) before `.done`. `write` saves one note and returns false when it passed over the
  /// article; it must stop promptly when the task is cancelled.
  public static func run(
    gate: () async -> Gate,
    next: (_ handled: Set<String>, _ notesAllowed: Bool) async -> Next,
    write: (ReadingItem) async throws -> Bool,
    pause: () async throws -> Void = { try await Task.sleep(nanoseconds: 2_000_000_000) }
  ) async -> Summary {
    var summary = Summary()
    var handled: Set<String> = []
    var notesStop: StopReason?
    while true {
      if Task.isCancelled {
        summary.stop = .cancelled
        return summary
      }
      var modelBusy = false
      if notesStop == nil {
        switch await gate() {
        case .go: break
        case .wait: modelBusy = true
        case .stop(let reason): notesStop = reason
        }
      }
      switch await next(handled, notesStop == nil) {
      case .done:
        summary.stop = notesStop ?? .noMoreWork
        return summary
      case .wait:
        break
      case .item(let item):
        guard !modelBusy, notesStop == nil else { break }
        do {
          if try await write(item) { summary.written += 1 } else { summary.skipped += 1 }
          handled.insert(item.id)
          continue
        } catch {
          if Task.isCancelled {
            summary.stop = .cancelled
            return summary
          }
          switch disposition(of: error) {
          case .retry: break
          case .failed:
            summary.failed += 1
            handled.insert(item.id)
            continue
          case .stop(let reason):
            notesStop = reason
            continue
          }
        }
      }
      do { try await pause() } catch {
        summary.stop = .cancelled
        return summary
      }
    }
  }

  // MARK: Prepare for Offline

  /// The articles Prepare for Offline works on: eligible articles that still need their download
  /// (unless the reader removed it, which pauses it) or, when notes can be written, a note.
  public static func offlineTargets(
    _ items: [ReadingItem], writesNotes: Bool, isPaused: (ReadingItem) -> Bool,
    isDownloaded: (ReadingItem) -> Bool, hasNote: (ReadingItem) -> Bool
  ) -> [String] {
    items.sorted { $0.capturedAt > $1.capturedAt }.filter { item in
      guard isEligible(item) else { return false }
      if isDownloaded(item) { return writesNotes && !hasNote(item) }
      return !isPaused(item)
    }.map(\.id)
  }

  /// How far Prepare for Offline has got with its targets.
  public struct Tally: Equatable, Sendable {
    /// Targets nothing more will happen to in this run, for "N of M" progress.
    public var handled = 0
    /// Targets with their article downloaded.
    public var downloaded = 0
    /// Targets still downloading.
    public var downloading = 0
    public init(handled: Int = 0, downloaded: Int = 0, downloading: Int = 0) {
      self.handled = handled
      self.downloaded = downloaded
      self.downloading = downloading
    }
  }

  /// Counts the targets. A target that left the Library (archived, finished, deleted) or can't
  /// download (not downloading, for example for lack of space) is handled; a downloaded one is
  /// handled once it has a note, notes stopped, or the run tried it.
  public static func tally(
    _ targets: [String], items: [ReadingItem], notesActive: Bool, handledNotes: Set<String>,
    isDownloaded: (ReadingItem) -> Bool, isDownloading: (String) -> Bool,
    hasNote: (ReadingItem) -> Bool
  ) -> Tally {
    let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    var tally = Tally()
    for id in targets {
      guard let item = byID[id], isEligible(item) else {
        tally.handled += 1
        continue
      }
      if isDownloaded(item) {
        tally.downloaded += 1
        if !notesActive || handledNotes.contains(id) || hasNote(item) { tally.handled += 1 }
      } else if isDownloading(id) {
        tally.downloading += 1
      } else {
        tally.handled += 1
      }
    }
    return tally
  }
}
