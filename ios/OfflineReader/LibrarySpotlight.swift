import CoreSpotlight
import Foundation
import ReaderCore
import os

#if canImport(FoundationModels)
  import FoundationModels
#endif

/// "Ask Your Library"'s iOS 27 retrieval (3 December 2026): Apple's on-device model searches the
/// app's own Spotlight index with `SpotlightSearchTool` (the CoreSpotlight + FoundationModels
/// cross-import, iOS 27 SDK), which matches by meaning as well as words. It only finds articles:
/// the IDs it returns (Spotlight items' unique identifiers are library item IDs, the same IDs as
/// `ArticleEntity`) go through the same passage selection, prompt and checked citations as the
/// baseline (`LibraryQuestion`), so citations stay structured and limited to what was supplied.
///
/// It runs only when the local word match is weak (`LibraryQuestion.isWeak`); an error or an
/// empty result falls back to the baseline. Each run logs whether it failed, found nothing or
/// found articles (counts only, never article content), so a device run shows whether the path
/// works. Gated by `canImport`, the Swift 6.4 compiler (iOS 27 SDK) and iOS 27. It never uses
/// Private Cloud Compute. Not yet exercised with a working model.
enum LibrarySpotlight {
  static let log = Logger(subsystem: "com.akhilvuputuri.offlinereader", category: "AskLibrary")

  /// Whether this build and system have Spotlight's search tool.
  static var isAvailable: Bool {
    #if canImport(FoundationModels) && compiler(>=6.4)
      if #available(iOS 27.0, macOS 27.0, *) { return true }
    #endif
    return false
  }

  /// Library item IDs Spotlight's search tool returned for the question, in the order returned.
  /// Empty when the tool is unavailable, fails or finds nothing.
  static func articleIDs(for question: String) async -> [String] {
    #if canImport(FoundationModels) && compiler(>=6.4)
      if #available(iOS 27.0, macOS 27.0, *) { return await SpotlightToolSearch.run(question) }
    #endif
    return []
  }
}

#if canImport(FoundationModels) && compiler(>=6.4)
  @available(iOS 27.0, macOS 27.0, *)
  enum SpotlightToolSearch {
    static let instructions = """
      You find the reader's saved articles that can answer their question. Search them with the search tool, using the question's topic and key terms. Then reply only: done
      """
    /// Only a backstop in case a query never reports `.complete`; the normal end is the signal
    /// below.
    static let backstop: Duration = .seconds(5)

    /// The tool, configured for the on-device model: Apple's default guide (`.complete`) is for
    /// Private Cloud Compute and exceeds the on-device window, returning nothing, so the guide is
    /// focused on documents with the compact format. Results carry only short attributes (title,
    /// source and author line, authors, publisher, saved date), so they cost little of the window.
    static func tool() -> SpotlightSearchTool {
      var source = CoreSpotlightSource(fetchAttributes: [
        .title, .contentDescription, .authorNames, .publishers, .addedDate,
      ])
      source.maximumResultCount = LibraryQuestion.maxArticles * 2
      let documents = SpotlightSearchTool.ContentDomain.Documents(
        authors: [.authorNames], created: [.addedDate])
      return SpotlightSearchTool(
        configuration: .init(
          sources: [.coreSpotlight(source)],
          guide: SpotlightSearchTool.Guide(
            level: .focused(.documents(documents)), format: .compact)))
    }

    static func run(_ question: String) async -> [String] {
      let tool = tool()
      let found = SearchReplies()
      // Replies arrive on the tool's own stream while the model works.
      let listener = Task {
        for await reply in tool.searchResults { await found.add(reply) }
      }
      defer { listener.cancel() }
      let session = LanguageModelSession(
        model: SystemLanguageModel(guardrails: .permissiveContentTransformations), tools: [tool],
        instructions: instructions)
      // The tool call is required: this session exists only to search. No answer cap, which
      // could cut off the tool call itself; the instructions ask for a one-word reply.
      var options = GenerationOptions(temperature: 0.2)
      options.toolCallingMode = .required
      var failure: Error?
      do {
        _ = try await session.respond(to: "QUESTION: \(question)", options: options)
      } catch {
        failure = AppleModelErrors.map(error)
      }
      // Each tool call is one Spotlight query; wait until every query in the transcript has
      // reported `.complete` on the stream (at once if there were none).
      let calls = session.transcript.reduce(0) { count, entry in
        if case .toolCalls(let calls) = entry {
          return count + calls.filter { $0.toolName == tool.name }.count
        }
        return count
      }
      let deadline = ContinuousClock.now + backstop
      while await found.completed < calls, ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(20))
      }
      let ids = await found.ids
      let completed = await found.completed
      if let failure {
        LibrarySpotlight.log.info(
          "Spotlight tool: error \(String(describing: failure), privacy: .public); \(calls) calls, \(completed) complete, \(ids.count) articles"
        )
      } else if ids.isEmpty {
        LibrarySpotlight.log.info("Spotlight tool: nothing found; \(calls) calls, \(completed) complete")
      } else {
        LibrarySpotlight.log.info("Spotlight tool: found \(ids.count) articles; \(calls) calls, \(completed) complete")
      }
      // Results already returned stay usable even if the model's own reply failed.
      return ids
    }
  }

  /// Article IDs in the order first seen, and which queries have reported `.complete`.
  @available(iOS 27.0, macOS 27.0, *)
  actor SearchReplies {
    private(set) var ids: [String] = []
    private var complete = Set<SpotlightSearchTool.SearchReply.QueryToken>()
    var completed: Int { complete.count }
    func add(_ reply: SpotlightSearchTool.SearchReply) {
      for id in Self.ids(reply) where !ids.contains(id) { ids.append(id) }
      if reply.status == .complete { complete.insert(reply.queryToken) }
    }
    static func ids(_ reply: SpotlightSearchTool.SearchReply) -> [String] {
      switch reply.content {
      case .items(let items): return items.map(\.item.uniqueIdentifier)
      case .scoredItems(let scored):
        return scored.sorted { $0.score > $1.score }.map(\.item.item.uniqueIdentifier)
      case .groupedItems(let groups):
        return groups.values.flatMap { $0 }.map(\.item.uniqueIdentifier)
      default: return []
      }
    }
  }
#endif
