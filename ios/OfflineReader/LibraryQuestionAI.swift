import Foundation
import ReaderCore

/// "Ask Your Library" on the app side (3 December 2026): gathers the library's candidates on this
/// iPhone and streams `LibraryQuestion`'s cited answer from Apple's on-device model. While a
/// question is answered it holds LocalAI like an open Reading Context sheet (`hold`/`release`),
/// which pauses quiet note work so it doesn't compete for the model. Never uses Private Cloud
/// Compute; nothing leaves the iPhone.
extension LocalAI {
  /// Streams the answer so far. Earlier turns of the conversation give follow-ups their context.
  /// With `streaming` false (the App Intent) the model makes one plain request and the finished
  /// answer is the only element.
  func askLibrary(
    _ question: String, history: [LibraryQuestion.Turn], streaming: Bool = true
  ) -> AsyncThrowingStream<LibraryQuestion.Answer, Error> {
    refreshAvailability()
    let availability = self.availability
    let store = state?.store
    let items = LibraryQueries.openable(state?.items ?? [])
    let notes = (state?.notes ?? [:]).mapValues(LibraryQuestion.NoteHint.init)
    let model = self.model
    hold("")
    return AsyncThrowingStream { continuation in
      let task = Task(priority: .userInitiated) {
        do {
          guard AIFeatures.isEnabled() else { throw AIFeaturesOff() }
          guard availability == .available else {
            throw LocalModelError.unavailable(availability)
          }
          let retrieval = LibraryQuestion.retrievalText(question, history: history)
          let (local, baseline, weak) = await Task.detached {
            let local = Self.localCandidates(retrieval, items: items, notes: notes, store: store)
            let baseline = Self.articles(local, items: items, notes: notes, store: store)
            return (local, baseline, LibraryQuestion.isWeak(question: retrieval, articles: baseline))
          }.value
          var articles = baseline
          // iOS 27: when the word match is weak, let the model search Spotlight by meaning.
          // Anything that fails or finds nothing leaves the baseline's candidates as they are.
          if LibrarySpotlight.isAvailable, weak {
            let library = Set(items.map(\.id))
            let found = await LibrarySpotlight.articleIDs(for: retrieval).filter(library.contains)
            try Task.checkCancellation()
            if !found.isEmpty {
              let merged = LibraryQuestion.merge(found, local)
              articles = await Task.detached {
                Self.articles(merged, items: items, notes: notes, store: store)
              }.value
            }
          }
          for try await answer in LibraryQuestion.answer(
            question, history: history, articles: articles, model: model, streaming: streaming)
          {
            continuation.yield(answer)
          }
          continuation.finish()
        } catch {
          continuation.finish(throwing: Task.isCancelled ? CancellationError() : error)
        }
      }
      continuation.onTermination = { _ in
        task.cancel()
        Task { @MainActor in self.release() }
      }
    }
  }

  /// Every matching article by the local full-text index and saved notes, best first.
  nonisolated static func localCandidates(
    _ question: String, items: [ReadingItem], notes: [String: LibraryQuestion.NoteHint],
    store: LocalStore?
  ) -> [String] {
    let hits = (try? store?.rankedSearch(question, limit: 20)) ?? []
    return LibraryQuestion.candidates(
      question: question, searchHits: hits, notes: notes, eligible: items.map(\.id))
  }

  /// The first `LibraryQuestion.maxArticles` of `ids` with downloaded text or a gist, in order.
  nonisolated static func articles(
    _ ids: [String], items: [ReadingItem], notes: [String: LibraryQuestion.NoteHint],
    store: LocalStore?
  ) -> [LibraryQuestion.Article] {
    LibraryQuestion.answerable(ids) { id in
      guard let item = items.first(where: { $0.id == id }) else { return nil }
      return LibraryQuestion.Article(
        id: id, title: item.title,
        site: item.siteName ?? item.sourceUrl.flatMap { URL(string: $0)?.host },
        text: (try? store?.articleText(id)) ?? nil, gist: notes[id]?.gist)
    }
  }
}
