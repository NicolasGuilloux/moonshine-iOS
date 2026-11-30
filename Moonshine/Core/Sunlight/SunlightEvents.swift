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
        // Optional extra: a shape this client cannot read is ignored.
        detection = (try? c.decodeIfPresent(SunlightReadyDetection.self, forKey: .detection)) ?? nil
    }

    var key: SunlightGameKey { SunlightGameKey(provider: provider, id: gameID) }
}

/// The `detection` of game.ready: the probe that saw the game (fullscreen,
/// window, image, log, command...) and the probes tried. Read leniently:
/// a probe may be a name or an object (`kind`/`type`/`probe`/`name`, with
/// an optional `label`), under `matched` or `probe`, and `tried` (or
/// `probes`) a list of either.
struct SunlightReadyDetection: Decodable, Equatable {
    var matched: String?
    /// The server's own words for the match, if any.
    var label: String?
    var tried: [String]

    init(matched: String? = nil, label: String? = nil, tried: [String] = []) {
        self.matched = matched
        self.label = label
        self.tried = tried
    }

    init(from decoder: Decoder) throws {
        guard case .object(let fields) = try JSONValue(from: decoder) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "detection"))
        }
        let match = fields["matched"] ?? fields["probe"] ?? fields["match"]
        matched = match.flatMap(Self.probe) ?? fields["kind"]?.string ?? fields["type"]?.string
        label = match?.field("label") ?? fields["label"]?.string ?? fields["description"]?.string
        let list = fields["tried"] ?? fields["probes"]
        if case .array(let items)? = list { tried = items.compactMap(Self.probe) } else { tried = [] }
    }

    private static func probe(_ value: JSONValue) -> String? {
        if let name = value.string { return name }
        return value.field("kind") ?? value.field("type") ?? value.field("probe") ?? value.field("name")
    }

    /// Just enough JSON to read a shape that is not fixed yet.
    private enum JSONValue: Decodable {
        case string(String), object([String: JSONValue]), array([JSONValue]), other

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) { self = .string(s) }
            else if let o = try? c.decode([String: JSONValue].self) { self = .object(o) }
            else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
            else { self = .other }
        }

        var string: String? { if case .string(let s) = self { return s } else { return nil } }
        func field(_ key: String) -> String? { if case .object(let o) = self { return o[key]?.string } else { return nil } }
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
        case "game.starting", "game.started", "game.stopping", "game.stopped":
            return payload(SunlightSession.self).map { .session(type: type, $0) } ?? .other(type: type)
        case "game.ready": return payload(SunlightGameReady.self).map { .gameReady($0) } ?? .other(type: type)
        default: return .other(type: type)
        }
    }

    private struct Envelope: Decodable { var type: String? }
    private struct Payload<T: Decodable>: Decodable { var data: T }
}
