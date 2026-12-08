import BackgroundTasks
import ReaderCore
import SwiftUI

/// Settings: the Write Notes While Charging switch and what the latest charging run did.
struct ChargingNotesSettings: View {
  @ObservedObject private var ai = AppState.shared.localAI
  @AppStorage(BackgroundNotes.settingKey) private var enabled = true
  @State private var run = BackgroundDiagnostics.shared.notesRun
  /// Whether iOS holds a charging request now (read from iOS, not remembered).
  @State private var pending = false
  @Environment(\.themeTokens) private var tokens

  var body: some View {
    Section {
      Toggle("Write Notes While Charging", isOn: $enabled)
        .onChange(of: enabled) { _, on in
          if on { BackgroundNotes.shared.schedule() } else { BackgroundNotes.shared.cancelCharging() }
          run = BackgroundDiagnostics.shared.notesRun
        }
      if enabled {
        ChargingRunStatus(run: run, pending: pending, availability: ai.availability)
      }
    } header: {
      Text("Notes While Charging")
    } footer: {
      Text(
        "While your iPhone is charging, usually overnight, PageStash writes notes on this iPhone for downloaded articles in your Library that don't have one yet, newest first. iOS decides when and for how long. Nothing leaves your iPhone, and existing notes stay as they are."
      ).foregroundStyle(tokens.secondaryInk.color)
    }
    .readerRowBackground()
    .task {
      // Refresh while Settings is open, so a run that ends meanwhile shows.
      while !Task.isCancelled {
        run = BackgroundDiagnostics.shared.notesRun
        pending = await BGTaskScheduler.shared.pendingTaskRequests().contains {
          $0.identifier == BackgroundNotes.chargingID
        }
        try? await Task.sleep(for: .seconds(5))
      }
    }
  }
}

/// The latest charging run in words: when, how many notes and why it stopped.
struct ChargingRunStatus: View {
  let run: BackgroundDiagnostics.NotesRun
  let pending: Bool
  let availability: LocalModelAvailability
  @Environment(\.themeTokens) private var tokens

  var lines: [String] {
    var lines: [String] = []
    if !availability.deviceSupportsModel {
      lines.append(availability.message)
    }
    guard let started = run.startedAt else {
      lines.append(
        pending
          ? "Waiting for iOS to run it while charging."
          : "Hasn't run yet. It's scheduled when you leave PageStash with articles that need notes.")
      return lines
    }
    let when = started.formatted(date: .abbreviated, time: .shortened)
    let notes = "\(run.written) \(run.written == 1 ? "note" : "notes")"
    switch run.outcome {
    case "running"?:
      lines.append("Running since \(when). \(notes) written so far.")
    case "previous_run_incomplete"?:
      lines.append("Last run: \(when), \(notes) written. iOS closed PageStash before it finished.")
    default:
      var line = "Last run: \(when), \(notes) written"
      if run.failed > 0 { line += ", \(run.failed) couldn't be written" }
      line += "."
      if let reason = run.outcome.flatMap(NoteBackfill.StopReason.init(rawValue:)) {
        line += " " + reason.message
      }
      lines.append(line)
    }
    if pending { lines.append("Next run requested from iOS.") }
    return lines
  }

  var body: some View {
    Text(lines.joined(separator: "\n"))
      .font(.footnote)
      .foregroundStyle(tokens.secondaryInk.color)
      .accessibilityLabel("Notes while charging status")
      .accessibilityValue(lines.joined(separator: " "))
  }
}

/// Settings: Prepare for Offline, with its progress and result.
struct PrepareForOfflineSettings: View {
  @ObservedObject private var notes = BackgroundNotes.shared
  @Environment(\.themeTokens) private var tokens
  /// Settings' AI switch (8 December 2026): while it's off, no notes are written.
  @AppStorage(AIFeatures.enabledKey) private var aiEnabled = true

  private var footer: String {
    // Only builds with the iOS 26 SDK can continue in the background (`BackgroundNotes`).
    #if compiler(>=6.2)
      if #available(iOS 26.0, *) {
        guard aiEnabled else {
          return
            "Downloads unread articles. AI features are off, so it doesn't write notes. It keeps going if you leave PageStash, with its progress shown by iOS, where you can also cancel it."
        }
        return
          "Downloads unread articles and writes their missing notes on this iPhone. It keeps going if you leave PageStash, with its progress shown by iOS, where you can also cancel it."
      }
    #endif
    return
      "Downloads unread articles. On this version of iOS it runs only while PageStash is open; downloads already started finish in the background."
  }

  var body: some View {
    Section {
      PrepareForOfflineButton()
      if let status = notes.preparation.flatMap(PrepareForOfflineButton.status) {
        Text(status).font(.footnote).foregroundStyle(tokens.secondaryInk.color)
      }
    } header: {
      Text("Prepare for Offline")
    } footer: {
      Text(footer).foregroundStyle(tokens.secondaryInk.color)
    }
    .readerRowBackground()
  }
}

/// Starts Prepare for Offline, or shows its progress while it runs. Used in Settings.
struct PrepareForOfflineButton: View {
  @ObservedObject private var notes = BackgroundNotes.shared

  static func status(_ preparation: BackgroundNotes.Preparation) -> String? {
    if preparation.running {
      guard preparation.total > 0 else { return "Starting…" }
      return "\(preparation.done) of \(preparation.total) articles"
    }
    return preparation.result
  }

  var body: some View {
    if notes.preparation?.running == true {
      Button("Cancel Preparing", role: .destructive) { BackgroundNotes.shared.cancelPreparation() }
        .frame(minHeight: 44)
    } else {
      Button("Prepare for Offline") { BackgroundNotes.shared.prepareForOffline() }
        .frame(minHeight: 44)
    }
  }
}

/// The Library options menu item.
struct PrepareForOfflineMenuItem: View {
  @ObservedObject private var notes = BackgroundNotes.shared

  var body: some View {
    if let preparation = notes.preparation, preparation.running {
      Button {
        BackgroundNotes.shared.cancelPreparation()
      } label: {
        Label(
          "Cancel Preparing (\(PrepareForOfflineButton.status(preparation) ?? ""))",
          systemImage: "xmark.circle")
      }
    } else {
      Button {
        BackgroundNotes.shared.prepareForOffline()
      } label: {
        Label("Prepare for Offline", systemImage: "arrow.down.circle")
      }
    }
  }
}
