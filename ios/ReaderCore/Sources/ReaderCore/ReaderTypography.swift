import Foundation

/// The reader's typeface. Each is a font iOS already has, so no font files ship with the app.
public enum ReaderFont: String, CaseIterable, Sendable {
  case serif, sans, rounded, mono
  public var title: String {
    switch self {
    case .serif: return "New York"
    case .sans: return "San Francisco"
    case .rounded: return "Rounded"
    case .mono: return "Monospaced"
    }
  }
  /// The CSS `font-family` list; WebKit maps the `ui-` names to the system's own fonts.
  public var cssFamily: String {
    switch self {
    case .serif: return "ui-serif,Georgia,serif"
    case .sans: return "-apple-system,system-ui,sans-serif"
    case .rounded: return "ui-rounded,-apple-system,system-ui,sans-serif"
    case .mono: return "ui-monospace,Menlo,monospace"
    }
  }
}

/// Space between lines of body text.
public enum ReaderLineSpacing: String, CaseIterable, Sendable {
  case compact, standard, relaxed
  public var title: String {
    switch self {
    case .compact: return "Compact"
    case .standard: return "Standard"
    case .relaxed: return "Relaxed"
    }
  }
  /// CSS `line-height` for body text; `standard` is the reader's long-standing 1.6.
  public var lineHeight: Double {
    switch self {
    case .compact: return 1.4
    case .standard: return 1.6
    case .relaxed: return 1.85
    }
  }
}

/// How wide a column of text may grow, and the margin beside it. On iPhone the column is usually
/// as wide as the screen, so the margin is what changes there; on iPad the measure does.
public enum ReaderTextWidth: String, CaseIterable, Sendable {
  case narrow, standard, wide
  public var title: String {
    switch self {
    case .narrow: return "Narrow"
    case .standard: return "Standard"
    case .wide: return "Wide"
    }
  }
  /// CSS `max-width` of the body, in em; `standard` is the reader's long-standing 36em.
  public var maxWidthEm: Double {
    switch self {
    case .narrow: return 30
    case .standard: return 36
    case .wide: return 44
    }
  }
  /// Left and right padding of the body, in CSS pixels; `standard` is the long-standing 18.
  public var sideMargin: Double {
    switch self {
    case .narrow: return 32
    case .standard: return 18
    case .wide: return 10
    }
  }
}

/// Every typography choice the reader applies to an article, beside text size and theme.
public struct ReaderTypography: Equatable, Sendable {
  public var font: ReaderFont
  public var lineSpacing: ReaderLineSpacing
  public var width: ReaderTextWidth
  public var justified: Bool
  public init(
    font: ReaderFont = .serif, lineSpacing: ReaderLineSpacing = .standard,
    width: ReaderTextWidth = .standard, justified: Bool = false
  ) {
    self.font = font
    self.lineSpacing = lineSpacing
    self.width = width
    self.justified = justified
  }
  /// The reader as it looked before these settings existed.
  public static let standard = ReaderTypography()
  /// CSS `text-align` for body text. Headings and the reader's own header keep `start`.
  public var textAlign: String { justified ? "justify" : "start" }
}
