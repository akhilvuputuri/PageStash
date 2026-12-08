import ReaderCore
import SwiftUI
import WidgetKit

// What each widget shows is decided by `ReadingWidget` in ReaderCore (unit tested); these views
// only lay it out. The app writes the snapshot and reloads these timelines whenever it changes,
// and WidgetKit reloads them after a widget button's intent returns.

struct ReadingEntry: TimelineEntry {
  let date: Date
  let snapshot: ReadingWidget.Snapshot?
  let cursor: ReadingWidget.Cursor?
  /// The widget's choice (8 December 2026; WidgetConfiguration.swift).
  var filter: WidgetFilter = .all
  func display(listLength: Int = 4) -> ReadingWidget.Display {
    ReadingWidget.display(snapshot, cursor: cursor, listLength: listLength, filter: filter)
  }
  /// The snapshot narrowed to the widget's choice.
  var shown: ReadingWidget.Snapshot? { snapshot?.selecting(filter) }
}

struct ReadingProvider: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> ReadingEntry {
    func sample(_ id: String, _ title: String, _ source: String, _ progress: Double, _ minutes: Int)
      -> ReadingWidget.Article
    {
      .init(id: id, title: title, source: source, progress: progress, minutes: minutes)
    }
    return ReadingEntry(
      date: Date(),
      snapshot: .init(
        article: sample("p1", "A calmer reading library", "example.com", 0.4, 6),
        upNext: [
          sample("p2", "Notes on slow software", "example.org", 0, 9),
          sample("p3", "The case for reading offline", "example.net", 0, 4),
          sample("p4", "Small tools, long lives", "example.com", 0, 12),
        ], updated: Date()),
      cursor: nil)
  }
  func snapshot(for configuration: ReadingWidgetConfiguration, in context: Context) async
    -> ReadingEntry
  {
    context.isPreview ? placeholder(in: context) : current(configuration.filter)
  }
  // Nothing in a snapshot changes with time, so there is no schedule: the app and the buttons
  // reload it.
  func timeline(for configuration: ReadingWidgetConfiguration, in context: Context) async
    -> Timeline<ReadingEntry>
  {
    Timeline(entries: [current(configuration.filter)], policy: .never)
  }
  private func current(_ filter: WidgetFilter) -> ReadingEntry {
    ReadingEntry(
      date: Date(), snapshot: ContinueReading.load(), cursor: ContinueReading.cursor(for: filter),
      filter: filter)
  }
}

/// "Up Next", or "Up Next · Favourites" on a widget set to a filter or collection.
private func heading(_ base: String, _ display: ReadingWidget.Display) -> String {
  display.filter.map { "\(base) · \($0.title)" } ?? base
}

/// "Source · 5 min left", as the Library row writes it.
private func details(_ article: ReadingWidget.Article, started: Bool) -> String? {
  let time = article.minutes.map {
    started && article.progress > 0 ? "\($0) min left" : "\($0) min"
  }
  let parts = [article.source, time].compactMap { $0 }
  return parts.isEmpty ? nil : parts.joined(separator: " · ")
}

// MARK: Continue Reading

struct ContinueReadingView: View {
  @Environment(\.widgetFamily) private var family
  let entry: ReadingEntry
  var body: some View {
    let display = entry.display()
    content(display)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .containerBackground(.fill.tertiary, for: .widget)
      .widgetURL(url(display))
  }
  private func url(_ display: ReadingWidget.Display) -> URL {
    if let article = display.article { return ContinueReading.link(article.id) }
    return display.state == .empty ? ContinueReading.saveLink : ContinueReading.appLink
  }
  @ViewBuilder private func content(_ display: ReadingWidget.Display) -> some View {
    switch family {
    case .accessoryInline:
      Label(display.inline, systemImage: "book")
    case .accessoryCircular:
      CircularView(display: display)
    case .accessoryRectangular:
      if let article = display.article {
        VStack(alignment: .leading, spacing: 2) {
          Text(article.title).font(.system(.headline, design: .serif)).lineLimit(2)
            .privacySensitive()
          if display.state == .continueReading {
            ProgressView(value: article.progress).accessibilityLabel(percent(article))
          } else {
            Text("Up Next").font(.caption).foregroundStyle(.secondary)
          }
        }
      } else {
        MessageView(display: display, compact: true)
      }
    default:
      if let article = display.article {
        ArticleCard(display: display, article: article, family: family)
      } else {
        MessageView(display: display, compact: false)
      }
    }
  }
}

private func percent(_ article: ReadingWidget.Article) -> String {
  "\(Int((article.progress * 100).rounded())) percent read"
}

/// The Home Screen card: the article, its progress, and Done and Next.
private struct ArticleCard: View {
  let display: ReadingWidget.Display
  let article: ReadingWidget.Article
  let family: WidgetFamily
  private var small: Bool { family == .systemSmall }
  private var inProgress: Bool { display.state == .continueReading }
  var body: some View {
    VStack(alignment: .leading, spacing: small ? 4 : 6) {
      Text(heading(inProgress ? "Continue Reading" : "Up Next", display))
        .font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
      // Titles can be private; the system redacts them on a locked device when configured.
      // Small widgets also show in StandBy and CarPlay, so their text stays headline-sized.
      Text(article.title)
        .font(.system(small ? .headline : .title3, design: .serif))
        .lineLimit(small ? 3 : 2).privacySensitive().invalidatableContent()
      if !small, let line = details(article, started: inProgress) {
        Text(line).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer(minLength: 0)
      if inProgress {
        ProgressView(value: article.progress).accessibilityLabel(percent(article))
      }
      HStack(spacing: 8) {
        // Runs in the app, which marks it done through the reader's Done Reading path and syncs.
        // An article not yet started says Archive, which is what that does to it.
        let finish = display.finish ?? .done
        Button(intent: FinishArticleIntent(articleID: article.id)) {
          Label(finish.title, systemImage: finish.systemImage)
            .frame(maxWidth: .infinity, minHeight: 32)
        }
        .accessibilityLabel(finish.accessibilityLabel)
        if display.canAdvance {
          Button(intent: ShowNextArticleIntent(filter: display.filter ?? .all)) {
            Label("Next", systemImage: "forward")
              .frame(maxWidth: .infinity, minHeight: 32)
          }
          .accessibilityLabel("Show the next article")
        }
      }
      .labelStyle(.adaptive(iconOnly: small))
      .font(.subheadline.weight(.semibold))
      .buttonStyle(.bordered)
    }
  }
}

private extension LabelStyle where Self == AdaptiveLabelStyle {
  static func adaptive(iconOnly: Bool) -> AdaptiveLabelStyle { AdaptiveLabelStyle(iconOnly: iconOnly) }
}
/// Icons only in the small widget, where two titled buttons don't fit.
private struct AdaptiveLabelStyle: LabelStyle {
  let iconOnly: Bool
  func makeBody(configuration: Configuration) -> some View {
    if iconOnly {
      configuration.icon
    } else {
      HStack(spacing: 4) {
        configuration.icon
        configuration.title
      }
    }
  }
}

/// Lock Screen circle: the article in progress as a gauge, otherwise what there is to read.
private struct CircularView: View {
  let display: ReadingWidget.Display
  var body: some View {
    if display.state == .continueReading, let article = display.article {
      Gauge(value: article.progress) {
        Image(systemName: "book")
      } currentValueLabel: {
        Text("\(Int((article.progress * 100).rounded()))")
      }
      .gaugeStyle(.accessoryCircularCapacity)
      .accessibilityLabel(percent(article))
    } else {
      ZStack {
        AccessoryWidgetBackground()
        Image(systemName: display.state == .empty ? "plus" : "book")
          .font(.title3.weight(.semibold))
      }
      .accessibilityLabel(display.inline)
    }
  }
}

/// No article to show: say why, and the tap opens the app (or its Save sheet).
private struct MessageView: View {
  let display: ReadingWidget.Display
  let compact: Bool
  private var title: String {
    switch display.state {
    case .empty: return "Save something to read"
    case .signedOut: return "Sign in to PageStash"
    case .noMatches: return display.inline
    default: return "Open PageStash"
    }
  }
  private var detail: String {
    switch display.state {
    case .empty: return "Articles you save appear here."
    case .signedOut: return "Your reading appears here once you sign in."
    case .noMatches: return "Matching articles appear here. Edit the widget to show others."
    default: return "Your reading appears here."
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Label(title, systemImage: display.state == .empty ? "plus.circle" : "book")
        .font(.headline)
      Text(detail).font(compact ? .caption : .subheadline).foregroundStyle(.secondary)
    }
  }
}

struct ContinueReadingWidget: Widget {
  var body: some WidgetConfiguration {
    // Update, 8 December 2026: configurable, so each widget can show a filter or collection.
    AppIntentConfiguration(
      kind: ContinueReading.widgetKind, intent: ReadingWidgetConfiguration.self,
      provider: ReadingProvider()
    ) {
      ContinueReadingView(entry: $0)
    }
    .configurationDisplayName("Continue Reading")
    .description("Pick up the article you were reading, mark it done, or see what's next.")
    .supportedFamilies([
      .systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline,
    ])
  }
}

// MARK: Up Next

struct UpNextView: View {
  @Environment(\.widgetFamily) private var family
  let entry: ReadingEntry
  var body: some View {
    let display = entry.display(listLength: family == .systemLarge ? 4 : 2)
    Group {
      if display.list.isEmpty {
        MessageView(display: display, compact: false)
          .widgetURL(display.state == .empty ? ContinueReading.saveLink : ContinueReading.appLink)
      } else {
        VStack(alignment: .leading, spacing: family == .systemLarge ? 10 : 6) {
          HStack {
            Text(heading("Up Next", display)).font(.caption.weight(.semibold)).lineLimit(1)
            Spacer()
            Text("\(entry.shown?.toRead ?? display.list.count) to read").font(.caption)
          }
          .foregroundStyle(.secondary)
          ForEach(display.list, id: \.id) { article in
            Link(destination: ContinueReading.link(article.id)) {
              row(article, inProgress: article.id == entry.shown?.article?.id)
            }
          }
          Spacer(minLength: 0)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .containerBackground(.fill.tertiary, for: .widget)
  }
  private func row(_ article: ReadingWidget.Article, inProgress: Bool) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(article.title).font(.system(.headline, design: .serif))
        .lineLimit(family == .systemLarge ? 2 : 1).privacySensitive()
      let line = [inProgress ? "Reading" : nil, details(article, started: inProgress)]
        .compactMap { $0 }.joined(separator: " · ")
      if !line.isEmpty {
        Text(line).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
  }
}

struct UpNextWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: ContinueReading.upNextKind, intent: ReadingWidgetConfiguration.self,
      provider: ReadingProvider()
    ) {
      UpNextView(entry: $0)
    }
    .configurationDisplayName("Up Next")
    .description("The next articles in your Library. Tap one to read it.")
    .supportedFamilies([.systemMedium, .systemLarge])
  }
}

// MARK: Controls (iOS 18)

/// Opens the article in progress (else the top of Up Next) from Control Center, the Lock Screen
/// or the Action button.
@available(iOS 18.0, *)
struct ContinueReadingControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "ContinueReadingControl") {
      ControlWidgetButton(action: ResumeReadingIntent()) {
        Label("Continue Reading", systemImage: "book")
      }
    }
    .displayName("Continue Reading")
    .description("Opens the article you're reading in PageStash.")
  }
}

/// Saves the link on the clipboard. It opens PageStash, which reads the clipboard (iOS asks
/// first) and saves it, or opens the Save sheet when there is no link.
@available(iOS 18.0, *)
struct SaveClipboardControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "SaveClipboardLinkControl") {
      ControlWidgetButton(action: SaveClipboardLinkIntent()) {
        Label("Save Link from Clipboard", systemImage: "doc.on.clipboard")
      }
    }
    .displayName("Save Link from Clipboard")
    .description("Saves the web link you copied to PageStash.")
  }
}

@main struct ReaderWidgetBundle: WidgetBundle {
  var body: some Widget {
    ContinueReadingWidget()
    UpNextWidget()
    // Controls go here, one per action. A future Listen control belongs beside these two.
    if #available(iOS 18.0, *) {
      ContinueReadingControl()
      SaveClipboardControl()
    }
  }
}
