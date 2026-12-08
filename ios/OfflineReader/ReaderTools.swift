import Combine
import ReaderCore
import SafariServices
import SwiftUI
import WebKit

// The reader's tools around the article web view: the system find bar, the image viewer, the
// in-app browser for links, keeping the screen awake and the end-of-article card. The decisions
// live in ReaderCore's `ReaderTools`, where they are tested.

extension ReaderTools {
  /// The end-of-article card offering the next article, as a script expression that makes the
  /// link. It reads the title from the style script's `metadata.next` (ArticleWebView.swift).
  static func nextCardScript(href: String, scale: Double) -> String {
    """
    (() => {
    const card=document.createElement('a'); card.href='\(href)'; card.setAttribute('role','button');
    card.setAttribute('aria-label','Next article: '+metadata.next);
    card.style.display='block'; card.style.margin=metadata.finish?'28px 0 0':'0'; card.style.padding='12px 16px'; card.style.minHeight='44px'; card.style.boxSizing='border-box';
    card.style.border='1px solid var(--reader-separator)'; card.style.borderRadius='12px'; card.style.textDecoration='none'; card.style.textAlign='start';
    card.style.fontFamily='-apple-system,system-ui,sans-serif';
    const label=document.createElement('div'); label.textContent='Next Article'; label.style.fontSize=(13*\(scale))+'px'; label.style.color='var(--reader-secondary)'; label.style.fontWeight='600';
    const title=document.createElement('div'); title.textContent=metadata.next; title.style.fontSize=(17*\(scale))+'px'; title.style.color='var(--reader-ink)'; title.style.fontWeight='600'; title.style.marginTop='2px';
    card.append(label,title); return card;
    })()
    """
  }
}

extension UIView {
  /// The view controller on top of this view's window, for presenting over the reader.
  fileprivate var topPresenter: UIViewController? {
    var top = window?.rootViewController
    while let presented = top?.presentedViewController, !presented.isBeingDismissed {
      top = presented
    }
    return top
  }
}

extension WKWebView {
  /// Shows the system find bar. After a menu action, so the menu has let go of focus first.
  func presentFind() {
    DispatchQueue.main.async { [weak self] in
      self?.findInteraction?.presentFindNavigator(showingReplace: false)
    }
  }
}

extension ArticleWebView.Coordinator {
  /// A tapped web link opens in the in-app browser; other links do nothing.
  func openInBrowser(_ url: URL, from web: WKWebView) {
    guard case .browser(let page) = ReaderTools.route(url), let presenter = web.topPresenter
    else { return }
    let browser = SFSafariViewController(url: page)
    // Over, not instead of, the reader: a full-screen presentation removes the reader's view,
    // which runs its close handling (saving, sync, screen awake) as if it had been closed.
    browser.modalPresentationStyle = .overFullScreen
    // Over full screen leaves the status bar to the reader unless the browser takes it.
    browser.modalPresentationCapturesStatusBarAppearance = true
    presenter.present(browser, animated: true)
  }

  /// The image at a point in the page's viewport (CSS pixels): its source and alt text, or null
  /// when there is none or it sits inside a link.
  static func imageScript(x: Double, y: Double) -> String {
    """
    (() => {
    const hit = document.elementFromPoint(\(x), \(y));
    const image = hit && hit.closest('img');
    if (!image || image.closest('a')) return null;
    return {src: image.currentSrc || image.src || '', alt: image.alt || ''};
    })();
    """
  }
  /// Finds whether the tap landed on one of the article's own images (page script stays off, so
  /// the reader asks the page from here) and opens it full screen instead of toggling the bars.
  /// Images inside links follow the link.
  func openTappedImage(_ tap: UITapGestureRecognizer, instead toggle: DispatchWorkItem) {
    guard let web = tap.view as? WKWebView else { return }
    let point = tap.location(in: web)
    let scale = max(web.scrollView.zoomScale, 0.01)
    let script = Self.imageScript(x: point.x / scale, y: point.y / scale)
    let article = parent.url
    web.evaluateJavaScript(script) { [weak self, weak web] value, _ in
      // A second tap, a link or a newer tap cancelled the toggle: leave it alone.
      guard let self, let web, !toggle.isCancelled,
        let found = value as? [String: String], let source = found["src"],
        let file = ReaderTools.localImage(source: source, article: article),
        let image = UIImage(contentsOfFile: file.path), let presenter = web.topPresenter
      else { return }
      toggle.cancel()
      if self.pendingToggle === toggle { self.pendingToggle = nil }
      let viewer = UIHostingController(rootView: AnyView(EmptyView()))
      viewer.rootView = AnyView(
        ArticleImageViewer(image: image, alt: found["alt"] ?? "") { [weak viewer] in
          viewer?.dismiss(animated: true)
        })
      viewer.modalPresentationStyle = .overFullScreen
      viewer.overrideUserInterfaceStyle = .dark
      // Light status bar text over the black viewer, whatever the reader's theme.
      viewer.modalPresentationCapturesStatusBarAppearance = true
      presenter.present(viewer, animated: true)
    }
  }
}

/// An article image full screen on black: pinch or double-tap to zoom, Close and Share.
struct ArticleImageViewer: View {
  let image: UIImage
  let alt: String
  let close: () -> Void
  private var name: String { alt.isEmpty ? "Image" : alt }
  var body: some View {
    NavigationStack {
      ZoomableImage(image: image, label: alt)
        .ignoresSafeArea()
        .background(Color.black.ignoresSafeArea())
        .toolbar { viewerToolbar }
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
    }
    .preferredColorScheme(.dark)
    .accessibilityAction(.escape, close)
  }
  @ToolbarContentBuilder private var viewerToolbar: some ToolbarContent {
    ToolbarItem(placement: .topBarLeading) { CloseButton(action: close) }
    ToolbarItem(placement: .topBarTrailing) {
      let picture = Image(uiImage: image)
      ShareLink(item: picture, preview: SharePreview(name, image: picture)) {
        Image(systemName: "square.and.arrow.up")
      }.accessibilityLabel("Share Image")
    }
  }
}

/// A zooming scroll view around the image: pinch from 1x to 4x, double tap to zoom in at the
/// tapped point or back out.
struct ZoomableImage: UIViewRepresentable {
  let image: UIImage
  /// The image's alt text, read by VoiceOver.
  let label: String
  func makeUIView(context: Context) -> ZoomingImageView { ZoomingImageView(image: image, label: label) }
  func updateUIView(_ view: ZoomingImageView, context: Context) {}
}

final class ZoomingImageView: UIScrollView, UIScrollViewDelegate {
  private let imageView = UIImageView()
  init(image: UIImage, label: String) {
    super.init(frame: .zero)
    imageView.image = image
    imageView.contentMode = .scaleAspectFit
    imageView.isAccessibilityElement = true
    imageView.accessibilityTraits = .image
    imageView.accessibilityLabel = label.isEmpty ? "Image" : label
    addSubview(imageView)
    delegate = self
    minimumZoomScale = 1
    maximumZoomScale = 4
    contentInsetAdjustmentBehavior = .never
    showsHorizontalScrollIndicator = false
    showsVerticalScrollIndicator = false
    backgroundColor = .black
    let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
    doubleTap.numberOfTapsRequired = 2
    addGestureRecognizer(doubleTap)
  }
  required init?(coder: NSCoder) { nil }
  override func layoutSubviews() {
    super.layoutSubviews()
    // The image fits the screen at 1x; zooming scales this frame.
    if zoomScale == minimumZoomScale, imageView.frame.size != bounds.size {
      imageView.frame = bounds
      contentSize = bounds.size
    }
  }
  func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
  @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
    let animated = !UIAccessibility.isReduceMotionEnabled
    guard zoomScale == minimumZoomScale else {
      setZoomScale(minimumZoomScale, animated: animated)
      return
    }
    let point = tap.location(in: imageView)
    let scale = maximumZoomScale / 2
    let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
    zoom(
      to: CGRect(
        x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width,
        height: size.height),
      animated: animated)
  }
}

/// Keeps the screen from dimming and locking while an article is open or Listen is playing, with
/// PageStash in the foreground and the Settings switch on. Always handed back otherwise.
@MainActor final class ScreenAwake {
  static let shared = ScreenAwake()
  static let settingKey = "keepScreenAwake"
  private var openReaders = 0
  /// Set by `ListeningPlayer` whenever playback starts, pauses or stops.
  var listening = false {
    didSet { if listening != oldValue { apply() } }
  }
  private var observers: Set<AnyCancellable> = []
  private init() {
    // Checked once active again: during willEnterForeground the state still reads .background.
    for name in [
      UIApplication.didEnterBackgroundNotification, UIApplication.didBecomeActiveNotification,
    ] {
      NotificationCenter.default.publisher(for: name)
        .sink { [weak self] _ in self?.apply() }.store(in: &observers)
    }
  }
  static var enabled: Bool { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true }
  func readerOpened() {
    openReaders += 1
    apply()
  }
  func readerClosed() {
    openReaders = max(0, openReaders - 1)
    apply()
  }
  func apply() {
    let awake = ReaderTools.keepsScreenAwake(
      enabled: Self.enabled, foreground: UIApplication.shared.applicationState != .background,
      readerOpen: openReaders > 0, listening: listening)
    if UIApplication.shared.isIdleTimerDisabled != awake {
      UIApplication.shared.isIdleTimerDisabled = awake
    }
  }
}

/// The Settings switch for keeping the screen on while reading and listening.
struct ReadingScreenSettings: View {
  @AppStorage(ScreenAwake.settingKey) private var keepAwake = true
  @Environment(\.themeTokens) private var tokens
  var body: some View {
    Section {
      Toggle("Keep Screen On", isOn: $keepAwake)
        .onChange(of: keepAwake) { _, _ in ScreenAwake.shared.apply() }
    } header: {
      Text("Reading")
    } footer: {
      Text(
        "While an article is open, or Listen is playing with PageStash on screen, your iPhone doesn't dim or lock on its own."
      ).foregroundStyle(tokens.secondaryInk.color)
    }.readerRowBackground()
  }
}
