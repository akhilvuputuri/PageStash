import ReaderCore
import SwiftUI

/// UserDefaults keys for the reader's typography, read by `ArticleWebView` and the controls below.
enum ReaderTypographyKeys {
  static let font = "readerFont"
  static let lineSpacing = "readerLineSpacing"
  static let width = "readerWidth"
  static let justified = "readerJustified"
}

/// Publishes the stored typography to the reader. A UIKit-backed view does not refresh for its own
/// `@AppStorage` changes (seen in ArticleWebViewTests, 8 December 2026: the page was not
/// restyled), so a SwiftUI modifier reads them and
/// passes them down through the environment, which does refresh it.
struct ReaderTypographyEnvironment: ViewModifier {
  @AppStorage(ReaderTypographyKeys.font) private var font = ReaderFont.serif
  @AppStorage(ReaderTypographyKeys.lineSpacing) private var spacing = ReaderLineSpacing.standard
  @AppStorage(ReaderTypographyKeys.width) private var width = ReaderTextWidth.standard
  @AppStorage(ReaderTypographyKeys.justified) private var justified = false
  func body(content: Content) -> some View {
    content.environment(
      \.readerTypography,
      ReaderTypography(font: font, lineSpacing: spacing, width: width, justified: justified))
  }
}
private struct ReaderTypographyKey: EnvironmentKey {
  static let defaultValue = ReaderTypography.standard
}
extension EnvironmentValues {
  var readerTypography: ReaderTypography {
    get { self[ReaderTypographyKey.self] }
    set { self[ReaderTypographyKey.self] = newValue }
  }
}
extension View {
  /// Applies the reader's stored typography to an `ArticleWebView` inside.
  func readerTypography() -> some View { modifier(ReaderTypographyEnvironment()) }
}

/// Font, line spacing, width and justification in the reader's Text and Theme sheet. Each control
/// is its own small view so the sheet type-checks quickly; changes apply to the open article live.
struct ReaderTypographySection: View {
  @Environment(\.themeTokens) private var tokens
  var body: some View {
    Section {
      ReaderFontPicker()
      ReaderLineSpacingPicker()
      ReaderTextWidthPicker()
      ReaderJustifyToggle()
    } header: {
      Text("Typography")
    } footer: {
      Text("Your place stays on the same paragraph when the text changes.")
        .foregroundStyle(tokens.secondaryInk.color)
    }.readerRowBackground()
  }
}

struct ReaderFontPicker: View {
  @AppStorage(ReaderTypographyKeys.font) private var font = ReaderFont.serif
  var body: some View {
    Picker("Font", selection: $font) {
      ForEach(ReaderFont.allCases, id: \.self) { choice in
        Text(choice.title).tag(choice)
      }
    }
  }
}

struct ReaderLineSpacingPicker: View {
  @AppStorage(ReaderTypographyKeys.lineSpacing) private var spacing = ReaderLineSpacing.standard
  var body: some View {
    Picker("Line Spacing", selection: $spacing) {
      ForEach(ReaderLineSpacing.allCases, id: \.self) { choice in
        Text(choice.title).tag(choice)
      }
    }
  }
}

struct ReaderTextWidthPicker: View {
  @AppStorage(ReaderTypographyKeys.width) private var width = ReaderTextWidth.standard
  var body: some View {
    Picker("Width", selection: $width) {
      ForEach(ReaderTextWidth.allCases, id: \.self) { choice in
        Text(choice.title).tag(choice)
      }
    }
  }
}

struct ReaderJustifyToggle: View {
  @AppStorage(ReaderTypographyKeys.justified) private var justified = false
  var body: some View {
    Toggle("Justify Text", isOn: $justified)
  }
}
