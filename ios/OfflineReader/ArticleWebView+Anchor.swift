import ReaderCore
import UIKit
import WebKit

/// Keeps the reading place on the same paragraph when the text reflows (text size, font, width,
/// line spacing) and when the article opens again. The synced 0–1 fraction is unchanged; the
/// text anchor (ReaderCore `ReadingAnchor`) is device-local and used ahead of it when it exists.
extension ArticleWebView {
  /// The anchor a presentation should keep: a known one (or none); the one at the reading line of
  /// the page as it is laid out now, measured before restyling; or the one the previous style
  /// script kept on the page. Scripts run in order, so `pending` is always the target of the
  /// restore in progress, even before its reply reaches the app.
  enum AnchorRequest {
    case restore(ReadingAnchor?)
    case capture(line: Double)
    case pending
    var javaScript: String {
      switch self {
      case .restore(nil): return "null"
      case .restore(let anchor?): return "{index:\(anchor.index),offset:\(anchor.offset)}"
      case .capture(let line): return "captureAnchor(\(line))"
      case .pending: return "window[Symbol.for('OfflineReader.pendingAnchor')] || null"
      }
    }
  }
  /// Page functions shared by the style, measure and capture scripts. Blocks are counted outside
  /// the reader's own header and footer, found by reference since an article may reuse their IDs.
  /// A box's top plus `scrollY` is its document position whatever the page's scroll state.
  static let anchorFunctions = """
    const anchorBlocks = () => {
      const skip = [window[Symbol.for('OfflineReader.articleHeader')], window[Symbol.for('OfflineReader.articleFooter')]].filter(Boolean);
      return Array.from(document.body.querySelectorAll('\(ReadingAnchor.blockSelector)')).filter(node => !skip.some(part => part.contains(node)));
    };
    const captureAnchor = line => {
      const blocks = anchorBlocks();
      for (let index = 0; index < blocks.length; index++) {
        const box = blocks[index].getBoundingClientRect(); const top = box.top + window.scrollY;
        if (box.height > 0 && top + box.height > line) return {index, offset: Math.min(1, Math.max(0, (line - top) / box.height))};
      }
      return null;
    };
    const withAnchor = (result, anchor) => {
      const node = anchor ? anchorBlocks()[anchor.index] : null;
      if (!node) return result;
      const box = node.getBoundingClientRect();
      result.anchorIndex = anchor.index; result.anchorOffset = anchor.offset; result.anchorY = box.top + window.scrollY + anchor.offset * box.height;
      return result;
    };
    """
  static func captureScript(line: Double) -> String {
    """
    (() => {
    \(anchorFunctions)
    return withAnchor({}, captureAnchor(\(line)));
    })();
    """
  }
  /// The anchor a script reported, recorded with the reading fraction it belongs to.
  static func anchor(from value: Any?, progress: Double) -> ReadingAnchor? {
    guard let result = value as? [String: NSNumber], let index = result["anchorIndex"]?.intValue,
      let offset = result["anchorOffset"]?.doubleValue
    else { return nil }
    return ReadingAnchor(index: index, offset: offset, progress: progress)
  }
}

extension ArticleWebView.Coordinator {
  /// The reading line in document pixels: the top of the text under the reader's top bar.
  func readingLine(_ scroll: UIScrollView) -> Double {
    ReadingAnchor.line(
      contentOffset: scroll.contentOffset.y, topInset: parent.chromeInsets.top,
      zoomScale: scroll.zoomScale)
  }
  /// Applies a changed presentation in place. A restore still under way keeps its target (kept on
  /// the page, since its reply may not have arrived); otherwise
  /// the paragraph at the top of the screen stays there. At the start of the article (inside the
  /// header) the fraction alone keeps the top in view.
  func represent(_ web: WKWebView) {
    if restoring {
      present(web, progress: position, anchor: .pending)
      return
    }
    let progress = currentProgress(web.scrollView)
    present(
      web, progress: progress,
      anchor: progress > 0 ? .capture(line: readingLine(web.scrollView)) : .restore(nil))
  }
  /// Records the text anchor for a position just saved.
  func recordAnchor(_ scroll: UIScrollView, progress: Double) {
    guard progress > 0, let web, let record = parent.onAnchor else { return }
    let expected = loaded
    web.evaluateJavaScript(ArticleWebView.captureScript(line: readingLine(scroll))) {
      [weak self] value, _ in
      guard let self, expected == self.loaded,
        let anchor = ArticleWebView.anchor(from: value, progress: progress)
      else { return }
      record(anchor)
    }
  }
}
