//
//  StreamReveal.swift
//  Moonshine
//
//  When the launch screen lifts off a running stream. The stream connects
//  and decodes underneath from the start; only its reveal waits, so the
//  PC's desktop or the game's launcher never shows before the game.
//  Pure logic, kept apart from the app so it can be tested.
//

import Foundation

struct StreamReveal: Equatable {
    /// Every delay of the launch screen, in one place (seconds).
    enum Timing {
        /// After the first frame, for streams that do not wait for a game
        /// (Sunshine apps, the desktop, a game already running): lets the
        /// decoder settle so the first thing seen is a clean picture.
        static let firstFrameGrace: TimeInterval = 0.3
        /// Without `game_ready`: after `game.started`, room for the game's
        /// window to open and go full screen. Conservative: Sunlight reports
        /// a process, not a window, and live an emulator took ~17 s from
        /// its game.started to full screen (a splash over the desktop at 14 s).
        static let settleAfterStart: TimeInterval = 18
        /// Without `game_ready`: shown anyway this long after the first
        /// frame, so a game that never reports does not keep the screen up.
        static let fallbackCap: TimeInterval = 25
        /// With `game_ready`: the server sends `game.ready` with `timeout`
        /// after its own 45 s; this is the backstop if the event never comes.
        static let readyCap: TimeInterval = 50
        /// Polls of GET /v1/sessions while waiting, next to the events.
        static let pollInterval: TimeInterval = 2
        /// The launch screen's fade out.
        static let fadeOut: TimeInterval = 0.3
    }

    enum Mode: Equatable {
        /// Shown at the first frame: no game to wait for.
        case firstFrame
        /// Sunlight lists `game_ready`: shown on `game.ready` (or a session
        /// polled with `ready`).
        case gameReady
        /// An older Sunlight: shown a moment after `game.started`.
        case afterStart
    }

    /// What the launch screen says.
    enum Phase: Equatable {
        /// Until Moonlight's connection is up.
        case connecting
        /// Connected; the game is starting (no frame yet, or no
        /// `game.started` yet).
        case starting
        /// The game runs; waiting for its window.
        case finishing
    }

    let mode: Mode
    private(set) var connectedAt: Date?
    private(set) var firstFrameAt: Date?
    private(set) var gameStartedAt: Date?
    private(set) var readyAt: Date?
    private(set) var readyReason: String?
    /// The game ended before it was ready: nothing left to wait for.
    private(set) var gameStoppedAt: Date?

    init(mode: Mode) { self.mode = mode }

    /// Which wait a launch gets. `sunlightGame`: a game (or shortcut)
    /// queued on Sunlight, `desktop`: Sunlight's desktop shortcut,
    /// `resume`: the game already runs on the PC.
    static func mode(sunlightGame: Bool, desktop: Bool, resume: Bool, serverHasGameReady: Bool) -> Mode {
        guard sunlightGame, !desktop, !resume else { return .firstFrame }
        return serverHasGameReady ? .gameReady : .afterStart
    }

    static let gameReadyFeature = "game_ready"

    mutating func connected(at date: Date) { if connectedAt == nil { connectedAt = date } }
    mutating func firstFrame(at date: Date) {
        connected(at: date)
        if firstFrameAt == nil { firstFrameAt = date }
    }
    mutating func gameStarted(at date: Date) { if gameStartedAt == nil { gameStartedAt = date } }
    mutating func gameReady(at date: Date, reason: String?) {
        gameStarted(at: date)
        if readyAt == nil { readyAt = date; readyReason = reason }
    }
    mutating func gameStopped(at date: Date) { if gameStoppedAt == nil { gameStoppedAt = date } }

    /// Whether the waits apply: Sunlight's game signals.
    var waitsForGame: Bool { mode != .firstFrame }

    /// When the stream is shown, as far as known now; nil until a first
    /// frame (there is nothing to show before, and a connection that fails
    /// says so in an alert).
    var revealDate: Date? {
        guard let frame = firstFrameAt else { return nil }
        let earliest = frame.addingTimeInterval(Timing.firstFrameGrace)
        switch mode {
        case .firstFrame:
            return earliest
        case .gameReady:
            if let ready = readyAt ?? gameStoppedAt { return max(earliest, ready) }
            return frame.addingTimeInterval(Timing.readyCap)
        case .afterStart:
            if let stopped = gameStoppedAt { return max(earliest, stopped) }
            let cap = frame.addingTimeInterval(Timing.fallbackCap)
            guard let started = gameStartedAt else { return cap }
            // The window opens after the process, and only frames of it count.
            let settled = max(started, frame).addingTimeInterval(Timing.settleAfterStart)
            return min(max(earliest, settled), cap)
        }
    }

    func shouldReveal(at date: Date) -> Bool {
        guard let reveal = revealDate else { return false }
        return date >= reveal
    }

    var phase: Phase {
        guard connectedAt != nil else { return .connecting }
        switch mode {
        case .firstFrame:
            return .starting
        case .gameReady, .afterStart:
            return gameStartedAt == nil ? .starting : .finishing
        }
    }
}
