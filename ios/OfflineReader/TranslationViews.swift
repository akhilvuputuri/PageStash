import ReaderCore
import SwiftUI

#if canImport(Translation)
  import Translation
#endif

// On-device translation with Apple's Translation framework (iOS 18 and later): the reader's
// Translate action, its banner, the page script that swaps block text, and the Reading Context
// sheet's Translate button. Decisions (which blocks, batches, cache, languages, positions) are in
// ReaderCore's ArticleTranslation.
//
// Each translated block's text replaces the block's content as plain text, so links and emphasis
// inside a translated paragraph are not kept (images are). Apple's formatting-preserving
// `translate(AttributedString)` needs iOS 26.4. Show Original puts the original nodes back at once.
// Listen keeps reading the original text; while a translation shows, the page doesn't highlight
// the spoken sentence.

/// The reader's translation: whether it is offered, its progress, and the page it changes.
@MainActor final class ReaderTranslator: ObservableObject {
  enum Phase: Equatable {
    case original
    case translating(done: Int, total: Int)
    case translated
    case failed(String)
  }
  struct Offer: Equatable {
    let source: String
    let target: String
    /// Both languages are already on this iPhone, so translating works offline.
    let installed: Bool
  }
  @Published private(set) var phase = Phase.original
  /// Set when Translate applies: the languages differ and Apple supports the pair.
  @Published private(set) var offer: Offer?
  /// Bumped to ask the reader for a translation session (see `TranslationSessionHost`).
  @Published private(set) var sessionRequest = 0
  var isTranslating: Bool {
    if case .translating = phase { return true }
    return false
  }
  private weak var scrollState: ArticleScrollState?
  private var store: LocalStore?
  private var itemID = ""
  private var url: URL?
  /// Space above the article (the top bar), for finding the block at the top of the screen.
  var topInset = 0.0
  /// The page's blocks' original text, once read from the page.
  private var texts: [String]?
  private var translations: [Int: String] = [:]
  private var cached: ArticleTranslation.Stored?
  private var stopRequested = false

  /// Decides whether to offer Translate for the article at `url`. Runs again for new content.
  func prepare(itemID: String, url: URL, store: LocalStore?, scrollState: ArticleScrollState) async
  {
    self.scrollState = scrollState
    guard url != self.url else { return }
    self.itemID = itemID
    self.url = url
    self.store = store
    stopRequested = true
    phase = .original
    offer = nil
    texts = nil
    translations = [:]
    cached = nil
    scrollState.translatedPosition = nil
    #if canImport(Translation)
      guard #available(iOS 18.0, *) else { return }
      let source = await Task.detached(priority: .utility) { () -> String? in
        guard let html = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return ArticleTranslation.sourceLanguage(
          html: html, text: ArticleText.plainText(html: String(html.prefix(60_000))))
      }.value
      guard
        let pair = ArticleTranslation.offer(source: source, preferred: Locale.preferredLanguages)
      else { return }
      let status = await LanguageAvailability().status(
        from: Locale.Language(identifier: pair.source),
        to: Locale.Language(identifier: pair.target))
      guard url == self.url, status != .unsupported else { return }
      offer = Offer(source: pair.source, target: pair.target, installed: status == .installed)
      cached = try? store?.translation(itemID, source: pair.source, target: pair.target)
    #endif
  }

  /// Shows the translation: at once from what is translated or saved, then asks for a session for
  /// the rest.
  func translate() {
    guard offer != nil, !isTranslating else { return }
    stopRequested = false
    readTexts { [weak self] texts in
      guard let self, let texts else {
        self?.phase = .failed("Couldn't read this article's text to translate it.")
        return
      }
      if self.translations.isEmpty, let saved = self.cached?.translations(for: texts) {
        self.translations = saved
      }
      let pending = ArticleTranslation.pending(texts, translated: self.translations)
      if !self.translations.isEmpty { self.apply(self.translations) }
      if pending.isEmpty {
        self.phase = .translated
      } else {
        self.phase = .translating(
          done: self.translations.count, total: self.translations.count + pending.count)
        self.sessionRequest += 1
      }
    }
  }

  /// Stops translating, or hides the translation, and shows the original text.
  func showOriginal() {
    stopRequested = true
    phase = .original
    scrollState?.translatedPosition = nil
    run(["mode": "original", "top": topInset])
  }

  func dismissFailure() {
    if case .failed = phase { phase = .original }
  }

  #if canImport(Translation)
    /// Translates the blocks not yet translated, a batch at a time, filling in the page as each
    /// batch returns. The session may first ask to download the languages.
    @available(iOS 18.0, *)
    func run(_ session: TranslationSession) async {
      guard isTranslating, let texts, let offer else { return }
      let pending = ArticleTranslation.pending(texts, translated: translations)
      let total = translations.count + pending.count
      do {
        for batch in ArticleTranslation.batches(pending) {
          guard !stopRequested, !Task.isCancelled else { return }
          let requests = batch.map {
            TranslationSession.Request(sourceText: $0.text, clientIdentifier: String($0.index))
          }
          let responses = try await session.translations(from: requests)
          guard !stopRequested, !Task.isCancelled, texts == self.texts else { return }
          var done: [Int: String] = [:]
          for response in responses {
            if let index = response.clientIdentifier.flatMap(Int.init) {
              done[index] = response.targetText
            }
          }
          translations.merge(done) { $1 }
          apply(done)
          phase = .translating(done: translations.count, total: total)
        }
        guard !stopRequested else { return }
        phase = .translated
        try? store?.saveTranslation(
          ArticleTranslation.Stored(
            source: offer.source, target: offer.target,
            fingerprint: ArticleTranslation.fingerprint(texts), blocks: translations),
          for: itemID)
        self.offer = Offer(source: offer.source, target: offer.target, installed: true)
      } catch {
        // Cancelled because the session was replaced or the reader closed: nothing to report.
        guard !stopRequested, !(error is CancellationError && Task.isCancelled) else { return }
        // What was translated stays in memory, so trying again sends only the rest.
        stopRequested = true
        scrollState?.translatedPosition = nil
        run(["mode": "original", "top": topInset])
        phase = .failed(Self.message(for: error, offer: offer))
      }
    }

    @available(iOS 18.0, *)
    static func message(for error: Error, offer: Offer) -> String {
      let source = ArticleTranslation.name(offer.source)
      let target = ArticleTranslation.name(offer.target)
      if TranslationError.unsupportedLanguagePairing ~= error
        || TranslationError.unsupportedSourceLanguage ~= error
        || TranslationError.unsupportedTargetLanguage ~= error
      {
        return "Apple can't translate \(source) into \(target) on this iPhone."
      }
      if TranslationError.unableToIdentifyLanguage ~= error {
        return "Couldn't tell which language this article is in."
      }
      #if compiler(>=6.2)
        if #available(iOS 26.0, *), TranslationError.notInstalled ~= error {
          return Self.notDownloaded(source, target)
        }
      #endif
      if !offer.installed {
        return Self.notDownloaded(source, target) + " (\(error.localizedDescription))"
      }
      return "Couldn't translate. \(error.localizedDescription)"
    }
  #endif

  private static func notDownloaded(_ source: String, _ target: String) -> String {
    "Couldn't translate: \(source) and \(target) need to be downloaded on this iPhone first. Downloading them needs a connection once; after that, translating works offline."
  }

  // MARK: The page

  private func readTexts(_ done: @escaping ([String]?) -> Void) {
    if let texts { return done(texts) }
    run(["mode": "extract"]) { [weak self] value in
      let texts = value as? [String]
      self?.texts = texts
      done(texts)
    }
  }

  private func apply(_ items: [Int: String]) {
    guard let offer, !items.isEmpty else { return }
    run([
      "mode": "apply", "lang": offer.target, "top": topInset,
      "items": items.map { [$0.key, $0.value] as [Any] },
    ])
    scrollState?.translatedPosition = { [weak self] done in
      guard let self, let texts = self.texts else { return done(nil) }
      self.run(["mode": "position", "top": self.topInset]) { value in
        guard let anchor = value as? [String: NSNumber], let block = anchor["block"]?.intValue
        else { return done(nil) }
        done(
          ArticleTranslation.originalFraction(
            .init(block: block, within: anchor["within"]?.doubleValue ?? 0), texts: texts))
      }
    }
  }

  private func run(_ parameters: [String: Any], _ done: ((Any?) -> Void)? = nil) {
    guard let evaluate = scrollState?.evaluate else {
      done?(nil)
      return
    }
    evaluate(Self.script(parameters)) { done?($0) }
  }

  /// The page side. Blocks are the innermost paragraphs, headings, list items, quotes, captions,
  /// table cells and text-only divs outside the reader's header and footer and outside code.
  /// A translated block's content becomes its translation as plain text (images kept); its
  /// original nodes are kept for Show Original. Each change keeps the block at the top of the
  /// screen in place (by block and fraction through it, not by pixels) and resets the listening
  /// runtime's text index, whose nodes it replaced.
  static func script(_ parameters: [String: Any]) -> String {
    let json = String(
      decoding: (try? JSONSerialization.data(withJSONObject: parameters)) ?? Data("{}".utf8),
      as: UTF8.self)
    return """
      (() => {
      const p = \(json);
      const body = document.body; if (!body) return null;
      const K = Symbol.for('OfflineReader.translation');
      let t = window[K];
      if (!t || (t.blocks.length && !t.blocks[0].isConnected)) {
        const skip = [window[Symbol.for('OfflineReader.articleHeader')], window[Symbol.for('OfflineReader.articleFooter')]].filter(Boolean);
        const sel = 'p,h1,h2,h3,h4,h5,h6,li,blockquote,figcaption,caption,td,th,dt,dd,div';
        const blocks = Array.from(body.querySelectorAll(sel)).filter(el => !skip.some(s => s.contains(el)) && !el.closest('pre,code') && !el.querySelector(sel));
        t = {blocks, texts: blocks.map(el => el.textContent.replace(/\\s+/g, ' ').trim()), orig: blocks.map(() => null), attrs: blocks.map(() => null)};
        window[K] = t;
      }
      if (p.mode === 'extract') return t.texts;
      const anchorAt = top => {
        for (let i = 0; i < t.blocks.length; i++) {
          const r = t.blocks[i].getBoundingClientRect();
          if (r.bottom > top) return {block: i, within: r.height > 0 ? Math.min(1, Math.max(0, (top - r.top) / r.height)) : 0};
        }
        return null;
      };
      if (p.mode === 'position') return anchorAt(p.top);
      const a = window.scrollY > 0 ? anchorAt(p.top) : null;
      if (p.mode === 'apply') {
        p.items.forEach(([i, text]) => {
          const el = t.blocks[i]; if (!el) return;
          if (!t.orig[i]) { t.orig[i] = Array.from(el.childNodes); t.attrs[i] = [el.getAttribute('lang'), el.getAttribute('dir')]; }
          const media = Array.from(t.orig[i].flatMap(n => n.nodeType === 1 ? (n.matches('img,picture,video,svg') ? [n] : Array.from(n.querySelectorAll('img,picture,video,svg'))) : []))
            .filter((m, _, all) => !all.some(o => o !== m && o.contains(m)));
          el.replaceChildren(...media.map(m => m.cloneNode(true)), document.createTextNode(text));
          el.setAttribute('lang', p.lang); el.setAttribute('dir', 'auto');
        });
      } else if (p.mode === 'original') {
        t.blocks.forEach((el, i) => {
          if (!t.orig[i]) return;
          el.replaceChildren(...t.orig[i]);
          const [lang, dir] = t.attrs[i];
          if (lang === null) el.removeAttribute('lang'); else el.setAttribute('lang', lang);
          if (dir === null) el.removeAttribute('dir'); else el.setAttribute('dir', dir);
          t.orig[i] = null;
        });
      }
      delete window[Symbol.for('OfflineReader.listening')];
      if (window.CSS && CSS.highlights) CSS.highlights.delete('reader-listening');
      if (a) {
        const r = t.blocks[a.block].getBoundingClientRect();
        window.scrollTo(0, Math.max(0, window.scrollY + r.top + a.within * r.height - p.top));
      }
      return true;
      })();
      """
  }
}

extension View {
  /// Prepares the reader's translation for its article and hosts the translation session.
  func readerTranslation(
    _ translator: ReaderTranslator, itemID: String, url: URL, store: LocalStore?,
    scrollState: ArticleScrollState, topInset: Double
  ) -> some View {
    modifier(
      ReaderTranslationSupport(
        translator: translator, itemID: itemID, url: url, store: store, scrollState: scrollState,
        topInset: topInset))
  }
}

private struct ReaderTranslationSupport: ViewModifier {
  let translator: ReaderTranslator
  let itemID: String
  let url: URL
  let store: LocalStore?
  let scrollState: ArticleScrollState
  let topInset: Double
  func body(content: Content) -> some View {
    content
      .modifier(TranslationSessionAttachment(translator: translator))
      .task(id: url) {
        translator.topInset = topInset
        await translator.prepare(itemID: itemID, url: url, store: store, scrollState: scrollState)
      }
      .onChange(of: topInset) { _, inset in translator.topInset = inset }
  }
}

/// Attaches the session host where the Translation framework exists (iOS 18 and later).
private struct TranslationSessionAttachment: ViewModifier {
  let translator: ReaderTranslator
  @ViewBuilder func body(content: Content) -> some View {
    #if canImport(Translation)
      if #available(iOS 18.0, *) {
        content.modifier(TranslationSessionHost(translator: translator))
      } else {
        content
      }
    #else
      content
    #endif
  }
}

#if canImport(Translation)
  /// Gives the translator a session when it asks. The system shows its own download sheet from
  /// here when the languages aren't on the iPhone yet.
  @available(iOS 18.0, *)
  private struct TranslationSessionHost: ViewModifier {
    @ObservedObject var translator: ReaderTranslator
    @State private var configuration: TranslationSession.Configuration?
    func body(content: Content) -> some View {
      content
        .translationTask(configuration) { session in await translator.run(session) }
        .onChange(of: translator.sessionRequest) { _, _ in
          guard let offer = translator.offer else { return }
          let source = Locale.Language(identifier: offer.source)
          let target = Locale.Language(identifier: offer.target)
          if configuration?.source == source, configuration?.target == target {
            configuration?.invalidate()
          } else {
            configuration = TranslationSession.Configuration(source: source, target: target)
          }
        }
    }
  }
#endif

/// The reader menu's Translate, Stop Translating or Show Original.
struct ReaderTranslateMenuItem: View {
  @ObservedObject var translator: ReaderTranslator
  var body: some View {
    switch translator.phase {
    case .translated:
      Button {
        translator.showOriginal()
      } label: {
        Label("Show Original", systemImage: "character.book.closed")
      }
    case .translating:
      Button {
        translator.showOriginal()
      } label: {
        Label("Stop Translating", systemImage: "xmark.circle")
      }
    case .original, .failed:
      if let offer = translator.offer {
        Button {
          translator.translate()
        } label: {
          Label {
            Text("Translate to \(ArticleTranslation.name(offer.target))")
            Text(
              offer.installed
                ? "From \(ArticleTranslation.name(offer.source)), on this iPhone"
                : "From \(ArticleTranslation.name(offer.source)). Downloads the languages first"
            )
          } icon: {
            Image(systemName: "translate")
          }
        }
      }
    }
  }
}

/// Over the reader's bottom bar: translation progress, where the translation came from, or what
/// went wrong.
struct ReaderTranslationBanner: View {
  @ObservedObject var translator: ReaderTranslator
  let barsHidden: Bool
  @Environment(\.themeTokens) private var tokens
  var body: some View {
    switch translator.phase {
    case .original:
      EmptyView()
    case .translating(let done, let total):
      banner(
        "Translating from \(sourceName) · \(done) of \(total)", icon: "translate",
        action: "Cancel", hint: "Stops translating and shows the original"
      ) { translator.showOriginal() }
    case .translated:
      if !barsHidden {
        banner(
          "Translated from \(sourceName) by Apple on this iPhone", icon: "translate",
          action: "Show Original",
          hint: "Links and formatting in translated paragraphs are back in the original"
        ) { translator.showOriginal() }
      }
    case .failed(let message):
      banner(message, icon: "exclamationmark.triangle", action: "OK", hint: nil, warning: true) {
        translator.dismissFailure()
      }
    }
  }
  private var sourceName: String {
    translator.offer.map { ArticleTranslation.name($0.source) } ?? "another language"
  }
  private func banner(
    _ text: String, icon: String, action: String, hint: String?, warning: Bool = false,
    perform: @escaping () -> Void
  ) -> some View {
    HStack(spacing: 8) {
      Label(text, systemImage: icon)
        .font(.footnote)
        .foregroundStyle(warning ? tokens.warning.color : tokens.ink.color)
        .frame(maxWidth: .infinity, alignment: .leading)
      Button(action, action: perform)
        .font(.footnote.weight(.semibold))
        .frame(minHeight: 44)
        .accessibilityHint(hint ?? "")
    }
    .padding(.leading, 16).padding(.trailing, 12)
    .background(.thickMaterial, in: .rect(cornerRadius: 22))
    .padding(.horizontal)
    .transition(.move(edge: .bottom).combined(with: .opacity))
  }
}

// MARK: Reading Context

/// Translates the Reading Context note (summary, key points and gist) on request into the
/// person's language, on this iPhone. Not saved: it is quick to translate again.
struct ContextTranslationSection: View {
  let context: ReadingContext
  @Environment(\.themeTokens) private var tokens
  @State private var offer: ReaderTranslator.Offer?
  @State private var translated: [String: String]?
  @State private var working = false
  @State private var failure: String?
  @State private var request = 0
  private var parts: [(String, String)] {
    var parts = [("summary", context.summary)]
    for (index, point) in (context.keyPoints ?? []).enumerated() { parts.append(("point\(index)", point)) }
    if let gist = context.gist, !gist.isEmpty { parts.append(("gist", gist)) }
    return parts.filter { ArticleTranslation.needsTranslation($0.1) }
  }
  var body: some View {
    Group {
      if let offer {
        Section {
          if let translated {
            if let summary = translated["summary"] { Text(summary) }
            ForEach(Array((context.keyPoints ?? []).indices), id: \.self) { index in
              if let point = translated["point\(index)"] { Text(point) }
            }
            if let gist = translated["gist"] {
              Text(gist).foregroundStyle(tokens.secondaryInk.color)
            }
            Button("Hide Translation") { self.translated = nil }.frame(minHeight: 44)
          } else {
            Button {
              failure = nil
              working = true
              request += 1
            } label: {
              HStack {
                Label("Translate to \(ArticleTranslation.name(offer.target))", systemImage: "translate")
                Spacer()
                if working { ProgressView() }
              }
              .frame(minHeight: 44)
            }
            .disabled(working)
          }
          if let failure {
            Label(failure, systemImage: "exclamationmark.triangle")
              .foregroundStyle(tokens.warning.color)
          }
        } header: {
          if translated != nil { Text("In \(ArticleTranslation.name(offer.target))") }
        } footer: {
          Text(
            translated != nil
              ? "Translated from \(ArticleTranslation.name(offer.source)) by Apple on this iPhone. Not saved."
              : "Translates the summary and key points on this iPhone with Apple's translation."
          ).foregroundStyle(tokens.secondaryInk.color)
        }
        .readerRowBackground()
      }
    }
    .modifier(ContextTranslationAttachment(offer: offer, request: request) { result in
      working = false
      switch result {
      case .success(let values): translated = values
      case .failure(let message): failure = message
      }
    } texts: { parts })
    .task(id: context.summary) { await decide() }
  }
  private func decide() async {
    translated = nil
    offer = nil
    #if canImport(Translation)
      guard #available(iOS 18.0, *) else { return }
      let text = parts.map(\.1).joined(separator: "\n")
      guard
        let pair = ArticleTranslation.offer(
          source: ArticleTranslation.detectLanguage(text), preferred: Locale.preferredLanguages)
      else { return }
      let status = await LanguageAvailability().status(
        from: Locale.Language(identifier: pair.source),
        to: Locale.Language(identifier: pair.target))
      if status != .unsupported {
        offer = ReaderTranslator.Offer(
          source: pair.source, target: pair.target, installed: status == .installed)
      }
    #endif
  }
}

enum ContextTranslationResult {
  case success([String: String])
  case failure(String)
}

private struct ContextTranslationAttachment: ViewModifier {
  let offer: ReaderTranslator.Offer?
  let request: Int
  let finished: (ContextTranslationResult) -> Void
  let texts: () -> [(String, String)]
  @ViewBuilder func body(content: Content) -> some View {
    #if canImport(Translation)
      if #available(iOS 18.0, *) {
        content.modifier(
          ContextTranslationHost(offer: offer, request: request, finished: finished, texts: texts))
      } else {
        content
      }
    #else
      content
    #endif
  }
}

#if canImport(Translation)
  @available(iOS 18.0, *)
  private struct ContextTranslationHost: ViewModifier {
    let offer: ReaderTranslator.Offer?
    let request: Int
    let finished: (ContextTranslationResult) -> Void
    let texts: () -> [(String, String)]
    @State private var configuration: TranslationSession.Configuration?
    func body(content: Content) -> some View {
      content
        .translationTask(configuration) { session in
          let requests = texts().map {
            TranslationSession.Request(sourceText: $0.1, clientIdentifier: $0.0)
          }
          do {
            let responses = try await session.translations(from: requests)
            var values: [String: String] = [:]
            for response in responses {
              if let key = response.clientIdentifier { values[key] = response.targetText }
            }
            await MainActor.run { finished(.success(values)) }
          } catch {
            guard let offer else { return }
            let message = ReaderTranslator.message(for: error, offer: offer)
            await MainActor.run { finished(.failure(message)) }
          }
        }
        .onChange(of: request) { _, _ in
          guard let offer else { return }
          let from = Locale.Language(identifier: offer.source)
          let to = Locale.Language(identifier: offer.target)
          if configuration?.source == from, configuration?.target == to {
            configuration?.invalidate()
          } else {
            configuration = TranslationSession.Configuration(source: from, target: to)
          }
        }
    }
  }
#endif
