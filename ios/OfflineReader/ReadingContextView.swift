import ReaderCore
import SwiftUI

/// How the open article relates to articles already finished, its key points, and questions about
/// it. Where Apple Intelligence is available it runs on this iPhone for any account; long
/// articles go to Apple's Private Cloud Compute only if the reader allowed it in Settings, and the
/// sheet always says where a note or answer was written. Notes are usually written ahead (see
/// `LocalAI`) and opening the sheet writes one if not. Otherwise entitled accounts get the server's note, which opening never
/// generates; Generate Now and Regenerate are explicit.
struct ReadingContextSheet: View {
  @EnvironmentObject var state: AppState
  @ObservedObject private var ai = AppState.shared.localAI
  @Environment(\.dismiss) private var dismiss
  @Environment(\.themeTokens) private var tokens
  let item: ReadingItem
  @State private var context: ReadingContext?
  @State private var loading = true
  @State private var generating = false
  @State private var failure: String?
  @State private var generatedHere = false
  @State private var question = ""
  @State private var answer: String?
  @State private var answerLocation = ModelLocation.onDevice
  @State private var answerFailure: String?
  @State private var asking: Task<Void, Never>?
  @FocusState private var questionFocused: Bool
  @StateObject private var noteTranslator = NoteTranslator()

  private var current: ReadingItem { state.items.first { $0.id == item.id } ?? item }
  private var onDevice: Bool { ai.isAvailable }
  private var job: LocalAI.Job? { ai.job?.itemID == item.id ? ai.job : nil }
  private var busy: Bool { generating || job != nil }
  private var readable: Bool { (try? state.store?.readerURL(item.id)) != nil }
  /// The note being written, once its summary has started, so the sheet fills in as it streams.
  private var partial: ReadingContext? {
    guard let note = job?.partial, !note.summary.isEmpty else { return nil }
    return note
  }

  var body: some View {
    NavigationStack {
      List { content }
      .noteTranslation(noteTranslator, note: partial == nil ? context : nil)
      .readerFormBackground()
      .navigationTitle("Reading Context")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } } }
    }
    .readerTheme()
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
    .onAppear { ai.hold(item.id) }
    .onDisappear {
      ai.release()
      asking?.cancel()
    }
    .onChange(of: ai.saved) { _, _ in
      if let saved = state.localReadingContext(current) { context = saved }
    }
    .task {
      // Show the device copy at once.
      ai.refreshAvailability()
      context = state.localReadingContext(current)
      failure = ai.failure(for: current)
      loading = context == nil && !onDevice && state.readingContextEnabled
      // On the device, writing is free and private, so a missing note is written now. Never in
      // preview mode: the synthetic library is for checking layout, not running the model.
      if context == nil, onDevice, job == nil, failure == nil, readable, !state.previewMode {
        Task { await generate() }
      }
      // Entitled accounts: let the server say whether its note is out of date. A slow refresh must
      // not replace a note generated in this sheet meanwhile, and never replaces an on-device note.
      if state.readingContextEnabled, let fresh = await state.serverReadingContext(current),
        !busy, !generatedHere
      {
        context = fresh
      }
      loading = false
    }
  }

  @ViewBuilder private var content: some View {
    note
    if partial == nil, let context { NoteTranslationSection(translator: noteTranslator, note: context) }
    if let job { progress(job) }
    if let failure {
      Section {
        Label(failure, systemImage: "exclamationmark.triangle")
          .foregroundStyle(tokens.warning.color)
      }.readerRowBackground()
    }
    if !loading, job == nil, onDevice || state.readingContextEnabled { generateSection }
    if onDevice, readable { ask }
  }

  /// The note (or the note so far while it's written), else loading or the empty state.
  @ViewBuilder private var note: some View {
    if let partial {
      result(partial, writing: true)
    } else if let context {
      result(context)
    } else if loading {
      Section {
        ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
      }
    } else if job == nil {
      Section {
        Text(emptyMessage)
      } footer: {
        Text(privacy).foregroundStyle(tokens.secondaryInk.color)
      }.readerRowBackground()
    }
  }

  private var generateSection: some View {
    Section {
      Button {
        Task { await generate() }
      } label: {
        HStack {
          Text(
            context == nil ? (failure == nil ? "Generate Now" : "Try Again") : "Regenerate")
          Spacer()
          if generating { ProgressView() }
        }
        .frame(minHeight: 44)
      }
      .disabled(busy)
    } footer: {
      if generating {
        Text("Comparing with your finished articles…")
          .foregroundStyle(tokens.secondaryInk.color)
      }
    }.readerRowBackground()
  }

  private var emptyMessage: String {
    if onDevice {
      return readable
        ? "Not written yet. PageStash writes this on your iPhone, comparing the article with the ones you've marked Done."
        : "Download this article to write its reading context."
    }
    if state.readingContextEnabled {
      return item.kind == "brief"
        ? "Briefs aren't summarized automatically. Generate one to compare this brief with the articles you've marked Done."
        : "Not ready yet. PageStash usually writes this in the background soon after an article is saved, comparing it with the articles you've marked Done."
    }
    return ai.availability.message
  }

  private var privacy: String {
    guard onDevice || !state.readingContextEnabled else {
      return
        "The article's text, plus the titles, sites and opening lines of your finished articles, are sent to an AI provider through OpenRouter."
    }
    var text =
      ai.allowsPrivateCloud
      ? "Apple Intelligence writes this from the article's text and the titles and openings of articles you've marked Done: on your iPhone, or for a long article, with Apple's Private Cloud Compute, as you allowed in Settings."
      : "Apple Intelligence writes this on your iPhone from the article's text and the titles and openings of articles you've marked Done, without sending them anywhere."
    // This account also has server-written notes, whose background worker may send articles.
    if state.readingContextEnabled {
      text +=
        " Your account also has server-written notes: for those, articles and your finished articles' titles and openings are sent to an AI provider through OpenRouter."
    }
    return text
  }

  @ViewBuilder private func progress(_ job: LocalAI.Job) -> some View {
    Section {
      VStack(alignment: .leading, spacing: 8) {
        Text(step(job.progress))
        ProgressView(value: job.progress?.fraction ?? 0)
          .accessibilityLabel("Writing reading context")
      }
      .padding(.vertical, 4)
      .accessibilityElement(children: .combine)
      Button("Cancel", role: .cancel) { ai.cancel(item.id) }.frame(minHeight: 44)
    } footer: {
      Text(
        job.progress?.step == .privateCloud
          ? "Sent to Apple's Private Cloud Compute. You can keep reading; it's saved when it's done."
          : context == nil
            ? "Writing on your iPhone. You can keep reading; it's saved when it's done."
            : "Writing a new version on your iPhone. You can keep reading."
      )
      .foregroundStyle(tokens.secondaryInk.color)
    }.readerRowBackground()
  }

  private func step(_ progress: LocalReadingContext.Progress?) -> String {
    switch progress?.step {
    case .reading(let part, let total)?: return "Reading part \(part) of \(total)…"
    case .combining(let group, let total)?: return "Combining notes, \(group) of \(total)…"
    case .privateCloud?: return "Reading the whole article with Apple's Private Cloud Compute…"
    case .relating?:
      return state.finishedCount(excluding: item.id) == 0
        ? "Writing the summary…" : "Comparing with your finished articles…"
    case nil: return "Getting ready…"
    }
  }

  @ViewBuilder private func result(_ context: ReadingContext, writing: Bool = false) -> some View
  {
    Section {
      Text(context.summary)
    } header: {
      Text("Summary")
    } footer: {
      if !writing { Text(footer(context)).foregroundStyle(tokens.secondaryInk.color) }
    }.readerRowBackground()
    topicsSection(context, writing: writing)
    if let points = context.keyPoints, !points.isEmpty {
      Section("Key Points") {
        ForEach(Array(points.enumerated()), id: \.offset) { _, point in
          Text(point)
        }
      }.readerRowBackground()
    }
    notes("Builds On", context.buildsOn)
    notes("Already Covered", context.covered)
    if !context.newIdeas.isEmpty {
      Section("New Here") {
        ForEach(Array(context.newIdeas.enumerated()), id: \.offset) { _, idea in
          Text(idea)
        }
      }.readerRowBackground()
    }
  }

  @ViewBuilder private func topicsSection(_ context: ReadingContext, writing: Bool) -> some View {
    if let topics = context.topics, !topics.isEmpty {
      Section {
        TopicChips(topics: topics, removable: !writing) { (topic: String) in removeTopic(topic) }
      } header: {
        Text("Topics")
      } footer: {
        if !writing {
          Text(
            "Suggested by Apple Intelligence. Tap a topic to remove it from this article. Find articles by topic with the Library's filter or search."
          ).foregroundStyle(tokens.secondaryInk.color)
        }
      }.readerRowBackground()
    }
  }

  private func removeTopic(_ topic: String) {
    ai.removeTopic(topic, from: current)
    if let saved = state.localReadingContext(current) { context = saved }
  }

  @ViewBuilder private func notes(_ title: String, _ notes: [ReadingContext.Note]) -> some View {
    // Articles deleted since the note was made drop out, with their titles and notes.
    let present = notes.filter { note in state.items.contains { $0.id == note.itemId } }
    if !present.isEmpty {
      Section(title) {
        ForEach(present) { note in
          VStack(alignment: .leading, spacing: 4) {
            Text(note.title).font(.headline)
            Text(note.note).font(.subheadline).foregroundStyle(tokens.secondaryInk.color)
          }
          .padding(.vertical, 2)
          .accessibilityElement(children: .combine)
        }
      }.readerRowBackground()
    }
  }

  private var ask: some View {
    Section {
      TextField("Ask a question about this article", text: $question)
        .submitLabel(.send)
        .focused($questionFocused)
        .onSubmit { startAsking() }
        .frame(minHeight: 44)
        .accessibilityLabel("Question about this article")
      Button {
        startAsking()
      } label: {
        HStack {
          Text(asking == nil ? "Ask" : "Answering…")
          Spacer()
          if asking != nil { ProgressView() }
        }
        .frame(minHeight: 44)
      }
      .disabled(
        question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || asking != nil || busy)
      if let answer, !answer.isEmpty {
        Text(answer)
          .textSelection(.enabled)
          .accessibilityLabel("Answer: \(answer)")
        if answerLocation == .privateCloud {
          Text("Answered by Apple's Private Cloud Compute.")
            .font(.footnote).foregroundStyle(tokens.secondaryInk.color)
        }
      }
      if let answerFailure {
        Label(answerFailure, systemImage: "exclamationmark.triangle")
          .foregroundStyle(tokens.warning.color)
      }
    } header: {
      Text("Ask About This Article")
    } footer: {
      Text(
        ai.allowsPrivateCloud
          ? "Answers use only this article's text. They're AI-generated by Apple Intelligence and may be wrong. Questions about long articles are answered by Apple's Private Cloud Compute, as you allowed in Settings; others stay on your iPhone."
          : "Answers use only this article's text. They're AI-generated by Apple Intelligence on your iPhone and may be wrong. Nothing is sent anywhere."
      ).foregroundStyle(tokens.secondaryInk.color)
    }.readerRowBackground()
  }

  private func startAsking() {
    let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, asking == nil, !busy else { return }
    questionFocused = false
    answer = nil
    answerFailure = nil
    asking = Task {
      defer { asking = nil }
      do {
        for try await partial in ai.ask(text, about: current) {
          answer = partial.text
          answerLocation = partial.location
        }
        if let answer { UIAccessibility.post(notification: .announcement, argument: answer) }
      } catch is CancellationError {
      } catch {
        answerFailure = error.localizedDescription
      }
    }
  }

  private func footer(_ context: ReadingContext) -> String {
    var parts = ["AI-generated and may contain mistakes."]
    if context.isPrivateCloud {
      parts.append(
        "Written by Apple's Private Cloud Compute, which received the article's text and the titles and openings of your finished articles."
      )
    } else if context.isLocal {
      if let notice = context.cloudFallbackNotice {
        // The private cloud was tried first, so "nothing was sent" may not hold.
        parts.append("Written on this iPhone by Apple Intelligence.")
        parts.append(notice)
      } else {
        parts.append("Written on this iPhone by Apple Intelligence; nothing was sent anywhere.")
      }
    }
    let count = context.historyCount
    parts.append(
      count == 0
        ? "You hadn't finished any articles yet."
        : "Compared with \(count) finished article\(count == 1 ? "" : "s")"
          + (generatedDate(context).map { ", \($0)." } ?? "."))
    if context.excerpted == true {
      // Update, 8 December 2026: every part of a long article is read now, so this marks only
      // notes that left some out (a part Apple Intelligence declined, or an older note that read
      // a sample).
      parts.append("Parts of this long article weren't read, so the note covers only the rest.")
    }
    if context.stale { parts.append("You've finished more since. Regenerate to include them.") }
    return parts.joined(separator: " ")
  }

  private func generatedDate(_ context: ReadingContext) -> String? {
    let parser = ISO8601DateFormatter()
    parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    guard
      let date = parser.date(from: context.generatedAt)
        ?? ISO8601DateFormatter().date(from: context.generatedAt)
    else { return nil }
    return date.formatted(.relative(presentation: .named))
  }

  private func generate() async {
    failure = nil
    let local = onDevice
    // On-device progress shows in its own section; the spinner is for the server call.
    if !local { generating = true }
    defer { generating = false }
    do {
      let regenerate = context != nil
      context = try await state.generateReadingContext(current, regenerate: regenerate)
      generatedHere = true
      UINotificationFeedbackGenerator().notificationOccurred(.success)
    } catch is CancellationError {
    } catch {
      switch (error as? URLError)?.code {
      case .timedOut?:
        failure = "This is taking longer than expected. Open Reading Context again in a moment."
      case .some:
        failure = "Generating needs an internet connection."
      case nil:
        failure = error.localizedDescription
      }
    }
  }
}

/// Suggested topics as chips that wrap. Tapping one offers to remove it from the article.
struct TopicChips: View {
  let topics: [String]
  let removable: Bool
  let remove: (String) -> Void
  @Environment(\.themeTokens) private var tokens

  var body: some View {
    WrappingStack(spacing: 8) {
      ForEach(topics, id: \.self) { topic in
        if removable {
          Menu {
            Button(role: .destructive) {
              remove(topic)
            } label: {
              Label("Remove “\(topic)”", systemImage: "xmark")
            }
          } label: {
            chip(topic)
          }
          .accessibilityLabel("Topic: \(topic)")
          .accessibilityHint("Shows an option to remove this topic from the article.")
        } else {
          chip(topic).accessibilityLabel("Topic: \(topic)")
        }
      }
    }
    .padding(.vertical, 4)
  }

  private func chip(_ topic: String) -> some View {
    Text(topic)
      .font(.subheadline)
      .foregroundStyle(tokens.ink.color)
      .padding(.horizontal, 12)
      .frame(minHeight: 44)
      .background(Capsule().fill(tokens.secondaryInk.color.opacity(0.14)))
      .contentShape(Capsule())
  }
}

/// Lays out views in rows, wrapping to the next row when one is full.
struct WrappingStack: Layout {
  var spacing: CGFloat = 8
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
    let width = rows.map(\.width).max() ?? 0
    let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
    return CGSize(width: proposal.width ?? width, height: height)
  }
  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    var y = bounds.minY
    for row in arrange(width: bounds.width, subviews: subviews) {
      var x = bounds.minX
      for index in row.indices {
        let size = subviews[index].sizeThatFits(.init(width: bounds.width, height: nil))
        subviews[index].place(
          at: CGPoint(x: x, y: y), proposal: .init(width: min(size.width, bounds.width), height: size.height))
        x += min(size.width, bounds.width) + spacing
      }
      y += row.height + spacing
    }
  }
  private struct Row {
    var indices: [Int] = []
    var width: CGFloat = 0
    var height: CGFloat = 0
  }
  private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
    var rows: [Row] = []
    var row = Row()
    for index in subviews.indices {
      let size = subviews[index].sizeThatFits(.init(width: width, height: nil))
      let itemWidth = min(size.width, width)
      if !row.indices.isEmpty, row.width + spacing + itemWidth > width {
        rows.append(row)
        row = Row()
      }
      row.width += (row.indices.isEmpty ? 0 : spacing) + itemWidth
      row.height = max(row.height, size.height)
      row.indices.append(index)
    }
    if !row.indices.isEmpty { rows.append(row) }
    return rows
  }
}

/// Reading Context in Settings: the Library's one-line summaries (any account with notes) and, on
/// devices that can run Apple's model, the switch for Apple's Private Cloud Compute.
struct ReadingContextSettings: View {
  @EnvironmentObject var state: AppState
  @ObservedObject private var ai = AppState.shared.localAI
  @AppStorage(ReadingContextSettings.rowLineKey) private var showsRowLine = true
  @Environment(\.themeTokens) private var tokens
  /// `UserDefaults` key for the Library rows' one-line summary. On unless turned off.
  static let rowLineKey = "libraryRowSummary"

  var body: some View {
    if ai.availability.deviceSupportsModel || state.readingContextEnabled {
      Section {
        Toggle("One-Line Summaries in Library", isOn: $showsRowLine)
      } header: {
        Text("Reading Context")
      } footer: {
        Text(
          "Shows one line from an article's Reading Context under its title in the Library, when a note has been written."
        ).foregroundStyle(tokens.secondaryInk.color)
      }
      .readerRowBackground()
    }
    if ai.availability.deviceSupportsModel { PrivateCloudSetting() }
  }
}

/// The Settings switch for Apple's Private Cloud Compute. Off by default: it sends a long article's
/// text and the finished-article list off the iPhone, which earlier versions promised never
/// happened, so the reader opts in (see `PrivateCloudPolicy`).
struct PrivateCloudSetting: View {
  @ObservedObject private var ai = AppState.shared.localAI
  @AppStorage(PrivateCloudPolicy.settingKey) private var allowed = false
  @Environment(\.themeTokens) private var tokens

  /// Whether this build and device could ever use it. A switch already on can still be turned off.
  private var usable: Bool {
    ![.notEntitled, .requiresNewerSystem, .deviceNotEligible].contains(ai.privateCloudStatus)
  }
  private var status: String? {
    switch ai.privateCloudStatus {
    case .available: return nil
    case .notEntitled: return "Not available in this version of PageStash yet."
    case .requiresNewerSystem: return "Needs iOS 27 or later."
    case .deviceNotEligible: return "This iPhone can't use Apple's Private Cloud Compute."
    case .limitReached:
      return "Today's limit is used up. Notes are written on your iPhone until it resets."
    default:
      return
        "Apple's Private Cloud Compute isn't ready right now. Notes are written on your iPhone meanwhile."
    }
  }

  var body: some View {
    Section {
      Toggle("Use Apple's Private Cloud for Long Articles", isOn: $allowed)
        .disabled(!usable && !allowed)
      if let status {
        Text(status).font(.footnote).foregroundStyle(tokens.secondaryInk.color)
      }
    } header: {
      Text("Apple's Private Cloud")
    } footer: {
      Text(
        "Off by default. When on, long articles that your iPhone would summarize in parts are read whole by Apple's Private Cloud Compute when you open Reading Context or ask about them. Their text and the titles and openings of articles you've marked Done are sent to Apple's servers, which Apple says use them only for your request and don't keep them. Short articles stay on your iPhone, and so does everything when you're offline or past Apple's daily limit."
      ).foregroundStyle(tokens.secondaryInk.color)
    }
    .readerRowBackground()
    .task { await ai.refreshPrivateCloudStatus() }
  }
}
