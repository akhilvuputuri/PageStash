import Foundation
import ReaderCore

/// Runs Apple's models for reading context and article questions: the on-device model by default,
/// and Apple's Private Cloud Compute for long articles when the reader allowed it in Settings
/// (see `PrivateCloudPolicy`). Quiet pre-generation never uses the private cloud: a long article
/// waits for the reader to open Reading Context, so nothing leaves the iPhone unasked. The model
/// handles one request at a time, so there is one job: an explicit request (the sheet) takes over
/// from quiet pre-generation, which is bounded, runs one article at a time, pauses while a
/// Reading Context sheet is open or the app is in the background, and skips Low Power Mode and
/// preview mode. Unattended runs (`BackgroundNotes`: while charging, and Prepare for Offline) use
/// the same one job, as quiet work that continues in the background (update, 3 December 2026).
/// Work happens off the main thread; this class only coordinates, so reading never waits on it.
@MainActor final class LocalAI: ObservableObject {
  struct Job: Equatable {
    let itemID: String
    var quiet: Bool
    var progress: LocalReadingContext.Progress?
    /// Written by an unattended run (charging, Prepare for Offline), which keeps going when the app
    /// leaves the foreground.
    var unattended = false
    /// The note so far while its final call streams, so the sheet fills in as it's written.
    var partial: ReadingContext?
  }
  enum InputError: LocalizedError {
    case notDownloaded
    var errorDescription: String? { "Download this article to write its reading context." }
  }
  /// Quiet work left a long article for the private cloud, when the reader opens it.
  struct LeftForPrivateCloud: Error {}
  /// Settings' AI switch is off (8 December 2026): nothing runs, quiet or asked for.
  var enabled: Bool { AIFeatures.isEnabled() }
  /// The AI switch was turned off: drop queued work and stop the note being written now.
  func turnedOff() {
    queue.removeAll()
    task?.cancel()
  }
  let model: any LocalLanguageModel
  @Published private(set) var availability: LocalModelAvailability
  /// The note being written now, for progress in the sheet.
  @Published private(set) var job: Job?
  /// Bumped when a note is saved, so an open sheet reloads it.
  @Published private(set) var saved = 0
  /// Why quiet pre-generation failed, per item and content version, so the sheet explains rather
  /// than retrying an article the model declined.
  @Published private(set) var failures: [String: String] = [:]
  /// Whether Apple's Private Cloud Compute can be used, for Settings.
  @Published private(set) var privateCloudStatus = LocalModelAvailability.requiresNewerSystem
  weak var state: AppState?
  /// Off in preview mode: the synthetic library is for checking layout, not running the model.
  var allowsBackground = true
  /// Articles prepared quietly in one foreground visit, beyond the one being read.
  static let foregroundBudget = 3
  private var task: Task<ReadingContext, Error>?
  private var queue: [String] = []
  private var attempted: Set<String> = []
  private var foregroundStarted = 0
  private var holds = 0
  private var foreground = false
  private var powerObserver: NSObjectProtocol?
  private var thermalObserver: NSObjectProtocol?
  private var cloud: (any LocalLanguageModel)?
  private var cloudResolved = false
  /// Articles (by item and content version) that quiet or unattended work left for the private
  /// cloud, kept across launches so charging runs aren't requested for them.
  private static let leftForCloudKey = "notesLeftForPrivateCloud"
  private var leftForCloud = Set(UserDefaults.standard.stringArray(forKey: leftForCloudKey) ?? [])

  init(model: any LocalLanguageModel = LocalModels.current()) {
    self.model = model
    availability = model.availability
    powerObserver = NotificationCenter.default.addObserver(
      forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        guard let self else { return }
        if ProcessInfo.processInfo.isLowPowerModeEnabled { self.cancelQuiet() } else { self.pump() }
      }
    }
    // A device getting hot stops quiet work at once, not only before the next article.
    thermalObserver = NotificationCenter.default.addObserver(
      forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        guard let self else { return }
        if Self.tooHot { self.cancelQuiet() } else { self.pump() }
      }
    }
  }
  nonisolated static var tooHot: Bool {
    ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
  }

  var isAvailable: Bool { availability == .available }
  func refreshAvailability() {
    let now = model.availability
    if now != availability { availability = now }
  }
  static func key(_ item: ReadingItem) -> String { "\(item.id):\(item.contentVersion)" }
  func failure(for item: ReadingItem) -> String? { failures[Self.key(item)] }

  // MARK: Private Cloud Compute

  /// The reader's Settings choice. Off unless turned on.
  var allowsPrivateCloud: Bool { UserDefaults.standard.bool(forKey: PrivateCloudPolicy.settingKey) }
  /// The private cloud model when the reader allowed it and this build can use it. Created once;
  /// availability and quota are checked on every use.
  func privateCloudIfAllowed() async -> (any LocalLanguageModel)? {
    guard allowsPrivateCloud else { return nil }
    if !cloudResolved {
      cloud = await LocalModels.privateCloud()
      cloudResolved = true
    }
    return cloud
  }
  func refreshPrivateCloudStatus() async {
    let status = await LocalModels.privateCloudStatus()
    if status != privateCloudStatus { privateCloudStatus = status }
  }

  /// Whether quiet work left this article for the private cloud, which is still allowed, so an
  /// unattended run wouldn't write it. Update, 3 December 2026: and still available (entitled and
  /// eligible, as last checked in the foreground); otherwise charging runs write it on the device.
  func isLeftForPrivateCloud(_ item: ReadingItem) -> Bool {
    NoteBackfill.isLeftForPrivateCloud(
      Self.key(item), left: leftForCloud, allowed: allowsPrivateCloud,
      cloudAvailable: privateCloudStatus == .available)
  }
  /// Forgets articles left for the private cloud that are no longer in the library (or whose
  /// content changed since).
  func pruneLeftForPrivateCloud(_ items: [ReadingItem]) {
    let kept = leftForCloud.intersection(items.map(Self.key))
    guard kept != leftForCloud else { return }
    leftForCloud = kept
    UserDefaults.standard.set(Array(leftForCloud), forKey: Self.leftForCloudKey)
  }
  private func rememberLeftForPrivateCloud(_ item: ReadingItem) {
    guard leftForCloud.insert(Self.key(item)).inserted else { return }
    UserDefaults.standard.set(Array(leftForCloud), forKey: Self.leftForCloudKey)
  }

  // MARK: Explicit

  /// Writes the note now, joining a quiet run for the same article or replacing one for another.
  func generate(_ item: ReadingItem) async throws -> ReadingContext {
    guard enabled else { throw AIFeaturesOff() }
    refreshAvailability()
    guard isAvailable else { throw LocalModelError.unavailable(availability) }
    failures[Self.key(item)] = nil
    if let job, let task {
      if job.itemID == item.id {
        self.job?.quiet = false
        do {
          return try await task.value
        } catch is LeftForPrivateCloud {
          // Quiet work left this long article for the private cloud: write it now, as asked.
          finish(task)
        }
      } else {
        task.cancel()
        _ = await task.result
        finish(task)
      }
    }
    let task = start(item, quiet: false)
    defer { finish(task) }
    return try await task.value
  }
  func cancel(_ itemID: String) {
    guard job?.itemID == itemID else { return }
    task?.cancel()
  }
  /// Streams an answer grounded in the article. Quiet work stops first so the model is free.
  /// Long articles are answered by the private cloud when the reader allowed it.
  func ask(_ question: String, about item: ReadingItem)
    -> AsyncThrowingStream<ArticleQuestion.Partial, Error>
  {
    cancelQuiet()
    let store = state?.store
    let model = self.model
    let id = item.id
    let enabled = self.enabled
    return AsyncThrowingStream { continuation in
      guard enabled else {
        continuation.finish(throwing: AIFeaturesOff())
        return
      }
      let task = Task(priority: .userInitiated) {
        let cloud = await self.privateCloudIfAllowed()
        let text = await Task.detached { try? store?.articleText(id) }.value
        guard let text, !text.isEmpty else {
          continuation.finish(throwing: InputError.notDownloaded)
          return
        }
        do {
          for try await partial in ArticleQuestion.answer(
            question, articleText: text, model: model, privateCloud: cloud)
          {
            continuation.yield(partial)
          }
          continuation.finish()
        } catch { continuation.finish(throwing: error) }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  // MARK: Quiet pre-generation

  /// The reader opened an article: prepare its note first, unless a current one exists.
  func prepare(_ itemID: String) {
    guard enabled, let item = state?.items.first(where: { $0.id == itemID }), needsNote(item, orStale: true)
    else { return }
    queue.removeAll { $0 == itemID }
    queue.insert(itemID, at: 0)
    pump()
  }
  /// While the app is open, prepare a few of the newest unread downloaded articles that have no
  /// note at all, one at a time.
  func pregenerate() {
    guard let state, enabled, foreground, allowsBackground, job == nil else { return }
    let room = Self.foregroundBudget - foregroundStarted - queue.count
    guard room > 0 else { return }
    refreshAvailability()
    guard isAvailable, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
    // Items are newest first; lazily, so a large library isn't scanned every loop.
    let candidates = state.items.lazy.filter {
      $0.kind == "article" && $0.status == "ready" && !$0.archived && !$0.isTrashed
        && $0.progress < 1 && !self.queue.contains($0.id) && self.needsNote($0, orStale: false)
    }
    queue += candidates.prefix(room).map(\.id)
    pump()
  }
  func setForeground(_ active: Bool) {
    foreground = active
    if active {
      foregroundStarted = 0
      refreshAvailability()
      Task { await refreshPrivateCloudStatus() }
      pump()
    } else {
      queue.removeAll()
      if let job, job.quiet, !job.unattended { task?.cancel() }
    }
  }
  /// A Reading Context sheet is open: quiet work for other articles waits, so questions and
  /// explicit requests get the model.
  func hold(_ itemID: String) {
    holds += 1
    if let job, job.quiet, job.itemID != itemID { task?.cancel() }
  }
  func release() {
    holds = max(0, holds - 1)
    pump()
  }
  /// Removes a suggested topic from an article's note. It stays removed when the note is
  /// regenerated (`ReadingContext.keepingTopicChoices`).
  func removeTopic(_ topic: String, from item: ReadingItem) {
    guard let store = state?.store, let note = try? store.readingContext(item) else { return }
    let edited = note.removing(topic: topic)
    guard (try? store.saveReadingContext(edited)) != nil else { return }
    saved += 1
    state?.updateNote(edited)
  }
  func reset() {
    queue.removeAll()
    attempted.removeAll()
    failures.removeAll()
    leftForCloud.removeAll()
    UserDefaults.standard.removeObject(forKey: Self.leftForCloudKey)
    task?.cancel()
  }

  private func needsNote(_ item: ReadingItem, orStale: Bool) -> Bool {
    guard let state, let store = state.store, item.status == "ready", !item.isTrashed,
      !attempted.contains(Self.key(item)), (try? store.readerURL(item.id)) != nil
    else { return false }
    guard let note = try? store.readingContext(item) else { return true }
    guard orStale else { return false }
    return !note.isLocal || note.stale(finishedCount: state.finishedCount(excluding: item.id))
  }
  /// `job` and `task` are set synchronously when work starts (`start`), so a second `pump`
  /// before the first task runs can't start another model call.
  private var canRunQuietly: Bool {
    enabled && allowsBackground && foreground && holds == 0 && job == nil && task == nil && isAvailable
      && !ProcessInfo.processInfo.isLowPowerModeEnabled && !Self.tooHot
  }
  private func pump() {
    refreshAvailability()
    guard canRunQuietly else { return }
    while let id = queue.first {
      queue.removeFirst()
      guard let item = state?.items.first(where: { $0.id == id }), needsNote(item, orStale: true)
      else { continue }
      attempted.insert(Self.key(item))
      foregroundStarted += 1
      let task = start(item, quiet: true)
      Task {
        do {
          _ = try await task.value
        } catch is CancellationError {
          // Paused; it may be tried again on a later visit.
          attempted.remove(Self.key(item))
        } catch is LeftForPrivateCloud {
          rememberLeftForPrivateCloud(item)
        } catch where NoteBackfill.disposition(of: error) != .failed {
          // Rate limited, busy or unavailable: not this article's fault; try it on a later visit.
          attempted.remove(Self.key(item))
        } catch {
          failures[Self.key(item)] = error.localizedDescription
        }
        finish(task)
        // A short gap keeps the device cool and leaves room for the reader.
        try? await Task.sleep(for: .seconds(2))
        pump()
      }
      return
    }
  }
  // MARK: Unattended (charging and Prepare for Offline)

  /// Whether an unattended note may start now (`NoteBackfill.run`). It shares the one job with
  /// everything else: it waits while the model is busy and stops for Low Power Mode, heat or an
  /// unavailable model, like quiet work.
  func unattendedGate() -> NoteBackfill.Gate {
    guard allowsBackground, enabled else { return .stop(.turnedOff) }
    if ProcessInfo.processInfo.isLowPowerModeEnabled { return .stop(.lowPower) }
    if Self.tooHot { return .stop(.tooHot) }
    refreshAvailability()
    guard isAvailable else { return .stop(.modelUnavailable) }
    return holds == 0 && job == nil && task == nil ? .go : .wait
  }
  /// Writes one article's note as the one job, with plain requests (never streamed, never on the
  /// private cloud), and saves it when complete. Returns false when it passed over the article
  /// (a note exists now, or a long one is left for the private cloud). Throws
  /// `NoteBackfill.ModelBusy` if other work holds the model. Cancelling the caller cancels the job
  /// at once; a cancelled job saves nothing.
  func writeUnattended(_ item: ReadingItem) async throws -> Bool {
    guard holds == 0, job == nil, task == nil else { throw NoteBackfill.ModelBusy() }
    guard let store = state?.store, !store.hasReadingContext(item) else { return false }
    let task = start(item, quiet: true, unattended: true)
    defer {
      finish(task)
      pump()
    }
    do {
      _ = try await withTaskCancellationHandler {
        try await task.value
      } onCancel: {
        task.cancel()
      }
      return true
    } catch is LeftForPrivateCloud {
      rememberLeftForPrivateCloud(item)
      return false
    } catch {
      if NoteBackfill.disposition(of: error) == .failed {
        attempted.insert(Self.key(item))
        failures[Self.key(item)] = error.localizedDescription
      }
      throw error
    }
  }

  private func cancelQuiet() {
    if let job, job.quiet { task?.cancel() }
  }

  /// Starts a note's model work and marks the job at once, before any await, so only one runs.
  /// Explicit work may use the private cloud (per `PrivateCloudPolicy`); quiet work never does,
  /// and leaves long articles for it when the reader allowed it and it's available.
  private func start(_ item: ReadingItem, quiet: Bool, unattended: Bool = false)
    -> Task<ReadingContext, Error>
  {
    let model = self.model
    let store = state?.store
    let items = state?.items ?? []
    let id = item.id
    // Settings' Note Language, while the model still supports it; else the article's language.
    let language = AIFeatures.noteLanguage(
      saved: UserDefaults.standard.string(forKey: AIFeatures.noteLanguageKey),
      supported: LocalModels.noteLanguages())
    job = Job(itemID: id, quiet: quiet, unattended: unattended)
    // LocalAI lives as long as the app, so strong references to it are fine.
    let task = Task(priority: quiet ? .utility : .userInitiated) { () throws -> ReadingContext in
      do {
        guard let store else { throw LocalModelError.failed }
        let cloud = await self.privateCloudIfAllowed()
        let leaveLong = quiet && cloud?.availability == .available
        let inputs = try await Task.detached { try Self.inputs(item, items: items, store: store) }
          .value
        try Task.checkCancellation()
        if leaveLong {
          let ratio = await TokenEstimate.ratio(inputs.article.text, model: model)
          if PrivateCloudPolicy.isLong(inputs.article.text, onDevice: model, tokenRatio: ratio) {
            throw LeftForPrivateCloud()
          }
        }
        // An explicit request streams its final call so the sheet fills in. Quiet work makes
        // plain requests: nobody watches it (an open sheet pauses it), and later background work
        // will use the same path, since Apple advises against streaming in the background.
        let showPartial: @Sendable (ReadingContext) -> Void = { note in
          Task { @MainActor in
            if self.job?.itemID == id { self.job?.partial = note }
          }
        }
        let outcome = try await LocalReadingContext.write(
          article: inputs.article, history: inputs.history, finishedTotal: inputs.finishedTotal,
          topics: inputs.topics, language: language, onDevice: model,
          privateCloud: quiet ? nil : cloud,
          // Part notes of a long article are kept as they're written, so a run that iOS ends or
          // rate limits resumes from the next part (8 December 2026).
          checkpoint: store.partNoteCheckpoint(item),
          progress: { progress in
            Task { @MainActor in
              if self.job?.itemID == id { self.job?.progress = progress }
            }
          },
          partial: quiet ? nil : showPartial)
        try Task.checkCancellation()
        let context = outcome.context.keepingTopicChoices(of: try? store.readingContext(item))
        try store.saveReadingContext(context)
        self.saved += 1
        self.state?.updateNote(context)
        return context
      } catch {
        // FoundationModels may throw its own error when cancelled; a pause isn't a failure.
        if Task.isCancelled { throw CancellationError() }
        throw error
      }
    }
    self.task = task
    return task
  }
  private func finish(_ task: Task<ReadingContext, Error>) {
    guard self.task == task else { return }
    self.task = nil
    job = nil
  }

  nonisolated static func inputs(_ item: ReadingItem, items: [ReadingItem], store: LocalStore)
    throws -> (
      article: LocalArticle, history: [HistoryEntry], finishedTotal: Int, topics: [String]
    )
  {
    guard let text = try store.articleText(item.id), !text.isEmpty else {
      throw InputError.notDownloaded
    }
    let finished = ReadingHistory.finished(items, excluding: item.id)
    let history = LocalReadingContext.historyEntries(finished) {
      try? store.openingText($0.id, characters: 400)
    }
    let site = item.siteName ?? item.sourceUrl.flatMap { URL(string: $0)?.host }
    // The library's topics, most used first, so the new note's tags reuse them.
    let library = items.filter { !$0.isTrashed && !$0.deleted }
    let topics = LibraryTopics.counts((try? store.noteDigests()) ?? [:], items: library)
      .map(\.topic)
    return (
      LocalArticle(
        id: item.id, contentVersion: item.contentVersion, title: item.title, site: site, text: text),
      history, finished.count, topics
    )
  }
}

/// A model feature was asked for while Settings' AI switch is off (8 December 2026).
struct AIFeaturesOff: LocalizedError {
  var errorDescription: String? { AIFeatures.offMessage }
}
