import CoreSpotlight
import Foundation
import ReaderCore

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
/// It runs only when the local word match is weak (`LibraryQuestion.isWeak`), and anything it
/// throws or an empty result falls back to the baseline. Gated by `canImport`, the Swift 6.4
/// compiler (iOS 27 SDK) and iOS 27. It never uses Private Cloud Compute. Not yet exercised with
/// a working model (this Mac's model reports modelNotReady; no device run yet).
enum LibrarySpotlight {
  /// Whether this build and system have Spotlight's search tool.
  static var isAvailable: Bool {
    #if canImport(FoundationModels) && compiler(>=6.4)
      if #available(iOS 27.0, macOS 27.0, *) { return true }
    #endif
    return false
  }

  /// Library item IDs Spotlight's search tool returned for the question, in the order returned.
  /// Empty when the tool is unavailable.
  static func articleIDs(for question: String) async throws -> [String] {
    #if canImport(FoundationModels) && compiler(>=6.4)
      if #available(iOS 27.0, macOS 27.0, *) { return try await SpotlightToolSearch.run(question) }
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

    /// The tool, configured for the on-device model: Apple's default guide (`.complete`) is for
    /// Private Cloud Compute and exceeds the on-device window, returning nothing, so the guide is
    /// focused on documents with the compact format. Results carry only short attributes (title,
    /// source and author line, authors), so they cost little of the window.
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

    static func run(_ question: String) async throws -> [String] {
      let tool = tool()
      let found = FoundIDs()
      // Results arrive on the tool's own stream while the model works.
      let listener = Task {
        for await reply in tool.searchResults { await found.add(ids(reply)) }
      }
      defer { listener.cancel() }
      let session = LanguageModelSession(
        model: SystemLanguageModel(guardrails: .permissiveContentTransformations), tools: [tool],
        instructions: instructions)
      do {
        _ = try await session.respond(
          to: "QUESTION: \(question)",
          options: GenerationOptions(temperature: 0.2, maximumResponseTokens: 40))
      } catch { throw AppleModelErrors.map(error) }
      // Every reply was produced before the model's final answer; let the listener take the
      // last ones off the stream before it is cancelled.
      await Task.yield()
      try? await Task.sleep(for: .milliseconds(200))
      return await found.ids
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

  /// IDs in the order first seen.
  actor FoundIDs {
    private(set) var ids: [String] = []
    func add(_ new: [String]) {
      for id in new where !ids.contains(id) { ids.append(id) }
    }
  }
#endif
