import AppIntents
import Combine
import ReaderCore
import SwiftUI
import WebKit

// Listening UI: the reader's Listen button and player controls, the voice picker, the Library's
// Now Listening row, and the reader's highlight of the spoken sentence. Playback is in
// ListeningPlayer.swift.

/// The reader's bottom-bar Listen button. While this article plays it pauses and resumes.
struct ListenButton: View {
  @ObservedObject private var player = ListeningPlayer.shared
  let item: ReadingItem
  let scrollState: ArticleScrollState
  let progress: ReadingProgress
  @State private var failure: String?
  private var listening: Bool { player.isListening(to: item.id) }
  var body: some View {
    Button {
      if listening {
        player.togglePlayback()
      } else if progress.fraction >= 0.99 {
        // At the end: start from the beginning.
        start(1)
      } else if let position = scrollState.textPosition {
        // From the first line on screen, measured in the page's own text.
        position { start($0 ?? progress.fraction) }
      } else {
        start(progress.fraction)
      }
    } label: {
      Image(systemName: listening ? (player.isPlaying ? "pause.fill" : "play.fill") : "headphones")
    }
    .accessibilityLabel(listening ? (player.isPlaying ? "Pause" : "Resume Listening") : "Listen")
    .alert(
      "Can't Listen", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(failure ?? "")
    }
  }
  private func start(_ fraction: Double) {
    do {
      try player.listen(to: item.id, from: fraction)
      let intent = ListenToArticleIntent()
      intent.article = ArticleEntity(item)
      IntentDonationManager.shared.donate(intent: intent)
    } catch let error as ListeningPlayer.ListenError {
      failure = String(localized: error.localizedStringResource)
    } catch {
      failure = error.localizedDescription
    }
  }
}

/// Compact controls over the reader while its article is being read aloud.
struct ListeningControls: View {
  @ObservedObject private var player = ListeningPlayer.shared
  @Environment(\.themeTokens) private var tokens
  let itemID: String
  @State private var showVoices = false
  var body: some View {
    if player.isListening(to: itemID) {
      // No spacing: the 44-point targets already separate seven controls on a 375-point screen.
      HStack(spacing: 0) {
        control("backward.fill", "Previous Sentence") { player.previousSentence() }
          .disabled(player.index == 0)
        control(player.isPlaying ? "pause.fill" : "play.fill", player.isPlaying ? "Pause" : "Play") {
          player.togglePlayback()
        }
        control("forward.fill", "Next Sentence") { player.nextSentence() }
          .disabled(player.index + 1 >= player.script.count)
        Menu {
          Picker("Speed", selection: Binding(get: { player.speed }, set: { player.setSpeed($0) })) {
            ForEach(ListeningSpeed.options, id: \.self) { Text(ListeningSpeed.label($0)).tag($0) }
          }
        } label: {
          Text(ListeningSpeed.label(player.speed)).monospacedDigit().lineLimit(1)
            .minimumScaleFactor(0.6).frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Speed")
        .accessibilityValue(ListeningSpeed.label(player.speed))
        ListeningSleepTimerMenu()
        control("person.wave.2", "Voice") { showVoices = true }
          .accessibilityValue(player.voice?.name ?? "System default")
        control("xmark", "Stop Listening") { player.stop() }
      }
      .font(.body)
      .foregroundStyle(tokens.ink.color)
      .padding(.horizontal, 8).padding(.vertical, 2)
      .background(.thickMaterial, in: .capsule)
      .padding(.horizontal).padding(.bottom, 8)
      .sheet(isPresented: $showVoices) { ListeningVoiceSheet() }
      .alert(
        "Listening Paused",
        isPresented: Binding(
          get: { player.notice != nil }, set: { if !$0 { player.notice = nil } })
      ) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(player.notice ?? "")
      }
      .transition(.move(edge: .bottom).combined(with: .opacity))
    } else if player.article != nil {
      ListeningMiniPlayerCapsule()
    }
  }
  private func control(_ image: String, _ label: String, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      Image(systemName: image).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }
    .accessibilityLabel(label)
  }
}

/// Installed voices for the article's language. The app can't download voices, so when only
/// standard ones are installed it says where to get better ones.
struct ListeningVoiceSheet: View {
  @ObservedObject private var player = ListeningPlayer.shared
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    let choices = player.voiceChoices
    NavigationStack {
      List {
        Section {
          ForEach(choices) { voice in
            Button {
              player.choose(voice)
            } label: {
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  Text(voice.name)
                  Text(
                    [voice.quality.label, Locale.current.localizedString(forIdentifier: voice.language)]
                      .compactMap { $0 }.joined(separator: " · ")
                  ).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                if voice == player.voice {
                  Image(systemName: "checkmark").foregroundStyle(.tint)
                    .accessibilityHidden(true)
                }
              }
              .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityAddTraits(voice == player.voice ? .isSelected : [])
          }
          if choices.isEmpty {
            Text("No voice for this article's language is installed, so the system default reads it.")
              .foregroundStyle(.secondary)
          }
        } footer: {
          if ListeningVoices.onlyStandard(choices) {
            Text(
              "For more natural speech, download an Enhanced or Premium voice in Settings > Accessibility > Spoken Content > Voices. PageStash can't download voices itself."
            )
          }
        }
      }
      .navigationTitle("Voice")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } } }
    }
    .readerFormBackground()
    .presentationDetents([.medium, .large])
  }
}

/// The Library's row for the article being read aloud; it opens the reader.
struct NowListeningRow: View {
  @ObservedObject private var player = ListeningPlayer.shared
  @EnvironmentObject private var state: AppState
  @Environment(\.themeTokens) private var tokens
  var body: some View {
    if let article = player.article {
      HStack(spacing: 4) {
        Button {
          state.open(article.id)
        } label: {
          HStack(spacing: 10) {
            Image(systemName: "headphones").accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
              Text("Now Listening").font(.caption).foregroundStyle(tokens.secondaryInk.color)
              Text(article.title).font(.callout).lineLimit(1)
            }
            Spacer(minLength: 0)
          }
          .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Now Listening: \(article.title)")
        .accessibilityHint("Opens the article")
        Button {
          player.togglePlayback()
        } label: {
          Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
            .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
        NextArticleButton()
        Button {
          player.stop()
        } label: {
          Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Stop Listening")
      }
      .foregroundStyle(tokens.ink.color)
    }
  }
}
extension View {
  /// The Now Listening row along the Library's bottom edge.
  func nowListeningBar() -> some View { libraryStatusBar { NowListeningRow() } }
}

// MARK: The reader follows the spoken sentence

extension ArticleWebView.Coordinator {
  /// The runtime injected into the article for listening. It indexes the page's text without
  /// whitespace (skipping the reader's own header and footer), so a sentence from the plain text
  /// is found despite spacing differences; it highlights a sentence with the CSS Custom Highlight
  /// API (iOS 17.2 and later; earlier systems only scroll) and keeps it in view.
  static func listeningScript(_ parameters: [String: Any]) -> String {
    let json = String(
      decoding: (try? JSONSerialization.data(withJSONObject: parameters)) ?? Data("{}".utf8),
      as: UTF8.self)
    return """
      (() => {
      const p = \(json);
      const body = document.body; if (!body) return null;
      const highlights = window.CSS && CSS.highlights && window.Highlight ? CSS.highlights : null;
      const clear = () => { if (highlights) highlights.delete('reader-listening'); };
      if (p.mode === 'clear') { clear(); return null; }
      const K = Symbol.for('OfflineReader.listening');
      let m = window[K];
      if (!m || !m.nodes.length || !m.nodes[0].isConnected) {
        const skip = [window[Symbol.for('OfflineReader.articleHeader')], window[Symbol.for('OfflineReader.articleFooter')]].filter(Boolean);
        const walker = document.createTreeWalker(body, NodeFilter.SHOW_TEXT, {acceptNode: n => skip.some(s => s.contains(n)) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT});
        m = {nodes: [], node: [], offset: [], text: ''};
        const parts = [];
        for (let n = walker.nextNode(); n; n = walker.nextNode()) {
          const v = n.nodeValue; const at = m.nodes.length; m.nodes.push(n);
          for (let i = 0; i < v.length; i++) { const c = v[i]; if (/\\s/.test(c)) continue; parts.push(c); m.node.push(at); m.offset.push(i); }
        }
        m.text = parts.join(''); window[K] = m;
      }
      const len = m.text.length;
      if (!len) return null;
      const charRange = (from, to) => { const r = document.createRange(); r.setStart(m.nodes[m.node[from]], m.offset[from]); r.setEnd(m.nodes[m.node[to]], m.offset[to] + 1); return r; };
      if (p.mode === 'position') {
        let lo = 0, hi = len - 1;
        while (lo < hi) { const mid = (lo + hi) >> 1; if (charRange(mid, mid).getBoundingClientRect().bottom <= p.top) lo = mid + 1; else hi = mid; }
        return lo / len;
      }
      if (!document.getElementById('reader-listening-style') && document.head) {
        const style = document.createElement('style'); style.id = 'reader-listening-style';
        style.textContent = '::highlight(reader-listening){background-color:color-mix(in srgb, var(--reader-accent) 24%, transparent);}';
        document.head.append(style);
      }
      const key = p.key || '';
      let at = key ? m.text.indexOf(key, Math.max(0, Math.floor(p.hint * len) - 3000)) : -1;
      if (at < 0 && key) at = m.text.indexOf(key);
      if (at < 0) { clear(); return false; }
      const range = charRange(at, at + key.length - 1);
      if (highlights) highlights.set('reader-listening', new Highlight(range));
      if (p.follow) {
        const r = range.getBoundingClientRect();
        const top = p.top, bottom = window.innerHeight - p.bottom;
        if (r.top < top + 8 || r.bottom > bottom - 8) {
          const target = window.scrollY + r.top - (top + (bottom - top) * 0.25);
          window.scrollTo({top: Math.max(0, target), behavior: p.smooth ? 'smooth' : 'auto'});
        }
      }
      return true;
      })();
      """
  }
  func observeListening(_ web: WKWebView) {
    listeningObservation = ListeningPlayer.shared.$cue.receive(on: DispatchQueue.main)
      .sink { [weak self, weak web] _ in
        guard let self, let web else { return }
        self.showListeningCue(web)
      }
  }
  /// Highlights the spoken sentence and scrolls to it while playing, unless the reader scrolled a
  /// moment ago. Anything but a live listen of this page clears the highlight.
  func showListeningCue(_ web: WKWebView) {
    guard !restoring, !web.isLoading, let loaded else { return }
    // Listen reads the original; a translation on the page has no matching sentence.
    if parent.scrollState.translatedPosition != nil {
      web.evaluateJavaScript(Self.listeningScript(["mode": "clear"]))
      return
    }
    let player = ListeningPlayer.shared
    let scroll = web.scrollView
    let action = ListeningFollow.action(
      page: loaded.standardizedFileURL.absoluteString,
      listening: player.article?.url.standardizedFileURL.absoluteString,
      cue: player.cue?.url.standardizedFileURL.absoluteString, playing: player.isPlaying,
      userScrolling: scroll.isTracking || scroll.isDragging || scroll.isDecelerating,
      secondsSinceUserScroll: Date().timeIntervalSince(lastUserScroll))
    guard case .show(let follow) = action, let cue = player.cue else {
      web.evaluateJavaScript(Self.listeningScript(["mode": "clear"]))
      return
    }
    web.evaluateJavaScript(
      Self.listeningScript([
        "mode": "show", "key": cue.key, "hint": cue.hint, "follow": follow,
        "smooth": !parent.reduceMotion, "top": parent.chromeInsets.top,
        "bottom": parent.chromeInsets.bottom,
      ]))
  }
  /// How far through the page's text the first line below the top bar is (0 to 1).
  func visibleTextFraction(_ web: WKWebView, _ done: @escaping (Double?) -> Void) {
    if let translated = parent.scrollState.translatedPosition { return translated(done) }
    guard !restoring, !web.isLoading else {
      done(nil)
      return
    }
    web.evaluateJavaScript(
      Self.listeningScript(["mode": "position", "top": parent.chromeInsets.top])
    ) { value, _ in
      done((value as? NSNumber)?.doubleValue)
    }
  }
}
