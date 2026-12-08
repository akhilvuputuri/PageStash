import BackgroundTasks
import ReaderCore
import SwiftUI

@MainActor final class AppState: ObservableObject {
  static let shared = AppState()
  @Published var session: Session?
  @Published var items: [ReadingItem] = []
  /// The status line under the Library. Setting it clears `messageRetryable`.
  @Published var message: String? { didSet { messageRetryable = false } }
  /// Whether `message` reports a failed sync or download, which Retry (a full sync) can fix.
  @Published private(set) var messageRetryable = false
  @Published var refreshing = false
  @Published var readingUndo: ReadingUndo?
  /// The article open in the full-screen reader. Rows, deep links, Spotlight, the Home Screen quick
  /// action and App Shortcuts all open articles by setting this.
  @Published var readerRoute: ReaderRoute?
  /// A request to open the reader. The Library closes any open sheet first, because SwiftUI cannot
  /// present the reader over another sheet, then presents `readerRoute`.
  @Published var openRequest: ReaderRoute?
  /// An article asked for before the library loaded (for example a cold-launch deep link). It is
  /// dropped if the article doesn't become readable soon, so it can't pop open much later.
  private var pendingOpen: (id: String, until: Date)?
  /// Opens an article in the reader, from a row, link, Spotlight, quick action or App Shortcut.
  func open(_ id: String) {
    pendingOpen = (id, Date().addingTimeInterval(15))
    openPendingItem()
  }
  private func openPendingItem() {
    guard let pending = pendingOpen else { return }
    guard pending.until > Date() else {
      pendingOpen = nil
      return
    }
    guard
      items.contains(where: { $0.id == pending.id && $0.hasPreparedContent && !$0.isTrashed })
    else { return }
    pendingOpen = nil
    openRequest = ReaderRoute(id: pending.id)
  }
  /// Word counts of downloaded articles, for reading-time estimates in the Library.
  @Published var wordCounts: [String: Int] = [:]
  /// Articles starred on this device (8 December 2026; LibraryManagement.swift). Never synced.
  @Published private(set) var favourites: Set<String> = []
  func setFavourite(_ ids: [String], _ on: Bool) {
    do {
      try store?.setFavourite(ids, on)
      favourites = store?.favourites() ?? []
    } catch { message = error.localizedDescription }
  }
  @Published var sharedSaves: [SharedSave] = []
  /// Server-written AI reading context for entitled accounts (the owner). The server decides; the
  /// last answer is kept for offline use. On-device notes don't depend on it.
  @Published var readingContextEnabled = false
  /// Apple's on-device model, for reading context and article questions on any account.
  let localAI = LocalAI()
  /// Saved notes' one-line gists and topics for the items' current content, for Library rows,
  /// search and the Topics filter.
  /// Empty while Settings' AI switch is off (8 December 2026), which hides row lines and topics
  /// everywhere; the notes stay stored for when it's turned back on.
  @Published private(set) var notes: [String: NoteDigest] = [:]
  func reloadNotes() {
    guard AIFeatures.isEnabled() else {
      notes = [:]
      return
    }
    notes = LibraryTopics.current((try? store?.noteDigests()) ?? [:], items: items)
  }
  /// Refreshes one article's entry after its note is saved, without rereading every note.
  func updateNote(_ context: ReadingContext) {
    guard AIFeatures.isEnabled(),
      items.contains(where: { $0.id == context.itemId && $0.contentVersion == context.contentVersion })
    else { return }
    notes[context.itemId] = NoteDigest(context)
  }
  @Published var sharingMessage: String?
  private var shareStore: SharedSaveStore?
  @Published var lastSync: String =
    UserDefaults.standard.string(forKey: "lastSync") ?? "Not yet synced"
  private(set) var store: LocalStore?
  private let syncCoordinator = SyncCoordinator()
  private(set) var previewMode = false
  var backendURL: String {
    get {
      UserDefaults.standard.string(forKey: "backendURL")
        ?? Bundle.main.object(forInfoDictionaryKey: "ReaderBackendURL") as? String ?? ""
    }
    set {
      UserDefaults.standard.set(
        newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "backendURL")
    }
  }
  var api: API? {
    guard !previewMode else { return nil }
    guard let url = URL(string: backendURL), let session else { return nil }
    return API(base: url, token: session.token)
  }
  private init() {
    #if DEBUG
      if ProcessInfo.processInfo.arguments.contains("--preview-library") {
        previewMode = true
        localAI.state = self
        localAI.allowsBackground = false
        configurePreview()
        return
      }
    #endif
    localAI.state = self
    session = Vault.load()
    if let session { configure(session) } else { ShareServices.deactivate() }
    Downloads.shared.completion = { [weak self] in self?.reload() }
  }
  private func configure(_ session: Session) {
    do {
      var root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OfflineReader/\(session.storageId ?? session.generation)")
      let store = try LocalStore(root: root)
      var protection = URLResourceValues()
      protection.isExcludedFromBackup = true
      try root.setResourceValues(protection)
      try FileManager.default.setAttributes(
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
        ofItemAtPath: root.path)
      self.store = store
      do {
        shareStore = try ShareServices.activate(session, server: backendURL)
        sharingMessage = nil
      } catch {
        ShareServices.deactivate()
        shareStore = nil
        sharingMessage = "Browser sharing isn't configured for this build."
      }
      Downloads.shared.configure(store: store, generation: session.generation)
      reload()
    } catch { message = error.localizedDescription }
  }
  func login(base: String, email: String, password: String) async {
    guard !previewMode else { return }
    do {
      guard let url = URL(string: base) else { throw APIError(message: "Enter your backend URL.") }
      var session = try await API(base: url, token: nil).login(email: email, password: password)
      if let previous = self.session, previous.ownerId == session.ownerId,
        let oldServer = try? ShareContainer.server(backendURL),
        let newServer = try? ShareContainer.server(base),
        oldServer == newServer
      {
        session.storageId = previous.storageId ?? previous.generation
      }
      syncCoordinator.cancel()
      Downloads.shared.reset()
      backendURL = base
      try Vault.save(session)
      self.session = session
      // The download delegate reads the configured origin from UserDefaults.
      configure(session)
      scheduleRefresh()
      try await sync()
    } catch { message = error.localizedDescription }
  }
  func reload() {
    readingContextEnabled = store?.readingContextEnabled ?? false
    do {
      items = try store?.items() ?? []
      readingUndo = try store?.readingUndo()
      wordCounts = try store?.wordCounts() ?? [:]
      favourites = store?.favourites() ?? []
      reloadNotes()
      SystemIntegration.update(items: items, store: store, words: wordCounts) { item in
        (try? self.store?.readingPosition(item.id)) ?? item.progress
      }
      openPendingItem()
      if let shareStore = self.shareStore, let credentials = ShareVault.load() {
        sharedSaves = try shareStore.records(credentials.account)
      }
    } catch { message = error.localizedDescription }
    if let error = UserDefaults.standard.string(forKey: "downloadError") {
      message = error
      messageRetryable = true
    }
  }
  /// Hides the status line. A remembered download error is forgotten too, so it doesn't return on
  /// the next reload; the next failure shows again.
  func dismissMessage() {
    UserDefaults.standard.removeObject(forKey: "downloadError")
    message = nil
  }
  /// Articles behind a visible Undo banner in a Library list, by banner, so Undo never needs a
  /// download again. Lists set and clear their own entries.
  private var undoProtection: [String: String] = [:]
  func protectForUndo(_ id: String?, banner: String) { undoProtection[banner] = id }
  /// Articles whose files are never removed to make room: the one open in the reader, ones behind
  /// an Undo (Done Reading or a Library banner) and ones with changes not yet synced.
  private var protectedDownloads: Set<String> {
    var ids = Set(undoProtection.values)
    if let id = readerRoute?.id { ids.insert(id) }
    if let id = readingUndo?.itemId { ids.insert(id) }
    if let edits = try? store?.pendingEdits() { ids.formUnion(edits.map(\.itemID)) }
    return ids
  }
  /// A kept (rejected) edit from the latest sync run, shown when it finishes. Reset only when a run
  /// starts, so every caller that joined a shared run reads the same result.
  private var syncRejection: String?
  func sync(forceManifest: Bool = false) async throws {
    guard let api, let store, let generation = session?.generation else { return }
    do {
      try await syncCoordinator.run(fullManifest: forceManifest) { fullManifest in
        guard self.session?.generation == generation else { throw CancellationError() }
        self.syncRejection = nil
        self.refreshing = true
        let syncStarted = Date()
        BackgroundDiagnostics.shared.record(
          "sync_started",
          fields: [
            "syncStartedAt": syncStarted.timeIntervalSince1970, "fullManifest": fullManifest,
            "syncError": "none",
          ])
        defer {
          if self.session?.generation == generation {
            self.refreshing = false
            self.scheduleRefresh()
          }
        }
        self.reload()  // Local shares remain visible even when the network is unavailable.
        if let shareStore = self.shareStore, let credentials = ShareVault.load() {
          // A bounded batch also runs in the foreground/background refresh pipeline.
          for _ in 0..<5 {
            try Task.checkCancellation()
            guard self.session?.generation == generation else { throw CancellationError() }
            guard
              (try? shareStore.records(credentials.account).contains {
                $0.account == credentials.account && [.queued, .sending].contains($0.state)
              }) == true
            else { break }
            do { try await ShareServices.deliver(shareStore, credentials: credentials) } catch {
              break
            }
            if (try? shareStore.records(credentials.account).contains { $0.state == .queued })
              == true
            {
              break
            }
          }
        }
        for edit in try store.pendingEdits() {
          try Task.checkCancellation()
          do {
            try await api.patch(edit.itemID, edit.patch)
          } catch let error as APIError
            where SyncCoordinator.disposition(ofRejectedEdit: error.status, message: error.message)
              != .retryWholeSync
          {
            // A rejected edit must never stop the library from syncing.
            let disposition = SyncCoordinator.disposition(
              ofRejectedEdit: error.status, message: error.message)
            BackgroundDiagnostics.shared.record(
              "edit_rejected",
              fields: [
                "editRejectedStatus": error.status ?? 0,
                "editRejectedOutcome": disposition == .discard ? "discarded" : "kept",
              ])
            if disposition == .discard {
              guard self.session?.generation == generation else { throw CancellationError() }
              try store.acknowledge(edit)
            } else {
              // Shown once this sync finishes; kept edits are retried, so it reappears until fixed.
              self.syncRejection =
                "A change couldn't be saved to your other devices: \(error.message)"
            }
            continue
          }
          try Task.checkCancellation()
          guard self.session?.generation == generation else { throw CancellationError() }
          try store.acknowledge(edit)
        }
        var cursor = fullManifest ? 0 : store.cursor
        repeat {
          try Task.checkCancellation()
          let page = try await api.library(cursor: cursor)
          guard self.session?.generation == generation else { throw CancellationError() }
          try store.apply(page)
          cursor = page.cursor
          if !page.hasMore { break }
        } while true
        try Task.checkCancellation()
        guard self.session?.generation == generation else { throw CancellationError() }
        if let shareStore = self.shareStore, let credentials = ShareVault.load() {
          try shareStore.acknowledge(Set(try store.items().map(\.id)), account: credentials.account)
        }
        self.reload()
        BackgroundDiagnostics.shared.record(
          "metadata_applied",
          fields: [
            "itemCount": self.items.count,
            "readyCount": self.items.filter { $0.status == "ready" }.count,
          ])
        await Downloads.shared.enqueue(items: self.items, protected: self.protectedDownloads)
        BackgroundDiagnostics.shared.record(
          "downloads_enqueued",
          fields: [
            "syncSucceededAt": Date().timeIntervalSince1970,
            "syncSeconds": Date().timeIntervalSince(syncStarted),
          ])
        try Task.checkCancellation()
        guard self.session?.generation == generation else { throw CancellationError() }
        self.lastSync = Date().formatted(date: .abbreviated, time: .shortened)
        UserDefaults.standard.set(self.lastSync, forKey: "lastSync")
      }
      guard self.session?.generation == generation else { return }
      message = syncRejection
      UserDefaults.standard.removeObject(forKey: "downloadError")
    } catch {
      if self.session?.generation == generation {
        BackgroundDiagnostics.shared.record(
          "sync_failed",
          fields: [
            "syncError": BackgroundDiagnostics.errorCode(error),
            "syncFailedAt": Date().timeIntervalSince1970,
          ])
        reload()
        message = error.localizedDescription
        messageRetryable = true
      }
      throw error
    }
  }
  /// Asks the server which gated features this account has. Failures keep the last known answer.
  func refreshFeatures() async {
    localAI.refreshAvailability()
    guard let api, let store, let features = try? await api.features() else { return }
    store.readingContextEnabled = features.readingContext
    readingContextEnabled = features.readingContext
  }
  /// Whether to offer Reading Context for an article: on devices that support Apple's model (even
  /// while it's off or downloading, so the sheet can say so), for accounts the server entitles,
  /// or when a note is already saved.
  func showsReadingContext(_ item: ReadingItem) -> Bool {
    guard item.status == "ready", AIFeatures.isEnabled() else { return false }
    // A cheap existence check: this runs while views render.
    return localAI.availability.deviceSupportsModel || readingContextEnabled
      || store?.hasReadingContext(item) == true
  }
  func finishedCount(excluding id: String) -> Int {
    ReadingHistory.finished(items, excluding: id).count
  }
  /// Starts writing the open article's note quietly, so it's usually ready before the tap.
  func prepareReadingContext(_ itemID: String) {
    guard !previewMode, AIFeatures.isEnabled() else { return }
    localAI.prepare(itemID)
  }
  /// The context saved on this device for the item's current content. Works offline. A device
  /// note is marked stale here once the finished articles have changed.
  func localReadingContext(_ item: ReadingItem) -> ReadingContext? {
    guard AIFeatures.isEnabled(), let context = try? store?.readingContext(item) else { return nil }
    guard context.isLocal else { return context }
    return context.with(stale: context.stale(finishedCount: finishedCount(excluding: item.id)))
  }
  /// The server's saved context, which also knows whether finished articles changed since. Never
  /// generates. Nil when offline or when the server has none, so the caller keeps what it shows.
  /// An on-device note for the same content, or a newer note, stays (`ReadingContext.keepsStored`).
  func serverReadingContext(_ item: ReadingItem) async -> ReadingContext? {
    guard let api, let context = try? await api.readingContext(item.id),
      context.contentVersion == item.contentVersion
    else { return nil }
    guard let stored = try? store?.saveServerReadingContext(context) else { return nil }
    updateNote(stored)
    return localReadingContext(item)
  }
  /// Writes a note: on this device when Apple's model is available (any account, no network),
  /// otherwise by the server for entitled accounts.
  func generateReadingContext(_ item: ReadingItem, regenerate: Bool) async throws
    -> ReadingContext
  {
    guard AIFeatures.isEnabled() else { throw AIFeaturesOff() }
    localAI.refreshAvailability()
    if localAI.isAvailable { return try await localAI.generate(item) }
    guard readingContextEnabled else { throw LocalModelError.unavailable(localAI.availability) }
    guard let api else { throw APIError(message: "Sign in to generate reading context.") }
    let context = try await api.generateReadingContext(item.id, regenerate: regenerate)
    // The Library's note line changes only once the note is stored (3 December 2026).
    if (try? store?.saveReadingContext(context)) != nil { updateNote(context) }
    return context
  }
  /// Saves a link from the Save sheet. It returns once the server has accepted the link; the
  /// library then refreshes in the background, so a sync error can't make the save look failed.
  func save(_ url: String, key: String) async throws {
    try await submit(url, key: key)
  }
  /// Submits a link. With `syncAfter`, the library refreshes in the background and its errors don't
  /// make a successful save look failed.
  func submit(_ url: String, key: String, syncAfter: Bool = true) async throws {
    guard let api else { throw APIError(message: "Reconnect before submitting an article.") }
    let _: SaveResponse = try await api.save(url: url, key: key)
    if syncAfter { Task { try? await sync() } }
  }
  func edit(_ item: ReadingItem, _ patch: ItemPatch) {
    do {
      try store?.edit(item.id, patch)
      reload()
      if patch.deleted == true { Downloads.shared.cancel(itemID: item.id) }
      Task { try? await sync() }
    } catch { message = error.localizedDescription }
  }
  func addToCollection(_ item: ReadingItem, name: String) {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { return }
    // Use the current copy: a sync may have changed collections while the prompt was open.
    let current = items.first { $0.id == item.id } ?? item
    // The server accepts at most 20 collections per item; names are stored truncated to 60.
    let stored = String(name.prefix(60))
    guard current.collections.contains(stored) || current.collections.count < 20 else {
      message = "An article can be in up to 20 collections."
      return
    }
    edit(
      current,
      ItemPatch(collections: Array(Set(current.collections + [stored])).sorted()))
  }
  func download(_ item: ReadingItem) async {
    do {
      try store?.resumeDownload(item.id)
      // Asked for by hand, so automatic removal leaves it even while archived or finished.
      try store?.pinDownload(item.id)
      try await sync(forceManifest: true)
      await Downloads.shared.enqueue(
        items: items, manual: [item.id], protected: protectedDownloads.union([item.id]))
    } catch { message = error.localizedDescription }
  }
  /// Archived and finished articles (not in Trash) with files on this device, for Settings'
  /// Remove Downloads of Archived and Finished Articles. Pinned downloads are included: the
  /// reader asks for this explicitly.
  var archivedDownloads: [ReadingItem] {
    guard let store else { return [] }
    return StorageEviction.candidates(
      items.filter { !$0.isTrashed }, sizes: store.downloadSizes(), protected: protectedDownloads)
  }
  /// Frees space by removing the downloads of archived and finished articles. Unlike Remove
  /// Download, an article moved back to the Library unfinished downloads again.
  func removeArchivedDownloads() {
    guard let store else { return }
    let removing = archivedDownloads
    for item in removing {
      Downloads.shared.cancel(itemID: item.id)
      try? store.evictDownload(item.id)
    }
    reload()
    // Space is free now, so articles waiting for it can download.
    Task { await Downloads.shared.enqueue(items: items, protected: protectedDownloads) }
  }
  func finishReading(_ id: String) -> Bool {
    do {
      guard let store else { return false }
      try store.finishReading(id)
      reload()
      Task { try? await sync() }
      return true
    } catch {
      message = error.localizedDescription
      return false
    }
  }
  func undoFinishedReading() {
    do {
      guard let undo = readingUndo, let store else { return }
      if !(try store.undoReading(undo.id)) {
        message = "This item changed. Undo is no longer available."
      }
      reload()
      Task { try? await sync() }
    } catch { message = error.localizedDescription }
  }
  func dismissReadingUndo() {
    do {
      try store?.dismissReadingUndo()
      reload()
    } catch { message = error.localizedDescription }
  }
  func removeDownload(_ item: ReadingItem) {
    Downloads.shared.cancel(itemID: item.id)
    do {
      try store?.removeDownload(item.id)
      reload()
    } catch { message = error.localizedDescription }
  }
  func retryImport(_ item: ReadingItem) async {
    do {
      if let api { let _: OK = try await api.request("/v1/items/\(item.id)/retry", method: "POST") }
      try await sync()
    } catch { message = error.localizedDescription }
  }
  func retrySharedSave(_ item: SharedSave) async {
    do {
      guard let shareStore, let credentials = ShareVault.load() else {
        throw ShareError.authenticationRequired
      }
      try shareStore.retry(item.id, account: credentials.account)
      try await ShareServices.deliver(shareStore, credentials: credentials, id: item.id)
      try await sync()
      reload()
    } catch { message = error.localizedDescription }
  }
  /// Saves a link held in an article. It is kept on this device first, like a share, so it is
  /// sent later if delivery fails. Returns what happened, for the reader to show.
  func saveLink(_ url: URL) async -> LinkSaveResult {
    #if DEBUG
      if previewMode { return LinkSaveResult("Saved. PageStash is preparing it.", saved: true) }
    #endif
    guard let shareStore, let credentials = ShareVault.load() else {
      return LinkSaveResult("Sign in again in PageStash to save links.", saved: false)
    }
    do {
      let id = try shareStore.enqueue(url, id: UUID().uuidString, account: credentials.account).id
      try await ShareServices.deliver(shareStore, credentials: credentials, id: id)
      let record = try shareStore.records(credentials.account).first { $0.id == id }
      reload()
      if record?.state == .accepted { Task { try? await sync() } }
      return LinkSaveResult.describing(record)
    } catch ShareError.changedAccount {
      return LinkSaveResult("The sign-in changed while saving. Try again.", saved: false)
    } catch ShareError.authenticationRequired {
      return LinkSaveResult("Sign in again in PageStash to save links.", saved: false)
    } catch { return LinkSaveResult(error.localizedDescription, saved: false) }
  }
  func removeSharedSave(_ id: String) {
    do {
      guard let shareStore, let credentials = ShareVault.load() else { return }
      try shareStore.remove(id, account: credentials.account)
      reload()
    } catch { message = error.localizedDescription }
  }
  func logout() async {
    if previewMode {
      localAI.reset()
      let root = store?.root
      session = nil
      store = nil
      items = []
      readingUndo = nil
      readerRoute = nil
      SystemIntegration.clear()
      if let root { try? FileManager.default.removeItem(at: root) }
      return
    }
    let oldAPI = api
    clearLocal()
    if let oldAPI { let _: OK? = try? await oldAPI.request("/v1/session", method: "DELETE") }
  }
  func deleteAccount() async throws {
    guard let api else { return }
    let _: OK = try await api.request("/v1/account", method: "DELETE")
    clearLocal()
  }
  private func clearLocal() {
    ListeningPlayer.shared.stop()
    syncCoordinator.cancel()
    refreshing = false
    BGTaskScheduler.shared.cancelAllTaskRequests()
    Downloads.shared.reset()
    ShareServices.deactivate()
    shareStore = nil
    sharedSaves = []
    sharingMessage = nil
    readingContextEnabled = false
    localAI.reset()
    Vault.clear()
    let root = store?.root
    store = nil
    session = nil
    items = []
    readingUndo = nil
    readerRoute = nil
    openRequest = nil
    pendingOpen = nil
    SystemIntegration.clear()
    lastSync = "Not yet synced"
    UserDefaults.standard.removeObject(forKey: "lastSync")
    UserDefaults.standard.removeObject(forKey: "downloadError")
    BackgroundDiagnostics.shared.clear()
    if let root { try? FileManager.default.removeItem(at: root) }
  }
  func scheduleRefresh() {
    guard session != nil, !previewMode else { return }
    let request = BGAppRefreshTaskRequest(identifier: AppDelegate.refreshID)
    request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
    do {
      try BGTaskScheduler.shared.submit(request)
      BackgroundDiagnostics.shared.record(
        "schedule_accepted",
        fields: [
          "scheduleAccepted": true, "scheduledAt": Date().timeIntervalSince1970,
          "requestedEarliestAt": request.earliestBeginDate?.timeIntervalSince1970 ?? 0,
        ])
    } catch {
      BackgroundDiagnostics.shared.record(
        "schedule_failed",
        fields: [
          "scheduleAccepted": false, "scheduleErrorCode": (error as NSError).code,
        ])
    }
    BackgroundDiagnostics.snapshot()
  }
  func backgroundRefresh(_ task: BGAppRefreshTask) {
    let run = BackgroundDiagnostics.shared.begin()
    BackgroundDiagnostics.shared.record(
      "background_context",
      fields: [
        "backgroundSessionAvailable": session != nil, "backgroundCacheAvailable": store != nil,
      ])
    scheduleRefresh()
    let operation = Task { @MainActor in
      do {
        try await self.sync(forceManifest: true)
        BackgroundDiagnostics.shared.finish(run, outcome: "success")
        await ReadyNotifications.shared.flush()
        task.setTaskCompleted(success: true)
      } catch {
        BackgroundDiagnostics.shared.finish(run, outcome: BackgroundDiagnostics.errorCode(error))
        await ReadyNotifications.shared.flush()
        task.setTaskCompleted(success: false)
      }
    }
    task.expirationHandler = {
      BackgroundDiagnostics.shared.finish(run, outcome: "expired")
      operation.cancel()
      Task { @MainActor in self.syncCoordinator.cancel() }
    }
  }
  #if DEBUG
    private func configurePreview() {
      // This preview bypasses Keychain and every API call. Its store is a new synthetic directory.
      do {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
          "LibraryPreview-\(UUID().uuidString)")
        let store = try LocalStore(root: root)
        func content(_ title: String) -> (Data, Asset) {
          let body =
            "<p>Synthetic content with <a href='https://example.com/related-article'>a related article</a> to hold, and <a href='mailto:reader@example.com'>an email link</a>.</p>"
            + (1...24).map {
              "<p>Paragraph \($0). This is synthetic reading content for checking layout, text size and the finished-reading flow.</p>"
            }.joined()
          let bytes = Data(
            "<!doctype html><html><head><meta name='viewport' content='width=device-width,initial-scale=1'></head><body><h2>\(title)</h2>\(body)</body></html>"
              .utf8)
          return (
            bytes,
            Asset(
              id: UUID().uuidString, role: "content", mime: "text/html", size: bytes.count,
              sha256: digest(bytes), filename: "article.html",
              url: URL(string: "https://example.com/content")!)
          )
        }
        let previewTitle =
          ProcessInfo.processInfo.arguments.contains("--preview-long-title")
          ? "A long article title that should scroll away and leave the screen available for reading"
          : "A calmer reading library"
        let (bytes, asset) = content(previewTitle)
        let ready = ReadingItem(
          id: UUID().uuidString, title: previewTitle,
          sourceUrl: "https://example.com/reading", capturedAt: "2026-10-08T12:00:00Z",
          progress: ProcessInfo.processInfo.arguments.contains("--preview-long-title") ? 0 : 0.35,
          assets: [asset])
        let (partialBytes, partialAsset) = content("An article with images still pending")
        let imageID = UUID().uuidString
        let image = Asset(
          id: imageID, role: "image", mime: "image/webp", size: 10,
          sha256: "uninstalled-preview-image", filename: "\(imageID).webp",
          url: URL(string: "https://example.com/image")!)
        let partial = ReadingItem(
          id: UUID().uuidString, title: "An article with images still pending",
          sourceUrl: "https://example.com/images", capturedAt: "2026-10-08T11:00:00Z",
          assets: [partialAsset, image])
        let waiting = ReadingItem(
          id: UUID().uuidString, title: "A saved reading brief", kind: "brief", status: "queued",
          capturedAt: "2026-10-08T10:00:00Z", assets: [])
        let archived = ReadingItem(
          id: UUID().uuidString, title: "An earlier finished article",
          sourceUrl: "https://example.com/earlier", capturedAt: "2026-10-07T12:00:00Z", progress: 1,
          archived: true, assets: [])
        let failed = ReadingItem(
          id: UUID().uuidString, title: "An article that couldn't be prepared",
          status: "bookmark",
          error: "The source returned an access-check page instead of readable article text.",
          sourceUrl: "https://example.com/unavailable", contentVersion: 0, assets: [])
        try store.apply(LibraryPage(items: [ready, partial, waiting, archived, failed], cursor: 1))
        for (item, data, asset) in [(ready, bytes, asset), (partial, partialBytes, partialAsset)] {
          let temporary = root.appendingPathComponent("preview.html")
          try data.write(to: temporary)
          try store.accept(temporary, itemID: item.id, version: item.contentVersion, asset: asset)
          try FileManager.default.removeItem(at: temporary)
        }
        // A synthetic reading context so the sheet can be checked without a model or provider.
        // `--preview-on-device-context` shows it as an on-device note, with key points.
        let onDeviceNote = ProcessInfo.processInfo.arguments.contains("--preview-on-device-context")
        store.readingContextEnabled = true
        try store.saveReadingContext(
          ReadingContext(
            itemId: ready.id, contentVersion: ready.contentVersion,
            generatedAt: "2026-10-08T12:30:00Z",
            model: onDeviceNote ? ReadingContext.onDeviceModel : "preview/synthetic",
            historyCount: onDeviceNote ? 1 : 12,
            stale: ProcessInfo.processInfo.arguments.contains("--preview-stale-context"),
            summary:
              "Synthetic summary: this article argues for a calmer library and extends what you read earlier about reading without notifications.",
            buildsOn: [
              .init(
                itemId: archived.id, title: archived.title,
                note: "Takes its argument about fewer status indicators further.")
            ],
            covered: [
              .init(
                itemId: archived.id, title: "A synthetic earlier article",
                note: "Already explained why offline copies need verification.")
            ],
            newIdeas: ["Done Reading as the only completion signal", "Undo instead of confirmation"],
            keyPoints: onDeviceNote
              ? ["Fewer status indicators make a library calmer", "Undo replaces confirmation dialogs"]
              : nil,
            historyTotal: onDeviceNote ? 1 : nil, excerpted: onDeviceNote ? true : nil,
            gist: onDeviceNote ? "A short case for reading without badges and alerts." : nil,
            topics: onDeviceNote ? ["calm technology", "reading habits", "notifications"] : nil
          ))
        self.store = store
        self.session = Session(token: "synthetic-preview-session", ownerId: UUID().uuidString)
        reload()
      } catch { message = "Preview could not be prepared." }
    }
  #endif
}
@MainActor final class AppDelegate: NSObject, UIApplicationDelegate {
  static let refreshID = "com.akhilvuputuri.offlinereader.refresh"
  func application(
    _ application: UIApplication, configurationForConnecting session: UISceneSession,
    options: UIScene.ConnectionOptions
  ) -> UISceneConfiguration {
    // A quick action that launched the app arrives here; one used while running reaches SceneDelegate.
    if let shortcut = options.shortcutItem { SystemIntegration.handle(shortcut) }
    let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
    configuration.delegateClass = SceneDelegate.self
    return configuration
  }
  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    BackgroundDiagnostics.shared.launch(
      probeActive: ProcessInfo.processInfo.arguments.contains("--reader-background-probe"))
    let registered = BGTaskScheduler.shared.register(
      forTaskWithIdentifier: Self.refreshID, using: nil
    ) { task in
      guard let task = task as? BGAppRefreshTask else { return }
      Task { @MainActor in AppState.shared.backgroundRefresh(task) }
    }
    BackgroundDiagnostics.shared.record("registered", fields: ["registrationAccepted": registered])
    BackgroundNotes.registerCharging()
    ReadyNotifications.register()
    BackgroundDiagnostics.snapshot()
    _ = AppState.shared
    return true
  }
  func application(
    _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
    completionHandler: @escaping () -> Void
  ) {
    _ = AppState.shared
    Downloads.shared.handleEvents(completion: completionHandler)
  }
}
struct ReaderRoute: Identifiable, Equatable {
  let id: String
}
@main struct OfflineReaderApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
  @StateObject private var state = AppState.shared
  @Environment(\.scenePhase) private var phase
  var body: some Scene {
    WindowGroup {
      RootView().environmentObject(state).task(
        id: ForegroundRefreshKey(
          phase: phase, generation: state.session?.generation,
          importsPending: state.items.contains { ["queued", "processing"].contains($0.status) }
            || !state.sharedSaves.isEmpty)
      ) {
        guard phase == .active else { return }
        state.localAI.setForeground(true)
        // Once per foreground visit; the library loop below runs much more often.
        if state.session != nil { await state.refreshFeatures() }
        while !Task.isCancelled {
          if state.session != nil { try? await state.sync() }
          // Quietly prepares a few unread articles' notes on the device (bounded, one at a time).
          if state.session != nil, !state.previewMode { state.localAI.pregenerate() }
          let pending =
            state.items.contains { ["queued", "processing"].contains($0.status) }
            || state.sharedSaves.contains { [.queued, .sending].contains($0.state) }
          do { try await Task.sleep(for: .seconds(pending ? 3 : 60)) } catch { return }
        }
      }.onChange(of: phase) { _, value in
        if value != .active { state.localAI.setForeground(false) }
        if value == .background {
          state.scheduleRefresh()
          BackgroundNotes.shared.schedule()
          Task { await ReadyNotifications.shared.flush() }
          // The reader may be open: its article and position reach the widgets now.
          SystemIntegration.refreshWidgets()
        }
      }
    }
  }
}

private struct ForegroundRefreshKey: Equatable {
  let phase: ScenePhase
  let generation: String?
  let importsPending: Bool
}
