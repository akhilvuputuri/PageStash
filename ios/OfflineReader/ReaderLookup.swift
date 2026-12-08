import ReaderCore
import SwiftUI
import UIKit
import WebKit

// Quick lookup (8 December 2026): Explain in the reader's selection menu (added with Highlight and
// Add Note in `ReaderWebView.buildMenu`, ReaderHighlights.swift) opens a small sheet over the
// article with the selection, its sentence, a brief explanation from Apple's on-device model and
// Look Up, which opens the system dictionary (`UIReferenceLibraryViewController`). Explain is
// hidden when Settings' AI switch is off; the system's own Look Up in the selection menu is
// untouched. The sentence logic, prompt and answer cleaning are in ReaderCore (`QuickLookup`).
// Device-only: nothing is sent over the network or saved.

/// One Explain: the selection and its sentence, from the page.
struct QuickLookupRequest: Identifiable {
  let id = UUID()
  let context: QuickLookup.Context
}

extension ReaderWebView {
  /// Reads the selection and its block of text from the page and asks the reader to show the
  /// Explain sheet. The selection stays, so the article shows what's being explained.
  func explainSelection() {
    evaluateJavaScript(QuickLookupPage.script) { [weak self] value, _ in
      guard let self, let request = QuickLookupPage.request(from: value) else { return }
      self.highlighter?.lookup = request
    }
  }
}

enum QuickLookupPage {
  /// The selection's block (its nearest paragraph, list item, heading, quote or cell) as text, and
  /// where the selection is in it, in UTF-16 offsets. Page JavaScript is off; Swift runs this.
  static let script = """
    (() => {
    const sel = window.getSelection();
    if (!sel || !sel.rangeCount || sel.isCollapsed) return null;
    const r = sel.getRangeAt(0);
    const blocks = 'p,li,blockquote,dd,dt,td,th,figcaption,caption,h1,h2,h3,h4,h5,h6,pre';
    const element = n => n && (n.nodeType === 1 ? n : n.parentElement);
    const start = element(r.startContainer);
    let block = (start && start.closest(blocks)) || document.body;
    if (!block.contains(r.endContainer)) {
      const common = element(r.commonAncestorContainer);
      block = (common && common.closest(blocks)) || document.body;
    }
    const whole = document.createRange(); whole.selectNodeContents(block);
    const before = document.createRange(); before.setStart(block, 0); before.setEnd(r.startContainer, r.startOffset);
    const at = before.toString().length;
    return {text: whole.toString(), start: at, end: at + r.toString().length};
    })();
    """

  static func request(from value: Any?) -> QuickLookupRequest? {
    guard let result = value as? [String: Any], let text = result["text"] as? String,
      let start = (result["start"] as? NSNumber)?.intValue,
      let end = (result["end"] as? NSNumber)?.intValue,
      let context = QuickLookup.context(text: text, start: start, end: end)
    else { return nil }
    return QuickLookupRequest(context: context)
  }
}

/// The Explain sheet: the selection, its sentence, the explanation and Look Up.
struct QuickLookupSheet: View {
  let request: QuickLookupRequest
  let title: String
  @ObservedObject private var ai = AppState.shared.localAI
  @Environment(\.dismiss) private var dismiss
  @State private var explanation = ""
  @State private var writing = false
  @State private var message: String?
  @State private var dictionaryTerm: String?

  var body: some View {
    NavigationStack {
      List {
        QuickLookupHeader(context: request.context)
        QuickExplanationSection(explanation: explanation, writing: writing, message: message)
      }
      .readerFormBackground()
      .navigationTitle("Explain")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } }
        // In the bar, so it shows at the sheet's medium height whatever the explanation's length.
        ToolbarItem(placement: .primaryAction) {
          Button("Look Up") { dictionaryTerm = request.context.selection }
            .accessibilityHint("Opens the dictionary for \(request.context.selection)")
        }
      }
      .background(DictionaryPresenter(term: $dictionaryTerm))
    }
    .readerTheme()
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
    // The reader asked: quiet note writing waits, so the model is free for this.
    .onAppear { ai.hold("quick-lookup") }
    .onDisappear { ai.release() }
    .task { await explain() }
  }

  private func explain() async {
    let context = request.context
    guard QuickLookup.isPhrase(context.selection) else {
      message = "Explain works on a word or short phrase. Select fewer words and try again."
      return
    }
    guard !AppState.shared.previewMode else {
      message = "Explanations aren't written in the preview library."
      return
    }
    ai.refreshAvailability()
    guard ai.isAvailable else {
      message = QuickLookup.unavailableMessage(ai.availability)
      return
    }
    writing = true
    defer { writing = false }
    var last = ""
    do {
      for try await partial in ai.model.stream(
        instructions: QuickLookup.instructions, prompt: QuickLookup.prompt(context, title: title),
        maxResponseTokens: QuickLookup.maxAnswerTokens)
      {
        last = partial
        explanation = QuickLookup.cleaned(partial)
      }
      // Closing the sheet mid-answer cancels the task, and the stream then just ends: don't
      // finish or announce an answer nobody is looking at.
      guard !Task.isCancelled else { return }
      explanation = QuickLookup.finished(last)
      if explanation.isEmpty { message = LocalModelError.emptyAnswer.localizedDescription }
    } catch is CancellationError {
      return
    } catch {
      // Keep what was written before the error.
      explanation = QuickLookup.finished(last)
      message = error.localizedDescription
    }
    UIAccessibility.post(
      notification: .announcement, argument: explanation.isEmpty ? message : explanation)
  }
}

/// The selection, large, and its sentence with the selection in bold.
private struct QuickLookupHeader: View {
  let context: QuickLookup.Context
  @Environment(\.themeTokens) private var tokens
  var body: some View {
    Section {
      VStack(alignment: .leading, spacing: 8) {
        Text(context.selection)
          .font(.title2.weight(.semibold))
          .foregroundStyle(tokens.ink.color)
        Text(sentence)
          .font(.callout)
          .foregroundStyle(tokens.secondaryInk.color)
          .accessibilityLabel("Sentence: \(context.sentence)")
      }
      .padding(.vertical, 4)
      .frame(maxWidth: .infinity, alignment: .leading)
    }.readerRowBackground()
  }
  private var sentence: AttributedString {
    var text = AttributedString(context.sentence)
    let utf16 = context.sentence.utf16
    guard context.range.upperBound <= utf16.count else { return text }
    let lower = String.Index(utf16Offset: context.range.lowerBound, in: context.sentence)
    let upper = String.Index(utf16Offset: context.range.upperBound, in: context.sentence)
    if let range = Range(lower..<upper, in: text) {
      text[range].inlinePresentationIntent = .stronglyEmphasized
    }
    return text
  }
}

private struct QuickExplanationSection: View {
  let explanation: String
  let writing: Bool
  let message: String?
  @Environment(\.themeTokens) private var tokens
  var body: some View {
    Section {
      if explanation.isEmpty && writing {
        HStack(spacing: 10) {
          ProgressView()
          Text("Explaining…").foregroundStyle(tokens.secondaryInk.color)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
      }
      if !explanation.isEmpty {
        Text(explanation)
          .foregroundStyle(tokens.ink.color)
          .textSelection(.enabled)
      }
      if let message {
        Text(message)
          .font(explanation.isEmpty ? .body : .footnote)
          .foregroundStyle(tokens.secondaryInk.color)
      }
    } header: {
      Text("Explanation")
    } footer: {
      if !explanation.isEmpty && !writing {
        Text("Written by Apple Intelligence on this iPhone. It can be wrong.")
          .foregroundStyle(tokens.secondaryInk.color)
      }
    }.readerRowBackground()
  }
}

/// Presents the system dictionary for `term` from inside the sheet, then clears it. The
/// dictionary handles missing definitions and dictionaries itself (it offers to manage them).
struct DictionaryPresenter: UIViewControllerRepresentable {
  @Binding var term: String?
  func makeUIViewController(context: Context) -> UIViewController {
    let controller = UIViewController()
    controller.view.isHidden = true
    return controller
  }
  func updateUIViewController(_ controller: UIViewController, context: Context) {
    guard let term else { return }
    DispatchQueue.main.async {
      self.term = nil
      guard controller.presentedViewController == nil else { return }
      controller.present(UIReferenceLibraryViewController(term: term), animated: true)
    }
  }
}
