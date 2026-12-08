import Combine
import ReaderCore
import SwiftUI
import WebKit

struct ArticleHeader: Equatable {
  let title: String
  let kind: String
  let author: String?
  let source: URL?
  /// Shown only for exceptional states; the normal offline-ready state is quiet.
  let status: String?
  let error: String?
  /// Label for the end-of-article finish link, or nil when finishing does not apply.
  var finishLabel: String? = nil
  /// Sources an assistant cited for a brief; shown beside the brief's label.
  var sources: [URL] = []
  /// Label for the reading-context link under the title, or nil when the account doesn't have it.
  var contextLabel: String? = nil
  /// Title of the article the end-of-article card offers next, or nil to leave it out.
  var next: String? = nil
  var payload: String {
    var data: [String: Any] = ["title": title, "kind": kind]
    let links = sources.filter { ["http", "https"].contains($0.scheme ?? "") }.prefix(5)
    if !links.isEmpty {
      data["sources"] = links.map { ["url": $0.absoluteString, "host": $0.host ?? $0.absoluteString] }
    }
    if let status { data["status"] = status }
    if let finishLabel { data["finish"] = finishLabel }
    if let contextLabel { data["context"] = contextLabel }
    if let next { data["next"] = next }
    if let author { data["author"] = author }
    if let source, ["http", "https"].contains(source.scheme ?? "") {
      data["source"] = source.absoluteString
      data["host"] = source.host ?? "source"
    }
    if let error { data["error"] = error }
    return String(
      decoding: (try? JSONSerialization.data(withJSONObject: data)) ?? Data("{}".utf8),
      as: UTF8.self)
  }
}
@MainActor final class ArticleScrollState: ObservableObject {
  var flush: (() -> Void)?
  /// Measures how far through the text the first line on screen is, for starting to listen there.
  var textPosition: ((@escaping (Double?) -> Void) -> Void)?
  /// Runs one of the reader's own scripts in the loaded page and returns its result (translation
  /// uses it, TranslationViews.swift). Nil result while the page loads.
  var evaluate: ((String, @escaping (Any?) -> Void) -> Void)?
  /// Set while a translation shows: where Listen starts, measured in the original text, which
  /// Listen keeps reading. The page doesn't highlight the spoken sentence meanwhile.
  var translatedPosition: ((@escaping (Double?) -> Void) -> Void)?
  /// Called when the article finishes loading in the web view, first time or again.
  var onPageLoad: (() -> Void)?
  /// Shows the system find bar over the article (ReaderTools.swift).
  var find: (() -> Void)?
  /// Bars recede while reading down and return on scrolling up, a tap, or at either end.
  @Published var barsHidden = false
}
/// How far through the article the reader is, for the bottom bar's progress and time left. Kept
/// apart from `ArticleScrollState` so scrolling re-renders only the views that show it.
@MainActor final class ReadingProgress: ObservableObject {
  @Published private(set) var fraction: Double
  init(_ fraction: Double = 0) { self.fraction = Self.clamp(fraction) }
  /// Publishes in whole-percent steps, so scrolling doesn't redraw on every frame.
  func update(_ value: Double) {
    let next = Self.clamp(value)
    if abs(next - fraction) >= 0.01 || (next != fraction && (next == 0 || next == 1)) {
      fraction = next
    }
  }
  private static func clamp(_ value: Double) -> Double {
    value.isFinite ? min(1, max(0, value)) : 0
  }
}
struct ArticleWebView: UIViewRepresentable {
  /// Links with this scheme come from controls the reader injects, never from article content.
  static let actionScheme = "offline-reader-action"
  static let finishAction = URL(string: "\(actionScheme):finish")!
  static let contextAction = URL(string: "\(actionScheme):context")!
  static let nextAction = URL(string: "\(actionScheme):next")!
  /// Only the exact injected link counts, and only while the reader is showing it.
  static func isFinishAction(_ url: URL, finishShown: Bool) -> Bool {
    finishShown && url.absoluteString == finishAction.absoluteString
  }
  static func isContextAction(_ url: URL, contextShown: Bool) -> Bool {
    contextShown && url.absoluteString == contextAction.absoluteString
  }
  static func isNextAction(_ url: URL, nextShown: Bool) -> Bool {
    nextShown && url.absoluteString == nextAction.absoluteString
  }
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @Environment(\.legibilityWeight) private var legibilityWeight
  @AppStorage("appearance") private var selectedAppearance = ThemeTokens.defaultAppearance
  /// From `.readerTypography()` (ReaderTypographyViews.swift).
  @Environment(\.readerTypography) var typography
  let url: URL
  let header: ArticleHeader
  let scrollState: ArticleScrollState
  let progress: Double
  let fontSize: Double
  /// Space under the reader's bars, measured while they are visible. The article runs beneath the
  /// bars and is padded by this much, so hiding them never moves the text.
  var chromeInsets = EdgeInsets()
  /// Page-by-page scrolling: each swipe moves one screen, overlapping by a line.
  var paging = false
  var onFinish: (() -> Void)? = nil
  /// Opens the reading context from the link under the title.
  var onContext: (() -> Void)? = nil
  /// Opens the article the end-of-article card offers.
  var onNext: (() -> Void)? = nil
  /// Saves a web link from the article to the library; offered when a link is held.
  var onSaveLink: ((URL) -> Void)? = nil
  /// Receives the live scroll position for the reader's progress display.
  var readingProgress: ReadingProgress? = nil
  /// The saved text anchor, used ahead of `progress` when opening the article.
  var anchor: ReadingAnchor? = nil
  /// Receives the text anchor each time the position is saved.
  var onAnchor: ((ReadingAnchor) -> Void)? = nil
  /// The article's highlights (ReaderHighlights.swift).
  var highlighter: ReaderHighlighter? = nil
  let onProgress: (Double) -> Void
  private var tokens: ThemeTokens { ThemeTokens.resolve(selectedAppearance, colorScheme) }
  var appearance: String { tokens.name }
  /// The reader's size preference is relative to the system text size: it equals `fontSize`
  /// at the default size and grows with larger and accessibility sizes.
  var scaledFontSize: Double {
    UIFontMetrics(forTextStyle: .body).scaledValue(
      for: fontSize,
      compatibleWith: UITraitCollection(
        preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize)))
  }
  private var pageBackground: UIColor { UIColor(hex: tokens.page) }
  /// Everything that changes the injected presentation; a change re-applies it in place.
  struct Presentation: Equatable {
    let fontSize: Double
    let appearance: String
    let increasedContrast: Bool
    let compactHeadings: Bool
    let boldText: Bool
    let topPadding: Double
    let bottomPadding: Double
    let header: ArticleHeader
    let typography: ReaderTypography
  }
  var presentation: Presentation {
    Presentation(
      fontSize: scaledFontSize, appearance: appearance, increasedContrast: contrast == .increased,
      compactHeadings: dynamicTypeSize.isAccessibilitySize, boldText: legibilityWeight == .bold,
      topPadding: (18 + chromeInsets.top).rounded(), bottomPadding: (18 + chromeInsets.bottom).rounded(),
      header: header, typography: typography)
  }
  private func styleScript(anchor: AnchorRequest) -> String {
    let high = contrast == .increased
    let ink = tokens.ink.hex(high)
    let secondary = tokens.secondaryInk.hex(high)
    let link = tokens.link.hex(high)
    let accent = tokens.accent.hex(high)
    let scale = scaledFontSize / max(fontSize, 1)
    // At accessibility sizes the body is already large; headings converge toward it, as native text styles do.
    let headings = dynamicTypeSize.isAccessibilitySize ? "1.3em,1.2em,1.1em" : ",,"
    return """
      (() => {
      const metadata = \(header.payload);
      const body = document.body;
      if (!body) return 0;
      const root = document.documentElement;
      \(Self.anchorFunctions)
      const anchor = \(anchor.javaScript); window[Symbol.for('OfflineReader.pendingAnchor')] = anchor;
      [['--reader-page','\(tokens.page)'],['--reader-ink','\(ink)'],['--reader-secondary','\(secondary)'],['--reader-link','\(link)'],['--reader-accent','\(accent)'],['--reader-separator','\(tokens.separator)']].forEach(([name,value]) => root.style.setProperty(name,value));
      const headerKey = Symbol.for('OfflineReader.articleHeader');
      let header = window[headerKey];
      if (!header || !header.isConnected) {
        const heading = body.querySelector('h1,h2');
        if (heading) { const prior=document.createRange(); prior.setStart(body,0); prior.setEndBefore(heading); if (!prior.toString().trim() && heading.textContent.replace(/\\s+/g,' ').trim() === metadata.title.replace(/\\s+/g,' ').trim()) heading.remove(); }
        header = document.createElement('header'); header.id='reader-header'; body.prepend(header); window[headerKey]=header;
      }
      header.replaceChildren();
      header.style.marginBottom='24px'; header.style.paddingBottom='16px'; header.style.borderBottom='1px solid var(--reader-separator)'; header.style.textAlign='start';
      const add = (tag,text) => { const node=document.createElement(tag); node.textContent=text; header.append(node); return node; };
      const small = (node,size) => { node.style.fontSize=(size*\(scale))+'px'; node.style.color='var(--reader-secondary)'; node.style.fontFamily='-apple-system,system-ui,sans-serif'; return node; };
      if (metadata.kind === 'brief') {
        const kind=small(add('div','AGENT-CREATED BRIEF'),12); kind.style.letterSpacing='1.5px'; kind.style.fontWeight='600';
        small(add('div','Written by an assistant. It may contain errors; check the sources.'),13).style.marginTop='4px';
        if (metadata.sources) {
          const line=small(add('div','Sources: '),13); line.style.marginTop='4px';
          metadata.sources.forEach((source,index) => {
            if (index) line.append(', ');
            const link=document.createElement('a'); link.href=source.url; link.textContent=source.host; line.append(link);
          });
        }
      }
      const title=add('h1',metadata.title); title.style.fontSize='\(max(24, scaledFontSize * (dynamicTypeSize.isAccessibilitySize ? 1.15 : 1.4)))px'; title.style.lineHeight='1.2'; title.style.margin='10px 0';
      if (metadata.author) { small(add('div',metadata.author),14).style.marginBottom='8px'; }
      if (metadata.source) {
        const source=add('a','View original · '+metadata.host); source.href=metadata.source; source.style.display='block'; source.style.fontSize=(13*\(scale))+'px'; source.style.fontFamily='-apple-system,system-ui,sans-serif'; source.style.marginBottom='8px';
      }
      if (metadata.context) {
        const context=add('a',metadata.context); context.href='\(Self.contextAction.absoluteString)'; context.setAttribute('role','button');
        context.style.display='inline-block'; context.style.minHeight='44px'; context.style.boxSizing='border-box'; context.style.lineHeight='1.2'; context.style.padding='10px 16px'; context.style.margin='4px 0 8px';
        context.style.border='1px solid var(--reader-separator)'; context.style.borderRadius='999px'; context.style.textDecoration='none';
        context.style.fontFamily='-apple-system,system-ui,sans-serif'; context.style.fontWeight='600'; context.style.fontSize=(15*\(scale))+'px';
      }
      if (metadata.status) { small(add('div',metadata.status),12); }
      if (metadata.error) { small(add('div',metadata.error),12).style.marginTop='8px'; }
      const footerKey = Symbol.for('OfflineReader.articleFooter');
      let footer = window[footerKey];
      if (footer && footer.isConnected) footer.remove();
      if (metadata.finish || metadata.next) {
        footer = document.createElement('footer'); footer.id='reader-footer'; window[footerKey]=footer;
        footer.style.margin='40px 0 24px'; footer.style.paddingTop='24px'; footer.style.borderTop='1px solid var(--reader-separator)'; footer.style.textAlign='center';
        const finish=document.createElement('a'); finish.textContent=metadata.finish; finish.href='\(Self.finishAction.absoluteString)';
        finish.setAttribute('role','button'); finish.style.display='inline-block'; finish.style.padding='12px 28px'; finish.style.minHeight='44px'; finish.style.boxSizing='border-box';
        finish.style.border='1.5px solid var(--reader-accent)'; finish.style.borderRadius='999px'; finish.style.textDecoration='none';
        finish.style.fontFamily='-apple-system,system-ui,sans-serif'; finish.style.fontWeight='600'; finish.style.fontSize=(17*\(scale))+'px';
        if (metadata.finish) footer.append(finish);
        if (metadata.next) footer.append(\(ReaderTools.nextCardScript(href: Self.nextAction.absoluteString, scale: scale)));
        body.append(footer);
      }
      root.style.colorScheme='\(tokens.isDark ? "dark" : "light")';
      root.style.backgroundColor='\(tokens.page)';
      body.style.backgroundColor='\(tokens.page)';
      body.style.color='\(ink)';
      body.style.fontSize='\(scaledFontSize)px';
      // Bold Text in Settings thickens article text too, as it does native text.
      body.style.fontWeight='\(legibilityWeight == .bold ? "600" : "")';
      body.style.fontFamily='\(typography.font.cssFamily)'; body.style.lineHeight='\(typography.lineSpacing.lineHeight)';
      body.style.padding='\(presentation.topPadding)px \(typography.width.sideMargin)px \(presentation.bottomPadding)px';
      body.style.maxWidth='\(typography.width.maxWidthEm)em'; body.style.margin='auto'; body.style.overflowWrap='break-word';
      body.style.textAlign='\(typography.textAlign)';
      [['hyphens','auto'],['-webkit-hyphens','auto'],['text-wrap','pretty'],['hanging-punctuation','first']].forEach(([name,value]) => body.style.setProperty(name,value));
      if (!body.hasAttribute('dir')) body.setAttribute('dir','auto');
      const sizes='\(headings)'.split(',');
      body.querySelectorAll('h1,h2,h3').forEach(heading => {
        heading.style.lineHeight='1.2';
        if (heading.parentElement !== header) heading.style.fontSize=sizes[Number(heading.tagName[1])-1];
      });
      body.querySelectorAll('h1,h2,h3,h4,h5,h6').forEach(heading => heading.style.textAlign='start');
      document.querySelectorAll('a').forEach(link => link.style.color='var(--reader-link)');
      if (footer && footer.isConnected) footer.querySelector('a').style.color='var(--reader-accent)';
      const result = {headerHeight: header.offsetTop + header.offsetHeight + 24, contentHeight: root.scrollHeight};
      return withAnchor(result, anchor);
      })();
      """
  }
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeUIView(context: Context) -> WKWebView {
    let configuration = WKWebViewConfiguration()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = false
    configuration.websiteDataStore = .nonPersistent()
    let web = ReaderWebView(frame: .zero, configuration: configuration)
    web.highlighter = highlighter
    highlighter?.attach(web)
    web.navigationDelegate = context.coordinator
    web.uiDelegate = context.coordinator
    web.scrollView.delegate = context.coordinator
    context.coordinator.web = web
    web.scrollView.contentInsetAdjustmentBehavior = .never
    web.isOpaque = false
    web.isFindInteractionEnabled = true
    web.backgroundColor = .clear
    let tap = UITapGestureRecognizer(
      target: context.coordinator, action: #selector(Coordinator.toggleBars(_:)))
    tap.cancelsTouchesInView = false
    tap.delegate = context.coordinator
    web.addGestureRecognizer(tap)
    context.coordinator.observeListening(web)
    return web
  }
  func updateUIView(_ web: WKWebView, context: Context) {
    context.coordinator.parent = self
    scrollState.flush = { [weak web, weak coordinator = context.coordinator] in
      guard let web else { return }
      coordinator?.save(web.scrollView)
    }
    scrollState.textPosition = { [weak web, weak coordinator = context.coordinator] done in
      guard let web, let coordinator else { return done(nil) }
      coordinator.visibleTextFraction(web, done)
    }
    scrollState.find = { [weak web] in web?.presentFind() }
    scrollState.evaluate = { [weak web] script, done in
      guard let web, !web.isLoading else { return done(nil) }
      web.evaluateJavaScript(script) { value, _ in done(value) }
    }
    if context.coordinator.loaded != url {
      context.coordinator.loaded = url
      context.coordinator.position = progress
      context.coordinator.restoring = true
      web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }
    web.backgroundColor = pageBackground
    web.scrollView.backgroundColor = web.backgroundColor
    if !web.isLoading, context.coordinator.presentation != presentation {
      context.coordinator.represent(web)
    }
  }

  final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, UIScrollViewDelegate,
    UIGestureRecognizerDelegate
  {
    var parent: ArticleWebView
    var restoring = true
    var loaded: URL?
    var lastSaved = Date.distantPast
    /// The presentation most recently injected; `fontSize` and `appearance` describe it.
    var presentation: ArticleWebView.Presentation?
    var fontSize: Double { presentation?.fontSize ?? 0 }
    var appearance: String? { presentation?.appearance }
    var headerHeight = 0.0
    /// The document's header and scroll heights, in CSS pixels, as last measured for restoring.
    private(set) var measuredHeaderHeight = 0.0
    private(set) var measuredContentHeight = 0.0
    private var remeasuring = false
    private var recheckAfterRemeasure = false
    var position = 0.0
    /// The text anchor of the restore in progress as the style script reported it (the page keeps
    /// it too, for overlapping restyles), or nil to restore by `position` alone.
    var pendingAnchor: ReadingAnchor?
    /// Where `pendingAnchor` lies in the document, in CSS pixels, as last measured.
    var measuredAnchorY: Double?
    weak var web: WKWebView?
    var generation = 0
    var layoutObservation: NSKeyValueObservation?
    /// Follows the sentence being read aloud (ListeningViews.swift).
    var listeningObservation: AnyCancellable?
    /// When the reader last started dragging; listening doesn't scroll for a moment after.
    var lastUserScroll = Date.distantPast
    /// Reads the same heights (and anchor position) as the style script, without restyling.
    static func measureScript(anchor: ReadingAnchor?) -> String {
      """
      (() => {
      \(ArticleWebView.anchorFunctions)
      const header = window[Symbol.for('OfflineReader.articleHeader')];
      return withAnchor({headerHeight: header ? header.offsetTop + header.offsetHeight + 24 : 0,
        contentHeight: document.documentElement.scrollHeight}, \(ArticleWebView.AnchorRequest.restore(anchor).javaScript));
      })();
      """
    }
    init(_ parent: ArticleWebView) { self.parent = parent }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      parent.scrollState.onPageLoad?()
      present(webView, progress: parent.progress, anchor: .restore(parent.anchor))
      parent.highlighter?.pageLoaded()
    }
    func present(
      _ web: WKWebView, progress: Double, anchor: ArticleWebView.AnchorRequest = .restore(nil)
    ) {
      // Carry the pending target through overlapping appearance/environment updates.
      position = progress
      restoring = true
      remeasuring = false
      recheckAfterRemeasure = false
      layoutObservation?.invalidate()
      layoutObservation = nil
      generation += 1
      let current = generation
      let expected = loaded
      presentation = parent.presentation
      web.evaluateJavaScript(parent.styleScript(anchor: anchor)) { value, error in
        guard current == self.generation, expected == self.loaded else { return }
        guard error == nil else {
          self.restoring = false
          return
        }
        guard let dimensions = value as? [String: NSNumber],
          let measuredHeader = dimensions["headerHeight"]?.doubleValue,
          let measuredContent = dimensions["contentHeight"]?.doubleValue
        else {
          self.restoring = false
          return
        }
        self.headerHeight = measuredHeader
        self.measuredHeaderHeight = measuredHeader
        self.measuredContentHeight = measuredContent
        self.pendingAnchor = ArticleWebView.anchor(from: dimensions, progress: progress)
        self.measuredAnchorY = self.pendingAnchor == nil ? nil : dimensions["anchorY"]?.doubleValue
        let restore: () -> Void = { [weak self, weak web] in
          guard let self, let web else { return }
          self.restoreIfLaidOut(web, generation: current, expected: expected, progress: progress)
        }
        self.layoutObservation = web.scrollView.observe(\.contentSize, options: [.new]) { _, _ in
          // Leave the native size setter before restoring; it may clamp the old offset.
          DispatchQueue.main.async(execute: restore)
        }
        DispatchQueue.main.async(execute: restore)
      }
    }

    /// WebKit's DOM layout and its native scroll content size update separately.
    /// Restore only when the native viewport reflects the measured document.
    func restoreIfLaidOut(
      _ web: WKWebView, generation current: Int, expected: URL?, progress: Double
    ) {
      guard restoring, current == generation, expected == loaded else { return }
      let scale = web.scrollView.zoomScale
      guard web.scrollView.bounds.height > 0 else { return }
      guard abs(web.scrollView.contentSize.height - measuredContentHeight * scale) < 2 * scale
      else {
        remeasure(web, generation: current, expected: expected, progress: progress)
        return
      }
      headerHeight = measuredHeaderHeight * scale
      layoutObservation?.invalidate()
      layoutObservation = nil
      let offset =
        measuredAnchorY.map {
          ReadingAnchor.contentOffset(
            anchorY: $0, topInset: parent.chromeInsets.top, zoomScale: scale,
            contentHeight: web.scrollView.contentSize.height,
            viewportHeight: web.scrollView.bounds.height)
        }
        ?? ReadingScrollPosition.offset(
          progress: progress, contentHeight: web.scrollView.contentSize.height,
          viewportHeight: web.scrollView.bounds.height, headerHeight: headerHeight)
      web.scrollView.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
      // A text anchor lands on the same paragraph; the fraction there follows from the new layout.
      let restored = measuredAnchorY == nil ? progress : currentProgress(web.scrollView)
      position = restored
      lastSaved = Date()
      restoring = false
      parent.readingProgress?.update(restored)
      showListeningCue(web)
      parent.highlighter?.restoredPosition()
    }

    /// The document can lay out again after it was measured, for example after a late viewport
    /// change, so the native size never matches the first measurement. Measure again (one
    /// request at a time) instead of leaving `restoring` set, which stops saving the position.
    /// If the document hasn't changed, the native size is still catching up: keep waiting.
    private func remeasure(
      _ web: WKWebView, generation current: Int, expected: URL?, progress: Double
    ) {
      guard !remeasuring else {
        // The native size changed while measuring; check it again once the reply arrives.
        recheckAfterRemeasure = true
        return
      }
      remeasuring = true
      recheckAfterRemeasure = false
      web.evaluateJavaScript(Self.measureScript(anchor: pendingAnchor)) {
        [weak self, weak web] value, _ in
        guard let self, current == self.generation, expected == self.loaded else { return }
        self.remeasuring = false
        let recheck = self.recheckAfterRemeasure
        self.recheckAfterRemeasure = false
        guard let web, let dimensions = value as? [String: NSNumber],
          let header = dimensions["headerHeight"]?.doubleValue,
          let content = dimensions["contentHeight"]?.doubleValue
        else { return }
        let changed =
          abs(content - self.measuredContentHeight) >= 1
          || abs(header - self.measuredHeaderHeight) >= 1
        guard changed || recheck else { return }
        self.measuredHeaderHeight = header
        self.measuredContentHeight = content
        if self.pendingAnchor != nil { self.measuredAnchorY = dimensions["anchorY"]?.doubleValue }
        self.restoreIfLaidOut(web, generation: current, expected: expected, progress: progress)
      }
    }

    func webView(
      _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
      decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
      guard let target = action.request.url else {
        decisionHandler(.cancel)
        return
      }
      if action.navigationType == .linkActivated {
        // The tap that opened a link must not also toggle the bars. WebKit can report the link
        // before the tap recognizer fires, so the time is kept too.
        pendingToggle?.cancel()
        pendingToggle = nil
        linkActivatedAt = Date()
        if target.scheme == ArticleWebView.actionScheme {
          if ArticleWebView.isFinishAction(target, finishShown: parent.header.finishLabel != nil) {
            parent.onFinish?()
          } else if ArticleWebView.isContextAction(
            target, contextShown: parent.header.contextLabel != nil)
          {
            parent.onContext?()
          } else if ArticleWebView.isNextAction(target, nextShown: parent.header.next != nil) {
            parent.onNext?()
          }
        } else {
          openInBrowser(target, from: webView)
        }
        decisionHandler(.cancel)
        return
      }
      // Only the top-level article file may navigate; images are confined by CSP/read access.
      decisionHandler(
        target.standardizedFileURL == parent.url.standardizedFileURL ? .allow : .cancel)
    }
    /// Holding a web link adds Save to PageStash ahead of the system's own link actions.
    func webView(
      _ webView: WKWebView, contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
      completionHandler: @escaping (UIContextMenuConfiguration?) -> Void
    ) {
      let link = elementInfo.linkURL.flatMap { try? SharedLink.validate($0.absoluteString) }
      guard let link, let save = parent.onSaveLink else {
        completionHandler(nil)
        return
      }
      completionHandler(
        UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { suggested in
          let action = UIAction(
            title: "Save to PageStash", image: UIImage(systemName: "tray.and.arrow.down")
          ) { _ in save(link) }
          return UIMenu(
            title: link.host() ?? "",
            children: [UIMenu(options: .displayInline, children: [action])] + suggested)
        })
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
      if Date().timeIntervalSince(lastSaved) > 2 { save(scrollView) }
      if !restoring, scrollView.contentSize.height > scrollView.bounds.height {
        parent.readingProgress?.update(currentProgress(scrollView))
      }
      updateBars(scrollView)
    }
    private var lastOffset: CGFloat = 0
    private var dragStart: CGFloat = 0
    private func setBarsHidden(_ hidden: Bool) {
      // Assistive technologies keep the controls: VoiceOver and Switch Control can't scroll them back.
      let hidden =
        hidden && !UIAccessibility.isVoiceOverRunning && !UIAccessibility.isSwitchControlRunning
      if parent.scrollState.barsHidden != hidden { parent.scrollState.barsHidden = hidden }
    }
    /// Only the reader's own scrolling moves the bars; restores and re-layouts never do.
    private func updateBars(_ scroll: UIScrollView) {
      let y = scroll.contentOffset.y
      defer { lastOffset = y }
      // With Reduce Motion the bars stay put while scrolling; a tap still toggles them, without animation.
      guard !restoring, !parent.reduceMotion, scroll.isTracking || scroll.isDecelerating else {
        return
      }
      let end = scroll.contentSize.height - scroll.bounds.height
      if y < 40 || y > end - 40 {
        setBarsHidden(false)
      } else if y - lastOffset > 8 {
        setBarsHidden(true)
      } else if y - lastOffset < -8 {
        setBarsHidden(false)
      }
    }
    var pendingToggle: DispatchWorkItem?
    private var linkActivatedAt = Date.distantPast
    /// A tap toggles the bars after a short wait, unless it opened a link, was the second tap of a
    /// double tap, or stopped a moving page.
    @objc func toggleBars(_ tap: UITapGestureRecognizer) {
      if let pending = pendingToggle {
        pending.cancel()
        pendingToggle = nil
        return
      }
      if let scroll = (tap.view as? WKWebView)?.scrollView, scroll.isDecelerating { return }
      if Date().timeIntervalSince(linkActivatedAt) < 0.5 { return }
      let work = DispatchWorkItem { [weak self] in
        guard let self else { return }
        self.pendingToggle = nil
        self.setBarsHidden(!self.parent.scrollState.barsHidden)
      }
      pendingToggle = work
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
      // A tap on a highlight opens its menu instead, unless the tap already opened a link.
      (tap.view as? ReaderWebView)?.highlightTapped(at: tap.location(in: tap.view)) {
        [weak self] in
        guard let self, self.pendingToggle === work else { return false }
        work.cancel()
        self.pendingToggle = nil
        return true
      }
      openTappedImage(tap, instead: work)
    }
    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
      dragStart = scrollView.contentOffset.y
      lastUserScroll = Date()
    }
    func scrollViewWillEndDragging(
      _ scrollView: UIScrollView, withVelocity velocity: CGPoint,
      targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
      guard parent.paging else { return }
      let line = parent.scaledFontSize * parent.typography.lineSpacing.lineHeight
      let page = max(
        120, scrollView.bounds.height - parent.chromeInsets.top - parent.chromeInsets.bottom - line)
      let current = scrollView.contentOffset.y
      let moved = current - dragStart
      // Velocity decides first; distance only when the finger lifts without a flick.
      let direction: CGFloat =
        abs(velocity.y) > 0.2 ? (velocity.y > 0 ? 1 : -1) : (moved > 40 ? 1 : (moved < -40 ? -1 : 0))
      let end = max(0, scrollView.contentSize.height - scrollView.bounds.height)
      var target = dragStart + direction * page
      // Never move against the direction of travel, even after a drag longer than a page.
      if direction > 0 { target = max(target, current) }
      if direction < 0 { target = min(target, current) }
      targetContentOffset.pointee.y = min(end, max(0, target))
    }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { save(scrollView) }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
      if !decelerate { save(scrollView) }
    }
    func save(_ scroll: UIScrollView) {
      guard !restoring else { return }
      guard scroll.contentSize.height > scroll.bounds.height else { return }
      lastSaved = Date()
      position = currentProgress(scroll)
      parent.onProgress(position)
      recordAnchor(scroll, progress: position)
    }
    func currentProgress(_ scroll: UIScrollView) -> Double {
      ReadingScrollPosition.progress(
        offset: scroll.contentOffset.y, contentHeight: scroll.contentSize.height,
        viewportHeight: scroll.bounds.height, headerHeight: headerHeight)
    }
  }
}
