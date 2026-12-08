import Foundation

/// Opening a cited article at the cited passage (8 December 2026). An Ask Your Library citation
/// carries the passage of the article's own text that the model was given and that shares the
/// most words with the answer (`best`). The reader finds it in the page's indexed text with the
/// highlights' matching (`HighlightAnchoring`: whitespace removed, case, quotes and dashes folded),
/// so a passage found by the highlights code is found here the same way.
///
/// The passage comes from `ArticleText.plainText`, which can differ slightly from the page's text
/// (an entity it doesn't decode, text in a tag it drops). When the whole passage isn't in the page,
/// its sentences are tried, those sharing the most words with the answer first, and the first one
/// found is shown. When nothing is found the reader says so and stays where the reader left off.
public enum CitedPassage {
  /// Sentences shorter than this (in characters, whitespace included) are not tried on their
  /// own: "Yes." or "See below." can occur anywhere and would point at the wrong place.
  static let shortestSentence = 20

  /// The passage among `passages` that shares the most words with the answer; the first one when
  /// none shares any (or for an empty answer). Empty when there are no passages.
  public static func best(_ passages: [String], answer: String) -> String {
    guard passages.count > 1 else { return passages.first ?? "" }
    let scores = ArticleQuestion.scores(passages, question: answer)
    var bestIndex = 0
    for index in passages.indices where scores[index] > scores[bestIndex] { bestIndex = index }
    return passages[bestIndex]
  }

  /// What to look for in the page, in order: the whole passage, then its sentences (at least
  /// `shortestSentence` characters), those sharing the most words with the answer first and
  /// otherwise in reading order.
  public static func searchTexts(passage: String, answer: String) -> [String] {
    let whole = passage.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !whole.isEmpty else { return [] }
    var sentences: [String] = []
    for paragraph in whole.components(separatedBy: "\n\n") {
      paragraph.enumerateSubstrings(in: paragraph.startIndex..., options: .bySentences) {
        sentence, _, _, _ in
        let text = (sentence ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count >= shortestSentence { sentences.append(text) }
      }
    }
    sentences.removeAll { $0 == whole }
    let scores = ArticleQuestion.scores(sentences, question: answer)
    let ranked = sentences.indices.sorted {
      scores[$0] != scores[$1] ? scores[$0] > scores[$1] : $0 < $1
    }.map { sentences[$0] }
    var seen = Set<String>()
    return ([whole] + ranked).filter { seen.insert($0).inserted }
  }

  /// Where the cited passage is in the page's indexed text (`HighlightAnchoring` offsets), or nil
  /// when neither it nor any of its sentences is there. The first occurrence wins.
  public static func locate(passage: String, answer: String, in page: [UInt16])
    -> HighlightAnchoring.Span?
  {
    let folded = HighlightAnchoring.Folded(page)
    for text in searchTexts(passage: passage, answer: answer) {
      let quote = Highlight(
        id: "cited", itemId: "", quote: text, prefix: "", suffix: "", position: 0,
        createdAt: .distantPast)
      if let span = HighlightAnchoring.locate(quote, folded: folded, length: page.count) {
        return span
      }
    }
    return nil
  }
}
