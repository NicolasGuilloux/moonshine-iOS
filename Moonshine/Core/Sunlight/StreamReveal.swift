//
//  StreamReveal.swift
//  Moonshine
//
//  When the launch screen lifts off a running stream. The stream connects
//  and decodes underneath from the start; only its reveal waits, so the
//  PC's desktop or the game's launcher never shows before the game.
//
//  A Sunlight game is shown only when Sunlight detects it on screen
//  (game.ready with a real detection), never after a fixed time. When
//  Sunlight cannot tell (its detection timed out, an older server, no
//  answer), the launch screen stays and offers "Afficher le stream".
//  Pure logic, kept apart from the app so it can be tested.
//

import Foundation

struct StreamReveal: Equatable {
    /// The launch screen's delays, in one place (seconds).
    enum Timing {
        /// After the first frame, for streams that do not wait for a game
        /// (Sunshine apps, the desktop, a game already running): lets the
        /// decoder settle so the first thing seen is a clean picture.
        static let firstFrameGrace: TimeInterval = 0.3
        /// With `game_ready`: no word from Sunlight this long after the
        /// first frame (connection or event trouble) offers the button.
        /// It never reveals by itself.
        static let noAnswerOffer: TimeInterval = 60
        /// Polls of GET /v1/sessions while waiting, next to the events.
        static let pollInterval: TimeInterval = 2
        /// The launch screen's fade out.
        static let fadeOut: TimeInterval = 0.3
        /// A polled session gone from GET /v1/sessions: how long game.stopped
        /// (and its reason) may take before the launch counts as ended.
        static let vanishGrace: TimeInterval = 5
        /// After the stream ends under the launch screen (Sunshine closes it
        /// once Sunlight's launch command exits): how long a late
        /// game.stopped still opens the popup.
        static let lateStop: TimeInterval = 8
    }

    enum Mode: Equatable {
        /// Shown at the first frame: no game to wait for.
        case firstFrame
        /// Sunlight lists `game_ready`: shown when it detects the game.
        case gameReady
        /// An older Sunlight, without detection: shown on request only.
        case manual
    }

    /// What the launch screen says.
    enum Phase: Equatable {
        /// Until Moonlight's connection is up.
        case connecting
        /// Connected; the game is starting (no frame yet, or no
        /// `game.started` yet).
        case starting
        /// The game runs; waiting for it on screen.
        case finishing
    }

    /// Why the launch screen offers "Afficher le stream" instead of
    /// lifting by itself.
    enum Offer: Equatable {
        /// Sunlight gave up detecting the game (reason `timeout`).
        case notDetected
        /// No answer from Sunlight for a long while.
        case noAnswer
        /// An older Sunlight: no detection at all.
        case noDetection
        /// The game ended on the PC before it was detected.
        case gameStopped
    }

    let mode: Mode
    private(set) var connectedAt: Date?
    private(set) var firstFrameAt: Date?
    private(set) var gameStartedAt: Date?
    private(set) var readyAt: Date?
    private(set) var readyReason: String?
    private(set) var detection: SunlightReadyDetection?
    private(set) var gameStoppedAt: Date?
    /// The game ended before it was shown: the launch failed.
    private(set) var stop: LaunchStop?
    private(set) var seenSessionID: String?
    private(set) var missingSince: Date?

    init(mode: Mode) { self.mode = mode }

    /// Which wait a launch gets. `sunlightGame`: a game (or shortcut)
    /// queued on Sunlight, `desktop`: Sunlight's desktop shortcut,
    /// `resume`: the game already runs on the PC.
    static func mode(sunlightGame: Bool, desktop: Bool, resume: Bool, serverHasGameReady: Bool) -> Mode {
        guard sunlightGame, !desktop, !resume else { return .firstFrame }
        return serverHasGameReady ? .gameReady : .manual
    }

    static let gameReadyFeature = "game_ready"
    /// The one ready reason that is not a detection.
    static let timeoutReason = "timeout"

    /// A ready reason that means the game was seen on screen: anything but
    /// `timeout` (fullscreen, window, image, log, command, immediate, and
    /// reasons this client does not know yet).
    static func isDetection(_ reason: String?) -> Bool { reason != timeoutReason }

    mutating func connected(at date: Date) { if connectedAt == nil { connectedAt = date } }
    mutating func firstFrame(at date: Date) {
        connected(at: date)
        if firstFrameAt == nil { firstFrameAt = date }
    }
    mutating func gameStarted(at date: Date) { if gameStartedAt == nil { gameStartedAt = date } }
    /// game.ready (or a polled session with `ready`); the first one counts.
    mutating func gameReady(at date: Date, reason: String?, detection: SunlightReadyDetection? = nil) {
        gameStarted(at: date)
        guard readyAt == nil else { return }
        readyAt = date
        readyReason = reason
        self.detection = detection
    }
    mutating func gameStopped(at date: Date) { if gameStoppedAt == nil { gameStoppedAt = date } }

    /// game.stopped for the game: before it is shown, the launch is over
    /// (Steam never took it, it crashed, Sunlight gave up). The launch
    /// screen leaves and says why: `stop`.
    mutating func gameEnded(_ session: SunlightSession, at date: Date) {
        gameStopped(at: date)
        if stop == nil { stop = LaunchStop(session: session) }
    }

    /// A poll of GET /v1/sessions (`list` nil: it failed). Ended sessions
    /// leave the list, so a session seen then gone ended: game.stopped,
    /// which says why, gets `Timing.vanishGrace` to come first.
    mutating func polled(_ list: [SunlightSession]?, key: SunlightGameKey, at date: Date) {
        guard let list, stop == nil else { return }
        if let session = list.last(where: { $0.key == key && (seenSessionID == nil || $0.id == seenSessionID) }) {
            seenSessionID = session.id
            missingSince = nil
            if !session.isLive { gameEnded(session, at: date) }
            return
        }
        guard let seen = seenSessionID else { return }
        let since = missingSince ?? date
        missingSince = since
        if date.timeIntervalSince(since) >= Timing.vanishGrace {
            gameStopped(at: date)
            stop = LaunchStop(kind: .vanished, sessionID: seen)
        }
    }

    /// The session followed (game.started, or seen in a poll).
    mutating func follow(_ session: SunlightSession) {
        if seenSessionID == nil { seenSessionID = session.id }
    }

    /// Whether Sunlight's signals matter.
    var waitsForGame: Bool { mode != .firstFrame }

    /// Sunlight saw the game on screen.
    var detected: Bool { readyAt != nil && Self.isDetection(readyReason) }

    /// When the stream lifts by itself; nil when it does not (yet). Never
    /// before a first frame: there is nothing to show, and a connection
    /// that fails says so in an alert.
    var revealDate: Date? {
        guard let frame = firstFrameAt else { return nil }
        let earliest = frame.addingTimeInterval(Timing.firstFrameGrace)
        switch mode {
        case .firstFrame:
            return earliest
        case .gameReady:
            guard detected, let ready = readyAt else { return nil }
            return max(earliest, ready)
        case .manual:
            return nil
        }
    }

    func shouldReveal(at date: Date) -> Bool {
        guard let reveal = revealDate else { return false }
        return date >= reveal
    }

    /// Whether to offer "Afficher le stream" now, and why. Only once frames
    /// flow (there is a stream to show).
    func offer(at date: Date) -> Offer? {
        guard let frame = firstFrameAt else { return nil }
        switch mode {
        case .firstFrame:
            return nil
        case .manual:
            return gameStoppedAt != nil ? .gameStopped : .noDetection
        case .gameReady:
            if detected { return nil }
            if readyAt != nil { return .notDetected }
            if gameStoppedAt != nil { return .gameStopped }
            if date.timeIntervalSince(frame) >= Timing.noAnswerOffer { return .noAnswer }
            return nil
        }
    }

    var phase: Phase {
        guard connectedAt != nil else { return .connecting }
        switch mode {
        case .firstFrame:
            return .starting
        case .gameReady, .manual:
            return gameStartedAt == nil ? .starting : .finishing
        }
    }
}

/// A Sunlight game that ended while its launch screen was up, and why.
struct LaunchStop: Equatable {
    enum Kind: Equatable {
        /// `end_reason` failed: Steam did not take the launch
        /// (steam_not_responding, steam_logged_off), the game never started
        /// (start_timeout), or another error.
        case failed
        /// The game exited by itself before it was shown.
        case exited
        /// Sunlight stopped it (`stopped`, `superseded`, or a reason this
        /// client does not know).
        case stopped
        /// Gone from GET /v1/sessions without a game.stopped.
        case vanished
    }

    var kind: Kind
    var endReason: String? = nil
    var error: String? = nil
    var errorCode: String? = nil
    var exitCode: Int? = nil
    var sessionID: String? = nil

    /// The end of `session`; nil while it is live.
    init?(session: SunlightSession) {
        guard !session.isLive || session.endReason != nil else { return nil }
        switch session.endReason {
        case "failed": kind = .failed
        case "exited": kind = .exited
        default: kind = .stopped
        }
        endReason = session.endReason
        error = session.error.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        errorCode = session.errorCode.flatMap { $0.isEmpty ? nil : $0 }
        exitCode = session.exitCode
        sessionID = session.id
    }

    init(kind: Kind, sessionID: String? = nil) {
        self.kind = kind
        self.sessionID = sessionID
    }
}
