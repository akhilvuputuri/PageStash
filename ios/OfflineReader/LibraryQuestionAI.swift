import Foundation
import ReaderCore

/// "Ask Your Library" on the app side (3 December 2026): gathers the library's candidates on this
/// iPhone and streams `LibraryQuestion`'s cited answer from Apple's on-device model. It shares
/// LocalAI's one-job-at-a-time scheduling through `hold`/`release`, like an open Reading Context
/// sheet: quiet note work stops while a question is answered and resumes after. Never uses
/// Private Cloud Compute; nothing leaves the iPhone.
extension LocalAI {
  /// Streams the answer so far. Earlier turns of the conversation give follow-ups their context.
  func askLibrary(_ question: String, history: [LibraryQuestion.Turn])
    -> AsyncThrowingStream<LibraryQuestion.Answer, Error>
  {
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
          guard availability == .available else {
            throw LocalModelError.unavailable(availability)
          }
          let retrieval = LibraryQuestion.retrievalText(question, history: history)
          let local = await Task.detached {
            Self.localCandidates(retrieval, items: items, notes: notes, store: store)
          }.value
          var articles = await Task.detached {
            Self.articles(local, items: items, notes: notes, store: store)
          }.value
          // iOS 27: when the word match is weak, let the model search Spotlight by meaning.
          // Anything that fails or finds nothing leaves the baseline's candidates as they are.
          if LibrarySpotlight.isAvailable,
            LibraryQuestion.isWeak(question: retrieval, articles: articles)
          {
            let library = Set(items.map(\.id))
            let found = ((try? await LibrarySpotlight.articleIDs(for: question)) ?? [])
              .filter(library.contains)
            try Task.checkCancellation()
            if !found.isEmpty {
              let merged = LibraryQuestion.merge(found, local)
              articles = await Task.detached {
                Self.articles(merged, items: items, notes: notes, store: store)
              }.value
            }
          }
          for try await answer in LibraryQuestion.answer(
            question, history: history, articles: articles, model: model)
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

  /// The best articles by the local full-text index and saved notes.
  nonisolated static func localCandidates(
    _ question: String, items: [ReadingItem], notes: [String: LibraryQuestion.NoteHint],
    store: LocalStore?
  ) -> [String] {
    let hits = (try? store?.rankedSearch(question, limit: 20)) ?? []
    return LibraryQuestion.candidates(
      question: question, searchHits: hits, notes: notes, eligible: items.map(\.id))
  }

  /// The candidates with their downloaded text, in the order given.
  nonisolated static func articles(
    _ ids: [String], items: [ReadingItem], notes: [String: LibraryQuestion.NoteHint],
    store: LocalStore?
  ) -> [LibraryQuestion.Article] {
    ids.compactMap { id in
      guard let item = items.first(where: { $0.id == id }) else { return nil }
      return LibraryQuestion.Article(
        id: id, title: item.title,
        site: item.siteName ?? item.sourceUrl.flatMap { URL(string: $0)?.host },
        text: (try? store?.articleText(id)) ?? nil, gist: notes[id]?.gist)
    }
  }
}
