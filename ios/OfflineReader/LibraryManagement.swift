import ReaderCore
import SwiftUI

// Library management on this device (8 December 2026): favourites, sort orders, quick filter chips
// and multi-select with bulk actions. The decisions live in ReaderCore (`LibraryArrangement`,
// `ArticleFilters`, `LocalStore.favourites`); these are the views `LibraryList` uses. Favourites
// and the sort order stay on this iPhone; bulk Archive, Delete and Add to Collection are the same
// synced edits a single row makes. Renaming and deleting collections are synced server changes
// and are not here.

enum LibraryManagement {
  /// `UserDefaults` key for the Library and Archive sort order.
  static let sortKey = "librarySort"
  /// What sorting and the quick filters need beyond the item.
  @MainActor static func facts(_ state: AppState) -> (ReadingItem) -> ArticleFilters.Facts {
    let words = state.wordCounts
    let favourites = state.favourites
    return { ArticleFilters.Facts(words: words[$0.id], favourite: favourites.contains($0.id)) }
  }
}

// MARK: Bulk edits

extension AppState {
  /// The same edit for several articles, then one reload and one sync, rather than one each.
  /// Returns the articles it changed: one that fails (removed by a sync meanwhile, say) doesn't
  /// stop the rest, and the status line reports the first error.
  @discardableResult func edit(_ targets: [ReadingItem], _ patch: ItemPatch) -> [String] {
    guard let store, !targets.isEmpty else { return [] }
    var changed: [String] = []
    var failure: Error?
    for item in targets {
      do {
        try store.edit(item.id, patch)
        changed.append(item.id)
      } catch {
        failure = failure ?? error
      }
    }
    reload()
    Task { try? await sync() }
    if let failure { message = failure.localizedDescription }
    return changed
  }
  /// Adds every article to a collection, as Add to Collection does for one. Articles already in
  /// 20 collections are left out, and the status line says how many.
  func addToCollection(_ targets: [ReadingItem], name: String) {
    guard let store else { return }
    var full = 0
    var failure: Error?
    for item in targets {
      // The current copy: a sync may have changed collections while the prompt was open.
      let current = items.first { $0.id == item.id } ?? item
      guard let collections = LibraryArrangement.adding(collection: name, to: current.collections)
      else {
        full += 1
        continue
      }
      guard collections != current.collections else { continue }
      do {
        try store.edit(current.id, ItemPatch(collections: collections))
      } catch {
        failure = failure ?? error
      }
    }
    reload()
    Task { try? await sync() }
    if let failure {
      message = failure.localizedDescription
    } else if full > 0 {
      message =
        "\(full) \(full == 1 ? "article is" : "articles are") already in 20 collections, the most an article can be in."
    }
  }
}

// MARK: Favourites

/// Favourite or Remove Favourite for one article, for row swipes, context menus and the reader.
struct FavouriteButton: View {
  @EnvironmentObject var state: AppState
  let itemID: String
  var body: some View {
    let favourite = state.favourites.contains(itemID)
    Button {
      state.setFavourite([itemID], !favourite)
    } label: {
      Label(favourite ? "Remove Favourite" : "Favourite", systemImage: favourite ? "star.slash" : "star")
    }
  }
}

/// The quiet star a favourite's row shows next to its disclosure chevron.
struct FavouriteBadge: View {
  @EnvironmentObject var state: AppState
  @Environment(\.themeTokens) private var tokens
  let itemID: String
  var body: some View {
    if state.favourites.contains(itemID) {
      Image(systemName: "star.fill")
        .font(.footnote)
        .foregroundStyle(tokens.secondaryInk.color)
        .accessibilityLabel("Favourite")
    }
  }
}

// MARK: Quick filters

/// The Library's quick filter chips, as the list's first row. Each chip is a toggle; chosen chips
/// narrow together.
struct LibraryQuickFilterBar: View {
  @Binding var filters: Set<LibraryArrangement.QuickFilter>
  @Environment(\.themeTokens) private var tokens
  private func binding(_ filter: LibraryArrangement.QuickFilter) -> Binding<Bool> {
    Binding(
      get: { filters.contains(filter) },
      set: { on in
        if on { filters.insert(filter) } else { filters.remove(filter) }
      })
  }
  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(LibraryArrangement.QuickFilter.allCases) { filter in
          QuickFilterChip(filter: filter, isOn: binding(filter))
        }
      }
      .padding(.horizontal, 20)
    }
    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
    .listRowSeparator(.hidden)
    .listRowBackground(tokens.nativePage)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Quick filters")
  }
}

struct QuickFilterChip: View {
  let filter: LibraryArrangement.QuickFilter
  @Binding var isOn: Bool
  var body: some View {
    Toggle(isOn: $isOn) {
      // With the bordered style's padding, a 44-point target.
      Text(filter.title).font(.subheadline).frame(minHeight: 31)
    }
    .toggleStyle(.button)
    .buttonStyle(.bordered)
    .buttonBorderShape(.capsule)
    // Primary when off keeps the label readable on the grey fill; the accent marks a chosen chip.
    .tint(isOn ? .accentColor : .primary)
  }
}

/// What an empty list says: no matches for a search or for the chosen filters (with a way out),
/// or the list's own empty state.
struct LibraryEmptyState: View {
  @Environment(\.themeTokens) private var tokens
  let archived: Bool
  let searching: Bool
  let searchingAll: Bool
  @Binding var filters: Set<LibraryArrangement.QuickFilter>
  var body: some View {
    Group {
      if searching {
        ContentUnavailableView(
          "No matches", systemImage: archived ? "archivebox" : "book",
          description: Text(
            searchingAll
              ? "Try a title or the start of words from a downloaded article."
              : "Try the start of a word, or search All."))
      } else if !filters.isEmpty {
        ContentUnavailableView {
          Label("No matching articles", systemImage: "line.3.horizontal.decrease.circle")
        } description: {
          Text(
            "Nothing here is \(LibraryArrangement.QuickFilter.allCases.filter(filters.contains).map(\.title).joined(separator: " and "))."
          )
        } actions: {
          Button("Clear Filters") { filters = [] }
        }
      } else {
        ContentUnavailableView(
          archived ? "No archived reads" : "Your next good read",
          systemImage: archived ? "archivebox" : "book",
          description: Text(
            archived
              ? "Finished articles remain available here."
              : "Save a link here or send one through your assistant."))
      }
    }
    .listRowSeparator(.hidden).listRowBackground(tokens.nativePage)
  }
}

// MARK: Sort and filter menu

/// The Library's sort and filter menu: Select, the sort order, collections and the topics
/// suggested in Reading Context notes. Moved here from Views.swift and given Select and the sort
/// order on 8 December 2026.
struct LibraryFilterMenu: View {
  let collections: [String]
  let topics: [TopicCount]
  @Binding var collection: String
  @Binding var topic: String?
  @Binding var sort: LibraryArrangement.Sort
  let select: () -> Void

  private var filtering: Bool { collection != "All" || topic != nil }
  private var description: String {
    var parts: [String] = []
    if collection != "All" { parts.append(collection) }
    if let topic { parts.append("Topic \(topic)") }
    return (parts.isEmpty ? "All articles" : parts.joined(separator: ", ")) + ", \(sort.title)"
  }
  var body: some View {
    let icon: String =
      filtering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease"
    return Menu {
      Button(action: select) { Label("Select Articles", systemImage: "checkmark.circle") }
      sortPicker
      collectionPicker
      topicPicker
    } label: {
      Image(systemName: icon)
    }
    .accessibilityLabel("Sort and Filter")
    .accessibilityValue(description)
  }
  private var sortPicker: some View {
    Picker(selection: $sort) {
      ForEach(LibraryArrangement.Sort.allCases) { (order: LibraryArrangement.Sort) in
        Text(order.title).tag(order)
      }
    } label: {
      Label("Sort By", systemImage: "arrow.up.arrow.down")
    }
    .pickerStyle(.menu)
  }
  @ViewBuilder private var collectionPicker: some View {
    if !collections.isEmpty {
      Picker("Collection", selection: $collection) {
        Text("All Collections").tag("All")
        ForEach(collections, id: \.self) { (name: String) in Text(name).tag(name) }
      }
    }
  }
  @ViewBuilder private var topicPicker: some View {
    if !topics.isEmpty {
      Picker(selection: $topic) {
        Text("All Topics").tag(String?.none)
        ForEach(topics) { (entry: TopicCount) in
          Text("\(entry.topic) (\(entry.count))").tag(String?.some(entry.topic))
        }
      } label: {
        Label("Topics", systemImage: "tag")
      }
      .pickerStyle(.menu)
    }
  }
}

// MARK: Multi-select

/// Whether a Library list is selecting articles, so the Library's own toolbar items step aside.
struct LibrarySelectingKey: PreferenceKey {
  static let defaultValue = false
  static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// What a bulk action changed, for its Undo banner and shake to undo.
struct BulkUndo: Equatable {
  enum Kind: Equatable {
    case archive(Bool)
    case trash
  }
  let ids: Set<String>
  let kind: Kind
  var text: String {
    let count = "\(ids.count) \(ids.count == 1 ? "article" : "articles")"
    switch kind {
    case .archive(true): return "Moved \(count) to Archive"
    case .archive(false): return "Moved \(count) to Library"
    case .trash: return "Moved \(count) to Trash"
    }
  }
  var undoLabel: String {
    switch kind {
    case .archive(true): return "Undo Archive"
    case .archive(false): return "Undo Move to Library"
    case .trash: return "Undo Move to Trash"
    }
  }
}

extension View {
  /// Selection mode for a Library list: Select All and Done at the top, the bulk actions in the
  /// bottom toolbar, and an Undo banner after Archive or Delete.
  func librarySelection(
    visible: [ReadingItem], archived: Bool, selection: Binding<Set<String>>,
    editMode: Binding<EditMode>
  ) -> some View {
    modifier(
      LibrarySelection(
        visible: visible, archived: archived, selection: selection, editMode: editMode))
  }
}

struct LibrarySelection: ViewModifier {
  @EnvironmentObject var state: AppState
  @Environment(\.undoManager) private var undoManager
  let visible: [ReadingItem]
  let archived: Bool
  @Binding var selection: Set<String>
  @Binding var editMode: EditMode
  @State private var collectionPrompt = false
  @State private var collectionName = ""
  @State private var undo: BulkUndo?
  @State private var commits = 0

  private var selecting: Bool { editMode.isEditing }
  private var selected: [ReadingItem] { visible.filter { selection.contains($0.id) } }
  /// Undo applies while some of its articles are still where the action put them.
  private var showUndo: Bool {
    guard let undo else { return false }
    return !undoTargets(undo).isEmpty
  }
  private func undoTargets(_ undo: BulkUndo) -> [ReadingItem] {
    state.items.filter { item in
      guard undo.ids.contains(item.id) else { return false }
      switch undo.kind {
      case .archive(let to): return !item.isTrashed && item.archived == to
      case .trash: return item.isTrashed
      }
    }
  }

  func body(content: Content) -> some View {
    content
      .toolbar { if selecting { selectionToolbar } }
      .navigationBarBackButtonHidden(selecting)
      .preference(key: LibrarySelectingKey.self, value: selecting)
      .libraryStatusBar { undoBanner }
      .sensoryFeedback(.success, trigger: commits)
      .alert("Add to Collection", isPresented: $collectionPrompt) {
        TextField("Collection name", text: $collectionName)
        Button("Add") {
          state.addToCollection(selected, name: collectionName)
          finish()
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("Adds \(selected.count) \(selected.count == 1 ? "article" : "articles").")
      }
      // Articles that leave the list (filtered out, synced away) leave the selection too.
      .onChange(of: visible.map(\.id)) { _, ids in selection.formIntersection(ids) }
      .onChange(of: selecting) { _, on in if !on { selection = [] } }
  }

  @ToolbarContentBuilder private var selectionToolbar: some ToolbarContent {
    ToolbarItem(placement: .topBarLeading) {
      let all = !visible.isEmpty && selection.count == visible.count
      Button(all ? "Deselect All" : "Select All") {
        selection = all ? [] : Set(visible.map(\.id))
      }
      .disabled(visible.isEmpty)
    }
    ToolbarItem(placement: .principal) {
      Text(selection.isEmpty ? "Select Articles" : "\(selection.count) Selected")
        .font(.headline)
    }
    ToolbarItem(placement: .topBarTrailing) {
      Button("Done") {
        selection = []
        editMode = .inactive
      }.fontWeight(.semibold)
    }
    ToolbarItemGroup(placement: .bottomBar) {
      bulkActions
    }
  }

  @ViewBuilder private var bulkActions: some View {
    let ids = Array(selection)
    let stars = LibraryArrangement.bulkFavouriteStars(selected: selection, favourites: state.favourites)
    Button {
      state.setFavourite(ids, stars)
      finish()
    } label: {
      Label(
        selection.isEmpty || stars ? "Favourite" : "Remove Favourite",
        systemImage: selection.isEmpty || stars ? "star" : "star.slash")
    }
    .disabled(selection.isEmpty)
    Spacer()
    Button {
      collectionName = ""
      collectionPrompt = true
    } label: {
      Label("Add to Collection", systemImage: "folder.badge.plus")
    }
    .disabled(selection.isEmpty)
    Spacer()
    Button {
      perform(.archive(!archived))
    } label: {
      Label(
        archived ? "Move to Library" : "Archive",
        systemImage: archived ? "tray.and.arrow.up" : "archivebox")
    }
    .disabled(selection.isEmpty)
    Spacer()
    // Moves to Trash, which is reversible: Undo instead of a confirmation, as a row's Delete.
    Button(role: .destructive) {
      perform(.trash)
    } label: {
      Label("Delete", systemImage: "trash")
    }
    .disabled(selection.isEmpty)
  }

  private func perform(_ kind: BulkUndo.Kind) {
    let targets = selected
    guard !targets.isEmpty else { return }
    let changed: [String]
    switch kind {
    case .archive(let to): changed = state.edit(targets, ItemPatch(archived: to))
    case .trash: changed = state.edit(targets, ItemPatch(trashed: true))
    }
    // The banner and Undo name only the articles that actually changed.
    // Nothing changed (the status line says why): no success haptic and no banner.
    guard !changed.isEmpty else {
      selection = []
      editMode = .inactive
      return
    }
    let done = BulkUndo(ids: Set(changed), kind: kind)
    undo = done
    undoManager?.registerUndo(withTarget: state) { _ in revert(done) }
    undoManager?.setActionName(done.undoLabel.replacingOccurrences(of: "Undo ", with: ""))
    finish()
  }
  private func revert(_ done: BulkUndo) {
    let targets = undoTargets(done)
    switch done.kind {
    case .archive(let to): state.edit(targets, ItemPatch(archived: !to))
    case .trash: state.edit(targets, ItemPatch(trashed: false))
    }
    if undo == done { undo = nil }
  }
  private func finish() {
    commits += 1
    selection = []
    editMode = .inactive
  }

  @ViewBuilder private var undoBanner: some View {
    if showUndo, let undo {
      HStack {
        Text(undo.text).font(.callout)
        Spacer()
        StatusBarButton("Undo") { revert(undo) }
          .font(.callout.weight(.semibold))
          .accessibilityLabel(undo.undoLabel)
        Button {
          self.undo = nil
        } label: {
          Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Dismiss undo")
      }
    }
  }
}
