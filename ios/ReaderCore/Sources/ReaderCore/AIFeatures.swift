import Foundation

/// Settings' AI section (8 December 2026): one switch that turns off everything PageStash does
/// with Apple's models, and the language notes are written in. Both are device settings kept in
/// `UserDefaults`; nothing is synced.
public enum AIFeatures {
  /// `UserDefaults` key for the AI switch. On unless turned off.
  public static let enabledKey = "aiFeaturesEnabled"
  /// `UserDefaults` key for the notes' output language: a language identifier, or absent (or
  /// empty) to write in the article's language, as notes always were.
  public static let noteLanguageKey = "noteLanguage"

  public static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
    defaults.object(forKey: enabledKey) as? Bool ?? true
  }
  /// What the app shows and Shortcuts say when a feature is off.
  public static let offMessage = "AI features are turned off in PageStash Settings."

  /// A language a note can be written in, with its name for display.
  public struct Language: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
  }

  /// The model's supported languages (identifiers such as "en-US", "en-GB", "pt-BR", "zh-Hans",
  /// "zh-Hant") as one choice per written language: regions fold into their language, scripts stay
  /// apart only where a language has more than one ("zh-Hans", "zh-Hant"). Sorted by name in
  /// `locale`.
  public static func choices(supported: [String], locale: Locale = .current) -> [Language] {
    var scripts: [String: Set<String>] = [:]
    for identifier in supported {
      let (code, script) = ArticleTranslation.languageAndScript(identifier)
      guard !code.isEmpty else { continue }
      scripts[code, default: []].insert(script ?? "")
    }
    var ids: [String] = []
    for (code, set) in scripts {
      if set.count > 1 {
        ids += set.map { $0.isEmpty ? code : "\(code)-\($0)" }
      } else {
        ids.append(code)
      }
    }
    return ids.map { Language(id: $0, name: name($0, locale: locale)) }
      .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  /// A language's name ("French", "Chinese, Simplified") in `locale`; the identifier itself when
  /// the locale has no name for it.
  public static func name(_ identifier: String, locale: Locale = .current) -> String {
    locale.localizedString(forIdentifier: identifier) ?? identifier
  }

  /// The language to write notes in: the saved choice while the model still supports it, else
  /// nil (the article's language). A choice the model dropped (after an iOS update, say) falls
  /// back quietly rather than asking the model for a language it can't write.
  public static func noteLanguage(saved: String?, supported: [String]) -> String? {
    guard let saved, !saved.isEmpty else { return nil }
    let offered = choices(supported: supported, locale: Locale(identifier: "en_US")).map(\.id)
    return offered.contains(saved) ? saved : nil
  }

  /// The instruction the note prompt carries: the chosen language by its English name, or the
  /// article's own language (the default). A script goes in parentheses
  /// ("Chinese (Simplified Han)"), because the display name's comma ("Chinese, Simplified") would read as a list in the prompt.
  public static func instruction(language: String?) -> String {
    guard let language, !language.isEmpty else { return "the article's language" }
    let english = Locale(identifier: "en_US")
    let parts = Locale.Language(identifier: language)
    guard let code = parts.languageCode?.identifier,
      let base = english.localizedString(forLanguageCode: code)
    else { return name(language, locale: english) }
    // Only a script the identifier names ("zh-Hans"); `Locale.Language.script` would also infer
    // one for plain "en".
    let subtags: [String] = language.components(separatedBy: "-")
    guard let script = subtags.dropFirst().first(where: { (tag: String) in tag.count == 4 }),
      let scriptName = english.localizedString(forScriptCode: script)
    else { return base }
    return "\(base) (\(scriptName))"
  }
}
