import BackgroundTasks
import CoreSpotlight
import ReaderCore
import SwiftUI

struct RootView: View {
  @EnvironmentObject var state: AppState
  var body: some View {
    Group { if state.session == nil { LoginView() } else { LibraryView() } }.readerTheme()
      .onOpenURL { url in
        if let id = ContinueReading.itemID(from: url) { state.open(id) }
        // The widgets' "Save something to read". Signed out, the app shows sign-in instead, and the
        // request isn't kept to pop up after signing in.
        if url == ContinueReading.saveLink, state.session != nil { SaveSheetRequest.shared.show() }
      }
      .onContinueUserActivity(CSSearchableItemActionType) { activity in
        if let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String {
          state.open(id)
        }
      }
  }
}
struct LoginView: View {
  @EnvironmentObject var state: AppState
  @Environment(\.themeTokens) private var tokens
  @State private var base = ""
  @State private var email = ""
  @State private var password = ""
  @State private var busy = false
  @State private var showAdvanced = false
  @ScaledMetric(relativeTo: .largeTitle) private var headlineSize = 38
  @ScaledMetric(relativeTo: .largeTitle) private var iconSize = 56
  private var brandMark: some View {
    Image("BrandMark").resizable().scaledToFit().frame(width: iconSize, height: iconSize)
      .accessibilityHidden(true)
  }
  private var brandName: some View {
    Text("PageStash").font(.title2.weight(.semibold)).fixedSize()
  }
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          // Side by side when it fits; stacked at the largest text sizes so the name never breaks.
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { brandMark; brandName }
            VStack(alignment: .leading, spacing: 8) { brandMark; brandName }
          }
          .padding(.top, 50).accessibilityElement(children: .combine)
          .accessibilityAddTraits(.isHeader)
          Text("A quieter place\nto read.").font(
            .system(size: headlineSize, weight: .medium, design: .serif))
          Text("Save articles and reading briefs. Take them offline.")
            .foregroundStyle(tokens.secondaryInk.color)
          VStack(spacing: 12) {
            TextField("Email", text: $email).textContentType(.username).keyboardType(.emailAddress)
              .textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Password", text: $password).textContentType(.password)
          }.textFieldStyle(.roundedBorder)
          // The server address is a setup detail; it opens automatically when none is stored.
          DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
            TextField("Backend URL", text: $base).textContentType(.URL).keyboardType(.URL)
              .textInputAutocapitalization(.never).autocorrectionDisabled()
              .textFieldStyle(.roundedBorder).padding(.top, 8)
          }
          Button {
            busy = true
            Task {
              await state.login(base: base, email: email, password: password)
              busy = false
            }
          } label: {
            HStack {
              Text("Sign in")
              Spacer()
              if busy { ProgressView() } else { Image(systemName: "arrow.right") }
            }.padding()
          }.buttonStyle(.borderedProminent).disabled(
            busy || base.isEmpty || email.isEmpty || password.isEmpty)
          if let message = state.message { Text(message).font(.callout).foregroundStyle(.red) }
          Text("Personal beta · Your library stays private").font(.footnote).foregroundStyle(
            tokens.secondaryInk.color)
        }.padding(28)
      }.onAppear {
        base = state.backendURL
        showAdvanced = base.isEmpty
      }
    }
  }
}
struct LibraryView: View {
  @EnvironmentObject var state: AppState
  @Namespace private var transition
  @State private var showSave = false
  @State private var showSettings = false
  @State private var showImports = false
  @State private var showArchive = false
  @State private var showTrash = false
  /// Ask Your Library (3 December 2026), in AskLibraryView.swift.
  @State private var showAsk = false
  @ObservedObject private var search = LibrarySearch.shared
  /// Save sheet requests from widgets and controls, and the link they bring.
  @ObservedObject private var saveRequest = SaveSheetRequest.shared
  @State private var savePrefill: SaveSheetRequest.Request?
  private var pendingImports: Int {
    state.items.filter(\.needsImportReview).count + state.sharedSaves.count
  }
  private var trashCount: Int { state.items.filter(\.isTrashed).count }
  var body: some View {
    NavigationStack {
      LibraryList(
        archived: false, showImports: $showImports, showSettings: $showSettings,
        transition: transition
      )
        .nowListeningBar()
        .toolbar {
          ToolbarItem(placement: .topBarLeading) {
            Button {
              showSettings = true
            } label: {
              Image(systemName: "gearshape")
            }.accessibilityLabel("Settings")
          }
          ToolbarItem(placement: .topBarTrailing) {
            Button {
              showSave = true
            } label: {
              Image(systemName: "plus")
            }.accessibilityLabel("Save article")
          }
          // Saving and the options menu are unrelated, so they get separate glass groups on iOS 26.
          #if compiler(>=6.2)
            if #available(iOS 26.0, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
          #endif
          ToolbarItem(placement: .topBarTrailing) {
            Menu {
              if state.localAI.availability.deviceSupportsModel {
                Button {
                  showAsk = true
                } label: {
                  Label("Ask Your Library", systemImage: "sparkles")
                }
              }
              if pendingImports > 0 {
                Button {
                  showImports = true
                } label: {
                  Label("Imports (\(pendingImports))", systemImage: "tray")
                }
              }
              PrepareForOfflineMenuItem()
              Button {
                showArchive = true
              } label: {
                Label("Archive", systemImage: "archivebox")
              }
              Button {
                showTrash = true
              } label: {
                Label(trashCount > 0 ? "Trash (\(trashCount))" : "Trash", systemImage: "trash")
              }
            } label: {
              Image(systemName: "ellipsis")
            }.accessibilityLabel("Library options")
          }
        }
        // A pushed Archive gets the standard Back button.
        .navigationDestination(isPresented: $showArchive) {
          LibraryList(
            archived: true, showImports: $showImports, showSettings: $showSettings,
            transition: transition)
        }
        .navigationDestination(isPresented: $showTrash) { TrashList() }
        .sheet(isPresented: $showSave, onDismiss: { savePrefill = nil }) {
          SaveView(prefill: savePrefill)
        }
        .onChange(of: saveRequest.pending, initial: true) {
          guard let request = saveRequest.take() else { return }
          // Like an open request: close what covers the Library, then present.
          let covered =
            state.readerRoute != nil || showSettings || showImports || showSave || showAsk
          (showSave, showSettings, showImports, showAsk) = (false, false, false, false)
          state.readerRoute = nil
          if covered {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
              savePrefill = request
              showSave = true
            }
          } else {
            savePrefill = request
            showSave = true
          }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showImports) { ImportsView() }
        .sheet(isPresented: $showAsk) { AskLibraryView() }
        // A Siri search shows the Library's results, so whatever covers them closes.
        .onChange(of: search.request, initial: true) {
          guard search.take(.uncover) != nil else { return }
          (showSave, showSettings, showImports, showAsk) = (false, false, false, false)
          (showArchive, showTrash) = (false, false)
          state.readerRoute = nil
        }
        .onChange(of: state.openRequest) { _, request in
          guard let request else { return }
          state.openRequest = nil
          let sheetOpen = showSave || showSettings || showImports || showAsk
          showSave = false
          showSettings = false
          showImports = false
          showAsk = false
          if sheetOpen {
            // Present once the sheet has finished dismissing.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { state.readerRoute = request }
          } else {
            state.readerRoute = request
          }
        }
        // The reader is its own presentation, so its reading theme never restyles the Library.
        .fullScreenCover(item: $state.readerRoute) { route in
          NavigationStack { ReaderScreen(itemID: route.id) }
            .readerTheme()
            .readerZoomTransition(id: route.id, in: transition)
        }
    }
  }
}
/// Where a Library or Archive search looks. Without a query, each list shows its own items.
enum LibrarySearchScope: String, CaseIterable, Identifiable {
  case library = "Library", archive = "Archive", all = "All"
  var id: String { rawValue }
  /// Whether an article with this archived state belongs in the scope.
  func includes(archived: Bool) -> Bool {
    switch self {
    case .library: return !archived
    case .archive: return archived
    case .all: return true
    }
  }
}
struct LibraryList: View {
  @EnvironmentObject var state: AppState
  @Environment(\.themeTokens) private var tokens
  let archived: Bool
  @Binding var showImports: Bool
  @Binding var showSettings: Bool
  let transition: Namespace.ID
  @State private var query = ""
  /// The search scope; it applies only while there is a query.
  @State private var scope: LibrarySearchScope?
  /// Item IDs whose title or downloaded text matched `query`, worked out once per change of query
  /// or index rather than on every render. Nil before the first lookup.
  @State private var matches: Set<String>?
  /// The last item archived or moved back to the Library from a row, offered for Undo.
  @State private var archiveUndo: (item: ReadingItem, archived: Bool)?
  private var showArchiveUndo: Bool {
    guard let undo = archiveUndo else { return false }
    return state.items.contains { $0.id == undo.item.id && $0.archived == undo.archived }
  }
  @State private var collection = "All"
  /// The chosen topic (from notes' suggested tags), or nil for all.
  @State private var topic: String?
  @ObservedObject private var search = LibrarySearch.shared
  /// The last item moved to Trash, offered for Undo until the next action or dismissal.
  @State private var trashedUndo: ReadingItem?
  /// Undo applies only while that item is still in Trash (it may be restored elsewhere).
  private var showTrashUndo: Bool {
    guard let undo = trashedUndo else { return false }
    return state.items.contains { $0.id == undo.id && $0.isTrashed }
  }
  @State private var collectionTarget: ReadingItem?
  @State private var collectionName = ""
  @State private var archiveCommits = 0
  @State private var retrying = false
  @Environment(\.undoManager) private var undoManager
  private var imports: [ReadingItem] { state.items.filter(\.needsImportReview) }
  private var importSummary: String {
    let failed = imports.filter { $0.status == "bookmark" }.count
    let waiting = imports.count - failed
    return [
      waiting > 0 ? "\(waiting) preparing" : nil, failed > 0 ? "\(failed) couldn't prepare" : nil,
      !state.sharedSaves.isEmpty ? "\(state.sharedSaves.count) shared links to review" : nil,
    ]
    .compactMap { $0 }.joined(separator: " · ")
  }
  private var collections: [String] {
    Array(
      Set(
        state.items.filter { $0.hasPreparedContent && !$0.isTrashed && $0.archived == archived }
          .flatMap(
          \.collections))
    ).sorted()
  }
  private var topics: [TopicCount] {
    LibraryTopics.counts(
      state.notes,
      items: state.items.filter { $0.hasPreparedContent && !$0.isTrashed && $0.archived == archived })
  }
  private var ownScope: LibrarySearchScope { archived ? .archive : .library }
  private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
  /// The scope in effect: the chosen one while searching, otherwise this list's own.
  private var effectiveScope: LibrarySearchScope { searching ? (scope ?? ownScope) : ownScope }
  /// Changes that need the search run again: the query, and the index (downloads add text).
  private struct SearchKey: Equatable {
    let query: String
    let titles: Int
    let downloaded: Int
    let topics: Int
  }
  /// Titles are indexed too, so a renamed or newly synced article runs the search again.
  private var searchKey: SearchKey {
    var titles = Hasher()
    for item in state.items {
      titles.combine(item.id)
      titles.combine(item.title)
    }
    var topics = Hasher()
    for (id, note) in state.notes.sorted(by: { $0.key < $1.key }) {
      topics.combine(id)
      topics.combine(note.topics)
    }
    return SearchKey(
      query: query, titles: titles.finalize(), downloaded: state.wordCounts.count,
      topics: topics.finalize())
  }
  private func visibleItems() -> [ReadingItem] {
    let scope: LibrarySearchScope = effectiveScope
    return state.items.filter { (item: ReadingItem) -> Bool in
      guard item.hasPreparedContent, !item.isTrashed, scope.includes(archived: item.archived)
      else { return false }
      if collection != "All" && !item.collections.contains(collection) { return false }
      if let topic, state.notes[item.id]?.topics.contains(topic) != true { return false }
      // Until the first lookup for a new search finishes, the list stays as it was.
      if searching, let matches, !matches.contains(item.id) { return false }
      return true
    }
  }
  private func toggleArchive(_ item: ReadingItem) {
    let archived = !item.archived
    state.edit(item, ItemPatch(archived: archived))
    trashedUndo = nil
    archiveUndo = (item, archived)
    archiveCommits += 1
    // Shake to undo, named after the action.
    undoManager?.registerUndo(withTarget: state) { state in
      if let current = state.items.first(where: { $0.id == item.id }) {
        state.edit(current, ItemPatch(archived: !archived))
      }
    }
    undoManager?.setActionName(archived ? "Archive" : "Move to Library")
  }
  /// Delete moves to Trash: reversible, so no confirmation, with Undo and shake to undo.
  private func moveToTrash(_ item: ReadingItem) {
    state.edit(item, ItemPatch(trashed: true))
    trashedUndo = item
    archiveUndo = nil
    archiveCommits += 1
    undoManager?.registerUndo(withTarget: state) { state in
      if let current = state.items.first(where: { $0.id == item.id }) {
        state.edit(current, ItemPatch(trashed: false))
      }
    }
    undoManager?.setActionName("Move to Trash")
  }
  private func undoTrash() {
    guard let item = trashedUndo,
      let current = state.items.first(where: { $0.id == item.id && $0.isTrashed })
    else {
      trashedUndo = nil
      return
    }
    state.edit(current, ItemPatch(trashed: false))
    trashedUndo = nil
  }
  /// The articles behind this list's Undo banners.
  private var undoProtected: [String?] {
    [showArchiveUndo ? archiveUndo?.item.id : nil, showTrashUndo ? trashedUndo?.id : nil]
  }
  private func protectUndoItems() {
    let ids = undoProtected
    let list = archived ? "archive" : "library"
    state.protectForUndo(ids[0], banner: "\(list).archive")
    state.protectForUndo(ids[1], banner: "\(list).trash")
  }
  /// Restores the archive state from before the row's Archive or Move to Library.
  private func undoArchive() {
    guard let undo = archiveUndo,
      let current = state.items.first(where: {
        $0.id == undo.item.id && $0.archived == undo.archived
      })
    else {
      archiveUndo = nil
      return
    }
    state.edit(current, ItemPatch(archived: !undo.archived))
    archiveUndo = nil
  }
  @ViewBuilder private func archiveButton(_ item: ReadingItem) -> some View {
    Button {
      toggleArchive(item)
    } label: {
      Label(
        item.archived ? "Move to Library" : "Archive",
        systemImage: item.archived ? "tray.and.arrow.up" : "archivebox")
    }
  }
  // The body is split into small pieces so older compilers (Xcode 16.4) type-check it in time.
  var body: some View {
    let filtered: [ReadingItem] = visibleItems()
    return withStatusBarAndAlerts(withSearchAndFilters(styledList(filtered)))
  }
  @ViewBuilder private func listContent(_ filtered: [ReadingItem]) -> some View {
    if filtered.isEmpty {
      ContentUnavailableView(
        query.isEmpty
          ? (archived ? "No archived reads" : "Your next good read") : "No matches",
        systemImage: archived ? "archivebox" : "book",
        description: Text(
          query.isEmpty
            ? (archived
              ? "Finished articles remain available here."
              : "Save a link here or send one through your assistant.")
            : effectiveScope == .all
              ? "Try a title or the start of words from a downloaded article."
              : "Try the start of a word, or search All.")
      ).listRowSeparator(.hidden).listRowBackground(tokens.nativePage)
    }
    ForEach(filtered) { item in row(item) }
    if !archived && (!imports.isEmpty || !state.sharedSaves.isEmpty) {
      // Pending and failed imports stay one tap away without sitting above the reading list.
      Button {
        showImports = true
      } label: {
        HStack(spacing: 8) {
          Image(systemName: "tray")
          Text(importSummary)
          Spacer()
          Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
        }.font(.footnote).foregroundStyle(tokens.secondaryInk.color)
      }
      .accessibilityIdentifier("Review imports")
      .listRowBackground(tokens.nativePage).listRowSeparator(.hidden)
      .listRowInsets(EdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 20))
    }
  }
  private func row(_ item: ReadingItem) -> some View {
    Button {
      state.open(item.id)
    } label: {
      HStack(alignment: .center, spacing: 12) {
        ArticleRow(item: item)
        Spacer(minLength: 0)
        Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
          .foregroundStyle(.tertiary).accessibilityHidden(true)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .articleEntity(item.id)
    .readerZoomSource(id: item.id, in: transition)
    .listRowBackground(tokens.nativePage)
    .listRowSeparator(.hidden).listRowInsets(
      EdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 20)
    )
    // Archive takes the full swipe. Delete only moves to Trash, but still needs a deliberate tap.
    .swipeActions(edge: .leading) { archiveButton(item).tint(.gray) }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button {
        moveToTrash(item)
      } label: {
        Label("Delete", systemImage: "trash")
      }.tint(.red)
    }
    .contextMenu {
      archiveButton(item)
      Button {
        collectionName = ""
        collectionTarget = item
      } label: {
        Label("Add to Collection", systemImage: "folder.badge.plus")
      }
      if (try? state.store?.readerURL(item.id)) != nil {
        Button {
          state.removeDownload(item)
        } label: {
          Label("Remove Download", systemImage: "arrow.down.circle.dotted")
        }
      }
      if Downloads.shared.isStorageFull(itemID: item.id) {
        Button {
          showSettings = true
        } label: {
          Label("Manage Storage", systemImage: "externaldrive")
        }
      }
      if let link = item.webURL {
        Divider()
        SourceLinkActions(url: link)
      }
      Divider()
      Button(role: .destructive) {
        moveToTrash(item)
      } label: {
        Label("Move to Trash", systemImage: "trash")
      }
    }
  }
  private func styledList(_ filtered: [ReadingItem]) -> some View {
    List { listContent(filtered) }
      .listStyle(.plain)
      .scrollContentBackground(.hidden)
      .background(tokens.nativePage)
      // Closing the search returns the scope to this list's own.
      .background { SearchDismissal { scope = nil } }
      .refreshable { try? await state.sync(forceManifest: true) }
      .navigationTitle(archived ? "Archive" : "Library")
      // Articles behind an Undo banner keep their downloads, so Undo never needs a new download.
      .onChange(of: undoProtected, initial: true) { _, _ in protectUndoItems() }
      // Not cleared on disappearing: a list pushed over or covered still has its banner. A stale
      // entry from a closed Archive only keeps one download until that slot is next used.
      .onAppear { protectUndoItems() }
  }
  private func withSearchAndFilters<Content: View>(_ content: Content) -> some View {
    content
      .searchable(text: $query, prompt: "Search \(archived ? "archive" : "library")")
      .searchScopes(
        Binding(get: { scope ?? ownScope }, set: { scope = $0 }), activation: .onSearchPresentation
      ) {
        ForEach(LibrarySearchScope.allCases) { Text($0.rawValue).tag($0) }
      }
      .task(id: searchKey) { await runSearch() }
      .onChange(of: search.request, initial: true) {
        guard !archived, let request = search.take(.fill) else { return }
        (query, collection, scope, topic) = (request.term, "All", nil, nil)
      }
      .toolbar { filterToolbar }
  }
  private func runSearch() async {
    guard searching else {
      matches = nil
      return
    }
    // A short pause while typing, so fast typing runs one search instead of one per letter.
    try? await Task.sleep(for: .milliseconds(150))
    guard !Task.isCancelled else { return }
    // Topics suggested in Reading Context notes are searchable too.
    matches = ((try? state.store?.search(query)) ?? [])
      .union(LibraryTopics.matching(query, notes: state.notes))
  }
  @ToolbarContentBuilder private var filterToolbar: some ToolbarContent {
    if !collections.isEmpty || !topics.isEmpty {
      ToolbarItem(placement: .topBarTrailing) {
        LibraryFilterMenu(
          collections: collections, topics: topics, collection: $collection, topic: $topic)
      }
    }
  }
  private func withStatusBarAndAlerts<Content: View>(_ content: Content) -> some View {
    content
      .libraryStatusBar { statusBar }
      .sensoryFeedback(.success, trigger: archiveCommits)
      .alert(
        "Add to Collection",
        isPresented: Binding(
          get: { collectionTarget != nil }, set: { if !$0 { collectionTarget = nil } })
      ) {
        TextField("Collection name", text: $collectionName)
        Button("Add") {
          if let item = collectionTarget { state.addToCollection(item, name: collectionName) }
        }
        Button("Cancel", role: .cancel) {}
      }
      .onChange(of: collections) { _, names in dropMissingCollection(names) }
      .onChange(of: topics) { _, list in dropMissingTopic(list) }
  }
  @ViewBuilder private var statusBar: some View {
    if state.readingUndo != nil || state.message != nil || showTrashUndo || showArchiveUndo {
      VStack(spacing: 8) {
        if showArchiveUndo, let undo = archiveUndo {
          HStack {
            Text(undo.archived ? "Moved to Archive" : "Moved to Library").font(.callout)
            Spacer()
            StatusBarButton("Undo") { undoArchive() }
              .font(.callout.weight(.semibold))
              .accessibilityLabel(undo.archived ? "Undo Archive" : "Undo Move to Library")
            Button {
              archiveUndo = nil
            } label: {
              Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Dismiss undo")
          }
        }
        if showTrashUndo {
          HStack {
            Text("Moved to Trash").font(.callout)
            Spacer()
            StatusBarButton("Undo") { undoTrash() }
              .font(.callout.weight(.semibold)).accessibilityLabel("Undo Move to Trash")
            Button {
              trashedUndo = nil
            } label: {
              Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Dismiss undo")
          }
        }
        if state.readingUndo != nil {
          HStack {
            Text("Moved to Archive").font(.callout)
            Spacer()
            StatusBarButton("Undo") { state.undoFinishedReading() }
              .font(.callout.weight(.semibold)).accessibilityLabel("Undo Done Reading")
            Button {
              state.dismissReadingUndo()
            } label: {
              Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Dismiss undo")
          }
        }
        if let message = state.message {
          HStack {
            Text(message).font(.footnote).foregroundStyle(tokens.secondaryInk.color)
              .lineLimit(2)
            Spacer()
            // Retry runs a full sync, so it's offered only for sync and download failures.
            if retrying {
              ProgressView().accessibilityLabel("Syncing")
            } else if state.messageRetryable {
              StatusBarButton("Retry") {
                retrying = true
                Task {
                  try? await state.sync(forceManifest: true)
                  retrying = false
                }
              }
              .font(.footnote.weight(.semibold))
            }
            Button {
              state.dismissMessage()
            } label: {
              Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Dismiss message")
          }
        }
      }
    }
  }
  private func dropMissingCollection(_ names: [String]) {
    if collection != "All" && !names.contains(collection) { collection = "All" }
  }
  private func dropMissingTopic(_ list: [TopicCount]) {
    if let chosen = topic, !list.contains(where: { $0.topic == chosen }) { topic = nil }
  }
}
/// The Library's filter menu: collections and the topics suggested in Reading Context notes.
struct LibraryFilterMenu: View {
  let collections: [String]
  let topics: [TopicCount]
  @Binding var collection: String
  @Binding var topic: String?

  private var filtering: Bool { collection != "All" || topic != nil }
  private var description: String {
    var parts: [String] = []
    if collection != "All" { parts.append(collection) }
    if let topic { parts.append("Topic \(topic)") }
    return parts.isEmpty ? "All articles" : parts.joined(separator: ", ")
  }
  var body: some View {
    let icon: String =
      filtering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease"
    return Menu {
      collectionPicker
      topicPicker
    } label: {
      Image(systemName: icon)
    }
    .accessibilityLabel("Filter")
    .accessibilityValue(description)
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
struct ArticleRow: View {
  @EnvironmentObject var state: AppState
  @Environment(\.themeTokens) private var tokens
  @Environment(\.dynamicTypeSize) private var typeSize
  @ScaledMetric(relativeTo: .title2) private var titleSize = 23
  @AppStorage(ReadingContextSettings.rowLineKey) private var showsRowLine = true
  let item: ReadingItem
  /// A readable source: "Agent brief", the publisher's name, or the host in lower case without `www.`.
  static func source(_ item: ReadingItem) -> String? {
    if item.kind == "brief" { return "Agent brief" }
    if let name = item.siteName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
      return name
    }
    guard let host = URL(string: item.sourceUrl ?? "")?.host?.lowercased() else { return nil }
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
  }
  /// About 230 words a minute; partly read articles show the time left.
  static func readingTime(words: Int?, position: Double) -> String? {
    guard let words, words > 0 else { return nil }
    let minutes = max(1, Int((Double(words) / 230).rounded()))
    guard position > 0 && position < 1 else { return "\(minutes) min" }
    return "\(max(1, Int((Double(minutes) * (1 - position)).rounded(.up)))) min left"
  }
  /// The reader's bottom bar: minutes left at the current position, "End of article" at the end.
  static func timeLeft(words: Int?, position: Double) -> String? {
    guard let words, words > 0 else { return nil }
    let position = position.isFinite ? min(1, max(0, position)) : 0
    guard position < 0.995 else { return "End of article" }
    // The same estimate as the Library row, so both show the same time left.
    let minutes = max(1, Int((Double(words) / 230).rounded()))
    return "\(max(1, Int((Double(minutes) * (1 - position)).rounded(.up)))) min left"
  }
  private var position: Double { (try? state.store?.readingPosition(item.id)) ?? item.progress }
  private var metadata: String {
    [
      Self.source(item), item.author,
      Self.readingTime(words: state.wordCounts[item.id], position: item.progress > 0 ? position : 0),
    ]
    .compactMap { $0 }.joined(separator: " · ")
  }
  private var rowLine: String? {
    guard showsRowLine, !typeSize.isAccessibilitySize else { return nil }
    return state.notes[item.id]?.rowLine
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(item.title).font(.system(size: titleSize, weight: .medium, design: .serif))
        .lineLimit(typeSize.isAccessibilitySize ? nil : 4)
      // One line from the Reading Context note. Left out at accessibility sizes, where the title
      // already wraps freely, so those rows don't grow.
      if let line = rowLine {
        Text(line).font(.subheadline).foregroundStyle(tokens.secondaryInk.color).lineLimit(1)
      }
      if !metadata.isEmpty {
        Text(metadata).font(.footnote).foregroundStyle(tokens.secondaryInk.color)
      }
      DownloadIndicator(item: item)
      if item.progress > 0 && item.progress < 1 {
        let position = position
        ProgressView(value: position).tint(tokens.secondaryInk.color)
          .accessibilityLabel("\(Int((position * 100).rounded())) percent read")
      }
    }
    .accessibilityElement(children: .combine)
  }
}
/// The one exceptional status a row may show. Prepared and verified offline is the quiet default.
struct DownloadIndicator: View {
  @EnvironmentObject var state: AppState
  @Environment(\.themeTokens) private var tokens
  @Environment(\.dynamicTypeSize) private var typeSize
  let item: ReadingItem
  private var offline: OfflineState { state.store?.offlineState(item) ?? .notDownloaded }
  private var status: (text: String, symbol: String, warning: Bool)? {
    if ["queued", "processing"].contains(item.status) { return ("Updating", "clock", false) }
    if item.status == "bookmark" {
      return ("Couldn't prepare the update", "exclamationmark.triangle", true)
    }
    let storageFull = Downloads.shared.isStorageFull(itemID: item.id)
    switch offline {
    case .ready: return nil
    case .textOnly:
      if storageFull {
        return (
          "Storage full · images not downloaded", "externaldrive.badge.exclamationmark", true
        )
      }
      return (item.error ?? "Text only · images incomplete", "exclamationmark.triangle", true)
    case .downloading:
      if storageFull {
        return ("Storage full · download incomplete", "externaldrive.badge.exclamationmark", true)
      }
      return ("Downloading", "arrow.down.circle", false)
    case .notDownloaded:
      if storageFull {
        return ("Storage full · not downloaded", "externaldrive.badge.exclamationmark", true)
      }
      return Downloads.shared.progress(itemID: item.id) == nil
        ? ("Not downloaded", "icloud.and.arrow.down", false)
        : ("Downloading", "arrow.down.circle", false)
    }
  }
  var body: some View {
    if let status {
      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Image(systemName: status.symbol)
          Text(status.text).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
        }
        .font(.footnote)
        .foregroundStyle(status.warning ? tokens.warning.color : tokens.secondaryInk.color)
        if let progress = Downloads.shared.progress(itemID: item.id), progress < 1,
          offline != .ready
        {
          ProgressView(value: progress).accessibilityLabel("Download progress")
        }
      }
    }
  }
}
extension View {
  @ViewBuilder func readerZoomSource(id: String, in namespace: Namespace.ID) -> some View {
    if #available(iOS 18.0, *) {
      matchedTransitionSource(id: id, in: namespace)
    } else {
      self
    }
  }
  @ViewBuilder func readerZoomTransition(id: String, in namespace: Namespace.ID) -> some View {
    if #available(iOS 18.0, *) {
      navigationTransition(.zoom(sourceID: id, in: namespace))
    } else {
      self
    }
  }
  /// Bottom status and Undo. On iOS 26 a safe-area bar gets the system scroll edge effect and
  /// sits above the bottom search field.
  @ViewBuilder func libraryStatusBar<Content: View>(@ViewBuilder _ content: () -> Content)
    -> some View
  {
    // The iOS 26 API needs the iOS 26 SDK (Swift 6.2); older toolchains such as CI's use the fallback.
    #if compiler(>=6.2)
      if #available(iOS 26.0, *) {
        safeAreaBar(edge: .bottom) {
          content().padding(.horizontal, 20).padding(.vertical, 4)
        }
      } else {
        safeAreaInset(edge: .bottom) {
          content().padding(.horizontal).padding(.vertical, 8).background(.regularMaterial)
        }
      }
    #else
      safeAreaInset(edge: .bottom) {
        content().padding(.horizontal).padding(.vertical, 8).background(.regularMaterial)
      }
    #endif
  }
}
/// A text action in the Library's status bar, at least 44 points tall.
struct StatusBarButton: View {
  let title: String
  let action: () -> Void
  init(_ title: String, action: @escaping () -> Void) {
    self.title = title
    self.action = action
  }
  var body: some View {
    Button(action: action) {
      Text(title).frame(minHeight: 44).contentShape(Rectangle())
    }
  }
}
/// Calls `onDismiss` when the enclosing search closes. Placed inside the searchable view, where
/// `isSearching` is set.
struct SearchDismissal: View {
  @Environment(\.isSearching) private var isSearching
  let onDismiss: () -> Void
  var body: some View {
    Color.clear.accessibilityHidden(true)
      .onChange(of: isSearching) { _, searching in
        if !searching { onDismiss() }
      }
  }
}
/// Share, Copy Link and Open Original for an article's web page, in menus. Agent briefs have no
/// web page, so callers show these only when `ReadingItem.webURL` exists.
struct SourceLinkActions: View {
  let url: URL
  @Environment(\.openURL) private var openURL
  var body: some View {
    ShareLink(item: url) {
      Label("Share Link", systemImage: "square.and.arrow.up")
    }
    Button {
      UIPasteboard.general.url = url
      UINotificationFeedbackGenerator().notificationOccurred(.success)
    } label: {
      Label("Copy Link", systemImage: "link")
    }
    Button {
      openURL(url)
    } label: {
      Label("Open Original", systemImage: "safari")
    }
  }
}
/// The standard Close button on iOS 26; Done before it.
struct CloseButton: View {
  let action: () -> Void
  var body: some View {
    #if compiler(>=6.2)
      if #available(iOS 26.0, *) {
        Button(role: .close, action: action)
      } else {
        Button("Done", action: action)
      }
    #else
      Button("Done", action: action)
    #endif
  }
}
struct SaveView: View {
  @EnvironmentObject var state: AppState
  @Environment(\.themeTokens) private var tokens
  @Environment(\.dismiss) var dismiss
  @State private var url = ""
  @State private var key = UUID().uuidString
  @State private var busy = false
  @State private var error: String?
  @FocusState private var focused: Bool
  /// Set once the reader tries to submit or leaves the field, so the hint doesn't nag mid-typing.
  @State private var checked = false
  /// A link and error brought by the Save Link from Clipboard control when saving it failed.
  init(prefill: SaveSheetRequest.Request? = nil) {
    _url = State(initialValue: prefill?.link ?? "")
    _error = State(initialValue: prefill?.error)
  }
  /// The link to submit: a web address with a host, as the share sheet accepts it. Nil while the
  /// field holds anything else, which keeps Save disabled.
  private var link: URL? { try? SharedLink.validate(url) }
  private var showsHint: Bool {
    checked && !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && link == nil
  }
  private func save() {
    checked = true
    guard let link, !busy else { return }
    busy = true
    error = nil
    Task {
      do {
        // Returns once the server accepts the link; the library refreshes in the background.
        try await state.save(link.absoluteString, key: key)
        ArticleDonation.saved(link)
        dismiss()
      } catch { self.error = error.localizedDescription }
      busy = false
    }
  }
  /// The first web link in pasted text, in reading order, or the text itself for the field to check.
  static func firstLink(in text: String) -> URL? {
    guard text.utf16.count <= 8192,
      let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    else { return nil }
    return detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
      .lazy.compactMap { $0.url.flatMap { try? SharedLink.validate($0.absoluteString) } }.first
  }
  private func paste(_ texts: [String]) {
    guard let text = texts.first else { return }
    url = Self.firstLink(in: text)?.absoluteString
      ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
    checked = true
  }
  var body: some View {
    NavigationStack {
      Form {
        Section {
          HStack(spacing: 8) {
            TextField("https://…", text: $url).keyboardType(.URL).textInputAutocapitalization(.never)
              .autocorrectionDisabled().textContentType(.URL).submitLabel(.go)
              .focused($focused)
              .onSubmit(save)
              .onChange(of: focused) { _, now in if !now { checked = true } }
              .accessibilityLabel("Article URL")
            // The system Paste button reads the clipboard only when tapped, so iOS doesn't ask.
            PasteButton(payloadType: String.self) { texts in
              DispatchQueue.main.async { paste(texts) }
            }
            .labelStyle(.iconOnly).buttonBorderShape(.capsule)
          }
        } header: {
          Text("Article URL")
        } footer: {
          if showsHint {
            Text("Enter a full web address, such as https://example.com/article.")
              .foregroundStyle(tokens.secondaryInk.color)
          }
        }.readerRowBackground()
        Section {
          Text(
            "Only readable articles enter your Library. Preparation and failed attempts appear in Imports, with Retry when available. Readable text is kept if optional images are missing."
          ).font(.footnote).foregroundStyle(tokens.secondaryInk.color)
        }.readerRowBackground()
        if let error { Text(error).foregroundStyle(.red) }
      }.readerFormBackground().navigationTitle("Save an article").toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button(busy ? "Submitting…" : "Save", action: save).disabled(busy || link == nil)
        }
      }
      .onAppear { focused = true }
    }.readerTheme()
  }
}
struct ReaderScreen: View {
  @EnvironmentObject var state: AppState
  @Environment(\.dismiss) private var dismiss
  @Environment(\.undoManager) private var undoManager
  @Environment(\.themeTokens) private var tokens
  @State private var showDisplay = false
  @State private var finished = false
  @StateObject private var scrollState = ArticleScrollState()
  /// Held, not observed: scrolling updates only `ReaderProgressStatus`, never this body.
  @State private var readingProgress = ReadingProgress()
  /// Held, not observed, like `readingProgress`; its menu item and banner observe it.
  @State private var translator = ReaderTranslator()
  /// Held, not observed, like `translator` (HighlightViews.swift).
  @State private var highlighter = ReaderHighlighter()
  @State private var showSettings = false
  let itemID: String
  @AppStorage("readerFontSize") private var fontSize = 20.0
  @AppStorage("readerPaging") private var paging = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var chromeInsets = EdgeInsets()
  @State private var collection = ""
  @State private var showCollection = false
  @State private var showContext = false
  /// What the end-of-article card offers next (`ReaderTools.nextArticle`), updated with the library.
  @State private var nextItem: ReadingItem?
  /// The result of saving a held link: successes fade, problems stay until tapped.
  @State private var linkNotice: LinkSaveResult?
  @State private var linkNoticeDismissal: Task<Void, Never>?
  /// Links being sent now; holding one again while it is sent does nothing.
  @State private var savingLinks: Set<URL> = []
  private static let savingNotice = LinkSaveResult("Saving…", saved: true)
  private var item: ReadingItem? { state.items.first { $0.id == itemID } }
  private func saveLink(_ url: URL) {
    guard !savingLinks.contains(url) else { return }
    savingLinks.insert(url)
    linkNoticeDismissal?.cancel()
    withAnimation(reduceMotion ? nil : .default) {
      linkNotice = Self.savingNotice
    }
    Task {
      let result = await state.saveLink(url)
      savingLinks.remove(url)
      UINotificationFeedbackGenerator().notificationOccurred(result.saved ? .success : .warning)
      UIAccessibility.post(notification: .announcement, argument: result.message)
      linkNoticeDismissal?.cancel()
      withAnimation(reduceMotion ? nil : .default) { linkNotice = result }
      guard result.saved else { return }
      ArticleDonation.saved(url)
      linkNoticeDismissal = Task {
        try? await Task.sleep(for: .seconds(4))
        guard !Task.isCancelled else { return }
        withAnimation(reduceMotion ? nil : .default) { linkNotice = nil }
      }
    }
  }
  /// Measure the bars only while they show; hiding them must not re-pad the article.
  @State private var currentTopInset = 0.0
  private func measureChrome(_ insets: EdgeInsets) {
    currentTopInset = insets.top
    if !scrollState.barsHidden && insets != chromeInsets { chromeInsets = insets }
  }
  private func isReadable(_ item: ReadingItem) -> Bool {
    (try? state.store?.readerURL(item.id)) != nil
  }
  private func canFinish(_ item: ReadingItem) -> Bool { !item.archived && isReadable(item) }
  private func finish(_ item: ReadingItem) {
    scrollState.flush?()
    if state.finishReading(item.id) {
      ArticleDonation.finished(item)
      let id = item.id
      undoManager?.registerUndo(withTarget: state) { state in
        // Only while this article's Undo is still the current one.
        if state.readingUndo?.itemId == id { state.undoFinishedReading() }
      }
      undoManager?.setActionName("Done Reading")
      UINotificationFeedbackGenerator().notificationOccurred(.success)
      finished = true
      dismiss()
    }
  }
  /// Opens the end-of-article card's next article in place of this one.
  private func openNext() {
    guard let nextItem else { return }
    scrollState.flush?()
    state.readerRoute = ReaderRoute(id: nextItem.id)
  }
  private func refreshNext(_ items: [ReadingItem]) {
    let store = state.store
    nextItem = ReaderTools.nextArticle(
      after: itemID, in: items, downloaded: { (try? store?.readerURL($0.id)) != nil },
      position: { (try? store?.readingPosition($0.id)) ?? $0.progress })
  }
  /// The reader's bars: Close and options at the top, display, Listen, progress and Done Reading
  /// at the bottom. Kept out of `body` so it type-checks quickly.
  @ToolbarContentBuilder private func readerToolbar(_ item: ReadingItem, offline: OfflineState)
    -> some ToolbarContent
  {
    ToolbarItem(placement: .topBarLeading) {
      CloseButton { dismiss() }
    }
    // Less frequent actions; the primary ones sit in the bottom bar near the thumb.
    ToolbarItem(placement: .topBarTrailing) {
      Menu {
        Button {
          showCollection = true
        } label: {
          Label("Add to Collection", systemImage: "folder.badge.plus")
        }
        if state.showsReadingContext(item) {
          Button {
            showContext = true
          } label: {
            Label("Reading Context", systemImage: "sparkles")
          }
        }
        if isReadable(item) {
          Button {
            scrollState.find?()
          } label: {
            Label("Find in Article", systemImage: "magnifyingglass")
          }
        }
        ReaderTranslateMenuItem(translator: translator)
        if isReadable(item) { ReaderHighlightsMenuItem(highlighter: highlighter) }
        if item.status == "bookmark" {
          Button {
            Task { await state.retryImport(item) }
          } label: {
            Label("Retry Extraction", systemImage: "arrow.clockwise")
          }
        } else if item.status == "ready", offline != .ready {
          Button {
            Task { await state.download(item) }
          } label: {
            Label(
              offline == .notDownloaded ? "Download Now" : "Retry Download",
              systemImage: "arrow.down.circle")
          }
        }
        if Downloads.shared.isStorageFull(itemID: item.id) {
          Button {
            showSettings = true
          } label: {
            Label("Manage Storage", systemImage: "externaldrive")
          }
        }
        if let link = item.webURL {
          Section { SourceLinkActions(url: link) }
        }
        if isReadable(item) || offline == .downloading {
          Button(role: .destructive) {
            state.removeDownload(item)
          } label: {
            Label("Remove Download", systemImage: "arrow.down.circle.dotted")
          }
        }
      } label: {
        Image(systemName: "ellipsis")
      }.accessibilityLabel("Reading options")
    }
    ToolbarItem(placement: .bottomBar) {
      Button {
        showDisplay = true
      } label: {
        Image(systemName: "textformat.size")
      }.accessibilityLabel("Text and theme")
    }
    if isReadable(item) {
      ToolbarItem(placement: .bottomBar) {
        ListenButton(item: item, scrollState: scrollState, progress: readingProgress)
      }
    }
    ToolbarItem(placement: .bottomBar) { Spacer() }
    if isReadable(item) {
      // Status, not a control, so it doesn't get a glass button background on iOS 26.
      #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
          ToolbarItem(placement: .bottomBar) {
            ReaderProgressStatus(progress: readingProgress, words: state.wordCounts[item.id])
          }.sharedBackgroundVisibility(.hidden)
        } else {
          ToolbarItem(placement: .bottomBar) {
            ReaderProgressStatus(progress: readingProgress, words: state.wordCounts[item.id])
          }
        }
      #else
        ToolbarItem(placement: .bottomBar) {
          ReaderProgressStatus(progress: readingProgress, words: state.wordCounts[item.id])
        }
      #endif
      ToolbarItem(placement: .bottomBar) { Spacer() }
    }
    ToolbarItem(placement: .bottomBar) {
      if canFinish(item) {
        Button("Done Reading") { finish(item) }.fontWeight(.semibold)
      } else {
        Button(item.archived ? "Move to Library" : "Archive") {
          state.edit(item, ItemPatch(archived: !item.archived))
          UINotificationFeedbackGenerator().notificationOccurred(.success)
          dismiss()
        }.fontWeight(.semibold)
      }
    }
  }
  /// The article's text anchor (ArticleWebView+Anchor.swift); plain calls keep `body` quick to type-check.
  private func savedAnchor(_ id: String) -> ReadingAnchor? {
    (try? state.store?.readingAnchor(id)) ?? nil
  }
  private func anchorRecorder(_ id: String) -> (ReadingAnchor) -> Void {
    { [store = state.store] anchor in try? store?.recordReadingAnchor(id, anchor) }
  }
  private func dismissLinkNotice() {
    linkNoticeDismissal?.cancel()
    withAnimation(reduceMotion ? nil : .default) { linkNotice = nil }
  }
  var body: some View {
    Group {
      if let item {
        let offline = state.store?.offlineState(item) ?? .notDownloaded
        Group {
          if let path = try? state.store?.readerURL(item.id) {
            ArticleWebView(
              url: path,
              header: ArticleHeader(
                title: item.title, kind: item.kind, author: item.author,
                source: URL(string: item.sourceUrl ?? ""),
                status: offline == .ready
                  ? nil
                  : Downloads.shared.isStorageFull(itemID: item.id)
                    ? "Storage full · images not downloaded. Free up space in Settings."
                    : offline.rawValue,
                error: item.error, finishLabel: canFinish(item) ? "Done Reading" : nil,
                sources: item.sources.compactMap(URL.init(string:)),
                contextLabel: state.showsReadingContext(item) ? "Reading Context" : nil,
                next: nextItem?.title),
              scrollState: scrollState,
              progress: (try? state.store?.readingPosition(item.id)) ?? item.progress,
              fontSize: fontSize,
              chromeInsets: chromeInsets,
              paging: paging,
              onFinish: { finish(item) },
              onContext: { showContext = true },
              onNext: openNext,
              onSaveLink: { saveLink($0) },
              readingProgress: readingProgress,
              anchor: savedAnchor(item.id),
              onAnchor: anchorRecorder(item.id),
              highlighter: highlighter
            ) { progress in
              if !finished { try? state.store?.recordReadingPosition(item.id, progress) }
            }
            .readerTypography()
            .ignoresSafeArea(edges: .vertical)
            .readerTranslation(
              translator, itemID: item.id, url: path, store: state.store, scrollState: scrollState,
              topInset: chromeInsets.top)
            .readerHighlights(
              highlighter, item: item, store: state.store, translator: translator,
              insets: chromeInsets)
            .accessibilityAction(.magicTap) { scrollState.barsHidden = false }
            .onReceive(
              NotificationCenter.default.publisher(
                for: UIAccessibility.voiceOverStatusDidChangeNotification)
            ) { _ in scrollState.barsHidden = false }
            .onReceive(
              NotificationCenter.default.publisher(
                for: UIAccessibility.switchControlStatusDidChangeNotification)
            ) { _ in scrollState.barsHidden = false }
            .background {
              GeometryReader { proxy in
                Color.clear
                  .onAppear { measureChrome(proxy.safeAreaInsets) }
                  .onChange(of: proxy.safeAreaInsets) { _, insets in measureChrome(insets) }
              }
            }
            // With the bars hidden, the page colour keeps text from showing under the status bar.
            .overlay {
              if scrollState.barsHidden {
                VStack(spacing: 0) {
                  Color(hex: tokens.page).frame(height: currentTopInset)
                  Spacer(minLength: 0)
                }
                .ignoresSafeArea().allowsHitTesting(false)
              }
            }
            .overlay(alignment: .bottom) {
              ReaderBottomOverlay(
                itemID: item.id, barsHidden: scrollState.barsHidden, notice: linkNotice,
                saving: linkNotice == Self.savingNotice, translator: translator,
                dismiss: dismissLinkNotice)
            }

          } else {
            ScrollView {
              VStack(alignment: .leading, spacing: 16) {
                ReaderMetadata(item: item)
                let storageFull =
                  item.status == "ready" && Downloads.shared.isStorageFull(itemID: item.id)
                if storageFull {
                  ContentUnavailableView(
                    "Storage full", systemImage: "externaldrive.badge.exclamationmark",
                    description: Text(
                      "This article doesn't fit under your storage limit. Remove downloads of archived articles or choose a larger limit in Settings."
                    ))
                } else {
                  ContentUnavailableView(
                    item.status == "bookmark" ? "Bookmark saved" : "Download to read",
                    systemImage: "arrow.down.circle",
                    description: Text(
                      item.error
                        ?? "This article is saved on the server. Download it to read offline."))
                }
                if item.status == "ready" {
                  if storageFull {
                    Button("Manage Storage") { showSettings = true }.buttonStyle(.borderedProminent)
                      .frame(maxWidth: .infinity)
                    Button("Try Again") { Task { await state.download(item) } }
                      .frame(maxWidth: .infinity, minHeight: 44)
                  } else {
                    Button("Download now") { Task { await state.download(item) } }.buttonStyle(
                      .borderedProminent
                    ).frame(maxWidth: .infinity)
                  }
                } else if item.status == "bookmark" {
                  Button("Retry extraction") { Task { await state.retryImport(item) } }.buttonStyle(
                    .borderedProminent
                  ).frame(maxWidth: .infinity)
                }
              }.padding()
            }
          }
        }.toolbar { readerToolbar(item, offline: offline) }
        .sheet(isPresented: $showDisplay) {
          ReaderDisplaySheet(fontSize: $fontSize)
        }.sheet(isPresented: $showContext) {
          ReadingContextSheet(item: item)
        }.sheet(isPresented: $showSettings) {
          SettingsView()
        }.task(id: "\(item.id) \(isReadable(item))") {
          // Writes the note on the device ahead of the tap, when the model is available.
          state.prepareReadingContext(item.id)
        }.alert("Add to Collection", isPresented: $showCollection) {
          TextField("Collection name", text: $collection)
          Button("Add") {
            state.addToCollection(item, name: collection)
            collection = ""
          }
          Button("Cancel", role: .cancel) {}
        }
      } else {
        ContentUnavailableView("Item removed", systemImage: "book")
          .toolbar {
            ToolbarItem(placement: .topBarLeading) { CloseButton { dismiss() } }
          }
      }
    }
    .background(Color(hex: tokens.page).ignoresSafeArea())
      .toolbar(scrollState.barsHidden ? .hidden : .visible, for: .navigationBar, .bottomBar)
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: scrollState.barsHidden)
      .navigationBarTitleDisplayMode(.inline)
      .userActivity(ArticleActivity.type, isActive: item != nil) { activity in
        ArticleActivity.describe(activity, id: itemID, title: item?.title)
      }
      .articleEntity(item == nil ? nil : itemID)
      .onAppear {
        finished = false
        readingProgress.update((try? state.store?.readingPosition(itemID)) ?? item?.progress ?? 0)
        SystemIntegration.didOpen(itemID)
        ScreenAwake.shared.readerOpened()
      }.onReceive(state.$items, perform: refreshNext)
      .onDisappear {
        ScreenAwake.shared.readerClosed()
        if !finished { scrollState.flush?() }
        finished = true
        state.reload()
        Task { try? await state.sync() }
      }
  }
}
/// Reading progress and time left in the reader's bottom bar. It hides with the bars.
struct ReaderProgressStatus: View {
  @ObservedObject var progress: ReadingProgress
  let words: Int?
  @Environment(\.themeTokens) private var tokens
  @Environment(\.dynamicTypeSize) private var typeSize
  private var percent: Int { Int((progress.fraction * 100).rounded()) }
  private var timeLeft: String? { ArticleRow.timeLeft(words: words, position: progress.fraction) }
  var body: some View {
    VStack(spacing: 4) {
      // At accessibility text sizes the words don't fit the bar; the bar stays, and VoiceOver
      // still reads the time left.
      if let timeLeft, !typeSize.isAccessibilitySize {
        Text(timeLeft).font(.caption).monospacedDigit()
          .foregroundStyle(tokens.secondaryInk.color).lineLimit(1)
      }
      ProgressView(value: progress.fraction).tint(tokens.secondaryInk.color)
        .frame(width: 72)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Reading progress")
    .accessibilityValue([("\(percent) percent"), timeLeft].compactMap { $0 }.joined(separator: ", "))
  }
}
/// Above the reader's bottom bar: the listening controls (with the bars) and a held link's save
/// result, which a tap dismisses.
struct ReaderBottomOverlay: View {
  let itemID: String
  let barsHidden: Bool
  let notice: LinkSaveResult?
  let saving: Bool
  let translator: ReaderTranslator
  let dismiss: () -> Void
  @Environment(\.themeTokens) private var tokens
  var body: some View {
    VStack(spacing: 8) {
      if !barsHidden { ListeningControls(itemID: itemID) }
      ReaderTranslationBanner(translator: translator, barsHidden: barsHidden)
      if let notice {
        Button(action: dismiss) {
          Label(
            notice.message,
            systemImage: saving
              ? "arrow.up.circle" : notice.saved ? "checkmark.circle" : "exclamationmark.triangle")
        }
        .font(.subheadline)
        .foregroundStyle(notice.saved ? tokens.ink.color : tokens.warning.color)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.thickMaterial, in: .capsule)
        .padding()
        .accessibilityHint("Dismisses this message")
        .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
  }
}
/// Text size and theme for reading, kept on the reading screen. Changes apply live.
struct ReaderDisplaySheet: View {
  @Binding var fontSize: Double
  @AppStorage("readerPaging") private var paging = false
  @AppStorage("appearance") private var appearance = ThemeTokens.defaultAppearance
  @Environment(\.dismiss) private var dismiss
  @Environment(\.themeTokens) private var tokens
  private var percent: Int { Int((fontSize / 20 * 100).rounded()) }
  var body: some View {
    NavigationStack {
      Form {
        Section {
          HStack(spacing: 12) {
            Button {
              fontSize = max(14, fontSize - 2)
            } label: {
              Image(systemName: "textformat.size.smaller").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Smaller text").disabled(fontSize <= 14)
            Slider(value: $fontSize, in: 14...32, step: 2)
              .accessibilityLabel("Text size").accessibilityValue("\(percent) percent")
            Button {
              fontSize = min(32, fontSize + 2)
            } label: {
              Image(systemName: "textformat.size.larger").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Larger text").disabled(fontSize >= 32)
          }.buttonStyle(.borderless)
        } header: {
          Text("Text Size")
        } footer: {
          Text("\(percent)% of the reader default. Articles also follow your iPhone text size.")
            .foregroundStyle(tokens.secondaryInk.color)
        }.readerRowBackground()
        Section("Appearance") {
          Picker("Theme", selection: $appearance) {
            Text("Light").tag("light")
            Text("Sepia").tag("sepia")
            Text("Dark").tag("dark")
            Text("Black").tag("black")
            Text("System").tag("system")
          }.pickerStyle(.segmented)
        }.readerRowBackground()
        ReaderTypographySection()
        Section {
          Toggle("Page by Page", isOn: $paging)
        } footer: {
          Text("Each swipe moves one screen, keeping the last line in view.")
            .foregroundStyle(tokens.secondaryInk.color)
        }.readerRowBackground()
      }.readerFormBackground().navigationTitle("Text and Theme")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } } }
    }.readerTheme().presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
  }
}
struct ReaderMetadata: View {
  @EnvironmentObject var state: AppState
  @Environment(\.themeTokens) private var tokens
  @ScaledMetric(relativeTo: .title) private var titleSize = 28
  let item: ReadingItem
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if item.kind == "brief" {
        Text("AGENT-CREATED BRIEF").font(.caption.weight(.semibold)).tracking(1)
          .foregroundStyle(tokens.secondaryInk.color)
        Text("Written by an assistant. It may contain errors; check the sources.")
          .font(.footnote).foregroundStyle(tokens.secondaryInk.color)
        ForEach(
          item.sources.compactMap(URL.init(string:)).filter {
            ["http", "https"].contains($0.scheme ?? "")
          }.prefix(5), id: \.self
        ) { url in
          Link("Source · \(url.host ?? url.absoluteString)", destination: url).font(.footnote)
            .foregroundStyle(tokens.link.color)
        }
      }
      Text(item.title).font(.system(size: titleSize, weight: .medium, design: .serif))
        .accessibilityAddTraits(.isHeader)
      if let author = item.author {
        Text(author).font(.subheadline).foregroundStyle(tokens.secondaryInk.color)
      }
      if let source = item.sourceUrl, let url = URL(string: source),
        ["http", "https"].contains(url.scheme ?? "")
      {
        Link("View original · \(url.host ?? "source")", destination: url).font(.footnote)
          .foregroundStyle(tokens.link.color)
      }
      if let offline = state.store?.offlineState(item), offline != .ready {
        Text(offline.rawValue).font(.footnote).foregroundStyle(tokens.secondaryInk.color)
      }
    }
  }
}
struct SettingsView: View {
  @EnvironmentObject var state: AppState
  @Environment(\.dismiss) var dismiss
  @AppStorage("cellular") private var cellular = false
  @AppStorage("storageLimit") private var storageLimit = 512_000_000
  @AppStorage("appearance") private var appearance = ThemeTokens.defaultAppearance
  @Environment(\.themeTokens) private var tokens
  @State private var syncing = false
  @State private var confirmRemoveArchived = false
  /// Archived and finished articles with downloads, counted when Settings opens and after removal.
  @State private var archivedDownloads = 0
  @State private var diskUsage: Int64 = 0
  private func measureStorage() {
    archivedDownloads = state.archivedDownloads.count
    diskUsage = state.store?.diskUsage ?? 0
  }
  var body: some View {
    NavigationStack {
      Form {
        Section("Appearance") {
          Picker("Theme", selection: $appearance) {
            Text("Light").tag("light")
            Text("Sepia").tag("sepia")
            Text("Dark").tag("dark")
            Text("Black").tag("black")
            Text("System").tag("system")
          }
          Text(
            "Applies throughout PageStash. Sepia uses warm off-white pages with softer brown text; Black is Dark with true black pages; System follows your iPhone's Light or Dark setting. While reading, Aa also changes the theme and text size."
          )
          .font(.footnote).foregroundStyle(tokens.secondaryInk.color)
        }.readerRowBackground()
        if let message = state.sharingMessage {
          Section("Browser Sharing") { Text(message).font(.footnote) }.readerRowBackground()
        }
        Section("Downloads") {
          Toggle("Allow cellular downloads", isOn: $cellular).onChange(of: cellular) { _, _ in
            Task {
              await Downloads.shared.updateCellularPolicy()
              try? await state.sync(forceManifest: true)
            }
          }
          Picker("Storage limit", selection: $storageLimit) {
            Text("512 MB").tag(512_000_000)
            Text("1 GB").tag(1_000_000_000)
            Text("2 GB").tag(2_000_000_000)
          }
          Text("Used: \(ByteCountFormatter.string(fromByteCount: diskUsage, countStyle: .file))")
          Button("Remove Downloads of Archived and Finished Articles", role: .destructive) {
            confirmRemoveArchived = true
          }
          .disabled(archivedDownloads == 0)
          Text(
            "When storage is full, PageStash removes downloads of archived and finished articles, oldest first, before skipping new ones. Articles stay in your library and can download again."
          ).font(.footnote).foregroundStyle(tokens.secondaryInk.color)
        }.readerRowBackground()
        .onChange(of: storageLimit) { _, _ in
          // A larger limit may let waiting articles download now.
          Task { try? await state.sync(forceManifest: true) }
        }
        ReadingScreenSettings()
        ReadingContextSettings()
        Section("Background Refresh") {
          Text(
            UIApplication.shared.backgroundRefreshStatus == .available
              ? "Enabled in iOS" : "Restricted in iOS settings")
          Text(
            "iOS chooses when to refresh. Keep Background App Refresh enabled. Opening the app also checks for new items."
          ).font(.footnote).foregroundStyle(tokens.secondaryInk.color)
          Text("Last sync: \(state.lastSync)")
          Button {
            syncing = true
            Task {
              try? await state.sync(forceManifest: true)
              syncing = false
            }
          } label: {
            HStack {
              Text(syncing ? "Syncing…" : "Sync now")
              if syncing {
                Spacer()
                ProgressView()
              }
            }
          }.disabled(syncing)
        }.readerRowBackground()
        ListeningSettings()
        ChargingNotesSettings()
        PrepareForOfflineSettings()
        Section {
          NavigationLink("Assistant connections") { ConnectionsView() }
          NavigationLink("Account") { AccountView() }
        }.readerRowBackground()
      }.readerFormBackground().navigationTitle("Settings").toolbar {
        ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } }
      }
      // Downloads finish and get removed while Settings is open, so the figures stay current.
      .task {
        while !Task.isCancelled {
          measureStorage()
          try? await Task.sleep(for: .seconds(2))
        }
      }
      .confirmationDialog(
        "Remove downloads of \(archivedDownloads) archived and finished \(archivedDownloads == 1 ? "article" : "articles")?",
        isPresented: $confirmRemoveArchived, titleVisibility: .visible
      ) {
        Button("Remove Downloads", role: .destructive) {
          state.removeArchivedDownloads()
          measureStorage()
        }
      } message: {
        Text(
          "They stay in your library and can be downloaded again. Unfinished articles you move back to the Library download again automatically."
        )
      }
    }.readerTheme()
  }
}
struct ConnectionsView: View {
  @EnvironmentObject var state: AppState
  @Environment(\.themeTokens) private var tokens
  @State private var connections: [Connection] = []
  @State private var label = "Telegram assistant"
  @State private var newToken: String?
  @State private var error: String?
  /// Local switch positions while a change is in flight or just failed.
  @State private var sharing: [String: Bool] = [:]
  @State private var updating: Set<String> = []
  @State private var pendingRevoke: Connection?
  /// Counts list requests, so a slower, older response can't overwrite a newer one.
  @State private var reloads = 0
  var body: some View {
    Form {
      Section("Assistant Connections") {
        TextField("Credential label", text: $label)
        Button("Create API credential") {
          Task {
            do {
              if let api = state.api {
                let result: NewConnection = try await api.request(
                  "/v1/connections", method: "POST",
                  body: JSONSerialization.data(withJSONObject: ["label": label]))
                newToken = result.token
                await loadConnections()
              }
            } catch { self.error = error.localizedDescription }
          }
        }
        if let newToken {
          Text("Copy this credential now. It will not be shown again.").font(.footnote)
          Text(newToken).font(.caption.monospaced()).textSelection(.enabled)
          Button("Copy credential") { UIPasteboard.general.string = newToken }
        }
        ForEach(connections) { connection in
          VStack(alignment: .leading) {
            HStack {
              Text(connection.label)
              Spacer()
              Button("Revoke", role: .destructive) { pendingRevoke = connection }
                // Borderless, so only the button revokes: a default-style button in a Form
                // makes the whole row, including the switch's label, trigger it.
                .buttonStyle(.borderless)
                // Borderless takes the theme's ink, so restore the destructive color.
                .foregroundStyle(.red)
                .accessibilityLabel("Revoke \(connection.label)")
            }
            Toggle(
              "Share saved-article titles",
              isOn: Binding(
                get: { sharing[connection.id] ?? connection.interests ?? false },
                set: { on in Task { await setInterests(connection, on) } })
            )
            .font(.subheadline)
            // One request at a time per connection, so taps cannot land out of order.
            .disabled(updating.contains(connection.id))
            .accessibilityLabel("Share saved-article titles with \(connection.label)")
          }
        }
        if !connections.isEmpty {
          Text(
            "Sharing lets an assistant read the titles, links, sites and save times of your saved articles to suggest similar reading. It never sees article text, briefs or reading progress."
          ).font(.footnote).foregroundStyle(tokens.secondaryInk.color)
        }
        Text("MCP endpoint: \(state.backendURL)/mcp").font(.caption).textSelection(.enabled)
      }.readerRowBackground()
      if let error { Section { Text(error).foregroundStyle(.red) }.readerRowBackground() }
    }.readerFormBackground().navigationTitle("Assistant connections").task {
      await loadConnections()
    }
    .confirmationDialog(
      "Revoke “\(pendingRevoke?.label ?? "")”?",
      isPresented: Binding(
        get: { pendingRevoke != nil }, set: { if !$0 { pendingRevoke = nil } }),
      titleVisibility: .visible, presenting: pendingRevoke
    ) { connection in
      Button("Revoke", role: .destructive) { Task { await revoke(connection) } }
    } message: { _ in
      Text("Its credential stops working at once. To reconnect, create a new one.")
    }
  }
  private func revoke(_ connection: Connection) async {
    #if DEBUG
      if state.previewMode {
        connections.removeAll { $0.id == connection.id }
        return
      }
    #endif
    do {
      guard let api = state.api else { return }
      let _: OK = try await api.request("/v1/connections/\(connection.id)", method: "DELETE")
      await loadConnections()
    } catch { self.error = error.localizedDescription }
  }
  private func setInterests(_ connection: Connection, _ on: Bool) async {
    #if DEBUG
      if state.previewMode {
        sharing[connection.id] = on
        return
      }
    #endif
    guard let api = state.api, !updating.contains(connection.id) else { return }
    let previous = sharing[connection.id] ?? connection.interests ?? false
    // Show the new position at once; restore it if the server refuses.
    sharing[connection.id] = on
    updating.insert(connection.id)
    do {
      let _: OK = try await api.request(
        "/v1/connections/\(connection.id)", method: "PATCH",
        body: JSONSerialization.data(withJSONObject: ["interests": on]))
      error = nil
    } catch {
      sharing[connection.id] = previous
      self.error = error.localizedDescription
    }
    updating.remove(connection.id)
    await loadConnections()
  }
  private func loadConnections() async {
    #if DEBUG
      if state.previewMode {
        if connections.isEmpty {
          connections = [
            Connection(
              id: "preview-chief", label: "Chief", kind: "agent", expiresAt: "", interests: true),
            Connection(
              id: "preview-telegram", label: "Telegram assistant", kind: "agent", expiresAt: "",
              interests: false),
          ]
        }
        return
      }
    #endif
    reloads += 1
    let request = reloads
    do {
      if let api = state.api {
        let response: Connections = try await api.request("/v1/connections")
        guard request == reloads else { return }
        connections = response.connections
        // Server state wins once no change is in flight.
        sharing = sharing.filter { updating.contains($0.key) }
      }
    } catch { self.error = error.localizedDescription }
  }
}
struct AccountView: View {
  @EnvironmentObject var state: AppState
  @Environment(\.dismiss) private var dismiss
  @State private var confirmDelete = false
  @State private var error: String?
  @State private var reconnect = false
  var body: some View {
    Form {
      Section("Account") {
        Button("Sign in again") { reconnect = true }
        Button("Sign out", role: .destructive) {
          Task {
            await state.logout()
            dismiss()
          }
        }
        Button("Delete account and library", role: .destructive) { confirmDelete = true }
      }.readerRowBackground()
      if let error { Section { Text(error).foregroundStyle(.red) }.readerRowBackground() }
    }.readerFormBackground().navigationTitle("Account")
      .sheet(isPresented: $reconnect) {
        LoginView().onChange(of: state.session?.generation) { _, _ in reconnect = false }
          .readerTheme()
      }.confirmationDialog(
        "Permanently delete your account and all saved articles?", isPresented: $confirmDelete,
        titleVisibility: .visible
      ) {
        Button("Delete account", role: .destructive) {
          Task {
            do {
              try await state.deleteAccount()
              dismiss()
            } catch { self.error = error.localizedDescription }
          }
        }
      }
  }
}

/// Deleted items wait here, separate from Archive, until restored, deleted permanently, or purged
/// after 30 days.
struct TrashList: View {
  @EnvironmentObject var state: AppState
  @Environment(\.themeTokens) private var tokens
  @State private var pendingDelete: ReadingItem?
  @State private var confirmEmpty = false
  private var trashed: [ReadingItem] {
    state.items.filter(\.isTrashed).sorted { ($0.trashedAt ?? "") > ($1.trashedAt ?? "") }
  }
  private func restore(_ item: ReadingItem) {
    state.edit(item, ItemPatch(trashed: false))
  }
  var body: some View {
    List {
      if trashed.isEmpty {
        ContentUnavailableView(
          "Trash is empty", systemImage: "trash",
          description: Text("Deleted articles stay here for 30 days before they're removed.")
        ).listRowSeparator(.hidden).listRowBackground(tokens.nativePage)
      } else {
        Section {
          ForEach(trashed) { item in
            HStack(alignment: .center, spacing: 12) {
              ArticleRow(item: item)
              Spacer(minLength: 0)
              Button("Restore") { restore(item) }
                .buttonStyle(.borderless).font(.subheadline.weight(.semibold))
                .accessibilityLabel("Restore \(item.title)")
            }
            .listRowBackground(tokens.nativePage)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 20))
            .swipeActions(edge: .leading) {
              Button {
                restore(item)
              } label: {
                Label("Restore", systemImage: "arrow.uturn.backward")
              }.tint(.gray)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
              // Not `.destructive`: that role removes the row before the confirmation can be cancelled.
              Button {
                pendingDelete = item
              } label: {
                Label("Delete Permanently", systemImage: "trash.slash")
              }.tint(.red)
            }
            .contextMenu {
              Button {
                restore(item)
              } label: {
                Label("Restore", systemImage: "arrow.uturn.backward")
              }
              Button(role: .destructive) {
                pendingDelete = item
              } label: {
                Label("Delete Permanently", systemImage: "trash.slash")
              }
            }
          }
        } footer: {
          Text("Items are deleted permanently after 30 days in Trash.")
            .foregroundStyle(tokens.secondaryInk.color)
        }
      }
    }
    .listStyle(.plain)
    .scrollContentBackground(.hidden)
    .background(tokens.nativePage)
    .navigationTitle("Trash")
    .toolbar {
      if !trashed.isEmpty {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Empty", role: .destructive) { confirmEmpty = true }
            .accessibilityLabel("Empty Trash")
        }
      }
    }
    .confirmationDialog(
      "Delete “\(pendingDelete?.title ?? "")” permanently?",
      isPresented: Binding(
        get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
      titleVisibility: .visible, presenting: pendingDelete
    ) { item in
      Button("Delete Permanently", role: .destructive) {
        // Only if it is still in Trash: a sync may have restored it while the dialog was open.
        if let current = state.items.first(where: { $0.id == item.id && $0.isTrashed }) {
          state.edit(current, ItemPatch(deleted: true))
        }
      }
    } message: { _ in
      Text("This removes it from every device and can't be undone.")
    }
    .confirmationDialog(
      "Delete all \(trashed.count) items in Trash permanently?", isPresented: $confirmEmpty,
      titleVisibility: .visible
    ) {
      Button("Empty Trash", role: .destructive) {
        for item in trashed { state.edit(item, ItemPatch(deleted: true)) }
      }
    } message: {
      Text("They're removed from every device. This can't be undone.")
    }
  }
}

struct ImportsView: View {
  @EnvironmentObject var state: AppState
  @Environment(\.themeTokens) private var tokens
  @Environment(\.dismiss) private var dismiss
  @State private var retrying: Set<String> = []
  @Environment(\.openURL) private var openURL
  private var imports: [ReadingItem] { state.items.filter(\.needsImportReview) }
  private func sharedStatus(_ item: SharedSave) -> String {
    switch item.state {
    case .queued: return "Queued on this device · not submitted yet"
    case .sending: return "Submitting · result not confirmed"
    case .authenticationRequired: return "Sign-in required · not sent with the current sign-in"
    case .rejected: return "Request could not be accepted"
    case .accepted:
      return item.serverStatus == "ready"
        ? "Prepared on server · download not verified"
        : item.serverStatus == "bookmark"
          ? "Preparation failed · refresh for details" : "Submitted · waiting for preparation"
    }
  }
  var body: some View {
    NavigationStack {
      List {
        if imports.isEmpty && state.sharedSaves.isEmpty {
          ContentUnavailableView(
            "No pending imports", systemImage: "checkmark.circle",
            description: Text("Prepared articles appear in Library."))
        }
        ForEach(state.sharedSaves) { item in
          VStack(alignment: .leading, spacing: 8) {
            Text(item.url.absoluteString).font(.headline).lineLimit(3)
            Text(sharedStatus(item)).font(.subheadline).foregroundStyle(tokens.secondaryInk.color)
            if let error = item.error { Text(error).font(.callout) }
            if item.state != .accepted && item.state != .sending {
              // Borderless, so only the button retries, not a tap anywhere in the row.
              Button("Retry with current sign-in") { Task { await state.retrySharedSave(item) } }
                .buttonStyle(.borderless)
            }
            if item.state == .authenticationRequired {
              Text(
                "Use Account → Sign in again, then Retry. The old sign-in's links are never sent automatically with a new credential."
              ).font(.caption).foregroundStyle(tokens.secondaryInk.color)
            }
          }.padding(.vertical, 8).readerRowBackground()
            .swipeActions {
              Button("Remove", role: .destructive) { state.removeSharedSave(item.id) }
            }
        }
        ForEach(imports) { item in
          VStack(alignment: .leading, spacing: 8) {
            Text(item.title).font(.headline)
            if let source = item.sourceUrl {
              Text(source).font(.caption).foregroundStyle(tokens.secondaryInk.color).lineLimit(2)
            }
            Label(
              item.status == "bookmark" ? "Couldn't prepare" : "Preparing · not saved yet",
              systemImage: item.status == "bookmark" ? "exclamationmark.triangle" : "clock"
            )
            .font(.subheadline).foregroundStyle(tokens.secondaryInk.color)
            if let error = item.error { Text(String(error.prefix(240))).font(.callout) }
            if item.hasPreparedContent {
              Text("Your earlier readable copy is still in Library.").font(.caption)
            }
            if item.status == "bookmark", item.sourceUrl != nil {
              HStack(spacing: 20) {
                if item.sourceUrl != nil {
                  Button(retrying.contains(item.id) ? "Retrying…" : "Retry") {
                    retrying.insert(item.id)
                    Task {
                      await state.retryImport(item)
                      retrying.remove(item.id)
                    }
                  }.disabled(retrying.contains(item.id))
                }
                // The page may still read fine in Safari when preparation failed.
                if let link = item.webURL {
                  Button("Open Original") { openURL(link) }
                    .accessibilityLabel("Open original page for \(item.title)")
                }
              }
              .buttonStyle(.borderless).frame(minHeight: 44)
            }
          }.padding(.vertical, 8).readerRowBackground()
            .swipeActions {
              Button("Move to Trash", role: .destructive) {
                state.edit(item, ItemPatch(trashed: true))
              }
            }
        }
      }.listStyle(.insetGrouped).readerFormBackground()
        .refreshable { try? await state.sync(forceManifest: true) }
        .navigationTitle("Imports").toolbar {
          ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } }
        }
    }.readerTheme()
  }
}
