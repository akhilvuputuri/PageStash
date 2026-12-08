import Foundation

/// The articles Listen plays in turn (8 December 2026): the article started, then the Library's Up
/// Next ranking (`LibraryQueries.upNext`, as the Up Next widget lists it) taken when listening
/// starts. It is kept in memory and not rebuilt as the Library changes, so finishing or archiving
/// an article doesn't reorder what plays next. Where each article resumes is its saved reading
/// position, which the player keeps up to date while listening.
public struct ListeningQueue: Equatable, Sendable {
  public enum Direction: Sendable { case forward, backward }
  /// Article ids in play order, without repeats.
  public private(set) var ids: [String]
  /// Where the article playing sits in `ids`.
  public private(set) var position: Int

  public init(starting id: String, upNext: [String]) {
    var seen: Set<String> = [id]
    ids = [id] + upNext.filter { seen.insert($0).inserted }
    position = 0
  }
  /// No queue: nothing is being listened to.
  public static let empty = ListeningQueue()
  private init() {
    ids = []
    position = 0
  }

  public var current: String? { ids.indices.contains(position) ? ids[position] : nil }
  public var hasNext: Bool { position + 1 < ids.count }
  public var hasPrevious: Bool { position > 0 && !ids.isEmpty }
  /// The articles to try, nearest first, when moving on (after the current one) or back (before
  /// it). The player takes the first that starts, so an article that can't be read aloud (removed
  /// download, no text) is skipped without stopping to say so.
  public func candidates(_ direction: Direction) -> [String] {
    guard !ids.isEmpty else { return [] }
    switch direction {
    case .forward: return Array(ids[(position + 1)...])
    case .backward: return Array(ids[..<position].reversed())
    }
  }
  /// The article now playing; ids not in the queue leave it unchanged.
  public mutating func move(to id: String) {
    if let index = ids.firstIndex(of: id) { position = index }
  }
}

/// What happens when Listen reaches the end of an article (8 December 2026).
public enum ListeningFinish {
  /// `UserDefaults` key for Settings' Archive When Finished switch. Off unless turned on.
  public static let archiveSettingKey = "listenArchiveOnFinish"
  public struct Plan: Equatable, Sendable {
    /// Move the finished article to the Archive.
    public let archive: Bool
    /// Play the next article in the queue; otherwise listening stops.
    public let advance: Bool
  }
  /// The article is always marked read to the end. It is archived only when the setting is on
  /// (and it isn't archived already), and the next article plays unless there is none or the
  /// sleep timer was set to the end of this article.
  public static func plan(
    archiveOnFinish: Bool, alreadyArchived: Bool, sleepAtEndOfArticle: Bool, hasNext: Bool
  ) -> Plan {
    Plan(archive: archiveOnFinish && !alreadyArchived, advance: hasNext && !sleepAtEndOfArticle)
  }
}

/// The sleep timer (8 December 2026): off, a number of minutes of listening, or the end of the
/// article. Minutes count only while audio plays, so a pause doesn't use them up, and the volume
/// fades over the last seconds before playback pauses. Pure; the player ticks it and applies the
/// volume.
public struct ListeningSleepTimer: Equatable, Sendable {
  public enum Option: Hashable, Sendable {
    case off
    case minutes(Int)
    case endOfArticle
    /// The choices the player offers, in order.
    public static let all: [Option] = [
      .off, .minutes(15), .minutes(30), .minutes(45), .minutes(60), .endOfArticle,
    ]
    public var label: String {
      switch self {
      case .off: return "Off"
      case .minutes(let minutes): return "\(minutes) Minutes"
      case .endOfArticle: return "End of Article"
      }
    }
  }
  /// What the player does after a tick.
  public struct Tick: Equatable, Sendable {
    /// Output volume, 0 to 1.
    public let volume: Float
    /// Time is up: pause, and put the volume back to full.
    public let expired: Bool
  }
  /// Seconds over which the volume falls to silence before the pause.
  public static let fadeSeconds = 10.0

  public private(set) var option: Option = .off
  /// Seconds of listening left, for a minutes timer.
  public private(set) var remaining: Double?
  private var lastTick: Date?
  private var lastPlaying = false

  public init() {}

  public var isActive: Bool { option != .off }
  public var stopsAtEndOfArticle: Bool { option == .endOfArticle }

  public mutating func set(_ option: Option, now: Date, playing: Bool) {
    self.option = option
    if case .minutes(let minutes) = option {
      remaining = Double(max(0, minutes)) * 60
    } else {
      remaining = nil
    }
    lastTick = now
    lastPlaying = playing
  }
  public mutating func clear() { self = ListeningSleepTimer() }

  /// Counts the time since the last tick if audio played throughout it. A gap after a paused tick
  /// counts nothing, so time spent paused (or suspended while paused) never runs the timer down.
  public mutating func tick(now: Date, playing: Bool) -> Tick {
    defer {
      lastTick = now
      lastPlaying = playing
    }
    guard case .minutes = option, var left = remaining else {
      return Tick(volume: 1, expired: false)
    }
    if playing, lastPlaying, let last = lastTick {
      left -= max(0, now.timeIntervalSince(last))
    }
    remaining = max(0, left)
    if left <= 0 { return Tick(volume: 1, expired: true) }
    let volume = left < Self.fadeSeconds ? Float(left / Self.fadeSeconds) : 1
    return Tick(volume: volume, expired: false)
  }
  /// Whole minutes left, rounded up, for the player to show; nil unless a minutes timer is set.
  public var minutesLeft: Int? {
    remaining.map { Int(($0 / 60).rounded(.up)) }
  }
  /// The timer's state as the sleep timer menu's title.
  public var summary: String {
    switch option {
    case .off: return "Sleep Timer"
    case .endOfArticle: return "Stops after this article"
    case .minutes: return "Pauses in \(minutesLeft ?? 0) min"
    }
  }
  /// The timer's state in words, for the button's VoiceOver value.
  public var spokenState: String {
    switch option {
    case .off: return "Off"
    case .endOfArticle: return "At the end of the article"
    case .minutes:
      let minutes = minutesLeft ?? 0
      return minutes == 1 ? "1 minute left" : "\(minutes) minutes left"
    }
  }
}
