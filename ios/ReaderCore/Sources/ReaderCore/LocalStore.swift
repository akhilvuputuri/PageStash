import CSQLite
import Foundation

public final class LocalStore: @unchecked Sendable {
  private var db: OpaquePointer?
  private let lock = NSRecursiveLock()
  public let root: URL
  private let encoder = Wire.encoder(), decoder = Wire.decoder()
  private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
  public init(root: URL) throws {
    self.root = root
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    guard sqlite3_open(root.appendingPathComponent("library.sqlite").path, &db) == SQLITE_OK else {
      throw ReaderError.database("Cannot open local library.")
    }
    sqlite3_busy_timeout(db, 5000)
    try execute("PRAGMA journal_mode=WAL")
    try execute(
      "CREATE TABLE IF NOT EXISTS items(id TEXT PRIMARY KEY,json TEXT NOT NULL,installed INTEGER NOT NULL DEFAULT 0)"
    )
    try execute(
      "CREATE TABLE IF NOT EXISTS edits(id TEXT PRIMARY KEY,revision TEXT NOT NULL,json TEXT NOT NULL)"
    )
    try execute("CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY,value TEXT NOT NULL)")
    try execute("CREATE VIRTUAL TABLE IF NOT EXISTS search USING fts5(id UNINDEXED,title,body)")
    try execute("CREATE TABLE IF NOT EXISTS lengths(id TEXT PRIMARY KEY,words INTEGER NOT NULL)")
    try execute(
      "CREATE TABLE IF NOT EXISTS verified(item TEXT,version INTEGER,asset TEXT,sha256 TEXT,size INTEGER,PRIMARY KEY(item,version,asset))"
    )
    try execute("CREATE TABLE IF NOT EXISTS contexts(item TEXT PRIMARY KEY,json TEXT NOT NULL)")
    // On-device translations of downloaded articles; they go with the download.
    try execute(
      "CREATE TABLE IF NOT EXISTS translations(item TEXT,version INTEGER,pair TEXT,json TEXT NOT NULL,PRIMARY KEY(item,version,pair))"
    )
    // Highlights and notes (8 December 2026): the reader's own words, kept through download
    // removal and new versions (highlights are re-found by text); removed with the article.
    try execute("CREATE TABLE IF NOT EXISTS highlights(id TEXT PRIMARY KEY,item TEXT NOT NULL,json TEXT NOT NULL)")
    try execute("CREATE INDEX IF NOT EXISTS highlights_item ON highlights(item)")
    try execute("CREATE TABLE IF NOT EXISTS article_notes(item TEXT PRIMARY KEY,note TEXT NOT NULL)")
    // Part notes of a long article whose reading-context note isn't finished yet (8 December
    // 2026; `PartNoteCheckpoint`), so an interrupted run resumes. Dropped when the note is saved,
    // with the download, on a new content version and with the article.
    try execute(
      "CREATE TABLE IF NOT EXISTS part_notes(item TEXT,version INTEGER,key TEXT,note TEXT NOT NULL,PRIMARY KEY(item,key))"
    )
  }
  deinit { sqlite3_close(db) }
  private func synchronized<T>(_ action: () throws -> T) rethrows -> T {
    lock.lock()
    defer { lock.unlock() }
    return try action()
  }
  private func statement(_ sql: String, _ values: [String] = []) throws -> OpaquePointer {
    var s: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK, let s else {
      throw ReaderError.database("Local library query failed.")
    }
    for (index, value) in values.enumerated() {
      sqlite3_bind_text(s, Int32(index + 1), value, -1, transient)
    }
    return s
  }
  private func execute(_ sql: String, _ values: [String] = []) throws {
    let s = try statement(sql, values)
    defer { sqlite3_finalize(s) }
    let result = sqlite3_step(s)
    guard result == SQLITE_DONE || result == SQLITE_ROW else {
      throw ReaderError.database("Local library write failed.")
    }
  }
  private func rows(_ sql: String, _ values: [String] = []) throws -> [[String]] {
    let s = try statement(sql, values)
    defer { sqlite3_finalize(s) }
    var result: [[String]] = []
    while true {
      let step = sqlite3_step(s)
      if step == SQLITE_DONE { break }
      guard step == SQLITE_ROW else { throw ReaderError.database("Local library read failed.") }
      var row: [String] = []
      for i in 0..<sqlite3_column_count(s) {
        row.append(sqlite3_column_text(s, i).map { String(cString: $0) } ?? "")
      }
      result.append(row)
    }
    return result
  }
  public var cursor: Int64 {
    (try? synchronized {
      Int64(try rows("SELECT value FROM meta WHERE key='cursor'").first?.first ?? "0") ?? 0
    }) ?? 0
  }
  public func items() throws -> [ReadingItem] {
    try synchronized {
      try rows("SELECT json FROM items").map {
        try decoder.decode(ReadingItem.self, from: Data($0[0].utf8))
      }.filter { !$0.deleted }.sorted { $0.capturedAt > $1.capturedAt }
    }
  }
  public func item(_ id: String) throws -> ReadingItem? {
    try synchronized {
      guard let json = try rows("SELECT json FROM items WHERE id=?", [id]).first?.first else {
        return nil
      }
      return try decoder.decode(ReadingItem.self, from: Data(json.utf8))
    }
  }
  private func write(_ item: ReadingItem) throws {
    let json = String(decoding: try encoder.encode(item), as: UTF8.self)
    try execute(
      "INSERT INTO items(id,json) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET json=excluded.json",
      [item.id, json])
  }
  public func apply(_ page: LibraryPage) throws {
    try synchronized {
      try execute("BEGIN IMMEDIATE")
      do {
        for var item in page.items {
          guard UUID(uuidString: item.id) != nil else { throw ReaderError.invalidAsset }
          if let edit = try rows("SELECT json FROM edits WHERE id=?", [item.id]).first?.first {
            item = try decoder.decode(ItemPatch.self, from: Data(edit.utf8)).applying(to: item)
          }
          if let context = item.syncedContext {
            try storeSyncedContext(context, for: item)
            item.syncedContext = nil
          }
          if let undo = try storedReadingUndo(), undo.itemId == item.id,
            item.deleted || !item.archived || item.progress != 1
          {
            try execute("DELETE FROM meta WHERE key='readingUndo'")
          }
          try write(item)
          try execute("DELETE FROM search WHERE id=?", [item.id])
          if !item.deleted {
            try execute(
              "INSERT INTO search(id,title,body) VALUES(?,?,?)",
              [item.id, item.title, try bodyForSearch(item.id)])
          }
        }
        try execute(
          "INSERT INTO meta(key,value) VALUES('cursor',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
          [String(page.cursor)])
        try execute("COMMIT")
      } catch {
        try? execute("ROLLBACK")
        throw error
      }
      // Delete files after committing tombstones. Late download callbacks check tombstones before writing.
      for item in page.items where item.deleted {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(item.id))
        try? execute("DELETE FROM lengths WHERE id=?", [item.id])
        try? execute("DELETE FROM contexts WHERE item=?", [item.id])
        try? execute("DELETE FROM translations WHERE item=?", [item.id])
        try? execute("DELETE FROM part_notes WHERE item=?", [item.id])
        try? deleteNotes(item.id)
        try? unpin(item.id)
        try? execute("DELETE FROM meta WHERE key=?", ["favourite:\(item.id)"])
      }
    }
  }
  public func edit(_ id: String, _ patch: ItemPatch) throws {
    try synchronized {
      guard let current = try item(id), !current.deleted else { throw ReaderError.missingItem }
      var combined = patch
      if let json = try rows("SELECT json FROM edits WHERE id=?", [id]).first?.first {
        combined = try decoder.decode(ItemPatch.self, from: Data(json.utf8))
        combined.merge(patch)
      }
      try execute("BEGIN IMMEDIATE")
      do {
        if patch.progress != nil || patch.archived != nil || patch.deleted == true
          || patch.trashed == true,
          let undo = try storedReadingUndo(), undo.itemId == id
        {
          try execute("DELETE FROM meta WHERE key='readingUndo'")
        }
        try write(patch.applying(to: current))
        try execute(
          "INSERT INTO edits(id,revision,json) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET revision=excluded.revision,json=excluded.json",
          [id, UUID().uuidString, String(decoding: try encoder.encode(combined), as: UTF8.self)])
        try execute("COMMIT")
      } catch {
        try? execute("ROLLBACK")
        throw error
      }
      if patch.archived == true || patch.deleted == true { try unpin(id) }
      if patch.deleted == true {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(id))
        try execute("DELETE FROM search WHERE id=?", [id])
        try execute("DELETE FROM lengths WHERE id=?", [id])
        try execute("DELETE FROM contexts WHERE item=?", [id])
        try execute("DELETE FROM translations WHERE item=?", [id])
        try execute("DELETE FROM part_notes WHERE item=?", [id])
        // A permanently deleted article's local star goes with it (8 December 2026).
        try execute("DELETE FROM meta WHERE key=?", ["favourite:\(id)"])
        try deleteNotes(id)
      }
    }
  }
  /// Whether a reading context is saved for the item's current content. Cheap: decodes only the
  /// content version, for checks made while views render.
  public func hasReadingContext(_ item: ReadingItem) -> Bool {
    struct Version: Decodable { let contentVersion: Int }
    return
      (try? synchronized { () -> Bool in
        guard let json = try rows("SELECT json FROM contexts WHERE item=?", [item.id]).first?.first,
          let version = try? decoder.decode(Version.self, from: Data(json.utf8))
        else { return false }
        return version.contentVersion == item.contentVersion
      }) ?? false
  }
  /// The saved reading context for an item's current content, so it opens offline.
  public func readingContext(_ item: ReadingItem) throws -> ReadingContext? {
    try synchronized {
      guard let json = try rows("SELECT json FROM contexts WHERE item=?", [item.id]).first?.first
      else { return nil }
      let context = try decoder.decode(ReadingContext.self, from: Data(json.utf8))
      return context.contentVersion == item.contentVersion ? context : nil
    }
  }
  /// Every saved note's row line and topics, by item ID, for the Library. Notes for an older
  /// content version are included; `LibraryTopics.current` drops them.
  public func noteDigests() throws -> [String: NoteDigest] {
    try synchronized {
      var digests: [String: NoteDigest] = [:]
      for row in try rows("SELECT json FROM contexts") {
        guard let json = row.first,
          let context = try? decoder.decode(ReadingContext.self, from: Data(json.utf8))
        else { continue }
        digests[context.itemId] = NoteDigest(context)
      }
      return digests
    }
  }
  /// Keeps a synced note for the item's current content, unless this device has a newer one or
  /// one written by the on-device model (see `ReadingContext.keepsStored`).
  private func storeSyncedContext(_ context: ReadingContext, for item: ReadingItem) throws {
    guard context.itemId == item.id, context.contentVersion == item.contentVersion, !item.deleted
    else { return }
    if let json = try rows("SELECT json FROM contexts WHERE item=?", [item.id]).first?.first,
      let local = try? decoder.decode(ReadingContext.self, from: Data(json.utf8)),
      ReadingContext.keepsStored(local, over: context)
    {
      return
    }
    try execute(
      "INSERT INTO contexts(item,json) VALUES(?,?) ON CONFLICT(item) DO UPDATE SET json=excluded.json",
      [item.id, String(decoding: try encoder.encode(context), as: UTF8.self)])
  }
  /// Saves a note fetched from the server, unless the stored one should stay. Returns what is
  /// stored afterwards.
  @discardableResult public func saveServerReadingContext(_ context: ReadingContext) throws
    -> ReadingContext?
  {
    try synchronized {
      guard let current = try item(context.itemId), !current.deleted else {
        throw ReaderError.missingItem
      }
      try storeSyncedContext(context, for: current)
      return try readingContext(current)
    }
  }
  /// The readable text of a downloaded article, paragraphs kept, for the on-device model.
  public func articleText(_ id: String) throws -> String? {
    guard let path = try readerURL(id), let html = try? String(contentsOf: path, encoding: .utf8)
    else { return nil }
    return ArticleText.plainText(html: html)
  }
  /// The opening of an article's indexed text, for listing finished articles to the model. Uses
  /// the search index, so it works for any article downloaded at least once on this device.
  public func openingText(_ id: String, characters: Int) throws -> String? {
    try synchronized {
      guard let body = try rows("SELECT body FROM search WHERE id=?", [id]).first?.first,
        !body.isEmpty
      else { return nil }
      let text = ArticleText.normalize(String(body.prefix(characters * 3)))
      return text.isEmpty ? nil : String(text.prefix(characters))
    }
  }
  public func saveReadingContext(_ context: ReadingContext) throws {
    try synchronized {
      guard let current = try item(context.itemId), !current.deleted else {
        throw ReaderError.missingItem
      }
      try execute(
        "INSERT INTO contexts(item,json) VALUES(?,?) ON CONFLICT(item) DO UPDATE SET json=excluded.json",
        [context.itemId, String(decoding: try encoder.encode(context), as: UTF8.self)])
      // The note is whole: its part notes have done their job.
      try execute("DELETE FROM part_notes WHERE item=?", [context.itemId])
    }
  }
  /// Part notes for this article's current content (`PartNoteCheckpoint`).
  public func partNoteCheckpoint(_ item: ReadingItem) -> PartNoteCheckpoint {
    let id = item.id
    let version = String(item.contentVersion)
    return PartNoteCheckpoint(
      load: { [weak self] key in
        guard let self else { return nil }
        return try? self.synchronized {
          try self.rows(
            "SELECT note FROM part_notes WHERE item=? AND version=? AND key=?", [id, version, key]
          ).first?.first
        }
      },
      save: { [weak self] key, note in
        guard let self else { return }
        try? self.synchronized {
          guard let current = try self.item(id), !current.deleted,
            String(current.contentVersion) == version
          else { return }
          try self.execute(
            "INSERT OR REPLACE INTO part_notes(item,version,key,note) VALUES(?,?,?,?)",
            [id, version, key, note])
        }
      })
  }
  /// Whether the server offers reading context to this account, remembered for offline use.
  public var readingContextEnabled: Bool {
    get {
      (try? synchronized {
        try rows("SELECT value FROM meta WHERE key='readingContext'").first?.first == "1"
      }) ?? false
    }
    set {
      try? synchronized {
        try execute(
          "INSERT INTO meta(key,value) VALUES('readingContext',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
          [newValue ? "1" : "0"])
      }
    }
  }
  private func storedReadingUndo() throws -> ReadingUndo? {
    guard let json = try rows("SELECT value FROM meta WHERE key='readingUndo'").first?.first else {
      return nil
    }
    return try decoder.decode(ReadingUndo.self, from: Data(json.utf8))
  }
  public func readingUndo() throws -> ReadingUndo? {
    try synchronized {
      guard let undo = try storedReadingUndo(), let current = try item(undo.itemId),
        !current.deleted, current.archived, current.progress == 1
      else { return nil }
      return undo
    }
  }
  public func dismissReadingUndo() throws {
    try synchronized { try execute("DELETE FROM meta WHERE key='readingUndo'") }
  }
  public func readingPosition(_ id: String) throws -> Double {
    try synchronized {
      if let saved = try rows("SELECT value FROM meta WHERE key=?", ["position:\(id)"]).first?
        .first,
        let value = Double(saved), value.isFinite
      {
        return min(1, max(0, value))
      }
      return try item(id)?.progress ?? 0
    }
  }
  public func recordReadingPosition(_ id: String, _ progress: Double) throws {
    try synchronized {
      guard progress.isFinite, let current = try item(id), !current.deleted else {
        throw ReaderError.missingItem
      }
      let value = min(1, max(0, progress))
      // Keep the server's established progress==1 read marker when revisiting a finished item.
      // The actual position remains device-local and survives archive, sync and app restart.
      if current.progress < 1 { try edit(id, ItemPatch(progress: value)) }
      try execute(
        "INSERT INTO meta(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
        ["position:\(id)", String(value)])
    }
  }
  /// The device-local text anchor, only while it belongs to the current reading position.
  public func readingAnchor(_ id: String) throws -> ReadingAnchor? {
    try synchronized {
      guard let saved = try rows("SELECT value FROM meta WHERE key=?", ["anchor:\(id)"]).first?
        .first, let anchor = ReadingAnchor(stored: saved)
      else { return nil }
      return anchor.matches(progress: try readingPosition(id)) ? anchor : nil
    }
  }
  public func recordReadingAnchor(_ id: String, _ anchor: ReadingAnchor) throws {
    try synchronized {
      try execute(
        "INSERT INTO meta(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
        ["anchor:\(id)", anchor.stored])
    }
  }
  @discardableResult public func finishReading(_ id: String) throws -> ReadingUndo? {
    try synchronized {
      guard let current = try item(id), !current.deleted else { throw ReaderError.missingItem }
      if current.archived && current.progress == 1 {
        return try readingUndo().flatMap { $0.itemId == id ? $0 : nil }
      }
      let undo = ReadingUndo(
        id: UUID().uuidString, itemId: id, previousProgress: current.progress,
        previousArchived: current.archived)
      var combined = ItemPatch(progress: 1, archived: true)
      if let json = try rows("SELECT json FROM edits WHERE id=?", [id]).first?.first {
        combined = try decoder.decode(ItemPatch.self, from: Data(json.utf8))
        combined.merge(ItemPatch(progress: 1, archived: true))
      }
      let position = try readingPosition(id)
      try execute("BEGIN IMMEDIATE")
      do {
        try write(ItemPatch(progress: 1, archived: true).applying(to: current))
        try execute(
          "INSERT INTO edits(id,revision,json) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET revision=excluded.revision,json=excluded.json",
          [id, UUID().uuidString, String(decoding: try encoder.encode(combined), as: UTF8.self)])
        try execute(
          "INSERT INTO meta(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
          ["position:\(id)", String(position)])
        try execute(
          "INSERT INTO meta(key,value) VALUES('readingUndo',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
          [String(decoding: try encoder.encode(undo), as: UTF8.self)])
        try unpin(id)
        try execute("COMMIT")
      } catch {
        try? execute("ROLLBACK")
        throw error
      }
      return undo
    }
  }
  @discardableResult public func undoReading(_ token: String) throws -> Bool {
    try synchronized {
      guard let undo = try readingUndo(), undo.id == token else { return false }
      // edit merges only completion/archive fields, preserving newer collection changes and position.
      try edit(
        undo.itemId, ItemPatch(progress: undo.previousProgress, archived: undo.previousArchived))
      return true
    }
  }
  public func pendingEdits() throws -> [PendingEdit] {
    try synchronized {
      try rows("SELECT id,revision,json FROM edits").map {
        PendingEdit(
          itemID: $0[0], revision: $0[1],
          patch: try decoder.decode(ItemPatch.self, from: Data($0[2].utf8)))
      }
    }
  }
  public func acknowledge(_ edit: PendingEdit) throws {
    try synchronized {
      try execute("DELETE FROM edits WHERE id=? AND revision=?", [edit.itemID, edit.revision])
    }
  }
  public func directory(_ id: String, version: Int) -> URL {
    root.appendingPathComponent(id).appendingPathComponent("v\(version)")
  }
  public func installedVersion(_ id: String) throws -> Int {
    try synchronized {
      Int(try rows("SELECT installed FROM items WHERE id=?", [id]).first?.first ?? "0") ?? 0
    }
  }
  public func readerURL(_ id: String) throws -> URL? {
    try synchronized {
      let version = try installedVersion(id)
      guard version > 0, let item = try item(id), !item.deleted else { return nil }
      let path = directory(id, version: version).appendingPathComponent("article.html")
      return FileManager.default.fileExists(atPath: path.path) ? path : nil
    }
  }
  public func hasAsset(_ item: ReadingItem, _ asset: Asset) -> Bool {
    synchronized {
      guard asset.safeFilename else { return false }
      let path = directory(item.id, version: item.contentVersion).appendingPathComponent(
        asset.filename)
      guard let size = try? path.resourceValues(forKeys: [.fileSizeKey]).fileSize,
        size == asset.size
      else { return false }
      return
        (try? rows(
          "SELECT asset FROM verified WHERE item=? AND version=? AND asset=? AND sha256=? AND size=?",
          [item.id, String(item.contentVersion), asset.id, asset.sha256, String(asset.size)]
        ).isEmpty) == false
    }
  }
  /// Verifies and installs one downloaded file. Returns true when this file completed the
  /// article's download (every file of its current version installed; 8 December 2026, for
  /// "Ready to read" notifications).
  @discardableResult
  public func accept(_ temporary: URL, itemID: String, version: Int, asset: Asset) throws -> Bool {
    try synchronized {
      guard asset.safeFilename, let item = try item(itemID), !item.deleted, !isPaused(itemID),
        item.contentVersion == version,
        item.assets.contains(where: {
          $0.id == asset.id && $0.sha256 == asset.sha256 && $0.filename == asset.filename
            && $0.size == asset.size
        })
      else { throw ReaderError.invalidAsset }
      let wasComplete = item.assets.allSatisfy { hasAsset(item, $0) }
      let values = try temporary.resourceValues(forKeys: [.fileSizeKey])
      guard values.fileSize == asset.size else { throw ReaderError.integrity }
      let bytes = try Data(contentsOf: temporary)
      guard digest(bytes) == asset.sha256 else { throw ReaderError.integrity }
      let dir = directory(itemID, version: version)
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let target = dir.appendingPathComponent(asset.filename)
      try bytes.write(to: target, options: .atomic)
      try execute(
        "INSERT OR REPLACE INTO verified(item,version,asset,sha256,size) VALUES(?,?,?,?,?)",
        [itemID, String(version), asset.id, asset.sha256, String(asset.size)])
      // Text can be read even if images are still pending. Full readiness checks every manifest entry.
      if asset.role == "content" {
        try execute("UPDATE items SET installed=? WHERE id=?", [String(version), itemID])
        try execute("DELETE FROM search WHERE id=?", [itemID])
        let body = try bodyForSearch(itemID)
        try execute("INSERT INTO search(id,title,body) VALUES(?,?,?)", [itemID, item.title, body])
        try execute(
          "INSERT OR REPLACE INTO lengths(id,words) VALUES(?,?)",
          [itemID, String(Self.wordCount(body))])
        try execute("DELETE FROM translations WHERE item=? AND version<>?", [itemID, String(version)])
        try execute("DELETE FROM part_notes WHERE item=? AND version<>?", [itemID, String(version)])
      }
      let complete = item.assets.allSatisfy { hasAsset(item, $0) }
      if complete {
        // Keep the previous version through partial replacement, then reclaim its storage.
        let parent = root.appendingPathComponent(itemID)
        for older
          in (try? FileManager.default.contentsOfDirectory(
            at: parent, includingPropertiesForKeys: nil)) ?? []
        where older.standardizedFileURL.path != dir.standardizedFileURL.path {
          try? FileManager.default.removeItem(at: older)
        }
        try execute("DELETE FROM verified WHERE item=? AND version<>?", [itemID, String(version)])
      }
      return complete && !wasComplete
    }
  }
  private func bodyForSearch(_ id: String) throws -> String {
    guard let path = try readerURL(id), let html = try? String(contentsOf: path, encoding: .utf8)
    else { return "" }
    return html.replacingOccurrences(
      of: "(?is)<head>.*?</head>", with: " ", options: .regularExpression
    )
    .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
  }
  public func offlineState(_ item: ReadingItem) -> OfflineState {
    synchronized {
      let complete = item.assets.filter { hasAsset(item, $0) }
      if !item.assets.isEmpty && complete.count == item.assets.count {
        return item.error == nil ? .ready : .textOnly
      }
      if (try? readerURL(item.id)) != nil { return .textOnly }
      return complete.isEmpty ? .notDownloaded : .downloading
    }
  }
  /// Words in a downloaded article's text, for reading-time estimates. Counts are captured when
  /// content is installed; articles installed before counts existed are filled in from the search index.
  public func wordCounts() throws -> [String: Int] {
    try synchronized {
      let missing = try rows(
        "SELECT search.id,search.body FROM search LEFT JOIN lengths ON lengths.id=search.id WHERE lengths.id IS NULL AND search.body<>''"
      )
      if !missing.isEmpty {
        // One transaction for the one-time backfill after upgrading.
        try execute("BEGIN")
        do {
          for row in missing where row.count == 2 {
            try execute(
              "INSERT OR REPLACE INTO lengths(id,words) VALUES(?,?)",
              [row[0], String(Self.wordCount(row[1]))])
          }
          try execute("COMMIT")
        } catch {
          try? execute("ROLLBACK")
          throw error
        }
      }
      var counts: [String: Int] = [:]
      for row in try rows("SELECT id,words FROM lengths WHERE words>0") where row.count == 2 {
        counts[row[0]] = Int(row[1])
      }
      return counts
    }
  }
  public static func wordCount(_ text: String) -> Int {
    var count = 0
    text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) {
      _, _, _, _ in count += 1
    }
    return count
  }
  /// The saved translation of the article's installed text into a language, if there is one.
  public func translation(_ id: String, source: String, target: String) throws
    -> ArticleTranslation.Stored?
  {
    try synchronized {
      let version = try installedVersion(id)
      guard version > 0,
        let json = try rows(
          "SELECT json FROM translations WHERE item=? AND version=? AND pair=?",
          [id, String(version), ArticleTranslation.pair(source: source, target: target)]
        ).first?.first
      else { return nil }
      return try decoder.decode(ArticleTranslation.Stored.self, from: Data(json.utf8))
    }
  }
  /// Keeps a finished translation of the installed text on this device. It is removed with the
  /// download, when a new version of the article is installed, and when the article is deleted.
  public func saveTranslation(_ translation: ArticleTranslation.Stored, for id: String) throws {
    try synchronized {
      let version = try installedVersion(id)
      guard version > 0, let item = try item(id), !item.deleted else {
        throw ReaderError.missingItem
      }
      try execute(
        "INSERT OR REPLACE INTO translations(item,version,pair,json) VALUES(?,?,?,?)",
        [
          id, String(version),
          ArticleTranslation.pair(source: translation.source, target: translation.target),
          String(decoding: try encoder.encode(translation), as: UTF8.self),
        ])
    }
  }
  /// The article's highlights, in the order they were saved (`HighlightAnchoring.ordered` puts
  /// them in reading order).
  public func highlights(_ id: String) throws -> [Highlight] {
    try synchronized {
      try rows("SELECT json FROM highlights WHERE item=?", [id]).map {
        try decoder.decode(Highlight.self, from: Data($0[0].utf8))
      }.sorted { $0.createdAt < $1.createdAt }
    }
  }
  /// Saves a highlight (new or edited) and, in the same transaction, removes the highlights it
  /// replaces (merged into it).
  public func saveHighlight(_ highlight: Highlight, replacing replaced: [String] = []) throws {
    try synchronized {
      guard let current = try item(highlight.itemId), !current.deleted else {
        throw ReaderError.missingItem
      }
      try execute("BEGIN IMMEDIATE")
      do {
        for id in replaced where id != highlight.id {
          try execute("DELETE FROM highlights WHERE id=? AND item=?", [id, highlight.itemId])
        }
        try execute(
          "INSERT INTO highlights(id,item,json) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET json=excluded.json",
          [
            highlight.id, highlight.itemId,
            String(decoding: try encoder.encode(highlight), as: UTF8.self),
          ])
        try execute("COMMIT")
      } catch {
        try? execute("ROLLBACK")
        throw error
      }
    }
  }
  public func deleteHighlight(_ id: String) throws {
    try synchronized { try execute("DELETE FROM highlights WHERE id=?", [id]) }
  }
  /// The reader's note on the whole article, or nil.
  public func articleNote(_ id: String) throws -> String? {
    try synchronized { try rows("SELECT note FROM article_notes WHERE item=?", [id]).first?.first }
  }
  /// Saves the article note; an empty or whitespace-only note removes it.
  public func saveArticleNote(_ note: String, for id: String) throws {
    try synchronized {
      guard note.contains(where: { !$0.isWhitespace }) else {
        try execute("DELETE FROM article_notes WHERE item=?", [id])
        return
      }
      guard let current = try item(id), !current.deleted else { throw ReaderError.missingItem }
      try execute(
        "INSERT INTO article_notes(item,note) VALUES(?,?) ON CONFLICT(item) DO UPDATE SET note=excluded.note",
        [id, note])
    }
  }
  private func deleteNotes(_ id: String) throws {
    try execute("DELETE FROM highlights WHERE item=?", [id])
    try execute("DELETE FROM article_notes WHERE item=?", [id])
  }
  /// Removes an article's files at the reader's request. Its automatic download pauses until the
  /// reader asks for it again, so it isn't fetched straight back.
  public func removeDownload(_ id: String) throws {
    try synchronized {
      try deleteFiles(id)
      try execute("DELETE FROM meta WHERE key=?", ["pinned:\(id)"])
      try execute(
        "INSERT INTO meta(key,value) VALUES(?, '1') ON CONFLICT(key) DO UPDATE SET value='1'",
        ["paused:\(id)"])
    }
  }
  /// Removes an article's files to free space (see `StorageEviction`). Unlike `removeDownload`,
  /// nothing is paused: if the article returns to the Library unfinished, it downloads again.
  public func evictDownload(_ id: String) throws {
    try synchronized {
      try deleteFiles(id)
      try execute("DELETE FROM meta WHERE key=?", ["pinned:\(id)"])
    }
  }
  /// Keeps a download the reader asked for by hand (Download Now) out of automatic removal, even
  /// when the article is archived or finished. Remove Download, Done Reading, archiving the
  /// article again and deleting it end the pin.
  public func pinDownload(_ id: String) throws {
    try synchronized {
      try execute(
        "INSERT INTO meta(key,value) VALUES(?, '1') ON CONFLICT(key) DO UPDATE SET value='1'",
        ["pinned:\(id)"])
    }
  }
  /// Articles whose downloads are pinned (see `pinDownload`).
  public func pinnedDownloads() -> Set<String> {
    (try? synchronized {
      Set(
        try rows("SELECT substr(key,8) FROM meta WHERE key LIKE 'pinned:%'").compactMap(\.first))
    }) ?? []
  }
  /// Favourites (8 December 2026): a star kept on this device only, never synced. Stored like
  /// pins, one `favourite:<id>` row in `meta` each, so they go with the library on sign-out.
  public func favourites() -> Set<String> {
    (try? synchronized {
      Set(
        try rows("SELECT substr(key,11) FROM meta WHERE key LIKE 'favourite:%'").compactMap(\.first))
    }) ?? []
  }
  /// Stars (or unstars) the articles in one transaction.
  public func setFavourite(_ ids: [String], _ on: Bool) throws {
    try synchronized {
      try execute("BEGIN IMMEDIATE")
      do {
        for id in ids {
          if on {
            try execute(
              "INSERT INTO meta(key,value) VALUES(?, '1') ON CONFLICT(key) DO UPDATE SET value='1'",
              ["favourite:\(id)"])
          } else {
            try execute("DELETE FROM meta WHERE key=?", ["favourite:\(id)"])
          }
        }
        try execute("COMMIT")
      } catch {
        try? execute("ROLLBACK")
        throw error
      }
    }
  }
  private func unpin(_ id: String) throws {
    try execute("DELETE FROM meta WHERE key=?", ["pinned:\(id)"])
  }
  private func deleteFiles(_ id: String) throws {
    try? FileManager.default.removeItem(at: root.appendingPathComponent(id))
    try execute("UPDATE items SET installed=0 WHERE id=?", [id])
    try execute("DELETE FROM verified WHERE item=?", [id])
    try execute("DELETE FROM search WHERE id=?", [id])
    try execute("DELETE FROM lengths WHERE id=?", [id])
    try execute("DELETE FROM translations WHERE item=?", [id])
    try execute("DELETE FROM part_notes WHERE item=?", [id])
    if let item = try item(id) {
      try execute("INSERT INTO search(id,title,body) VALUES(?,?,'')", [id, item.title])
    }
  }
  /// Bytes each article's downloaded files take on this device, keyed by item ID. Articles with
  /// no files are absent.
  public func downloadSizes() -> [String: Int64] {
    synchronized {
      var sizes: [String: Int64] = [:]
      let folders =
        (try? FileManager.default.contentsOfDirectory(
          at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
      for folder in folders where UUID(uuidString: folder.lastPathComponent) != nil {
        let enumerator = FileManager.default.enumerator(
          at: folder, includingPropertiesForKeys: [.fileSizeKey])
        var total: Int64 = 0
        while let url = enumerator?.nextObject() as? URL {
          total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        if total > 0 { sizes[folder.lastPathComponent] = total }
      }
      return sizes
    }
  }
  public func resumeDownload(_ id: String) throws {
    try synchronized { try execute("DELETE FROM meta WHERE key=?", ["paused:\(id)"]) }
  }
  public func isPaused(_ id: String) -> Bool {
    (try? synchronized {
      !(try rows("SELECT value FROM meta WHERE key=?", ["paused:\(id)"])).isEmpty
    }) ?? false
  }
  public func search(_ query: String) throws -> Set<String> {
    guard let match = Self.searchExpression(query) else { return [] }
    return try synchronized {
      Set(try rows("SELECT id FROM search WHERE search MATCH ?", [match]).map { $0[0] })
    }
  }
  /// Articles whose title or downloaded text contains any of the question's content words (by
  /// prefix, so "models" finds "model"), best first by FTS5's BM25 rank, with a title match
  /// weighted three times a body match. For "Ask Your Library" (`LibraryQuestion`). Update,
  /// 3 December 2026.
  public func rankedSearch(_ question: String, limit: Int) throws -> [String] {
    guard let match = Self.anyWordExpression(question) else { return [] }
    return try synchronized {
      try rows(
        "SELECT id FROM search WHERE search MATCH ? ORDER BY bm25(search,0.0,3.0,1.0) LIMIT \(max(1, limit))",
        [match]
      ).map { $0[0] }
    }
  }
  /// The question's content words (`ArticleText.keywords`: no stop words, endings stripped) as
  /// quoted prefixes joined with OR. Nil when none is left.
  public static func anyWordExpression(_ question: String) -> String? {
    var seen = Set<String>()
    let words = ArticleText.keywords(question).filter { seen.insert($0).inserted }
      .prefix(maxSearchWords)
      .map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"*" }
    return words.isEmpty ? nil : words.joined(separator: " OR ")
  }
  /// The FTS5 expression for a typed query: every word must match the start of a word in the
  /// title or text, so "progr" finds "programming". Each word is a quoted string, so the reader's
  /// quotes, operators and asterisks are searched for, never run as query syntax. Words without
  /// letters or digits are skipped (the index ignores them). Nil when nothing is left to search.
  /// Words beyond this are ignored, so a pasted paragraph can't build a huge query.
  public static let maxSearchWords = 32
  public static func searchExpression(_ query: String) -> String? {
    let words = query.split(whereSeparator: { $0.isWhitespace })
      .filter { $0.contains { $0.isLetter || $0.isNumber } }
      .prefix(maxSearchWords)
      .map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"*" }
    return words.isEmpty ? nil : words.joined(separator: " AND ")
  }
  /// The opening of downloaded articles' text, for the on-device Spotlight index: all of them, or
  /// only `ids`. SQLite clips it, so indexing doesn't copy whole articles; `LibraryQueries.excerpt`
  /// tidies it. Safe to call off the main thread.
  public func searchExcerpts(characters: Int, ids: Set<String>? = nil) throws -> [String: String] {
    let clip = String(max(0, characters) * 2)
    var excerpts: [String: String] = [:]
    func collect(_ rows: [[String]]) {
      for row in rows where row.count == 2 {
        if let excerpt = LibraryQueries.excerpt(row[1], characters: characters) {
          excerpts[row[0]] = excerpt
        }
      }
    }
    guard let ids else {
      collect(
        try synchronized {
          try rows("SELECT id,substr(body,1,?) FROM search WHERE body<>''", [clip])
        })
      return excerpts
    }
    // Batches keep each statement well under SQLite's parameter limit.
    let sorted = ids.sorted()
    for start in stride(from: 0, to: sorted.count, by: 500) {
      let batch = Array(sorted[start..<min(start + 500, sorted.count)])
      let marks = Array(repeating: "?", count: batch.count).joined(separator: ",")
      collect(
        try synchronized {
          try rows(
            "SELECT id,substr(body,1,?) FROM search WHERE body<>'' AND id IN (\(marks))",
            [clip] + batch)
        })
    }
    return excerpts
  }
  public var diskUsage: Int64 {
    synchronized {
      let enumerator = FileManager.default.enumerator(
        at: root, includingPropertiesForKeys: [.fileSizeKey])
      var total: Int64 = 0
      while let url = enumerator?.nextObject() as? URL {
        total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
      }
      return total
    }
  }
}
