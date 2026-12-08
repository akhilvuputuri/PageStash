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
/// is immediate and times stay on the article's own (1×) timeline. Pausing, an interruption or an
/// engine change discards what was scheduled, and playing again restarts the current sentence, so
/// a stopped engine can never skip sentences or end the article early. Playback continues when the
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
  /// The sentence being spoken, for the reader to highlight. Cleared when listening stops.
  struct Cue: Equatable {
    let url: URL
    let index: Int
    let key: String
    /// Where the sentence starts in the text (0 to 1), to search the page near it first.
    let hint: Double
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
  @Published private(set) var status = Status.idle {
    didSet { ScreenAwake.shared.listening = status == .playing }
  }
  /// The sentence being spoken.
  @Published private(set) var index = 0
  @Published private(set) var cue: Cue?
  @Published private(set) var speed: Float
  @Published private(set) var voice: ListeningVoice?
  @Published private(set) var installedVoices: [ListeningVoice] = []
  /// Why playback stopped by itself (audio output failed), for the controls to show.
  @Published var notice: String?
  private(set) var script = ListeningScript(text: "")
  private var clock = ListeningClock(script: ListeningScript(text: ""))

  /// Rebuilt after a media-services reset, which invalidates every audio object.
  private var engine = AVAudioEngine()
  private var node = AVAudioPlayerNode()
  private var timePitch = AVAudioUnitTimePitch()
  private var connectedFormat: AVAudioFormat?
  private let synthesizer = AVSpeechSynthesizer()
  private let speechDelegate = SpeechDelegate()
  /// Bumped by every seek, pause and stop; callbacks from older synthesis or playback are ignored.
  private var generation = 0
  private var nextToSynthesize = 0
  /// The sentence being synthesised, and whether a system cancel of it was already retried.
  private var synthesis = ListeningSynthesis()
  /// Sentences whose audio is scheduled on the player node since it was last stopped.
  private var scheduled: Set<Int> = []
  /// The node's sample time when the current sentence's audio began, once it has. The node only
  /// starts with audio scheduled, but can run dry while a sentence is still being synthesised.
  private var startSample: AVAudioFramePosition?
  private var interruptedWhilePlaying = false
  private var nowPlaying: NowPlayingBridge?
  private var observers: [NSObjectProtocol] = []
  /// The articles played in turn (8 December 2026), built from Up Next when listening starts.
  @Published private(set) var queue = ListeningQueue.empty
  /// The sleep timer (8 December 2026). Only its choice and whole minutes left are published, so
  /// its ticks don't redraw the controls.
  private var sleepTimer = ListeningSleepTimer()
  @Published private(set) var sleepOption = ListeningSleepTimer.Option.off
  @Published private(set) var sleepMinutesLeft: Int?
  private var sleepTicker: Timer?
  /// Sentences synthesised ahead of the one playing.
  private static let lookahead = 3

  private init() {
    let saved = UserDefaults.standard.float(forKey: "listenSpeed")
    speed = saved > 0 ? ListeningSpeed.nearest(saved) : 1
    buildEngine()
    synthesizer.delegate = speechDelegate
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
    observe(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in
      self?.mediaServicesReset()
    }
    observe(.AVAudioEngineConfigurationChange) { [weak self] in self?.engineChanged($0) }
    observe(AVSpeechSynthesizer.availableVoicesDidChangeNotification) { [weak self] _ in
      self?.refreshVoices()
    }
  }

  var isPlaying: Bool { status == .playing }
  func isListening(to id: String) -> Bool { article?.id == id }

  // MARK: Starting and stopping

  /// Starts reading an article from a position (0 to 1), or from its saved reading position. If
  /// it is already loaded, playback resumes where it is instead.
  /// Update, 8 December 2026: starting an article also queues the Library's Up Next after it, as
  /// the Up Next widget ranks it, to play in turn (`ListeningQueue`).
  func listen(to id: String, from fraction: Double? = nil) throws {
    if article?.id == id {
      if status != .playing { resume() }
      return
    }
    let state = AppState.shared
    // Only downloaded articles can be read aloud, so Next is offered only when one will play.
    let upNext = SystemIntegration.upNext(state.items, excluding: id, store: state.store)
      .filter { (try? state.store?.readerURL($0.id)) != nil }
    // Where the article being replaced reached; a failed start below leaves it playing.
    recordPosition()
    try load(id, from: fraction)
    queue = ListeningQueue(starting: id, upNext: upNext.map(\.id))
    updateNowPlaying()
  }
  /// Loads an article's whole text and plays it, in place of any article playing. Now Playing
  /// stays up between articles, so moving through the queue doesn't flash the Lock Screen or
  /// CarPlay. Callers save the replaced article's position first.
  private func load(_ id: String, from fraction: Double?) throws {
    let state = AppState.shared
    guard let store = state.store, let item = state.items.first(where: { $0.id == id }),
      let url = try? store.readerURL(id), let html = try? String(contentsOf: url, encoding: .utf8)
    else { throw ListenError.notDownloaded }
    let text = ArticleText.plainText(html: html)
    let script = ListeningScript(text: text)
    guard !script.isEmpty else { throw ListenError.noText }
    guard activateSession() else { throw ListenError.audioUnavailable }
    let language = ListeningScript.language(html: html) ?? Self.detectLanguage(text)
    if article != nil { halt() }
    self.script = script
    clock = ListeningClock(script: script)
    article = Article(
      id: id, title: item.title, site: ArticleRow.source(item), url: url, language: language)
    voice = ListeningVoices.best(
      for: language, among: installedVoices, preferred: Locale.preferredLanguages,
      saved: savedVoiceID(language))
    let position = fraction ?? ((try? store.readingPosition(id)) ?? item.progress)
    status = .playing
    interruptedWhilePlaying = false
    notice = nil
    if nowPlaying == nil { nowPlaying = makeNowPlaying() }
    seek(to: script.startIndex(fraction: position))
  }
  /// Stops and forgets the article, saving where listening reached.
  func stop() {
    guard article != nil else { return }
    recordPosition()
    teardown()
  }
  private func teardown() {
    halt()
    engine.stop()
    nowPlaying?.end()
    nowPlaying = nil
    article = nil
    cue = nil
    status = .idle
    interruptedWhilePlaying = false
    queue = .empty
    setSleepTimer(.off)
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
  /// Pauses at the current sentence; playing again starts it from its beginning.
  func pause() {
    guard status == .playing else { return }
    status = .paused
    halt()
    engine.pause()
    recordPosition()
    updateNowPlaying()
  }
  func resume() {
    guard article != nil, status != .playing else { return }
    guard activateSession() else {
      notice = String(localized: ListenError.audioUnavailable.localizedStringResource)
      return
    }
    status = .playing
    interruptedWhilePlaying = false
    notice = nil
    seek(to: index)
  }
  func togglePlayback() { status == .playing ? pause() : resume() }

  // MARK: Queue (8 December 2026)

  /// The next article in the queue, from where it was left (remote next track, the mini player).
  func nextArticle() { moveInQueue(.forward) }
  /// The previous article in the queue, from where it was left (remote previous track).
  func previousArticle() { moveInQueue(.backward) }
  private func moveInQueue(_ direction: ListeningQueue.Direction) {
    guard article != nil else { return }
    recordPosition()
    advance(direction)
  }
  /// Plays the nearest article in that direction that starts, skipping any that can't be read
  /// aloud (no download, no text, moved to Trash) without an alert, which CarPlay must not show.
  @discardableResult private func advance(_ direction: ListeningQueue.Direction) -> Bool {
    let items = AppState.shared.items
    for id in queue.candidates(direction) {
      guard items.contains(where: { $0.id == id && !$0.isTrashed && !$0.deleted }) else { continue }
      do {
        try load(id, from: nil)
        queue.move(to: id)
        updateNowPlaying()
        return true
      } catch {
        continue
      }
    }
    return false
  }

  // MARK: Sleep timer (8 December 2026)

  var sleepSpokenState: String { sleepTimer.spokenState }
  var sleepSummary: String { sleepTimer.summary }
  /// Sets the sleep timer. A minutes timer counts listening time and fades out before pausing;
  /// End of Article stops when the article ends instead of moving to the next one.
  func setSleepTimer(_ option: ListeningSleepTimer.Option) {
    sleepTimer.set(option, now: Date(), playing: status == .playing)
    sleepTicker?.invalidate()
    sleepTicker = nil
    engine.mainMixerNode.outputVolume = 1
    if case .minutes = option {
      sleepTicker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.tickSleepTimer() }
      }
    }
    publishSleepTimer()
  }
  private func tickSleepTimer() {
    let tick = sleepTimer.tick(now: Date(), playing: status == .playing)
    if tick.expired {
      // Pause rather than stop, so Now Playing shows the pause and play continues from here.
      pause()
      setSleepTimer(.off)
      return
    }
    engine.mainMixerNode.outputVolume = tick.volume
    publishSleepTimer()
  }
  private func publishSleepTimer() {
    if sleepOption != sleepTimer.option { sleepOption = sleepTimer.option }
    if sleepMinutesLeft != sleepTimer.minutesLeft { sleepMinutesLeft = sleepTimer.minutesLeft }
  }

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
    var into: Double?
    if status == .playing, let start = startSample, let now = node.lastRenderTime,
      let time = node.playerTime(forNodeTime: now), time.sampleRate > 0
    {
      into = Double(time.sampleTime - start) / time.sampleRate
    }
    return clock.elapsed(at: index, secondsIntoSentence: into)
  }
  private var nodeSampleTime: AVAudioFramePosition? {
    node.lastRenderTime.flatMap { node.playerTime(forNodeTime: $0) }?.sampleTime
  }
  var duration: Double { clock.duration }

  // MARK: Playback pipeline

  private func seek(to target: Int) {
    guard article != nil, !script.isEmpty else { return }
    halt()
    index = min(max(0, target), script.count - 1)
    nextToSynthesize = index
    publishCue()
    recordPosition()
    if status == .playing { fill() }
    updateNowPlaying()
  }
  /// Drops everything in flight: synthesis, scheduled audio and their callbacks.
  private func halt() {
    generation += 1
    synthesizer.stopSpeaking(at: .immediate)
    synthesis.reset()
    node.stop()
    scheduled = []
    startSample = nil
  }
  /// Starts output once audio is scheduled. A failed start pauses and says so rather than
  /// showing playback with no sound.
  @discardableResult private func startOutput() -> Bool {
    do {
      if !engine.isRunning { try engine.start() }
    } catch {
      status = .paused
      halt()
      notice = String(localized: ListenError.audioUnavailable.localizedStringResource)
      updateNowPlaying()
      return false
    }
    if !node.isPlaying { node.play() }
    return true
  }
  private func fill() {
    guard status == .playing, !synthesis.isSynthesizing, nextToSynthesize < script.count,
      nextToSynthesize - index < Self.lookahead
    else { return }
    synthesize(nextToSynthesize)
  }
  private func synthesize(_ sentence: Int) {
    synthesis.started(sentence)
    let current = generation
    let utterance = AVSpeechUtterance(string: script.sentences[sentence].text)
    utterance.voice =
      voice.flatMap { AVSpeechSynthesisVoice(identifier: $0.id) }
      ?? AVSpeechSynthesisVoice(language: article?.language)
    let collector = BufferCollector { [weak self] buffers in
      DispatchQueue.main.async {
        MainActor.assumeIsolated { self?.synthesized(sentence, buffers, generation: current) }
      }
    }
    // The end comes from an empty buffer or from the delegate's didFinish, whichever is first.
    let delegate = speechDelegate
    delegate.register(utterance, collector) { [weak self] in
      DispatchQueue.main.async {
        MainActor.assumeIsolated { self?.cancelled(sentence, generation: current) }
      }
    }
    synthesizer.write(utterance) { buffer in
      guard let pcm = buffer as? AVAudioPCMBuffer else { return }
      if pcm.frameLength > 0 {
        collector.append(pcm)
      } else {
        collector.finish()
        delegate.forget(utterance)
      }
    }
  }
  private func synthesized(_ sentence: Int, _ buffers: [AVAudioPCMBuffer], generation current: Int)
  {
    guard current == generation, article != nil, status == .playing else { return }
    synthesis.finished()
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
    scheduled.insert(sentence)
    guard startOutput() else { return }
    // The current sentence's audio starts now: at once after a seek, or late if synthesis lagged.
    if sentence == index && startSample == nil { startSample = nodeSampleTime ?? 0 }
    fill()
    if sentence == index { updateNowPlaying() }
  }
  /// The synthesizer cancelled an utterance the app didn't (a cancel the app makes bumps the
  /// generation first): synthesise the sentence again rather than wait on audio that won't come.
  /// Update, 3 December 2026: only for the sentence being synthesised, and once; a second cancel
  /// of it pauses and says audio isn't available (`ListeningSynthesis`).
  private func cancelled(_ sentence: Int, generation current: Int) {
    guard current == generation, article != nil, status == .playing else { return }
    switch synthesis.cancelled(sentence) {
    case .ignore: return
    case .retry: synthesize(sentence)
    case .giveUp:
      pause()
      notice = String(localized: ListenError.audioUnavailable.localizedStringResource)
    }
  }
  private func played(_ sentence: Int, generation current: Int) {
    // Completions after a pause, seek or stop belong to discarded audio, and so do those fired
    // when the system stops the engine (an interruption or configuration change whose
    // notification hasn't arrived yet): the notification restarts the sentence.
    guard current == generation, article != nil, status == .playing, engine.isRunning else {
      return
    }
    guard sentence + 1 < script.count else {
      finish()
      return
    }
    index = sentence + 1
    startSample = scheduled.contains(index) ? (nodeSampleTime ?? 0) : nil
    publishCue()
    recordPosition()
    updateNowPlaying()
    fill()
  }
  /// The end of the article: progress is complete, as when scrolling to the end; it isn't archived.
  /// Update, 8 December 2026: it is archived when Settings' Archive When Finished is on, and the
  /// next article in the queue plays unless the sleep timer was set to the end of this one.
  private func finish() {
    guard let article else { return }
    let state = AppState.shared
    try? state.store?.recordReadingPosition(article.id, 1)
    let plan = ListeningFinish.plan(
      archiveOnFinish: UserDefaults.standard.bool(forKey: ListeningFinish.archiveSettingKey),
      alreadyArchived: state.items.first { $0.id == article.id }?.archived ?? false,
      sleepAtEndOfArticle: sleepTimer.stopsAtEndOfArticle, hasNext: queue.hasNext)
    if plan.archive { try? state.store?.edit(article.id, ItemPatch(archived: true)) }
    if !(plan.advance && advance(.forward)) { teardown() }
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
      hint: script.fraction(before: index))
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
  private func engineChanged(_ note: Notification) {
    // The engine stops itself when its configuration changes (a new output, for example), which
    // may drop scheduled audio: start the current sentence again.
    guard note.object as? AVAudioEngine === engine, status == .playing else { return }
    seek(to: index)
  }
  private func buildEngine() {
    engine = AVAudioEngine()
    node = AVAudioPlayerNode()
    timePitch = AVAudioUnitTimePitch()
    timePitch.rate = speed
    engine.attach(node)
    engine.attach(timePitch)
    connectedFormat = nil
  }
  private func mediaServicesReset() {
    // Every audio object is invalid after a reset: stop, and play later with new ones.
    stop()
    buildEngine()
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
        canGoBack: queue.hasPrevious, canGoForward: queue.hasNext))
  }
}

/// Collects one utterance's buffers, as standard 32-bit float so the engine can play them, and
/// hands them over once, at the end of the utterance. Called from the synthesizer's queue.
private final class BufferCollector: @unchecked Sendable {
  static let fallbackFormat = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1)!
  private let lock = NSLock()
  private var buffers: [AVAudioPCMBuffer] = []
  private var done = false
  private var converter: AVAudioConverter?
  private let deliver: ([AVAudioPCMBuffer]) -> Void
  init(deliver: @escaping ([AVAudioPCMBuffer]) -> Void) { self.deliver = deliver }
  func append(_ buffer: AVAudioPCMBuffer) {
    let source = buffer.format
    var converted: AVAudioPCMBuffer? = buffer
    if source.commonFormat != .pcmFormatFloat32 || source.isInterleaved {
      converted = nil
      if let target = AVAudioFormat(
        standardFormatWithSampleRate: source.sampleRate, channels: source.channelCount),
        let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: buffer.frameLength)
      {
        if converter?.inputFormat != source {
          converter = AVAudioConverter(from: source, to: target)
        }
        if let converter, (try? converter.convert(to: output, from: buffer)) != nil {
          converted = output
        }
      }
    }
    guard let converted else { return }
    lock.withLock { if !done { buffers.append(converted) } }
  }
  /// The utterance ended: deliver what was collected, the first time only.
  func finish() {
    let collected: [AVAudioPCMBuffer]? = lock.withLock {
      guard !done else { return nil }
      done = true
      defer { buffers = [] }
      return buffers
    }
    if let collected { deliver(collected) }
  }
  func cancel() { lock.withLock { done = true; buffers = [] } }
}

/// Ends an utterance from the synthesizer's delegate too, so a missing empty buffer can't leave
/// synthesis waiting.
private final class SpeechDelegate: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
  private let lock = NSLock()
  private struct Pending {
    let utterance: AVSpeechUtterance
    let collector: BufferCollector
    /// Called when the synthesizer cancels the utterance; the player ignores it for its own cancels.
    let cancelled: @Sendable () -> Void
  }
  private var pending: [ObjectIdentifier: Pending] = [:]
  func register(
    _ utterance: AVSpeechUtterance, _ collector: BufferCollector,
    cancelled: @escaping @Sendable () -> Void
  ) {
    lock.withLock {
      pending[ObjectIdentifier(utterance)] = Pending(
        utterance: utterance, collector: collector, cancelled: cancelled)
    }
  }
  @discardableResult private func remove(_ utterance: AVSpeechUtterance) -> Pending? {
    lock.withLock { pending.removeValue(forKey: ObjectIdentifier(utterance)) }
  }
  func forget(_ utterance: AVSpeechUtterance) { remove(utterance) }
  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance)
  {
    remove(utterance)?.collector.finish()
  }
  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance)
  {
    guard let entry = remove(utterance) else { return }
    entry.collector.cancel()
    entry.cancelled()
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
    // Next and previous track move through the listening queue (8 December 2026).
    handle(center.nextTrackCommand) { [weak player] _ in
      player?.nextArticle()
      return .success
    }
    handle(center.previousTrackCommand) { [weak player] _ in
      player?.previousArticle()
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
    let center = MPRemoteCommandCenter.shared()
    center.nextTrackCommand.isEnabled = state.canGoForward
    center.previousTrackCommand.isEnabled = state.canGoBack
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
        // Next and previous track move through the listening queue (8 December 2026).
        .next { player?.nextArticle() }.enabled(canGoForward),
        .previous { player?.previousArticle() }.enabled(canGoBack),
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
    "Reads a downloaded article aloud with the voices on this device, from where you left off. Leave the article empty to continue what you were listening to, or the article you were reading."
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
