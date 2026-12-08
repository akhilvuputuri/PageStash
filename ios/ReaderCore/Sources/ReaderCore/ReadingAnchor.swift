import Foundation

/// A reading place tied to the text rather than to the scroll height: the first text block at the
/// top of the screen and how far into it the top is. Text size, font and width reflow the page
/// and move a scroll fraction, but the same block and offset still find the same paragraph.
///
/// Device-local only. `progress` is the synced 0–1 fraction recorded at the same moment; the
/// anchor is used only while the saved fraction still equals it, so any other change of position
/// (listening, another device, finishing) falls back to the fraction.
public struct ReadingAnchor: Equatable, Sendable {
  /// What the reader counts as a block, in document order, outside its own header and footer.
  public static let blockSelector = "p,h1,h2,h3,h4,h5,h6,li,blockquote,pre,figure"
  /// Index of the block among `blockSelector` matches.
  public let index: Int
  /// How far down the block the top of the screen is, as a fraction of its height (0–1).
  public let offset: Double
  /// The synced reading fraction recorded with this anchor.
  public let progress: Double

  public init?(index: Int, offset: Double, progress: Double) {
    guard index >= 0, offset.isFinite, progress.isFinite else { return nil }
    self.index = index
    self.offset = min(1, max(0, offset))
    self.progress = min(1, max(0, progress))
  }
  /// How it is kept in the local store.
  public var stored: String { "\(index) \(offset) \(progress)" }
  public init?(stored: String) {
    let parts = stored.split(separator: " ")
    guard parts.count == 3, let index = Int(parts[0]), let offset = Double(parts[1]),
      let progress = Double(parts[2])
    else { return nil }
    self.init(index: index, offset: offset, progress: progress)
  }
  /// True when this anchor was recorded at the given saved fraction.
  public func matches(progress other: Double) -> Bool { abs(progress - other) < 0.0001 }

  /// The reading line, in document (CSS) pixels: the top of the text area under the top bar.
  public static func line(contentOffset: Double, topInset: Double, zoomScale: Double) -> Double {
    (contentOffset + topInset) / max(zoomScale, 0.01)
  }
  /// The scroll offset that puts the document point `anchorY` on the reading line, kept within
  /// the scrollable range.
  public static func contentOffset(
    anchorY: Double, topInset: Double, zoomScale: Double, contentHeight: Double,
    viewportHeight: Double
  ) -> Double {
    let range = max(0, contentHeight - viewportHeight)
    return min(range, max(0, anchorY * zoomScale - topInset))
  }
}
