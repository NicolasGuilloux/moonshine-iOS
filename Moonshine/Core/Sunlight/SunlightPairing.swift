//
//  SunlightPairing.swift
//  Moonshine
//
//  Pairing with Sunlight (README "Pairing"): Moonshine makes up a PIN and
//  shows it, POST /v1/pair, the PC's owner approves the PIN, and Moonshine
//  polls GET /v1/pair/{id} until the token comes (once). The state machine
//  is kept apart from the network so it can be tested.
//

import Foundation

enum SunlightPairingPhase: Equatable {
    case idle
    /// POST /v1/pair in flight.
    case starting(pin: String)
    /// Waiting for the owner to approve the PIN on the PC.
    case waiting(pin: String, pairID: String, expiresAt: Date?)
    case approved(token: String, fingerprint: String?, clientID: String?)
    /// Not approved in time (or the token was not fetched in time).
    case expired
    /// The owner rejected the request on the PC ("pair_denied").
    case denied
    case failed(String)

    var pin: String? {
        switch self {
        case .starting(let pin), .waiting(let pin, _, _): return pin
        default: return nil
        }
    }

    var isFinished: Bool {
        switch self {
        case .approved, .expired, .denied, .failed, .idle: return true
        default: return false
        }
    }
}

struct SunlightPairingMachine {
    /// Seconds between two GET /v1/pair/{id}.
    static let pollInterval: TimeInterval = 2
    /// Requests expire after 5 minutes on the server.
    static let defaultLifetime: TimeInterval = 5 * 60
    /// Network errors tolerated in a row while waiting (Wi-Fi hiccups).
    static let maxTransientFailures = 5

    private(set) var phase: SunlightPairingPhase = .idle
    /// The fingerprint the pairing must end with: from mDNS, /v1/info or
    /// the POST answer, whichever came first.
    private(set) var expectedFingerprint: String?
    private var transientFailures = 0

    init(expectedFingerprint: String? = nil) {
        self.expectedFingerprint = normalizedFingerprint(expectedFingerprint)
    }

    /// 4 to 8 random digits; Sunlight accepts that range.
    static func makePIN(length: Int = 4) -> String {
        let n = min(max(length, 4), 8)
        return (0..<n).map { _ in String(Int.random(in: 0...9)) }.joined()
    }

    var shouldPoll: Bool {
        if case .waiting = phase { return true }
        return false
    }

    var pairID: String? {
        if case .waiting(_, let id, _) = phase { return id }
        return nil
    }

    mutating func start(pin: String) {
        transientFailures = 0
        phase = .starting(pin: pin)
    }

    mutating func cancel() {
        phase = .idle
    }

    /// The POST /v1/pair answer.
    mutating func started(_ answer: SunlightPairStart, now: Date = Date()) {
        guard case .starting(let pin) = phase else { return }
        if let fp = normalizedFingerprint(answer.fingerprint) {
            if let expected = expectedFingerprint, expected != fp {
                phase = .failed(SunlightError.pinMismatch.errorDescription ?? "")
                return
            }
            expectedFingerprint = fp
        }
        var expiresAt = SunlightJSON.valid(answer.expiresAt) ?? now.addingTimeInterval(Self.defaultLifetime)
        // A server clock far off: trust the documented lifetime instead.
        if expiresAt < now || expiresAt > now.addingTimeInterval(3600) {
            expiresAt = now.addingTimeInterval(Self.defaultLifetime)
        }
        phase = .waiting(pin: pin, pairID: answer.pairID, expiresAt: expiresAt)
    }

    /// A GET /v1/pair/{id} answer.
    mutating func polled(_ status: SunlightPairStatus) {
        guard case .waiting = phase else { return }
        transientFailures = 0
        guard status.isApproved else { return }
        guard let token = status.token, !token.isEmpty else {
            // Approved, but the token was already handed out (another poll).
            phase = .failed("Le jeton a déjà été remis. Recommence l'appairage.")
            return
        }
        let fp = normalizedFingerprint(status.fingerprint)
        if let fp, let expected = expectedFingerprint, fp != expected {
            phase = .failed(SunlightError.pinMismatch.errorDescription ?? "")
            return
        }
        phase = .approved(token: token, fingerprint: fp ?? expectedFingerprint, clientID: status.clientID)
    }

    /// A failed request, while starting or waiting.
    mutating func failed(_ error: Error) {
        let error = error as? SunlightError ?? .transport(error.localizedDescription)
        switch phase {
        case .starting:
            phase = .failed(error.errorDescription ?? "L'appairage a échoué")
        case .waiting:
            switch error {
            case .http(404, let code, _):
                // The request is gone; newer servers say why ("pair_denied"
                // feature), older ones answer "not_found" for every case.
                switch code {
                case "pair_denied": phase = .denied
                case "pair_not_found": phase = .failed(Self.notFoundMessage)
                default: phase = .expired
                }
            case .transport, .timedOut:
                transientFailures += 1
                if transientFailures > Self.maxTransientFailures {
                    phase = .failed(error.errorDescription ?? "Sunlight ne répond plus")
                }
            default:
                phase = .failed(error.errorDescription ?? "L'appairage a échoué")
            }
        default:
            break
        }
    }

    static let notFoundMessage = "Le PC ne connaît plus cette demande (Sunlight a peut-être redémarré). Recommence l'appairage."

    /// Ends the wait once the request has expired on the server.
    mutating func tick(now: Date = Date()) {
        if case .waiting(_, _, let expiresAt) = phase, let expiresAt, now > expiresAt {
            phase = .expired
        }
    }
}
