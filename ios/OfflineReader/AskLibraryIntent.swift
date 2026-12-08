import AppIntents
import ReaderCore
import SwiftUI

/// "Ask PageStash" (3 December 2026): Ask Your Library from Siri, Shortcuts and Spotlight. The
/// same on-device pipeline as the sheet (`LocalAI.askLibrary`): an answer from the saved articles
/// on this iPhone and the articles it cited. A plain intent, not an Apple Intelligence tool.
struct AskLibraryIntent: AppIntent {
  static let title: LocalizedStringResource = "Ask PageStash"
  /// It speaks what saved articles say: not from a locked iPhone.
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  static let description = IntentDescription(
    "Answers a question from your saved articles with the on-device model and lists the articles it used. Nothing is sent anywhere. Answers are AI-generated and may be wrong."
  )
  @Parameter(title: "Question", requestValueDialog: "What do you want to ask your saved articles?")
  var question: String
  static var parameterSummary: some ParameterSummary { Summary("Ask PageStash \(\.$question)") }

  @MainActor func perform() async throws
    -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView
  {
    guard AppState.shared.session != nil else { throw IntentError.signedOut }
    guard AIFeatures.isEnabled() else { throw AskLibraryIntentError.failed(AIFeatures.offMessage) }
    let ai = AppState.shared.localAI
    ai.refreshAvailability()
    guard ai.isAvailable else { throw AskLibraryIntentError.failed(ai.availability.message) }
    var final: LibraryQuestion.Answer?
    do {
      // One plain request: the intent uses only the finished answer and may run in the
      // background, where Apple advises against streaming.
      for try await answer in ai.askLibrary(question, history: [], streaming: false) {
        final = answer
      }
    } catch {
      throw AskLibraryIntentError.failed(error.localizedDescription)
    }
    guard let answer = final, answer.complete else {
      throw AskLibraryIntentError.failed(LocalModelError.emptyAnswer.localizedDescription)
    }
    let titles = answer.citations.map { "“\($0.title)”" }
    var spoken = answer.text
    if !titles.isEmpty {
      spoken += " Sources: " + titles.joined(separator: "; ") + "."
    } else if answer.isUncited {
      spoken += " This answer didn't cite any of your articles, so it may not come from them."
    }
    let items = LibraryQueries.openable(AppState.shared.items)
    let sources = answer.citations.compactMap { citation -> AskLibrarySnippet.Source? in
      guard let item = items.first(where: { $0.id == citation.articleID }) else { return nil }
      let open = OpenArticleIntent()
      open.target = ArticleEntity(item)
      return .init(citation: citation, open: open)
    }
    return .result(
      value: answer.text,
      dialog: IntentDialog(full: "\(spoken)", supporting: "AI-generated from your saved articles"),
      view: AskLibrarySnippet(answer: answer, sources: sources))
  }
}

enum AskLibraryIntentError: Error, CustomLocalizedStringResourceConvertible {
  case failed(String)
  var localizedStringResource: LocalizedStringResource {
    switch self {
    case .failed(let reason): return "\(reason)"
    }
  }
}

/// The answer and its sources as Siri and Shortcuts show them. Each source opens its article.
struct AskLibrarySnippet: View {
  struct Source: Identifiable {
    let citation: LibraryQuestion.Citation
    let open: OpenArticleIntent
    var id: String { citation.articleID }
  }
  let answer: LibraryQuestion.Answer
  let sources: [Source]
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Label("AI-generated from your saved articles", systemImage: "sparkles")
        .font(.caption).foregroundStyle(.secondary)
      Text(answer.text).font(.subheadline)
      if answer.isUncited {
        Text("This answer didn't cite any of your articles, so it may not come from them.")
          .font(.caption).foregroundStyle(.secondary)
      }
      if !sources.isEmpty {
        Text("Sources").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        ForEach(sources) { source in
          AskLibrarySnippetSource(source: source)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding()
  }
}

struct AskLibrarySnippetSource: View {
  let source: AskLibrarySnippet.Source
  var body: some View {
    Button(intent: source.open) {
      VStack(alignment: .leading, spacing: 2) {
        Text(source.citation.title).font(.footnote.weight(.semibold)).lineLimit(2)
        if let site = source.citation.site {
          Text(site).font(.caption2).foregroundStyle(.secondary)
        }
      }
      .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Source: \(source.citation.title)")
    .accessibilityHint("Opens the article.")
  }
}
