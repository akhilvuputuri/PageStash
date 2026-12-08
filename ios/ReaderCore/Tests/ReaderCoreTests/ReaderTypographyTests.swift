import XCTest

@testable import ReaderCore

final class ReaderTypographyTests: XCTestCase {
  func testStandardMatchesTheLongStandingReaderStyle() {
    let standard = ReaderTypography.standard
    XCTAssertEqual(standard.font.cssFamily, "ui-serif,Georgia,serif")
    XCTAssertEqual(standard.lineSpacing.lineHeight, 1.6)
    XCTAssertEqual(standard.width.maxWidthEm, 36)
    XCTAssertEqual(standard.width.sideMargin, 18)
    XCTAssertEqual(standard.textAlign, "start")
  }
  func testChoicesProduceDistinctCSS() {
    XCTAssertEqual(Set(ReaderFont.allCases.map(\.cssFamily)).count, ReaderFont.allCases.count)
    XCTAssertEqual(ReaderFont.rounded.cssFamily.split(separator: ",").first, "ui-rounded")
    XCTAssertEqual(ReaderFont.mono.cssFamily.split(separator: ",").first, "ui-monospace")
    XCTAssertEqual(ReaderFont.sans.cssFamily.split(separator: ",").first, "-apple-system")
    let heights = ReaderLineSpacing.allCases.map(\.lineHeight)
    XCTAssertEqual(heights, heights.sorted())
    XCTAssertEqual(Set(heights).count, heights.count)
    let widths = ReaderTextWidth.allCases.map(\.maxWidthEm)
    XCTAssertEqual(widths, widths.sorted())
    // A wider column has smaller margins, so the setting is visible on a phone-width screen.
    let margins = ReaderTextWidth.allCases.map(\.sideMargin)
    XCTAssertEqual(margins, margins.sorted(by: >))
    XCTAssertEqual(ReaderTypography(justified: true).textAlign, "justify")
  }
  func testSettingsRoundTripThroughTheirStoredNames() {
    for font in ReaderFont.allCases { XCTAssertEqual(ReaderFont(rawValue: font.rawValue), font) }
    for spacing in ReaderLineSpacing.allCases {
      XCTAssertEqual(ReaderLineSpacing(rawValue: spacing.rawValue), spacing)
    }
    for width in ReaderTextWidth.allCases {
      XCTAssertEqual(ReaderTextWidth(rawValue: width.rawValue), width)
    }
    XCTAssertNil(ReaderFont(rawValue: "comic"))
  }
}

final class ReadingAnchorTests: XCTestCase {
  func testStoredFormRoundTripsAndRejectsInvalidValues() throws {
    let anchor = try XCTUnwrap(ReadingAnchor(index: 12, offset: 0.375, progress: 0.4213))
    XCTAssertEqual(ReadingAnchor(stored: anchor.stored), anchor)
    XCTAssertNil(ReadingAnchor(stored: ""))
    XCTAssertNil(ReadingAnchor(stored: "1 0.5"))
    XCTAssertNil(ReadingAnchor(stored: "x 0.5 0.2"))
    XCTAssertNil(ReadingAnchor(index: -1, offset: 0, progress: 0))
    XCTAssertNil(ReadingAnchor(index: 0, offset: .nan, progress: 0))
    XCTAssertEqual(ReadingAnchor(index: 0, offset: 1.4, progress: -2)?.offset, 1)
    XCTAssertEqual(ReadingAnchor(index: 0, offset: 1.4, progress: -2)?.progress, 0)
  }
  func testMatchesOnlyTheFractionItWasRecordedWith() throws {
    let anchor = try XCTUnwrap(ReadingAnchor(index: 3, offset: 0.5, progress: 0.42))
    XCTAssertTrue(anchor.matches(progress: 0.42))
    XCTAssertFalse(anchor.matches(progress: 0.43))
  }
  func testLineAndOffsetRoundTrip() {
    let line = ReadingAnchor.line(contentOffset: 1200, topInset: 100, zoomScale: 1)
    XCTAssertEqual(line, 1300)
    XCTAssertEqual(
      ReadingAnchor.contentOffset(
        anchorY: line, topInset: 100, zoomScale: 1, contentHeight: 5000, viewportHeight: 800),
      1200)
    let zoomed = ReadingAnchor.line(contentOffset: 1200, topInset: 100, zoomScale: 2)
    XCTAssertEqual(
      ReadingAnchor.contentOffset(
        anchorY: zoomed, topInset: 100, zoomScale: 2, contentHeight: 10000, viewportHeight: 800),
      1200)
  }
  func testOffsetStaysWithinTheScrollableRange() {
    XCTAssertEqual(
      ReadingAnchor.contentOffset(
        anchorY: 40, topInset: 100, zoomScale: 1, contentHeight: 5000, viewportHeight: 800), 0)
    XCTAssertEqual(
      ReadingAnchor.contentOffset(
        anchorY: 9000, topInset: 100, zoomScale: 1, contentHeight: 5000, viewportHeight: 800), 4200)
    XCTAssertEqual(
      ReadingAnchor.contentOffset(
        anchorY: 300, topInset: 100, zoomScale: 1, contentHeight: 500, viewportHeight: 800), 0)
  }
}
