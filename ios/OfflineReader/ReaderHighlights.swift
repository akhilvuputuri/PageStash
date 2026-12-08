import Combine
import ReaderCore
import UIKit
import WebKit

// Highlights and notes in the reader (8 December 2026): the selection menu's Highlight and Add
// Note, painting highlights with the CSS Custom Highlight API, the menu a tapped highlight opens,
// and the page script behind them. Anchoring, re-finding, merging and the Markdown export are in
// ReaderCore (`HighlightAnchoring`, `HighlightExport`); storage is `LocalStore`. The sheets are in
// HighlightViews.swift. Device-only: nothing is synced.
//
// Page JavaScript is off in the reader, so everything runs through `evaluateJavaScript`, as
// Listen's spoken-sentence highlight does (ListeningViews.swift). The page script indexes the
// article's text without whitespace, the same way Listen's does, and sends it to Swift once per
// page load; Swift finds each saved highlight in it and sends back the spans to paint. The CSS
// Custom Highlight API needs iOS 17.2: on iOS 17.0 and 17.1 highlights are still saved, listed,
// exported and jumped to, but not drawn in the article, and tapping text opens no highlight menu.

/// The reader's highlights for one article and the page that shows them.
@MainActor final class ReaderHighlighter: ObservableObject {
  /// The article's highlights in reading order.
  @Published private(set) var highlights: [Highlight] = []
  /// Where each highlight is in the loaded page; highlights not in this version are absent.
  @Published private(set) var spans: [String: HighlightAnchoring.Span] = [:]
  /// Whether the page can draw highlights (CSS Custom Highlight API); nil until a page reports.
  @Published private(set) var canPaint: Bool?
  @Published private(set) var articleNote = ""
  /// The highlight whose note is being written, from the tap menu or Add Note.
  @Published var noteEditor: Highlight?
  @Published var showsList = false
  @Published var failure: String?
  private(set) var itemID = ""
  private var store: LocalStore?
  private weak var web: WKWebView?
  /// The page's indexed text, as the page script last sent it.
  private var page: [UInt16]?
  /// False while a translation shows: the page's text isn't the article's then.
  private var showingOriginal = true
  private var translation: AnyCancellable?
  /// Where Remove registers its Undo: the reader's, as Done Reading uses.
  weak var undoManager: UndoManager?
  /// Space under the reader's bars, for scrolling a highlight into view.
  var insets = (top: 0.0, bottom: 0.0)
  /// A cited passage to show once the page's text is in and its saved position restored.
  private var citation: CitedPassageRequest?
  private var citedSpan: HighlightAnchoring.Span?
  private var citationShown = false
  /// Set when the reader finished putting the page at its saved position (ArticleWebView).
  private var positionRestored = false
  /// Shown over the article when a cited passage isn't in this version of it.
  @Published var citationNotice: String?
  /// The selection menu's Explain, for the sheet (ReaderLookup.swift, 8 December 2026).
  @Published var lookup: QuickLookupRequest?

  func prepare(itemID: String, store: LocalStore?, translator: ReaderTranslator) {
    prepare(itemID: itemID, store: store, phases: translator.$phase.eraseToAnyPublisher())
  }

  /// `phases` is the translator's phase. Its changes are handled on the next main-queue turn:
  /// `@Published` sends before the value is set, and Show Original sets the phase before it sends
  /// the script that puts the original nodes back, so drawing at once would make ranges in nodes
  /// that are still detached. Waiting a turn queues the redraw behind that script (update after
  /// review, 8 December 2026).
  func prepare(
    itemID: String, store: LocalStore?, phases: AnyPublisher<ReaderTranslator.Phase, Never>
  ) {
    self.store = store
    translation = phases.receive(on: DispatchQueue.main).sink { [weak self] phase in
      guard let self else { return }
      let original: Bool
      switch phase {
      case .original, .failed: original = true
      case .translating, .translated: original = false
      }
      guard original != self.showingOriginal else { return }
      self.showingOriginal = original
      // Show Original puts the original text nodes back; the highlights' old ranges collapsed
      // when the translation replaced them, so draw them again.
      if original { self.paint() }
    }
    guard itemID != self.itemID else { return }
    self.itemID = itemID
    citation = Self.takeCitation(for: itemID)
    highlights = (try? store?.highlights(itemID)) ?? []
    articleNote = (try? store?.articleNote(itemID)) ?? ""
    relocate()
  }

  func attach(_ web: WKWebView) { self.web = web }

  /// The article (re)loaded in the web view: read its text and draw the highlights.
  func pageLoaded() {
    page = nil
    spans = [:]
    citedSpan = nil
    positionRestored = false
    run(["mode": "text"]) { [weak self] value in
      guard let self, let result = value as? [String: Any], let text = result["text"] as? String
      else { return }
      self.page = Array(text.utf16)
      self.canPaint = (result["paints"] as? Bool) ?? false
      self.relocate()
    }
  }

  func highlight(_ id: String) -> Highlight? { highlights.first { $0.id == id } }
  func isLocated(_ id: String) -> Bool { spans[id] != nil }
  /// Highlight and Add Note are offered while the original text shows.
  var canHighlightSelection: Bool { showingOriginal && page != nil && !itemID.isEmpty }

  // MARK: Changes

  /// Highlights the page's selection, joining any highlights it overlaps or touches.
  func highlightSelection(addingNote: Bool) {
    guard canHighlightSelection else { return }
    run(["mode": "selection"]) { [weak self] value in
      guard let self, let page = self.page, let result = value as? [String: Any],
        let start = (result["start"] as? NSNumber)?.intValue,
        let end = (result["end"] as? NSNumber)?.intValue, let text = result["text"] as? String,
        start >= 0, end <= page.count, start < end
      else { return }
      let selected = HighlightAnchoring.Span(start: start, end: end)
      let merge = HighlightAnchoring.merge(selected, with: self.spans)
      guard merge.span != selected else {
        return self.save(text, merge.span, replacing: merge.replaced, page, addingNote: addingNote)
      }
      self.run(["mode": "textOf", "start": merge.span.start, "end": merge.span.end]) {
        [weak self] value in
        self?.save(
          (value as? String) ?? text, merge.span, replacing: merge.replaced, page,
          addingNote: addingNote)
      }
    }
  }

  private func save(
    _ quote: String, _ span: HighlightAnchoring.Span, replacing replaced: [String],
    _ page: [UInt16], addingNote: Bool
  ) {
    let merged = highlights.filter { replaced.contains($0.id) }
    let now = Date()
    let highlight = HighlightAnchoring.highlight(
      id: UUID().uuidString, itemId: itemID, quote: quote, span: span, page: page,
      note: HighlightAnchoring.combinedNote(merged.map(\.note)),
      createdAt: merged.map(\.createdAt).min() ?? now, updatedAt: now)
    do {
      guard let store else { throw ReaderError.missingItem }
      try store.saveHighlight(highlight, replacing: replaced)
    } catch {
      failure = "Couldn't save the highlight on this iPhone."
      return
    }
    for id in replaced { spans[id] = nil }
    spans[highlight.id] = span
    setHighlights(highlights.filter { !replaced.contains($0.id) } + [highlight])
    paint()
    UIAccessibility.post(notification: .announcement, argument: "Highlighted")
    if addingNote { noteEditor = highlight }
  }

  /// Removes a highlight; the reader's Undo puts it back.
  func remove(_ id: String) {
    guard let highlight = highlight(id) else { return }
    do {
      try store?.deleteHighlight(id)
    } catch {
      failure = "Couldn't remove the highlight."
      return
    }
    spans[id] = nil
    setHighlights(highlights.filter { $0.id != id })
    paint()
    let undo = undoManager
    undo?.registerUndo(withTarget: self) { $0.restore(highlight) }
    undo?.setActionName("Remove Highlight")
  }

  private func restore(_ highlight: Highlight) {
    guard (try? store?.saveHighlight(highlight)) != nil else { return }
    if let page, let span = HighlightAnchoring.locate(highlight, in: page) {
      spans[highlight.id] = span
    }
    setHighlights(highlights.filter { $0.id != highlight.id } + [highlight])
    paint()
  }

  func saveNote(_ note: String, for id: String) {
    guard var highlight = highlight(id) else { return }
    let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
    highlight.note = text.isEmpty ? nil : text
    highlight.updatedAt = Date()
    do {
      try store?.saveHighlight(highlight)
    } catch {
      failure = "Couldn't save the note."
      return
    }
    setHighlights(highlights.map { $0.id == id ? highlight : $0 })
  }

  func saveArticleNote(_ note: String) {
    guard note != articleNote else { return }
    do {
      try store?.saveArticleNote(note, for: itemID)
      articleNote = note
    } catch {
      failure = "Couldn't save the article note."
    }
  }

  func copy(_ id: String) {
    guard let highlight = highlight(id) else { return }
    UIPasteboard.general.string = highlight.quote
  }

  /// Scrolls the article so the highlight sits a quarter of the way down the screen.
  func jump(to id: String) {
    guard spans[id] != nil else { return }
    run([
      "mode": "scroll", "id": id, "top": insets.top, "bottom": insets.bottom,
      "smooth": !UIAccessibility.isReduceMotionEnabled,
    ])
  }

  // MARK: Cited passage

  /// The passage an Ask Your Library source cited, for the next reader that opens its article.
  /// Kept only briefly, like `AppState`'s pending open, so it can't apply to a much later open.
  struct CitedPassageRequest {
    let itemID: String
    let passage: String
    let answer: String
    let until: Date
  }
  private static var pendingCitation: CitedPassageRequest?

  /// Asks the next reader of `itemID` to open at `passage` (8 December 2026).
  static func requestCitation(itemID: String, passage: String, answer: String) {
    pendingCitation = CitedPassageRequest(
      itemID: itemID, passage: passage, answer: answer, until: Date().addingTimeInterval(30))
  }

  private static func takeCitation(for itemID: String) -> CitedPassageRequest? {
    guard let pending = pendingCitation, pending.itemID == itemID else { return nil }
    pendingCitation = nil
    return pending.until > Date() ? pending : nil
  }

  /// The reader finished putting the page at its saved position: the cited passage, if found,
  /// can be shown now without the restore moving it away again.
  func restoredPosition() {
    positionRestored = true
    showCitation()
  }

  private func locateCitation(in page: [UInt16]) {
    guard let citation, !citationShown, citedSpan == nil else { return }
    citedSpan = CitedPassage.locate(passage: citation.passage, answer: citation.answer, in: page)
    if citedSpan == nil {
      self.citation = nil
      citationNotice =
        "Couldn't find the cited passage in this version of the article, so it's open where you left off."
      UIAccessibility.post(notification: .announcement, argument: citationNotice)
    }
    showCitation()
  }

  /// Scrolls to the cited passage and draws it for a few seconds, once per opening.
  private func showCitation() {
    guard let span = citedSpan, positionRestored, showingOriginal, !citationShown else { return }
    citationShown = true
    citation = nil
    run([
      "mode": "cite", "start": span.start, "end": span.end, "top": insets.top,
      "bottom": insets.bottom, "smooth": !UIAccessibility.isReduceMotionEnabled,
    ])
    UIAccessibility.post(notification: .announcement, argument: "Showing the cited passage")
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
      self?.run(["mode": "cite"])
    }
  }

  // MARK: Export

  func markdown(for item: ReadingItem, note: String) -> String {
    HighlightExport.markdown(
      title: item.title, source: item.webURL, saved: ArticleFilters.savedDate(item.capturedAt),
      note: note, highlights: highlights)
  }

  /// Writes the Markdown to a temporary file named after the article, for the share sheet.
  func exportFile(_ markdown: String, title: String) throws -> URL {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("Highlights", isDirectory: true)
      .appendingPathComponent(itemID, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent(HighlightExport.filename(title))
    try Data(markdown.utf8).write(to: file, options: .atomic)
    return file
  }

  // MARK: The page

  private func setHighlights(_ list: [Highlight]) {
    highlights = HighlightAnchoring.ordered(list, spans: spans, length: page?.count ?? 0)
  }

  private func relocate() {
    guard let page else { return }
    spans = HighlightAnchoring.locate(highlights, in: page)
    setHighlights(highlights)
    paint()
    locateCitation(in: page)
  }

  private func paint() {
    guard page != nil, showingOriginal else { return }
    run([
      "mode": "paint",
      "spans": highlights.compactMap { highlight in
        spans[highlight.id].map { [highlight.id, $0.start, $0.end] as [Any] }
      },
    ])
  }

  /// Whether a tap at `point` (in the web view) landed on a drawn highlight. `claim` decides
  /// whether the tap is still free to open the menu (it isn't if it opened a link).
  func hit(at point: CGPoint, in web: ReaderWebView, claim: @escaping () -> Bool) {
    guard canPaint == true, showingOriginal, !spans.isEmpty else { return }
    let scale = max(web.scrollView.zoomScale, 0.01)
    run(["mode": "hit", "x": point.x / scale, "y": point.y / scale]) { [weak web] value in
      guard let id = value as? String, let web, claim() else { return }
      web.showHighlightMenu(id, at: point)
    }
  }

  private func run(_ parameters: [String: Any], _ done: ((Any?) -> Void)? = nil) {
    guard let web, !web.isLoading else {
      done?(nil)
      return
    }
    web.evaluateJavaScript(Self.script(parameters)) { value, _ in done?(value) }
  }

  /// The page side. `text` (re)builds the index: the page's text nodes outside the reader's header
  /// and footer, whitespace removed, with each character's node and offset. `paint` turns spans
  /// of that text into ranges and draws them; `selection` measures the selection in the same
  /// text and clears it; `textOf` reads a span's text as shown; `scroll` brings a highlight into
  /// view; `hit` names the highlight under a point, but not on a link or an image; `cite` draws
  /// and scrolls to a cited passage, or clears it.
  static func script(_ parameters: [String: Any]) -> String {
    let json = String(
      decoding: (try? JSONSerialization.data(withJSONObject: parameters)) ?? Data("{}".utf8),
      as: UTF8.self)
    return """
      (() => {
      const p = \(json);
      const body = document.body; if (!body) return null;
      const K = Symbol.for('OfflineReader.highlights');
      let m = window[K];
      if (p.mode === 'text' || !m) {
        const skip = [window[Symbol.for('OfflineReader.articleHeader')], window[Symbol.for('OfflineReader.articleFooter')]].filter(Boolean);
        const walker = document.createTreeWalker(body, NodeFilter.SHOW_TEXT, {acceptNode: n => skip.some(s => s.contains(n)) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT});
        m = {nodes: [], node: [], offset: [], text: '', marks: []};
        const parts = [];
        for (let n = walker.nextNode(); n; n = walker.nextNode()) {
          const v = n.nodeValue; const at = m.nodes.length; m.nodes.push(n);
          for (let i = 0; i < v.length; i++) { const c = v[i]; if (/\\s/.test(c)) continue; parts.push(c); m.node.push(at); m.offset.push(i); }
        }
        m.text = parts.join(''); window[K] = m;
      }
      const len = m.node.length;
      const registry = window.CSS && CSS.highlights && window.Highlight ? CSS.highlights : null;
      if (p.mode === 'text') return {text: m.text, paints: !!registry};
      const valid = (s, e) => Number.isInteger(s) && Number.isInteger(e) && s >= 0 && e <= len && s < e;
      const charRange = (s, e) => { const r = document.createRange(); r.setStart(m.nodes[m.node[s]], m.offset[s]); r.setEnd(m.nodes[m.node[e - 1]], m.offset[e - 1] + 1); return r; };
      if (p.mode === 'paint') {
        if (!document.getElementById('reader-highlight-style') && document.head) {
          const style = document.createElement('style'); style.id = 'reader-highlight-style';
          style.textContent = '::highlight(reader-highlight){background-color:rgba(255,196,0,0.38);}';
          document.head.append(style);
        }
        m.marks = p.spans.filter(([id, s, e]) => valid(s, e)).map(([id, s, e]) => [id, charRange(s, e)]);
        if (registry) { if (m.marks.length) registry.set('reader-highlight', new Highlight(...m.marks.map(x => x[1]))); else registry.delete('reader-highlight'); }
        return m.marks.length;
      }
      if (p.mode === 'selection') {
        const sel = window.getSelection();
        if (!sel || !sel.rangeCount || sel.isCollapsed || !len) return null;
        const r = sel.getRangeAt(0);
        const cmp = (node, offset) => { try { return r.comparePoint(node, offset); } catch (e) { return -1; } };
        let lo = 0, hi = len;
        while (lo < hi) { const mid = (lo + hi) >> 1; if (cmp(m.nodes[m.node[mid]], m.offset[mid]) < 0) lo = mid + 1; else hi = mid; }
        const start = lo;
        hi = len;
        while (lo < hi) { const mid = (lo + hi) >> 1; if (cmp(m.nodes[m.node[mid]], m.offset[mid] + 1) > 0) hi = mid; else lo = mid + 1; }
        const end = lo;
        if (!valid(start, end)) return null;
        sel.removeAllRanges();
        return {start, end, text: charRange(start, end).toString()};
      }
      if (p.mode === 'textOf') return valid(p.start, p.end) ? charRange(p.start, p.end).toString() : null;
      if (p.mode === 'scroll') {
        const mark = m.marks.find(x => x[0] === p.id); if (!mark) return false;
        const r = mark[1].getBoundingClientRect();
        const top = p.top, bottom = window.innerHeight - p.bottom;
        window.scrollTo({top: Math.max(0, window.scrollY + r.top - (top + (bottom - top) * 0.25)), behavior: p.smooth ? 'smooth' : 'auto'});
        return true;
      }
      if (p.mode === 'cite') {
        // The cited passage, drawn apart from the reader's own highlights and scrolled to a
        // quarter of the way down; without a span, clears it.
        if (!document.getElementById('reader-cited-style') && document.head) {
          const style = document.createElement('style'); style.id = 'reader-cited-style';
          style.textContent = '::highlight(reader-cited){background-color:rgba(10,132,255,0.3);}';
          document.head.append(style);
        }
        if (!valid(p.start, p.end)) { if (registry) registry.delete('reader-cited'); return false; }
        const range = charRange(p.start, p.end);
        if (registry) registry.set('reader-cited', new Highlight(range));
        const r = range.getBoundingClientRect();
        const top = p.top, bottom = window.innerHeight - p.bottom;
        window.scrollTo({top: Math.max(0, window.scrollY + r.top - (top + (bottom - top) * 0.25)), behavior: p.smooth ? 'smooth' : 'auto'});
        return true;
      }
      if (p.mode === 'hit') {
        // A tap on a link opens the link, never the highlight's menu.
        const target = document.elementFromPoint(p.x, p.y);
        // So does a tap on an image, which opens the image viewer (8 December 2026).
        if (target && (target.closest('a[href]') || target.closest('img'))) return null;
        for (const [id, range] of m.marks) {
          for (const b of range.getClientRects()) {
            if (p.x >= b.left - 2 && p.x <= b.right + 2 && p.y >= b.top - 2 && p.y <= b.bottom + 2) return id;
          }
        }
        return null;
      }
      return null;
      })();
      """
  }
}

/// The reader's web view: adds Highlight, Add Note and Explain to the text selection menu, and
/// shows a tapped highlight's menu.
final class ReaderWebView: WKWebView {
  weak var highlighter: ReaderHighlighter? {
    didSet { menuDelegate.highlighter = highlighter }
  }
  private let menuDelegate = HighlightMenuDelegate()
  private lazy var highlightMenu: UIEditMenuInteraction = {
    let interaction = UIEditMenuInteraction(delegate: menuDelegate)
    addInteraction(interaction)
    return interaction
  }()

  override func buildMenu(with builder: UIMenuBuilder) {
    super.buildMenu(with: builder)
    guard builder.system == .context else { return }
    let actions = selectionActions(
      aiEnabled: AIFeatures.isEnabled(), availability: AppState.shared.localAI.availability)
    guard !actions.isEmpty else { return }
    builder.insertChild(UIMenu(options: .displayInline, children: actions), atStartOfMenu: .root)
  }

  /// Highlight and Add Note while the original text shows; Explain while AI features are on
  /// (`QuickLookup.offersExplain`). The system's own items, Look Up among them, follow.
  func selectionActions(aiEnabled: Bool, availability: LocalModelAvailability) -> [UIAction] {
    guard let highlighter else { return [] }
    var actions: [UIAction] = []
    if highlighter.canHighlightSelection {
      actions.append(
        UIAction(title: "Highlight", image: UIImage(systemName: "highlighter")) {
          [weak highlighter] _ in highlighter?.highlightSelection(addingNote: false)
        })
      actions.append(
        UIAction(title: "Add Note", image: UIImage(systemName: "note.text.badge.plus")) {
          [weak highlighter] _ in highlighter?.highlightSelection(addingNote: true)
        })
    }
    if QuickLookup.offersExplain(aiEnabled: aiEnabled, availability: availability) {
      actions.append(
        UIAction(title: "Explain", image: UIImage(systemName: "sparkles")) { [weak self] _ in
          self?.explainSelection()
        })
    }
    return actions
  }

  /// A tap in the article: if it landed on a highlight and `claim` agrees, show its menu.
  func highlightTapped(at point: CGPoint, claim: @escaping () -> Bool) {
    highlighter?.hit(at: point, in: self, claim: claim)
  }

  func showHighlightMenu(_ id: String, at point: CGPoint) {
    highlightMenu.presentEditMenu(
      with: UIEditMenuConfiguration(identifier: id as NSString, sourcePoint: point))
  }
}

/// Copy, Edit Note (or Add Note) and Remove for a tapped highlight.
final class HighlightMenuDelegate: NSObject, UIEditMenuInteractionDelegate {
  weak var highlighter: ReaderHighlighter?
  func editMenuInteraction(
    _ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
    suggestedActions: [UIMenuElement]
  ) -> UIMenu? {
    // UIKit calls this on the main thread; the protocol isn't marked main-actor in every SDK.
    MainActor.assumeIsolated { menu(for: configuration) }
  }
  @MainActor private func menu(for configuration: UIEditMenuConfiguration) -> UIMenu? {
    guard let id = configuration.identifier as? String, let highlighter,
      let highlight = highlighter.highlight(id)
    else { return nil }
    return UIMenu(children: [
      UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { [weak highlighter] _ in
        highlighter?.copy(id)
      },
      UIAction(
        title: highlight.trimmedNote == nil ? "Add Note" : "Edit Note",
        image: UIImage(systemName: "note.text")
      ) { [weak highlighter] _ in
        highlighter?.noteEditor = highlighter?.highlight(id)
      },
      UIAction(
        title: "Remove", image: UIImage(systemName: "trash"), attributes: .destructive
      ) { [weak highlighter] _ in
        highlighter?.remove(id)
      },
    ])
  }
}
