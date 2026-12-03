import AppIntents
import CoreTransferable
import ReaderCore
import UniformTypeIdentifiers

// Shortcuts actions on saved articles (3 December 2026): passing an article to other apps, getting
// its text, listing unread articles, finding articles by their properties, archiving, moving back
// to the Library and adding to a collection. They read and change the library through the same
// AppState paths the Library and reader use. None is a tool intent or an App Shortcut: they are
// building blocks for Shortcuts (and Siri can run a shortcut built from them). Filtering, sorting
// and the exported text are in ReaderCore (`ArticleFilters`).
//
// Considered and not adopted:
// - `CancellableIntent` (iOS 26.4): the only intent that waits is Save Link, on one request to the
//   server. Cancelling it can't tell whether the server already saved the link, so it would report
//   a cancel that may not have happened. Get Reading Context reads only the saved note.
// - `IndexedEntityQuery` (iOS 27): it would replace the Spotlight delegate in SystemIntegration,
//   not the incremental, write-ahead indexing that is most of that code, so it simplifies nothing.
// - `LongRunningIntent` (iOS 27): no intent does long background work.
// - Rich text or Markdown export: the reader's HTML refers to images on this device, and the
//   Markdown content type needs iOS 27. Plain text and the link cover Notes, Mail and text fields.

extension ArticleLibrary {
  /// What filters and sorting need beyond the item: the Library's source name, the word count once
  /// downloaded and the saved note's topics.
  static func facts(_ item: ReadingItem) -> ArticleFilters.Facts {
    let state = AppState.shared
    return ArticleFilters.Facts(
      source: ArticleRow.source(item), words: state.wordCounts[item.id],
      topics: state.notes[item.id]?.topics ?? [])
  }
  /// The downloaded article's text, as Listen reads it; nil when it isn't on this device. The file
  /// is read and parsed off the main actor (update, 3 December 2026).
  static func text(_ item: ReadingItem) async -> String? {
    guard let url = try? AppState.shared.store?.readerURL(item.id) else { return nil }
    return await Task.detached(priority: .userInitiated) { readText(url) }.value
  }
  nonisolated private static func readText(_ url: URL) -> String? {
    guard let html = try? String(contentsOf: url, encoding: .utf8) else { return nil }
    let text = ArticleText.plainText(html: html)
    return text.isEmpty ? nil : text
  }
  /// The article as plain text for another app: details, the saved note's summary and the text.
  /// An article no longer in the library on this iPhone exports what the entity carries.
  static func exportText(_ entity: ArticleEntity) async -> String {
    guard AppState.shared.session != nil || AppState.shared.previewMode,
      let item = LibraryQueries.openable(AppState.shared.items).first(where: { $0.id == entity.id })
    else {
      return ArticleFilters.plainText(
        title: entity.title, source: entity.source, author: entity.author, link: entity.link,
        summary: nil, body: nil)
    }
    // The item, link and summary are read on the main actor first; then the text, off it.
    let summary = AppState.shared.localReadingContext(item)?.summary
    let body = await text(item)
    return ArticleFilters.plainText(
      title: item.title, source: ArticleRow.source(item), author: item.author, link: item.webURL,
      summary: summary, body: body)
  }
  /// Archives an article or moves it back to the Library, as the Library's row action does
  /// (local store, then a sync). Throws when the change couldn't be saved.
  static func setArchived(_ item: ReadingItem, _ archived: Bool) throws {
    let state = AppState.shared
    state.edit(item, ItemPatch(archived: archived))
    guard state.items.first(where: { $0.id == item.id })?.archived == archived else {
      throw ArticleActionError.notChanged(state.message)
    }
  }
}

// MARK: Passing an article to other apps

/// Lets Shortcuts and Siri hand an article to other apps ("send this article to Notes"): as plain
/// text (title, source, link, the Reading Context summary when one is saved, and the downloaded
/// text), or as its link. The system uses an entity's representations from iOS 18; `Transferable`
/// itself is iOS 16, so this needs no availability check.
extension ArticleEntity: Transferable {
  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .utf8PlainText) { entity in
      Data(await ArticleLibrary.exportText(entity).utf8)
    }
    ProxyRepresentation(exporting: { (entity: ArticleEntity) throws -> URL in
      guard let link = entity.link else { throw ArticleActionError.noLink }
      return link
    })
    .exportingCondition { $0.link != nil }
  }
}

// MARK: Find Articles

/// Shortcuts' Find Articles action with filters ("Reading Time is at most 10", "Topics contains
/// language models") and sorting, over the articles intents can name.
extension ArticleQuery: EntityPropertyQuery {
  typealias ComparatorMappingType = ArticleFilters.Criterion
  static let properties = QueryProperties {
    Property(\ArticleEntity.$title) {
      ContainsComparator { ArticleFilters.Criterion.titleContains($0) }
    }
    Property(\ArticleEntity.$source) {
      EqualToComparator { ArticleFilters.Criterion.sourceIs($0 ?? "") }
      ContainsComparator { ArticleFilters.Criterion.sourceContains($0) }
    }
    Property(\ArticleEntity.$readingMinutes) {
      LessThanOrEqualToComparator { ArticleFilters.Criterion.minutesAtMost($0) }
      GreaterThanOrEqualToComparator { ArticleFilters.Criterion.minutesAtLeast($0) }
    }
    Property(\ArticleEntity.$collections) {
      ContainsComparator { ArticleFilters.Criterion.inCollection($0) }
    }
    Property(\ArticleEntity.$topics) {
      ContainsComparator { ArticleFilters.Criterion.hasTopic($0) }
    }
    Property(\ArticleEntity.$isArchived) {
      EqualToComparator { ArticleFilters.Criterion.archived($0) }
    }
    Property(\ArticleEntity.$isFinished) {
      EqualToComparator { ArticleFilters.Criterion.doneReading($0) }
    }
  }
  static let sortingOptions = SortingOptions {
    SortableBy(\ArticleEntity.$title)
    SortableBy(\ArticleEntity.$dateSaved)
    SortableBy(\ArticleEntity.$readingMinutes)
  }
  static var findIntentDescription: IntentDescription? {
    IntentDescription(
      "Finds saved articles on this iPhone by title, source, reading time, collection, topic, Archive or Done Reading. Reading time is known once an article is downloaded."
    )
  }
  @MainActor func entities(
    matching comparators: [ArticleFilters.Criterion], mode: ComparatorMode,
    sortedBy: [EntityQuerySort<ArticleEntity>], limit: Int?
  ) async throws -> [ArticleEntity] {
    guard AppState.shared.session != nil || AppState.shared.previewMode else {
      throw IntentError.signedOut
    }
    var found = ArticleFilters.find(
      AppState.shared.items, criteria: comparators, matchAll: mode == .and,
      facts: { ArticleLibrary.facts($0) })
    if let sort = sortedBy.first {
      let key: ArticleFilters.SortKey? =
        switch sort.by {
        case \ArticleEntity.$title: .title
        case \ArticleEntity.$dateSaved: .saved
        case \ArticleEntity.$readingMinutes: .minutes
        default: nil
        }
      if let key {
        found = ArticleFilters.sorted(
          found, by: key, ascending: sort.order == .ascending,
          facts: { ArticleLibrary.facts($0) })
      }
    }
    if let limit { found = Array(found.prefix(max(0, limit))) }
    return found.map(ArticleEntity.init)
  }
}

// MARK: Intents

struct GetArticleTextIntent: AppIntent {
  static let title: LocalizedStringResource = "Get Article Text"
  /// It returns library content: not from a locked iPhone.
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  static let description = IntentDescription(
    "Returns the text of a downloaded article, without images or formatting, for the next action: to summarise, translate or save it elsewhere."
  )
  @Parameter(title: "Article", requestValueDialog: "Which article?") var article: ArticleEntity
  static var parameterSummary: some ParameterSummary { Summary("Get the text of \(\.$article)") }
  @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
    let item = try ArticleLibrary.item(article.id)
    guard let text = await ArticleLibrary.text(item) else {
      throw ArticleActionError.notDownloaded(item.title)
    }
    return .result(value: text)
  }
}

/// The orders Get Unread Articles offers.
enum ArticleOrder: String, AppEnum {
  case newest, shortest
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Order"
  static let caseDisplayRepresentations: [ArticleOrder: DisplayRepresentation] = [
    .newest: "Newest First", .shortest: "Shortest First",
  ]
  var filterOrder: ArticleFilters.Order { self == .newest ? .newest : .shortest }
}

/// Collection names in the library, for the filter's picker.
struct ArticleCollectionOptions: DynamicOptionsProvider {
  @MainActor func results() async throws -> [String] {
    Array(Set(LibraryQueries.openable(AppState.shared.items).flatMap(\.collections)))
      .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  }
}
/// Topics of saved notes, most used first, for the filter's picker.
struct ArticleTopicOptions: DynamicOptionsProvider {
  @MainActor func results() async throws -> [String] {
    let state = AppState.shared
    return LibraryTopics.counts(state.notes, items: LibraryQueries.openable(state.items))
      .map(\.topic)
  }
}

struct GetUnreadArticlesIntent: AppIntent {
  static let title: LocalizedStringResource = "Get Unread Articles"
  /// It returns library content: not from a locked iPhone.
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  static let description = IntentDescription(
    "Returns the articles in your Library you haven't finished (not in Archive), newest or shortest first. Optionally only those in a collection, with a Reading Context topic, or that take at most a number of minutes; articles not yet downloaded have no reading time, so a time limit leaves them out."
  )
  @Parameter(title: "Order", default: .newest) var order: ArticleOrder
  @Parameter(
    title: "Collection", description: "Only articles in this collection.",
    optionsProvider: ArticleCollectionOptions())
  var collection: String?
  @Parameter(
    title: "Topic", description: "Only articles whose Reading Context note has this topic.",
    optionsProvider: ArticleTopicOptions())
  var topic: String?
  @Parameter(
    title: "Maximum Minutes", description: "Only articles that take at most this long to read.")
  var maxMinutes: Int?
  @Parameter(title: "Maximum Count", description: "At most this many articles.")
  var limit: Int?
  static var parameterSummary: some ParameterSummary {
    Summary("Get unread articles, \(\.$order)") {
      \.$collection
      \.$topic
      \.$maxMinutes
      \.$limit
    }
  }
  @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[ArticleEntity]> {
    let state = AppState.shared
    guard state.session != nil || state.previewMode else { throw IntentError.signedOut }
    let items = ArticleFilters.unread(
      state.items, collection: collection, topic: topic, maxMinutes: maxMinutes,
      order: order.filterOrder, limit: limit, facts: { ArticleLibrary.facts($0) })
    return .result(value: items.map(ArticleEntity.init))
  }
}

struct ArchiveArticleIntent: AppIntent {
  static let title: LocalizedStringResource = "Archive Article"
  /// It changes the library: not from a locked iPhone.
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  static let description = IntentDescription(
    "Moves an article to Archive without marking it read, like Archive in the Library. Move to Library puts it back."
  )
  @Parameter(title: "Article", requestValueDialog: "Which article?") var article: ArticleEntity
  static var parameterSummary: some ParameterSummary { Summary("Archive \(\.$article)") }
  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    let item = try ArticleLibrary.item(article.id)
    guard !item.archived else { return .result(dialog: "“\(item.title)” is already in Archive.") }
    try ArticleLibrary.setArchived(item, true)
    registerUndo(item)
    return .result(dialog: "“\(item.title)” is in Archive.")
  }
  /// Undo (iOS 26, where Shortcuts or Siri offers it) moves it back, as shake to undo does after
  /// archiving from a Library row.
  @MainActor private func registerUndo(_ item: ReadingItem) {
    #if compiler(>=6.2)
      if #available(iOS 26.0, *), let undoManager {
        undoManager.registerUndo(withTarget: AppState.shared) { state in
          guard let current = state.items.first(where: { $0.id == item.id && $0.archived })
          else { return }
          state.edit(current, ItemPatch(archived: false))
        }
        undoManager.setActionName("Archive")
      }
    #endif
  }
}

struct MoveToLibraryIntent: AppIntent {
  static let title: LocalizedStringResource = "Move to Library"
  /// It changes the library: not from a locked iPhone.
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  static let description = IntentDescription(
    "Moves an archived article back to the Library, like Move to Library in Archive. Its reading position stays as it was."
  )
  @Parameter(title: "Article", requestValueDialog: "Which article?") var article: ArticleEntity
  static var parameterSummary: some ParameterSummary { Summary("Move \(\.$article) to Library") }
  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    let item = try ArticleLibrary.item(article.id)
    guard item.archived else { return .result(dialog: "“\(item.title)” is already in the Library.") }
    try ArticleLibrary.setArchived(item, false)
    return .result(dialog: "“\(item.title)” is back in the Library.")
  }
}

struct AddToCollectionIntent: AppIntent {
  static let title: LocalizedStringResource = "Add Article to Collection"
  /// It changes the library: not from a locked iPhone.
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  static let description = IntentDescription(
    "Adds an article to a collection, creating the collection if it's new, like Add to Collection in the Library."
  )
  @Parameter(title: "Article", requestValueDialog: "Which article?") var article: ArticleEntity
  @Parameter(title: "Collection", requestValueDialog: "Which collection?") var name: String
  static var parameterSummary: some ParameterSummary { Summary("Add \(\.$article) to \(\.$name)") }
  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    let item = try ArticleLibrary.item(article.id)
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw $name.needsValueError("Which collection?") }
    // AppState.addToCollection stores names cut to 60 characters, as the server does.
    let stored = String(trimmed.prefix(60))
    guard !item.collections.contains(stored) else {
      return .result(dialog: "“\(item.title)” is already in \(stored).")
    }
    let state = AppState.shared
    state.addToCollection(item, name: trimmed)
    guard state.items.first(where: { $0.id == item.id })?.collections.contains(stored) == true
    else { throw ArticleActionError.notChanged(state.message) }
    return .result(dialog: "Added “\(item.title)” to \(stored).")
  }
}

// MARK: Undo, cross-device identity

extension MarkDoneReadingIntent {
  /// Undo (iOS 26, where Shortcuts or Siri offers it) is the reader's Done Reading Undo: it
  /// restores the article's position and Library place while that Undo is still the latest.
  @MainActor func registerUndo(_ item: ReadingItem) {
    #if compiler(>=6.2)
      if #available(iOS 26.0, *), let undoManager {
        undoManager.registerUndo(withTarget: AppState.shared) { state in
          guard state.readingUndo?.itemId == item.id else { return }
          state.undoFinishedReading()
        }
        undoManager.setActionName("Done Reading")
      }
    #endif
  }
}

#if compiler(>=6.2)
  @available(iOS 26.0, *)
  extension MarkDoneReadingIntent: UndoableIntent {}
  @available(iOS 26.0, *)
  extension ArchiveArticleIntent: UndoableIntent {}
#endif

#if compiler(>=6.4)
  /// An article's ID is the server's item UUID, the same on every device signed in to the account,
  /// so it is already the stable identifier (App Intents' pass-through case).
  @available(iOS 27.0, *)
  extension ArticleEntity: SyncableEntity {}
#endif

/// Intent types here, so signing out deletes their donations too.
enum ArticleActions {
  static let intentTypes: [any AppIntent.Type] = [
    GetArticleTextIntent.self, GetUnreadArticlesIntent.self, ArchiveArticleIntent.self,
    MoveToLibraryIntent.self, AddToCollectionIntent.self,
  ]
}

enum ArticleActionError: Error, CustomLocalizedStringResourceConvertible {
  case notDownloaded(String)
  case notChanged(String?)
  case noLink
  var localizedStringResource: LocalizedStringResource {
    switch self {
    case .notDownloaded(let title):
      return "“\(title)” isn't downloaded on this iPhone yet. Open it in PageStash to download it."
    case .notChanged(let reason):
      return "Couldn't change the article. \(reason ?? "Try again in the app.")"
    case .noLink: return "This article has no web link."
    }
  }
}
