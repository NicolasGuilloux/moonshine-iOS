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
