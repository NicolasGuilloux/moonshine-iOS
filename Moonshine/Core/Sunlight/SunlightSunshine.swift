//
//  SunlightSunshine.swift
//  Moonshine
//
//  Sunshine's health as Sunlight sees it, and "Redémarrer Sunshine"
//  (feature `sunshine_restart`): GET /v1/sunshine, POST
//  /v1/sunshine/restart, events `sunshine.status` and `sunshine.restarted`.
//  Sunshine can break in ways only a restart fixes (Mewenn, 15:50: an
//  internal C++ exception, empty replies to launch). Pure logic, kept
//  apart from the app so it can be tested.
//

import Foundation

enum SunshineRestart {
    static let feature = "sunshine_restart"

    /// GET /v1/sunshine answers 501 when Sunlight finds no Sunshine on the
    /// PC: no state to show, no restart to offer.
    static func unavailable(_ error: Error) -> Bool {
        (error as? SunlightError)?.status == 501
    }
}

/// GET /v1/sunshine, and the `sunshine.status` event.
struct SunlightSunshineStatus: Decodable, Equatable {
    enum State: Equatable {
        case ok, unhealthy, down, restarting
        case other(String)

        init(raw: String) {
            switch raw {
            case "ok": self = .ok
            case "unhealthy": self = .unhealthy
            case "down": self = .down
            case "restarting": self = .restarting
            default: self = .other(raw)
            }
        }
    }

    var state: State
    /// Localized by Sunlight (Accept-Language).
    var reason: String?
    var reasonCode: String?
    var lastErrorAt: Date?
    var canRestart: Bool
    /// Why a restart is refused now (someone streams, an app runs), localized.
    var busyReason: String?
    var busyCode: String?

    enum CodingKeys: String, CodingKey {
        case state, reason
        case reasonCode = "reason_code"
        case lastErrorAt = "last_error_at"
        case canRestart = "can_restart"
        case busyReason = "busy_reason"
        case busyCode = "busy_code"
    }

    init(state: State, reason: String? = nil, reasonCode: String? = nil, lastErrorAt: Date? = nil,
         canRestart: Bool = true, busyReason: String? = nil, busyCode: String? = nil) {
        self.state = state
        self.reason = reason
        self.reasonCode = reasonCode
        self.lastErrorAt = lastErrorAt
        self.canRestart = canRestart
        self.busyReason = busyReason
        self.busyCode = busyCode
    }

    /// Lenient: an unknown state is kept, a missing `can_restart` is false.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = State(raw: (try? c.decode(String.self, forKey: .state)) ?? "")
        reason = SunlightLenient.string(c, .reason)
        reasonCode = SunlightLenient.string(c, .reasonCode)
        lastErrorAt = SunlightJSON.valid(try? c.decode(Date.self, forKey: .lastErrorAt))
        canRestart = (try? c.decode(Bool.self, forKey: .canRestart)) ?? false
        busyReason = SunlightLenient.string(c, .busyReason)
        busyCode = SunlightLenient.string(c, .busyCode)
    }

    /// "OK", "Ne répond plus correctement"...
    var label: String {
        switch state {
        case .ok: return "En marche"
        case .unhealthy: return "Ne répond plus correctement"
        case .down: return "Arrêté"
        case .restarting: return "Redémarrage…"
        case .other(let raw): return raw
        }
    }

    /// Worth a banner: Sunshine is broken (unhealthy) or not running.
    var isTrouble: Bool { state == .unhealthy || state == .down }
}

/// `sunshine.restarted`.
struct SunlightSunshineRestarted: Decodable, Equatable {
    var ok: Bool
    var error: String?

    init(ok: Bool, error: String? = nil) {
        self.ok = ok
        self.error = error
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decode(Bool.self, forKey: .ok)) ?? false
        error = try? c.decode(String.self, forKey: .error)
    }

    enum CodingKeys: String, CodingKey { case ok, error }
}

/// "Redémarrer Sunshine": confirm, send, wait for the PC, say how it went.
struct SunshineRestartFlow: Equatable {
    enum Phase: Equatable {
        case idle
        /// "Redémarrer Sunshine sur <PC> ?"
        case confirming
        /// POST sent, or Sunlight reports `restarting`.
        case restarting
        case succeeded
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var startedAt: Date?

    /// How long to wait for `sunshine.restarted` before asking GET
    /// /v1/sunshine (a lost event), and before giving up.
    static let pollAfter: TimeInterval = 8
    static let giveUpAfter: TimeInterval = 90

    var isBusy: Bool { phase == .restarting }

    /// Why the button is greyed, nil when a restart can be asked. This
    /// device streaming always blocks (the server refuses it too).
    static func blocker(status: SunlightSunshineStatus?, streaming: Bool) -> String? {
        if streaming { return "Un stream est en cours sur cet appareil." }
        guard let status else { return nil }
        if status.state == .restarting { return "Sunshine redémarre déjà." }
        if !status.canRestart { return status.busyReason ?? "Sunlight ne peut pas redémarrer Sunshine pour l'instant." }
        return nil
    }

    mutating func ask() { if phase != .restarting { phase = .confirming } }
    mutating func dismiss() { if phase != .restarting { phase = .idle; startedAt = nil } }

    /// The POST is sent.
    mutating func start(at date: Date = Date()) {
        phase = .restarting
        startedAt = date
    }

    /// The POST failed. 409 `sunshine_restarting`: one is under way, wait
    /// for it like ours.
    mutating func refused(_ error: Error) {
        if let error = error as? SunlightError, case .http(_, let code, let message) = error {
            switch code {
            case "sunshine_restarting":
                phase = .restarting
                if startedAt == nil { startedAt = Date() }
                return
            case "sunshine_busy":
                phase = .failed(message ?? "Sunshine est occupé sur le PC (un stream ou une application est en cours).")
                return
            case "not_supported":
                phase = .failed("Sunlight ne sait pas redémarrer Sunshine sur ce PC.")
                return
            default: break
            }
        }
        if let error = error as? SunlightError, error.status == 404 || error.status == 405 {
            phase = .failed("Mets Sunlight à jour sur le PC pour redémarrer Sunshine.")
            return
        }
        phase = .failed((error as? LocalizedError)?.errorDescription ?? "Le redémarrage de Sunshine a échoué.")
    }

    /// `sunshine.restarted`.
    mutating func restarted(_ event: SunlightSunshineRestarted) {
        guard phase == .restarting || phase == .confirming || phase == .idle else { return }
        // Someone else's restart while nothing is shown here: no popup.
        guard phase == .restarting else { return }
        phase = event.ok ? .succeeded : .failed(event.error ?? "Sunshine n'a pas redémarré.")
    }

    /// `sunshine.status` or a polled GET while ours runs.
    mutating func status(_ status: SunlightSunshineStatus) {
        guard phase == .restarting else { return }
        switch status.state {
        case .ok: phase = .succeeded
        case .down where (startedAt.map { Date().timeIntervalSince($0) } ?? 0) > Self.pollAfter * 3:
            phase = .failed(status.reason ?? "Sunshine ne s'est pas relancé.")
        default: break
        }
    }

    /// Nothing heard for too long.
    mutating func tick(now: Date = Date()) {
        guard phase == .restarting, let startedAt, now.timeIntervalSince(startedAt) > Self.giveUpAfter else { return }
        phase = .failed("Sunshine n'a pas redémarré à temps. Regarde l'état du PC.")
    }

    func shouldPoll(now: Date = Date(), lastPoll: Date?) -> Bool {
        guard phase == .restarting, let startedAt, now.timeIntervalSince(startedAt) >= Self.pollAfter else { return false }
        return lastPoll.map { now.timeIntervalSince($0) >= 3 } ?? true
    }
}
