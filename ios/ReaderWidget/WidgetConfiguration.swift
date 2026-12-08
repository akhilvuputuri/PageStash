import AppIntents
import ReaderCore
import WidgetKit

// Each reading widget can show all of Up Next, a Library quick filter or a collection
// (8 December 2026). The choice is made when editing the widget; its options and the articles
// for each come from the App Group snapshot the app writes (`ReadingWidget.Snapshot.filtered`
// and `collections`), so this extension still never opens the library store.

/// One of the widget's choices, named by its `WidgetFilter.key`.
struct WidgetListEntity: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Articles"
  static let defaultQuery = WidgetListQuery()
  let id: String
  var filter: WidgetFilter { WidgetFilter(key: id) ?? .all }
  init(_ filter: WidgetFilter) { id = filter.key }
  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(filter.title)") }
}

struct WidgetListQuery: EntityQuery {
  /// A collection removed since stays chosen; the widget then says nothing matches.
  func entities(for identifiers: [String]) async throws -> [WidgetListEntity] {
    identifiers.compactMap { WidgetFilter(key: $0).map(WidgetListEntity.init) }
  }
  func suggestedEntities() async throws -> [WidgetListEntity] {
    WidgetFilter.choices(collections: ContinueReading.load()?.collections ?? [])
      .map(WidgetListEntity.init)
  }
  func defaultResult() async -> WidgetListEntity? { WidgetListEntity(.all) }
}

/// The reading widgets' configuration. Widgets added before it existed have no choice stored,
/// which shows All, as they did.
struct ReadingWidgetConfiguration: WidgetConfigurationIntent {
  static let title: LocalizedStringResource = "Choose Articles"
  static let description = IntentDescription("Choose which saved articles this widget shows.")
  static let isDiscoverable = false
  @Parameter(title: "Show") var list: WidgetListEntity?
  var filter: WidgetFilter { list?.filter ?? .all }
}
