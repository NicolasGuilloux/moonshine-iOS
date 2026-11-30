//
//  SunlightEvents.swift
//  Moonshine
//
//  Server-Sent Events from GET /v1/events: a byte-level parser (chunks
//  may cut lines anywhere) and the typed events of README "Events".
//

import Foundation

/// One dispatched SSE message.
struct SSEMessage: Equatable {
    var event: String
    var data: String
    var id: String?
}

/// Incremental SSE parser (https://html.spec.whatwg.org/multipage/server-sent-events.html).
/// Lines end with LF or CRLF; comments (": ping") are skipped; an empty
/// line dispatches the message gathered so far.
struct SSEParser {
    private var buffer = Data()
    private var event = ""
    private var data: [String] = []
    private var id: String?
    /// The last `id:` seen, kept across messages, for Last-Event-ID.
    private(set) var lastEventID: String?
    /// The `retry:` delay asked by the server, in milliseconds.
    private(set) var retryMilliseconds: Int?

    mutating func feed(_ chunk: Data) -> [SSEMessage] {
        buffer.append(chunk)
        var messages: [SSEMessage] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            var lineData = buffer[buffer.startIndex..<newline]
            if lineData.last == 0x0D { lineData = lineData.dropLast() }
            buffer.removeSubrange(buffer.startIndex...newline)
            let line = String(decoding: lineData, as: UTF8.self)
            if let message = process(line) { messages.append(message) }
        }
        return messages
    }

    private mutating func process(_ line: String) -> SSEMessage? {
        if line.isEmpty {
            defer { event = ""; data = []; id = nil }
            guard !data.isEmpty else { return nil }
            return SSEMessage(event: event.isEmpty ? "message" : event, data: data.joined(separator: "\n"), id: id)
        }
        if line.hasPrefix(":") { return nil }
        let field: Substring
        var value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            value = line[line.index(after: colon)...]
            if value.hasPrefix(" ") { value = value.dropFirst() }
        } else {
            field = Substring(line)
            value = ""
        }
        switch field {
        case "event": event = String(value)
        case "data": data.append(String(value))
        case "id":
            if !value.contains("\0") { id = String(value); lastEventID = String(value) }
        case "retry": if let ms = Int(value) { retryMilliseconds = ms }
        default: break
        }
        return nil
    }
}

/// A game named by an event.
struct SunlightGameRef: Codable, Equatable {
    var provider: String
    var id: String
    var name: String?
    /// A runtime installed for another game (newer servers).
    var dependency: Bool? = nil
    var dependencyOf: String? = nil

    enum CodingKeys: String, CodingKey {
        case provider, id, name, dependency
        case dependencyOf = "dependency_of"
    }

    var key: SunlightGameKey { SunlightGameKey(provider: provider, id: id) }
    var isDependency: Bool { dependency == true }
}

struct SunlightStateChange: Codable, Equatable {
    var provider: String
    var id: String
    var name: String?
    var from: SunlightGameState?
    var to: SunlightGameState?
    var dependency: Bool? = nil
    var dependencyOf: String? = nil

    enum CodingKeys: String, CodingKey {
        case provider, id, name, from, to, dependency
        case dependencyOf = "dependency_of"
    }

    var key: SunlightGameKey { SunlightGameKey(provider: provider, id: id) }
    var isDependency: Bool { dependency == true }
}

struct SunlightArtworkUpdate: Codable, Equatable {
    var provider: String
    var id: String
    var name: String?
    var artwork: SunlightArtwork?

    var key: SunlightGameKey { SunlightGameKey(provider: provider, id: id) }
}

struct SunlightActivityUpdate: Codable, Equatable {
    var provider: String
    var id: String
    var name: String?
    var activity: SunlightActivity?

    var key: SunlightGameKey { SunlightGameKey(provider: provider, id: id) }
}

/// `game.ready`: the session's fields (as `game.started`) and why it
/// counts as ready: fullscreen, window, timeout, immediate (shortcuts).
struct SunlightGameReady: Decodable, Equatable {
    var sessionID: String?
    var provider: String
    var gameID: String
    var name: String?
    var reason: String?
    /// Which probe saw the game, and which were tried (newer servers).
    var detection: SunlightReadyDetection?

    enum CodingKeys: String, CodingKey {
        case id, provider, name, reason, detection
        case gameID = "game_id"
        case readyReason = "ready_reason"
    }

    init(sessionID: String? = nil, provider: String, gameID: String, name: String? = nil, reason: String? = nil,
         detection: SunlightReadyDetection? = nil) {
        self.sessionID = sessionID
        self.provider = provider
        self.gameID = gameID
        self.name = name
        self.reason = reason
        self.detection = detection
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = try c.decode(String.self, forKey: .provider)
        let id = try c.decodeIfPresent(String.self, forKey: .id)
        // As game.started: `id` is the session and `game_id` the game; a
        // payload with only `id` names the game.
        if let game = try c.decodeIfPresent(String.self, forKey: .gameID) {
            gameID = game
            sessionID = id
        } else if let id {
            gameID = id
            sessionID = nil
        } else {
            throw DecodingError.keyNotFound(CodingKeys.gameID, .init(codingPath: c.codingPath, debugDescription: "game_id"))
        }
        name = try c.decodeIfPresent(String.self, forKey: .name)
        reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? c.decodeIfPresent(String.self, forKey: .readyReason)
        // Optional ("game_ready_probes"); read leniently.
        detection = (try? c.decodeIfPresent(SunlightReadyDetection.self, forKey: .detection)) ?? nil
    }

    var key: SunlightGameKey { SunlightGameKey(provider: provider, id: gameID) }
}

/// How Sunlight decided the game was ready (`detection`, on game.ready and
/// on sessions, "game_ready_probes"): each probe it ran and what it saw.
/// Read leniently: a missing field is nil, an unreadable probe is skipped,
/// and an unreadable `detection` reads as empty rather than failing the
/// event or the session.
struct SunlightReadyDetection: Codable, Equatable {
    struct Probe: Codable, Equatable {
        /// fullscreen, window, image, log, command (or a newer kind).
        var type: String
        var matched: Bool
        var checks: Int?
        /// The windows' last state: none, shown, fullscreen.
        var state: String?
        /// Image similarity: the last and the best, against `threshold`.
        var score: Double?
        var bestScore: Double?
        var threshold: Double?
        /// The last problem: no display, file missing, command not found.
        var error: String?

        enum CodingKeys: String, CodingKey {
            case type, matched, checks, state, score, threshold, error
            case bestScore = "best_score"
        }

        init(type: String, matched: Bool, checks: Int? = nil, state: String? = nil, score: Double? = nil,
             bestScore: Double? = nil, threshold: Double? = nil, error: String? = nil) {
            self.type = type
            self.matched = matched
            self.checks = checks
            self.state = state
            self.score = score
            self.bestScore = bestScore
            self.threshold = threshold
            self.error = error
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = try c.decode(String.self, forKey: .type)
            matched = (try? c.decodeIfPresent(Bool.self, forKey: .matched)) ?? false
            checks = try? c.decodeIfPresent(Int.self, forKey: .checks)
            state = try? c.decodeIfPresent(String.self, forKey: .state)
            score = try? c.decodeIfPresent(Double.self, forKey: .score)
            bestScore = try? c.decodeIfPresent(Double.self, forKey: .bestScore)
            threshold = try? c.decodeIfPresent(Double.self, forKey: .threshold)
            error = try? c.decodeIfPresent(String.self, forKey: .error)
        }
    }

    /// any or all: whether one probe or every probe had to match.
    var match: String?
    var elapsedMs: Int?
    var error: String?
    var probes: [Probe]

    enum CodingKeys: String, CodingKey {
        case match, error, probes
        case elapsedMs = "elapsed_ms"
    }

    init(match: String? = nil, elapsedMs: Int? = nil, error: String? = nil, probes: [Probe] = []) {
        self.match = match
        self.elapsedMs = elapsedMs
        self.error = error
        self.probes = probes
    }

    init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: CodingKeys.self) else {
            match = nil
            elapsedMs = nil
            error = nil
            probes = []
            return
        }
        match = try? c.decodeIfPresent(String.self, forKey: .match)
        elapsedMs = (try? c.decodeIfPresent(Int.self, forKey: .elapsedMs))
            ?? (try? c.decodeIfPresent(Double.self, forKey: .elapsedMs)).flatMap { $0.map { Int($0) } }
        error = try? c.decodeIfPresent(String.self, forKey: .error)
        probes = ((try? c.decodeIfPresent([Lossy<Probe>].self, forKey: .probes)) ?? nil)?.compactMap(\.value) ?? []
    }

    /// The probe that saw the game: the matched one named by the ready
    /// reason, else the first matched one.
    func matchedProbe(reason: String?) -> Probe? {
        probes.first { $0.matched && $0.type == reason } ?? probes.first(where: \.matched)
    }

    private struct Lossy<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }
}

struct SunlightSnapshot: Codable, Equatable {
    var downloads: [SunlightDownload]?
    var sessions: [SunlightSession]?
}

enum SunlightEvent: Equatable {
    case snapshot(SunlightSnapshot)
    case installRequested(SunlightDownload)
    /// No reaction from the store client: it probably shows a dialog on the PC.
    case installAttention(SunlightDownload)
    case downloadState(SunlightStateChange)
    case downloadProgress(SunlightDownload)
    case installFinished(SunlightGameRef)
    case installExpired(SunlightGameRef)
    case installCancelled(SunlightGameRef)
    case uninstallRequested(SunlightGameRef)
    case uninstallFinished(SunlightGameRef)
    case libraryChanged
    case artworkUpdated(SunlightArtworkUpdate)
    case metadataUpdated(SunlightGameRef)
    case launchRequested(SunlightPendingLaunch)
    /// A queued launch dropped (DELETE .../launch) before the stream started.
    case launchCancelled(SunlightPendingLaunch)
    case activityUpdated(SunlightActivityUpdate)
    case marksUpdated(SunlightMarks)
    /// A provider asks a question ("prompts").
    case promptCreated(SunlightPrompt)
    /// Answered (here or elsewhere), cancelled or expired.
    case promptClosed(SunlightPromptClosed)
    case session(type: String, SunlightSession)
    /// The game's window is up ("game_ready"): the stream can be shown.
    case gameReady(SunlightGameReady)
    /// Sunshine's health changed ("sunshine_restart").
    case sunshineStatus(SunlightSunshineStatus)
    /// A restart of Sunshine ended, well or not.
    case sunshineRestarted(SunlightSunshineRestarted)
    /// An event this client does not know, or could not read.
    case other(type: String)

    /// Decodes the `data:` JSON of a message: `{"id", "type", "time", "data"}`.
    static func decode(_ message: SSEMessage) -> SunlightEvent {
        let bytes = Data(message.data.utf8)
        let decoder = SunlightJSON.decoder()
        var type = message.event
        if type == "message" || type.isEmpty,
           let envelope = try? decoder.decode(Envelope.self, from: bytes), let t = envelope.type {
            type = t
        }
        func payload<T: Decodable>(_: T.Type) -> T? {
            (try? decoder.decode(Payload<T>.self, from: bytes))?.data
        }
        switch type {
        case "snapshot": return payload(SunlightSnapshot.self).map { .snapshot($0) } ?? .other(type: type)
        case "install.requested": return payload(SunlightDownload.self).map { .installRequested($0) } ?? .other(type: type)
        case "install.attention": return payload(SunlightDownload.self).map { .installAttention($0) } ?? .other(type: type)
        case "download.state": return payload(SunlightStateChange.self).map { .downloadState($0) } ?? .other(type: type)
        case "download.progress": return payload(SunlightDownload.self).map { .downloadProgress($0) } ?? .other(type: type)
        case "install.finished": return payload(SunlightGameRef.self).map { .installFinished($0) } ?? .other(type: type)
        case "install.expired": return payload(SunlightGameRef.self).map { .installExpired($0) } ?? .other(type: type)
        case "install.cancelled", "install.canceled":
            return payload(SunlightGameRef.self).map { .installCancelled($0) } ?? .other(type: type)
        case "uninstall.requested": return payload(SunlightGameRef.self).map { .uninstallRequested($0) } ?? .other(type: type)
        case "uninstall.finished": return payload(SunlightGameRef.self).map { .uninstallFinished($0) } ?? .other(type: type)
        case "library.changed": return .libraryChanged
        case "artwork.updated": return payload(SunlightArtworkUpdate.self).map { .artworkUpdated($0) } ?? .other(type: type)
        case "metadata.updated": return payload(SunlightGameRef.self).map { .metadataUpdated($0) } ?? .other(type: type)
        case "game.launch_requested": return payload(SunlightPendingLaunch.self).map { .launchRequested($0) } ?? .other(type: type)
        case "game.launch_cancelled": return payload(SunlightPendingLaunch.self).map { .launchCancelled($0) } ?? .other(type: type)
        case "activity.updated": return payload(SunlightActivityUpdate.self).map { .activityUpdated($0) } ?? .other(type: type)
        case "marks.updated": return payload(SunlightMarks.self).map { .marksUpdated($0) } ?? .other(type: type)
        case "prompt.created": return payload(SunlightPromptCreated.self).map { .promptCreated($0.prompt) } ?? .other(type: type)
        case "prompt.closed": return payload(SunlightPromptClosed.self).map { .promptClosed($0) } ?? .other(type: type)
        case "game.starting", "game.started", "game.stopping", "game.stopped", "game.attention":
            return payload(SunlightSession.self).map { .session(type: type, $0) } ?? .other(type: type)
        case "game.ready": return payload(SunlightGameReady.self).map { .gameReady($0) } ?? .other(type: type)
        case "sunshine.status": return payload(SunlightSunshineStatus.self).map { .sunshineStatus($0) } ?? .other(type: type)
        case "sunshine.restarted": return payload(SunlightSunshineRestarted.self).map { .sunshineRestarted($0) } ?? .other(type: type)
        default: return .other(type: type)
        }
    }

    private struct Envelope: Decodable { var type: String? }
    private struct Payload<T: Decodable>: Decodable { var data: T }
}
