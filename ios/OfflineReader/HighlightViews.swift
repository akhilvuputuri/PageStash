import ReaderCore
import SwiftUI

// Highlights and notes, SwiftUI side (8 December 2026): the reader menu's Highlights and Notes
// item, the per-article sheet (article note, highlights in reading order, jump, Markdown export)
// and the note editor. The page side and the state are in ReaderHighlights.swift.

/// The colour of a highlight's marker in lists; the page draws the same yellow, translucent.
private let highlightMarker = Color(red: 1, green: 0.77, blue: 0)

extension View {
  /// Loads the article's highlights, keeps the highlighter told about the reader's bars, and
  /// hosts the highlights sheet and note editor.
  func readerHighlights(
    _ highlighter: ReaderHighlighter, item: ReadingItem, store: LocalStore?,
    translator: ReaderTranslator, insets: EdgeInsets
  ) -> some View {
    modifier(
      ReaderHighlightSupport(
        highlighter: highlighter, item: item, store: store, translator: translator, insets: insets))
  }
}

private struct ReaderHighlightSupport: ViewModifier {
  let highlighter: ReaderHighlighter
  let item: ReadingItem
  let store: LocalStore?
  let translator: ReaderTranslator
  let insets: EdgeInsets
  /// The reader's, as Done Reading uses: Remove registers its Undo here.
  @Environment(\.undoManager) private var undoManager
  func body(content: Content) -> some View {
    content
      .background(HighlightPresenter(highlighter: highlighter, item: item))
      .overlay(alignment: .top) { CitedPassageNotice(highlighter: highlighter) }
      .task(id: item.id) {
        highlighter.prepare(itemID: item.id, store: store, translator: translator)
      }
      .onAppear {
        highlighter.insets = (insets.top, insets.bottom)
        highlighter.undoManager = undoManager
      }
      .onChange(of: insets) { _, value in highlighter.insets = (value.top, value.bottom) }
  }
}

/// Under the reader's top bar when an Ask Your Library source's cited passage isn't in the
/// article (8 December 2026). It stays until dismissed, like the translation banner's messages.
private struct CitedPassageNotice: View {
  @ObservedObject var highlighter: ReaderHighlighter
  @Environment(\.themeTokens) private var tokens
  var body: some View {
    if let notice = highlighter.citationNotice {
      HStack(spacing: 8) {
        Label(notice, systemImage: "text.magnifyingglass")
          .font(.footnote)
          .foregroundStyle(tokens.ink.color)
          .frame(maxWidth: .infinity, alignment: .leading)
        Button("OK") { highlighter.citationNotice = nil }
          .font(.footnote.weight(.semibold))
          .frame(minWidth: 44, minHeight: 44)
          .accessibilityHint("Dismisses this message")
      }
      .padding(.leading, 16).padding(.trailing, 12)
      .background(.thickMaterial, in: .rect(cornerRadius: 22))
      .padding(.horizontal)
      .padding(.top, 8)
    }
  }
}

/// Presents the highlighter's sheets from behind the article, so their state changes don't
/// re-render the web view.
private struct HighlightPresenter: View {
  @ObservedObject var highlighter: ReaderHighlighter
  let item: ReadingItem
  var body: some View {
    Color.clear
      .sheet(item: $highlighter.noteEditor) { highlight in
        HighlightNoteEditor(quote: highlight.quote, note: highlight.note ?? "") {
          highlighter.saveNote($0, for: highlight.id)
        }
      }
      .sheet(isPresented: $highlighter.showsList) {
        HighlightsSheet(highlighter: highlighter, item: item)
      }
      .sheet(item: $highlighter.lookup) { QuickLookupSheet(request: $0, title: item.title) }
      .alert(
        "Couldn't Save",
        isPresented: Binding(
          get: { highlighter.failure != nil }, set: { if !$0 { highlighter.failure = nil } })
      ) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(highlighter.failure ?? "")
      }
  }
}

/// The reader menu's entry to the highlights sheet.
struct ReaderHighlightsMenuItem: View {
  @ObservedObject var highlighter: ReaderHighlighter
  var body: some View {
    Button {
      highlighter.showsList = true
    } label: {
      Label {
        Text("Highlights and Notes")
        if !highlighter.highlights.isEmpty {
          Text(
            highlighter.highlights.count == 1
              ? "1 highlight" : "\(highlighter.highlights.count) highlights")
        }
      } icon: {
        Image(systemName: "highlighter")
      }
    }
  }
}

/// One article's note and highlights, with Markdown export.
struct HighlightsSheet: View {
  @ObservedObject var highlighter: ReaderHighlighter
  let item: ReadingItem
  @Environment(\.dismiss) private var dismiss
  @Environment(\.themeTokens) private var tokens
  @State private var articleNote = ""
  @State private var editing: Highlight?
  @State private var exportFile: URL?
  var body: some View {
    let markdown = highlighter.markdown(for: item, note: articleNote)
    NavigationStack {
      List {
        Section {
          TextField("A note on the whole article", text: $articleNote, axis: .vertical)
            .lineLimit(2...8)
        } header: {
          Text("Article Note")
        }.readerRowBackground()
        HighlightListSection(highlighter: highlighter, editing: $editing) { id in
          dismiss()
          highlighter.jump(to: id)
        }
      }
      .readerFormBackground()
      .navigationTitle("Highlights and Notes")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } }
        ToolbarItem(placement: .primaryAction) {
          if let exportFile {
            ShareLink(item: exportFile) {
              Label("Export as Markdown", systemImage: "square.and.arrow.up")
            }
          }
        }
      }
      .sheet(item: $editing) { highlight in
        HighlightNoteEditor(quote: highlight.quote, note: highlight.note ?? "") {
          highlighter.saveNote($0, for: highlight.id)
        }
      }
    }
    .readerTheme()
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
    .onAppear { articleNote = highlighter.articleNote }
    .onChange(of: articleNote) { _, note in highlighter.saveArticleNote(note) }
    .task(id: markdown) { exportFile = try? highlighter.exportFile(markdown, title: item.title) }
  }
}

/// The highlights, in reading order, each opening its place in the article.
private struct HighlightListSection: View {
  @ObservedObject var highlighter: ReaderHighlighter
  @Binding var editing: Highlight?
  let jump: (String) -> Void
  @Environment(\.themeTokens) private var tokens
  var body: some View {
    Section {
      if highlighter.highlights.isEmpty {
        Text("Select text in the article, then choose Highlight or Add Note.")
          .foregroundStyle(tokens.secondaryInk.color)
      }
      ForEach(highlighter.highlights) { highlight in
        HighlightRow(
          highlight: highlight, located: highlighter.isLocated(highlight.id),
          jump: { jump(highlight.id) }
        )
        .swipeActions(edge: .trailing) {
          Button(role: .destructive) {
            highlighter.remove(highlight.id)
          } label: {
            Label("Remove", systemImage: "trash")
          }
          Button {
            editing = highlight
          } label: {
            Label(highlight.trimmedNote == nil ? "Add Note" : "Edit Note", systemImage: "note.text")
          }
        }
        .contextMenu {
          Button {
            highlighter.copy(highlight.id)
          } label: {
            Label("Copy", systemImage: "doc.on.doc")
          }
          Button {
            editing = highlight
          } label: {
            Label(highlight.trimmedNote == nil ? "Add Note" : "Edit Note", systemImage: "note.text")
          }
          Button(role: .destructive) {
            highlighter.remove(highlight.id)
          } label: {
            Label("Remove", systemImage: "trash")
          }
        }
      }
    } header: {
      Text("Highlights")
    } footer: {
      if highlighter.canPaint == false {
        Text(
          "Highlights are saved and listed here. Showing them in the article needs iOS 17.2 or later."
        )
        .foregroundStyle(tokens.secondaryInk.color)
      }
    }.readerRowBackground()
  }
}

private struct HighlightRow: View {
  let highlight: Highlight
  let located: Bool
  let jump: () -> Void
  @Environment(\.themeTokens) private var tokens
  var body: some View {
    if located {
      Button(action: jump) { content }
        .foregroundStyle(tokens.ink.color)
        .accessibilityHint("Shows it in the article")
    } else {
      content
    }
  }
  private var content: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(highlight.quote).lineLimit(6)
      if let note = highlight.trimmedNote {
        Text(note).font(.subheadline).foregroundStyle(tokens.secondaryInk.color)
      }
      if !located {
        Text("Not found in this version of the article")
          .font(.footnote).foregroundStyle(tokens.secondaryInk.color)
      }
    }
    .padding(.leading, 12)
    .overlay(alignment: .leading) {
      Capsule().fill(highlightMarker).frame(width: 3).accessibilityHidden(true)
    }
    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

/// Writes or edits a highlight's note. Swiping down doesn't discard a changed note.
struct HighlightNoteEditor: View {
  let quote: String
  let original: String
  let save: (String) -> Void
  @State private var note: String
  @FocusState private var focused: Bool
  @Environment(\.dismiss) private var dismiss
  @Environment(\.themeTokens) private var tokens
  init(quote: String, note: String, save: @escaping (String) -> Void) {
    self.quote = quote
    self.original = note
    self.save = save
    _note = State(initialValue: note)
  }
  var body: some View {
    NavigationStack {
      Form {
        Section {
          Text(quote).lineLimit(5).foregroundStyle(tokens.secondaryInk.color)
        }.readerRowBackground()
        Section {
          TextField("Note", text: $note, axis: .vertical).lineLimit(4...12).focused($focused)
        }.readerRowBackground()
      }
      .readerFormBackground()
      .navigationTitle("Note")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            save(note)
            dismiss()
          }.fontWeight(.semibold)
        }
      }
      .onAppear { focused = true }
    }
    .readerTheme()
    .presentationDetents([.medium, .large])
    .interactiveDismissDisabled(note != original)
  }
}
