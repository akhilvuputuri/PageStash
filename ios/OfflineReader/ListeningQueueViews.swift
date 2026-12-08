import ReaderCore
import SwiftUI

// Listening queue UI (8 December 2026): the sleep timer menu in the reader's listening controls,
// the mini player's Next button, the mini player over a reader showing another article, and the
// Archive When Finished setting. The queue and timer are in ListeningPlayer.swift; their decisions
// are in ReaderCore's ListeningQueue.swift.

/// The sleep timer: off, minutes of listening, or the end of the article.
struct ListeningSleepTimerMenu: View {
  @ObservedObject private var player = ListeningPlayer.shared
  var body: some View {
    Menu {
      Section(player.sleepSummary) {
        Picker(
          "Sleep Timer",
          selection: Binding(get: { player.sleepOption }, set: { player.setSleepTimer($0) })
        ) {
          ForEach(ListeningSleepTimer.Option.all, id: \.self) { Text($0.label).tag($0) }
        }
      }
    } label: {
      Image(systemName: player.sleepOption == .off ? "moon.zzz" : "moon.zzz.fill")
        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }
    .accessibilityLabel("Sleep Timer")
    .accessibilityValue(player.sleepSpokenState)
  }
}

/// Plays the next article in the listening queue.
struct NextArticleButton: View {
  @ObservedObject private var player = ListeningPlayer.shared
  var body: some View {
    Button {
      player.nextArticle()
    } label: {
      Image(systemName: "forward.end.fill").frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }
    .disabled(!player.queue.hasNext)
    .accessibilityLabel("Next Article")
  }
}

/// Over a reader whose article isn't the one playing (the queue moved on): the mini player, so the
/// listen can still be opened, paused or skipped from here.
struct ListeningMiniPlayerCapsule: View {
  var body: some View {
    NowListeningRow()
      .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 2)
      .background(.thickMaterial, in: .capsule)
      .padding(.horizontal).padding(.bottom, 8)
      .transition(.move(edge: .bottom).combined(with: .opacity))
  }
}

/// Settings' Listening section.
struct ListeningSettings: View {
  @AppStorage(ListeningFinish.archiveSettingKey) private var archiveOnFinish = false
  @Environment(\.themeTokens) private var tokens
  var body: some View {
    Section {
      Toggle("Archive When Finished", isOn: $archiveOnFinish)
    } header: {
      Text("Listening")
    } footer: {
      Text(
        "Listen plays your downloaded Up Next articles one after another. With this on, an article it reads to the end moves to the Archive."
      ).foregroundStyle(tokens.secondaryInk.color)
    }
    .readerRowBackground()
  }
}
