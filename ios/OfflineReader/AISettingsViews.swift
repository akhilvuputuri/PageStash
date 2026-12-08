import ReaderCore
import SwiftUI

/// Settings' AI sections (8 December 2026): one switch for everything PageStash does with Apple's
/// models, the language notes are written in, then the Reading Context and charging sections,
/// which only apply while the switch is on.
struct AISettingsGroup: View {
  @AppStorage(AIFeatures.enabledKey) private var enabled = true

  var body: some View {
    AIFeaturesSection()
    if enabled {
      ReadingContextSettings()
      ChargingNotesSettings()
    }
  }
}

/// The AI switch and Note Language.
struct AIFeaturesSection: View {
  @EnvironmentObject var state: AppState
  @ObservedObject private var ai = AppState.shared.localAI
  @AppStorage(AIFeatures.enabledKey) private var enabled = true
  @AppStorage(AIFeatures.noteLanguageKey) private var language = ""
  @Environment(\.themeTokens) private var tokens
  /// The model's languages, read once when Settings opens.
  @State private var languages: [AIFeatures.Language] = []

  /// A saved language the model no longer supports shows (and works) as the article's language.
  private var shownLanguage: Binding<String> {
    Binding(
      get: { languages.contains { $0.id == language } ? language : "" },
      set: { language = $0 })
  }

  var body: some View {
    // The same devices and accounts that offer Reading Context.
    if ai.availability.deviceSupportsModel || state.readingContextEnabled {
      Section {
        Toggle("AI Features", isOn: $enabled)
          .onChange(of: enabled) { _, on in apply(on) }
        if enabled && !languages.isEmpty {
          Picker("Note Language", selection: shownLanguage) {
            Text("Article's Language").tag("")
            ForEach(languages) { (choice: AIFeatures.Language) in
              Text(choice.name).tag(choice.id)
            }
          }
        }
      } header: {
        Text("AI")
      } footer: {
        Text(footer).foregroundStyle(tokens.secondaryInk.color)
      }
      .readerRowBackground()
      .task {
        languages = AIFeatures.choices(supported: LocalModels.noteLanguages())
      }
    }
  }

  private var footer: String {
    guard enabled else {
      return
        "AI features are off: Reading Context, one-line summaries and topics in the Library, notes while charging, Ask Your Library and the AI actions in Shortcuts don't run or show. Notes already written stay on this iPhone, hidden, until you turn this back on."
    }
    var text =
      "Turn off to stop everything PageStash writes with Apple Intelligence: Reading Context, one-line summaries and topics in the Library, notes while charging, Ask Your Library and the AI actions in Shortcuts."
    if !languages.isEmpty {
      text +=
        " Note Language applies to notes written from now on; notes already written keep their language until you write them again."
    }
    return text
  }

  /// Hides or shows notes everywhere at once, and stops background work when turned off.
  private func apply(_ on: Bool) {
    state.reloadNotes()
    if on {
      BackgroundNotes.shared.schedule()
    } else {
      ai.turnedOff()
      BackgroundNotes.shared.cancelCharging()
    }
  }
}
