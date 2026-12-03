import AVFoundation
import AppIntents
import MediaPlayer
import NaturalLanguage
import ReaderCore
import SwiftUI

#if compiler(>=6.4) && canImport(NowPlaying)
  import NowPlaying
#endif

/// Reads a downloaded article aloud with the iPhone's own voices, offline.
///
/// Speech is synthesised a few sentences ahead with `AVSpeechSynthesizer.write` and played through
/// an `AVAudioEngine` player under a `.playback` audio session, rather than with `speak()`, which
/// is reported to stall when the iPhone locks. Speed is applied by a time-pitch unit, so changing it
/// is immediate and times stay on the article's own (1×) timeline. Playback continues when the
/// reader closes or the app goes to the background; the Library shows a Now Listening row.
/// Decision logic (sentences, positions, times, skips, voice choice) is in ReaderCore.
@MainActor final class ListeningPlayer: ObservableObject {
  static let shared = ListeningPlayer()

  struct Article: Equatable {
    let id: String
    let title: String
    let site: String?
    let url: URL
    let language: String?
  }
  enum Status { case idle, playing, paused }
  /// What the reader shows: the sentence being spoken, or the end of the article.
  struct Cue: Equatable {
    let url: URL
    let index: Int
    let key: String
    /// Where the sentence starts in the text (0 to 1), to search the page near it first.
    let hint: Double
    let finished: Bool
  }
  enum ListenError: Error, CustomLocalizedStringResourceConvertible {
    case notDownloaded, noText, audioUnavailable
    var localizedStringResource: LocalizedStringResource {
      switch self {
      case .notDownloaded: return "Download the article to listen to it."
      case .noText: return "This article has no text to read aloud."
      case .audioUnavailable: return "Audio isn't available right now. Try again in a moment."
      }
    }
  }

  @Published private(set) var article: Article?
  @Published private(set) var status = Status.idle
  /// The sentence being spoken.
  @Published private(set) var index = 0
  @Published private(set) var cue: Cue?
  @Published private(set) var speed: Float
  @Published private(set) var voice: ListeningVoice?
  @Published private(set) var installedVoices: [ListeningVoice] = []
  private(set) var script = ListeningScript(text: "")
  private var clock = ListeningClock(script: ListeningScript(text: ""))

  private let engine = AVAudioEngine()
  private let node = AVAudioPlayerNode()
  private let timePitch = AVAudioUnitTimePitch()
  private var connectedFormat: AVAudioFormat?
  private let synthesizer = AVSpeechSynthesizer()
  /// Bumped by every seek and stop; callbacks from older synthesis or playback are ignored.
  private var generation = 0
  private var nextToSynthesize = 0
  private var synthesizing = false
  /// Frames of sentences finished since the player node last started, to place the playhead.
  private var framesBefore: AVAudioFramePosition = 0
  private var sentenceFrames: [Int: AVAudioFramePosition] = [:]
  private var pausedElapsed: Double?
  private var interruptedWhilePlaying = false
  private var nowPlaying: NowPlayingBridge?
  private var observers: [NSObjectProtocol] = []
  /// Sentences synthesised ahead of the one playing.
  private static let lookahead = 3

  private init() {
    let saved = UserDefaults.standard.float(forKey: "listenSpeed")
    speed = saved > 0 ? ListeningSpeed.nearest(saved) : 1
    timePitch.rate = speed
    engine.attach(node)
    engine.attach(timePitch)
    refreshVoices()
    let center = NotificationCenter.default
    func observe(_ name: Notification.Name, _ action: @escaping @MainActor (Notification) -> Void) {
      observers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { note in
          MainActor.assumeIsolated { action(note) }
        })
    }
    observe(AVAudioSession.interruptionNotification) { [weak self] in self?.interrupted($0) }
    observe(AVAudioSession.routeChangeNotification) { [weak self] in self?.routeChanged($0) }
    observe(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in self?.stop() }
    observe(.AVAudioEngineConfigurationChange) { [weak self] _ in self?.engineChanged() }
    observe(AVSpeechSynthesizer.availableVoicesDidChangeNotification) { [weak self] _ in
      self?.refreshVoices()
    }
  }

  var isPlaying: Bool { status == .playing }
  func isListening(to id: String) -> Bool { article?.id == id }

  // MARK: Starting and stopping

  /// Starts reading an article from a position (0 to 1), or from its saved reading position. If
  /// it is already loaded, playback resumes where it is instead.
  func listen(to id: String, from fraction: Double? = nil) throws {
    if article?.id == id {
      if status != .playing { resume() }
      return
    }
    let state = AppState.shared
    guard let store = state.store, let item = state.items.first(where: { $0.id == id }),
      let url = try? store.readerURL(id), let html = try? String(contentsOf: url, encoding: .utf8)
    else { throw ListenError.notDownloaded }
    let text = ArticleText.plainText(html: html)
    let script = ListeningScript(text: text)
    guard !script.isEmpty else { throw ListenError.noText }
    if article != nil { stop() }
    guard activateSession() else { throw ListenError.audioUnavailable }
    let language = ListeningScript.language(html: html) ?? Self.detectLanguage(text)
    self.script = script
    clock = ListeningClock(script: script)
    article = Article(
      id: id, title: item.title, site: ArticleRow.source(item), url: url, language: language)
    voice = ListeningVoices.best(
      for: language, among: installedVoices, preferred: Locale.preferredLanguages,
      saved: savedVoiceID(language))
    let position = fraction ?? ((try? store.readingPosition(id)) ?? item.progress)
    status = .playing
    nowPlaying = makeNowPlaying()
    seek(to: script.startIndex(fraction: position))
  }
  /// Stops and forgets the article, saving where listening reached.
  func stop() {
    guard article != nil else { return }
    recordPosition()
    teardown()
  }
  private func teardown() {
    generation += 1
    synthesizer.stopSpeaking(at: .immediate)
    synthesizing = false
    node.stop()
    engine.stop()
    nowPlaying?.end()
    nowPlaying = nil
    article = nil
    status = .idle
    pausedElapsed = nil
    interruptedWhilePlaying = false
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
  func pause() {
    guard status == .playing else { return }
    pausedElapsed = elapsed
    node.pause()
    engine.pause()
    status = .paused
    recordPosition()
    updateNowPlaying()
  }
  func resume() {
    guard article != nil, status != .playing, activateSession() else { return }
    status = .playing
    interruptedWhilePlaying = false
    startOutput()
    pausedElapsed = nil
    updateNowPlaying()
  }
  func togglePlayback() { status == .playing ? pause() : resume() }

  // MARK: Moving around

  func previousSentence() { seek(to: max(0, index - 1)) }
  func nextSentence() {
    guard index + 1 < script.count else { return }
    seek(to: index + 1)
  }
  /// Skips by seconds on the article's timeline (Lock Screen and Control Center skip buttons).
  func skip(by seconds: Double) {
    let into = max(0, elapsed - clock.time(before: index))
    seek(to: clock.skip(from: index, elapsed: into, by: seconds))
  }
  func seek(toTime time: Double) { seek(to: clock.sentence(at: time)) }
  func setSpeed(_ value: Float) {
    speed = ListeningSpeed.nearest(value)
    timePitch.rate = speed
    UserDefaults.standard.set(speed, forKey: "listenSpeed")
    updateNowPlaying()
  }

  // MARK: Voices

  /// Voices offered for the article's language, best first.
  var voiceChoices: [ListeningVoice] {
    ListeningVoices.choices(
      for: article?.language, among: installedVoices, preferred: Locale.preferredLanguages)
  }
  func choose(_ choice: ListeningVoice) {
    UserDefaults.standard.set(choice.id, forKey: voiceKey(article?.language))
    guard choice != voice else { return }
    voice = choice
    // Measured lengths belong to the old voice.
    clock = ListeningClock(script: script)
    if article != nil { seek(to: index) }
  }
  private func voiceKey(_ language: String?) -> String {
    let language = ListeningVoices.language(article: language, preferred: Locale.preferredLanguages)
    return "listenVoice." + ListeningVoices.baseLanguage(language ?? "")
  }
  private func savedVoiceID(_ language: String?) -> String? {
    UserDefaults.standard.string(forKey: voiceKey(language))
  }
  private func refreshVoices() {
    installedVoices = AVSpeechSynthesisVoice.speechVoices().map { voice in
      ListeningVoice(
        id: voice.identifier, name: voice.name, language: voice.language,
        quality: ListeningVoice.Quality(rawValue: voice.quality.rawValue) ?? .standard,
        isNovelty: voice.voiceTraits.contains(.isNoveltyVoice),
        isPersonal: voice.voiceTraits.contains(.isPersonalVoice))
    }
    if let current = voice, !installedVoices.contains(current) {
      voice = ListeningVoices.best(
        for: article?.language, among: installedVoices, preferred: Locale.preferredLanguages,
        saved: savedVoiceID(article?.language))
    }
  }
  private static func detectLanguage(_ text: String) -> String? {
    NLLanguageRecognizer.dominantLanguage(for: String(text.prefix(2000)))
      .flatMap { $0 == .undetermined ? nil : $0.rawValue }
  }

  // MARK: Timeline

  /// Seconds into the article on its 1× timeline.
  var elapsed: Double {
    if let pausedElapsed { return pausedElapsed }
    let start = clock.time(before: index)
    guard status == .playing, let now = node.lastRenderTime,
      let time = node.playerTime(forNodeTime: now), time.sampleRate > 0
    else { return start }
    let into = Double(time.sampleTime - framesBefore) / time.sampleRate
    return start + min(max(0, into), clock.seconds(of: index))
  }
  var duration: Double { clock.duration }

  // MARK: Playback pipeline

  private func seek(to target: Int) {
    guard article != nil, !script.isEmpty else { return }
    generation += 1
    synthesizer.stopSpeaking(at: .immediate)
    synthesizing = false
    node.stop()
    framesBefore = 0
    sentenceFrames = [:]
    index = min(max(0, target), script.count - 1)
    nextToSynthesize = index
    if status == .paused { pausedElapsed = clock.time(before: index) }
    publishCue()
    recordPosition()
    if status == .playing { startOutput() }
    fill()
    updateNowPlaying()
  }
  private func startOutput() {
    guard connectedFormat != nil else { return }  // starts with the first buffer
    if !engine.isRunning {
      do { try engine.start() } catch { return }
    }
    node.play()
  }
  private func fill() {
    guard !synthesizing, nextToSynthesize < script.count,
      nextToSynthesize - index < Self.lookahead
    else { return }
    synthesize(nextToSynthesize)
  }
  private func synthesize(_ sentence: Int) {
    synthesizing = true
    let current = generation
    let utterance = AVSpeechUtterance(string: script.sentences[sentence].text)
    utterance.voice =
      voice.flatMap { AVSpeechSynthesisVoice(identifier: $0.id) }
      ?? AVSpeechSynthesisVoice(language: article?.language)
    let collector = BufferCollector()
    synthesizer.write(utterance) { [weak self] buffer in
      guard let pcm = buffer as? AVAudioPCMBuffer else { return }
      if pcm.frameLength > 0 {
        collector.append(pcm)
        return
      }
      // An empty buffer ends the utterance.
      let buffers = collector.buffers
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self?.synthesized(sentence, buffers, generation: current)
        }
      }
    }
  }
  private func synthesized(_ sentence: Int, _ buffers: [AVAudioPCMBuffer], generation current: Int)
  {
    guard current == generation, article != nil else { return }
    synthesizing = false
    nextToSynthesize = sentence + 1
    let format = buffers.first?.format ?? connectedFormat ?? BufferCollector.fallbackFormat
    connect(format)
    var list = buffers
    let frames = list.reduce(AVAudioFramePosition(0)) { $0 + AVAudioFramePosition($1.frameLength) }
    if frames > 0 {
      clock.record(sentence: sentence, seconds: Double(frames) / format.sampleRate)
    } else if let silence = AVAudioPCMBuffer(
      pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate / 10))
    {
      // A sentence that makes no sound still needs a buffer to mark its end.
      silence.frameLength = silence.frameCapacity
      list = [silence]
    }
    sentenceFrames[sentence] = list.reduce(0) { $0 + AVAudioFramePosition($1.frameLength) }
    for (position, buffer) in list.enumerated() {
      if position == list.count - 1 {
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
          DispatchQueue.main.async {
            MainActor.assumeIsolated { self?.played(sentence, generation: current) }
          }
        }
      } else {
        node.scheduleBuffer(buffer)
      }
    }
    // Connecting a new format stops the engine, so check both.
    if status == .playing && (!engine.isRunning || !node.isPlaying) { startOutput() }
    fill()
    if sentence == index { updateNowPlaying() }
  }
  private func played(_ sentence: Int, generation current: Int) {
    guard current == generation, article != nil else { return }
    framesBefore += sentenceFrames[sentence] ?? 0
    guard sentence + 1 < script.count else {
      finish()
      return
    }
    index = sentence + 1
    publishCue()
    recordPosition()
    updateNowPlaying()
    fill()
  }
  /// The end of the article: progress is complete, as when scrolling to the end; it isn't archived.
  private func finish() {
    guard let article else { return }
    cue = Cue(url: article.url, index: script.count, key: "", hint: 1, finished: true)
    let state = AppState.shared
    try? state.store?.recordReadingPosition(article.id, 1)
    teardown()
    state.reload()
    Task { try? await state.sync() }
  }
  private func connect(_ format: AVAudioFormat) {
    guard connectedFormat != format else { return }
    engine.stop()
    engine.connect(node, to: timePitch, format: format)
    engine.connect(timePitch, to: engine.mainMixerNode, format: format)
    connectedFormat = format
  }
  private func publishCue() {
    guard let article, script.sentences.indices.contains(index) else { return }
    cue = Cue(
      url: article.url, index: index, key: script.sentences[index].key,
      hint: script.fraction(before: index), finished: false)
  }
  /// Saves where listening reached as the reading position, unless the reader is showing the
  /// article on screen: then its own scroll position, which follows the spoken sentence, is saved.
  private func recordPosition() {
    guard let article else { return }
    let onScreen =
      AppState.shared.readerRoute?.id == article.id
      && UIApplication.shared.applicationState != .background
    guard !onScreen else { return }
    try? AppState.shared.store?.recordReadingPosition(article.id, script.fraction(before: index))
  }

  // MARK: Audio session

  private func activateSession() -> Bool {
    let session = AVAudioSession.sharedInstance()
    do {
      // Not mixed or ducked, so PageStash becomes the Now Playing app and other audio pauses.
      try session.setCategory(.playback, mode: .spokenAudio)
      try session.setActive(true)
      return true
    } catch {
      return false
    }
  }
  private func interrupted(_ note: Notification) {
    guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
      let type = AVAudioSession.InterruptionType(rawValue: raw)
    else { return }
    switch type {
    case .began:
      guard status == .playing else { return }
      pause()
      interruptedWhilePlaying = true
    case .ended:
      let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(
        AVAudioSession.InterruptionOptions.init(rawValue:))
      if interruptedWhilePlaying, options?.contains(.shouldResume) == true { resume() }
      interruptedWhilePlaying = false
    @unknown default: break
    }
  }
  private func routeChanged(_ note: Notification) {
    guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
      AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable
    else { return }
    // Headphones unplugged or disconnected: pause rather than play out loud.
    pause()
  }
  private func engineChanged() {
    // The engine stops itself when its configuration changes (a new output, for example).
    guard status == .playing else { return }
    startOutput()
  }

  // MARK: Now Playing

  private func makeNowPlaying() -> NowPlayingBridge {
    // Apple: never use NowPlaying and MPNowPlayingInfoCenter/MPRemoteCommandCenter together.
    #if compiler(>=6.4) && canImport(NowPlaying)
      if #available(iOS 27, *) { return ListeningMediaSession(player: self) }
    #endif
    return RemoteCommandNowPlaying(player: self)
  }
  private func updateNowPlaying() {
    guard let article, let nowPlaying else { return }
    nowPlaying.update(
      NowPlayingState(
        id: article.id, title: article.title, subtitle: article.site, duration: duration,
        elapsed: elapsed, speed: speed, playing: status == .playing,
        canGoBack: index > 0, canGoForward: index + 1 < script.count))
  }
}

/// Collects one utterance's buffers, as standard 32-bit float so the engine can play them.
private final class BufferCollector: @unchecked Sendable {
  static let fallbackFormat = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1)!
  private(set) var buffers: [AVAudioPCMBuffer] = []
  private var converter: AVAudioConverter?
  func append(_ buffer: AVAudioPCMBuffer) {
    let source = buffer.format
    if source.commonFormat == .pcmFormatFloat32 && !source.isInterleaved {
      buffers.append(buffer)
      return
    }
    guard
      let target = AVAudioFormat(
        standardFormatWithSampleRate: source.sampleRate, channels: source.channelCount),
      let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: buffer.frameLength)
    else { return }
    if converter?.inputFormat != source { converter = AVAudioConverter(from: source, to: target) }
    guard let converter, (try? converter.convert(to: output, from: buffer)) != nil else { return }
    buffers.append(output)
  }
}

/// What Now Playing shows and offers.
struct NowPlayingState {
  let id: String
  let title: String
  let subtitle: String?
  let duration: Double
  let elapsed: Double
  let speed: Float
  let playing: Bool
  let canGoBack: Bool
  let canGoForward: Bool
}
@MainActor protocol NowPlayingBridge: AnyObject {
  func update(_ state: NowPlayingState)
  func end()
}

/// Lock Screen, Control Center and CarPlay Now Playing on iOS 17 to 26 (and builds without the
/// iOS 27 SDK), through MediaPlayer.
@MainActor final class RemoteCommandNowPlaying: NowPlayingBridge {
  private var registrations: [(MPRemoteCommand, Any)] = []
  init(player: ListeningPlayer) {
    let center = MPRemoteCommandCenter.shared()
    func handle(
      _ command: MPRemoteCommand,
      _ action: @escaping @MainActor (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus
    ) {
      command.isEnabled = true
      let token = command.addTarget { event in
        // Remote commands arrive on the main thread.
        MainActor.assumeIsolated { action(event) }
      }
      registrations.append((command, token))
    }
    handle(center.playCommand) { [weak player] _ in
      player?.resume()
      return .success
    }
    handle(center.pauseCommand) { [weak player] _ in
      player?.pause()
      return .success
    }
    handle(center.togglePlayPauseCommand) { [weak player] _ in
      player?.togglePlayback()
      return .success
    }
    center.skipForwardCommand.preferredIntervals = [15]
    handle(center.skipForwardCommand) { [weak player] event in
      player?.skip(by: (event as? MPSkipIntervalCommandEvent)?.interval ?? 15)
      return .success
    }
    center.skipBackwardCommand.preferredIntervals = [15]
    handle(center.skipBackwardCommand) { [weak player] event in
      player?.skip(by: -((event as? MPSkipIntervalCommandEvent)?.interval ?? 15))
      return .success
    }
    handle(center.changePlaybackPositionCommand) { [weak player] event in
      guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
      player?.seek(toTime: event.positionTime)
      return .success
    }
    center.changePlaybackRateCommand.supportedPlaybackRates = ListeningSpeed.options.map {
      NSNumber(value: $0)
    }
    handle(center.changePlaybackRateCommand) { [weak player] event in
      guard let event = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
      player?.setSpeed(event.playbackRate)
      return .success
    }
  }
  func update(_ state: NowPlayingState) {
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: state.title,
      MPMediaItemPropertyPlaybackDuration: state.duration,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: state.elapsed,
      MPNowPlayingInfoPropertyPlaybackRate: state.playing ? Double(state.speed) : 0,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
      MPNowPlayingInfoPropertyExternalContentIdentifier: state.id,
    ]
    if let subtitle = state.subtitle { info[MPMediaItemPropertyArtist] = subtitle }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
  }
  func end() {
    for (command, token) in registrations {
      command.removeTarget(token)
      command.isEnabled = false
    }
    registrations = []
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
  }
}

#if compiler(>=6.4) && canImport(NowPlaying)
  /// Now Playing on iOS 27 through Apple's NowPlaying framework. The session observes this object,
  /// so updating `content` and `playbackSnapshot` updates the Lock Screen, Control Center and CarPlay.
  @available(iOS 27, *)
  @MainActor @Observable final class ListeningMediaSession: MediaSessionRepresentable, NowPlayingBridge
  {
    let id = "com.akhilvuputuri.offlinereader.listening"
    var content: (any MediaContentRepresentable)?
    var playbackSnapshot: MediaPlaybackSnapshot?
    private var canGoBack = false
    private var canGoForward = false
    @ObservationIgnored private weak var player: ListeningPlayer?
    @ObservationIgnored private var session: MediaSession<ListeningMediaSession>?
    /// The article and whole-second duration `content` describes, to rebuild it only on a change.
    @ObservationIgnored private var described: (id: String, seconds: Int)?

    init(player: ListeningPlayer) { self.player = player }

    var commands: [MediaCommand] {
      let player = self.player
      return [
        .play { player?.resume() },
        .pause { player?.pause() },
        .togglePlayPause { player?.togglePlayback() },
        .skipForward(preferredIntervals: [15]) { player?.skip(by: $0) },
        .skipBackward(preferredIntervals: [15]) { player?.skip(by: -$0) },
        .seekToPosition { player?.seek(toTime: $0) },
        .changePlaybackRate(supported: ListeningSpeed.options) { player?.setSpeed($0) },
        .next { player?.nextSentence() }.enabled(canGoForward),
        .previous { player?.previousSentence() }.enabled(canGoBack),
      ]
    }
    func update(_ state: NowPlayingState) {
      let seconds = Int(state.duration.rounded())
      if described?.id != state.id || described?.seconds != seconds {
        described = (state.id, seconds)
        content = GenericContent(
          id: state.id, title: state.title, subtitle: state.subtitle, type: .audio,
          duration: .finite(Double(seconds)), artwork: nil)
      }
      playbackSnapshot = MediaPlaybackSnapshot(
        state: state.playing ? .playing(rate: state.speed) : .paused, elapsedTime: state.elapsed,
        timestamp: .now)
      if canGoBack != state.canGoBack { canGoBack = state.canGoBack }
      if canGoForward != state.canGoForward { canGoForward = state.canGoForward }
      if session == nil {
        let session = MediaSession(self)
        self.session = session
        // The `.playback` session is active by now, as Apple asks.
        Task { try? await session.requestToBecomeApplicationPrimary() }
      }
    }
    func end() {
      playbackSnapshot = MediaPlaybackSnapshot(state: .stopped)
      content = nil
      session = nil
    }
  }
#endif

// MARK: App Intent

/// Reads an article aloud, or continues listening. An audio playback intent, so it can start
/// playback without bringing the app to the screen.
struct ListenToArticleIntent: AudioPlaybackIntent {
  static let title: LocalizedStringResource = "Listen to Article"
  /// It reads library content aloud: not from a locked iPhone.
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  static let description = IntentDescription(
    "Reads a downloaded article aloud with this iPhone's voices, from where you left off. Leave the article empty to continue what you were listening to, or the article you were reading."
  )
  @Parameter(
    title: "Article", description: "Leave empty to continue listening, or the article you were reading."
  )
  var article: ArticleEntity?
  static var parameterSummary: some ParameterSummary { Summary("Listen to \(\.$article)") }
  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    let state = AppState.shared
    guard state.session != nil || state.previewMode else { throw IntentError.signedOut }
    let player = ListeningPlayer.shared
    let id: String
    if let named = article?.id {
      id = try ArticleLibrary.item(named).id
    } else if let current = player.article?.id {
      id = current
    } else {
      // The article being read, else the next unread one that is downloaded.
      let downloaded = { (item: ReadingItem) in (try? state.store?.readerURL(item.id)) != nil }
      guard
        let item = SystemIntegration.continueItem(state.items).flatMap({
          downloaded($0) ? $0 : nil
        }) ?? ArticleLibrary.upNext().first(where: downloaded)
      else { throw ListeningIntentError.nothingToListen }
      id = item.id
    }
    try player.listen(to: id)
    return .result(dialog: "Listening to “\(player.article?.title ?? "the article")”.")
  }
}
enum ListeningIntentError: Error, CustomLocalizedStringResourceConvertible {
  case nothingToListen
  var localizedStringResource: LocalizedStringResource {
    "There's no downloaded article to listen to."
  }
}
