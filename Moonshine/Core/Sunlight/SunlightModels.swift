//
//  SunlightModels.swift
//  Moonshine
//
//  The JSON of Sunlight's API (https://github.com/NicolasGuilloux/sunlight,
//  README "API"). Every field a server may leave out is optional, and
//  unknown fields and unknown enum values are tolerated, so a newer server
//  keeps working with this client.
//

import Foundation

// MARK: - Public endpoints

/// GET /v1/info
struct SunlightInfo: Decodable, Equatable {
    var name: String
    var id: String
    var version: String?
    var apiVersion: Int?
    var providers: [String]?
    var fingerprint: String?
    var sunshineID: String?
    /// True when the request carried a valid token.
    var paired: Bool?
    /// Additions this server has: "cancel", "unpair", "activity", "marks",
    /// "libraries", "launch_options", "release_date_iso"...
    var features: [String]?
    /// Whose certificate the HTTPS port serves: "sunshine" (Sunshine's own,
    /// for "sunshine_pairing") or "sunlight".
    var tlsSource: String?

    enum CodingKeys: String, CodingKey {
        case name, id, version, providers, fingerprint, paired, features
        case apiVersion = "api_version"
        case sunshineID = "sunshine_id"
        case tlsSource = "tls_source"
    }
}

/// POST /v1/pair answer (202).
struct SunlightPairStart: Decodable, Equatable {
    var pairID: String
    var expiresAt: Date?
    var fingerprint: String?

    enum CodingKeys: String, CodingKey {
        case fingerprint
        case pairID = "pair_id"
        case expiresAt = "expires_at"
    }
}

/// GET /v1/pair/{id}: `pending`, or `approved` with the token (sent once).
struct SunlightPairStatus: Decodable, Equatable {
    var status: String
    var token: String?
    var clientID: String?
    var serverID: String?
    var fingerprint: String?

    var isApproved: Bool { status == "approved" }

    enum CodingKeys: String, CodingKey {
        case status, token, fingerprint
        case clientID = "client_id"
        case serverID = "server_id"
    }
}

// MARK: - Games

/// Where a game stands: README "States". Unknown values are kept as they
/// are, so a state added by a newer server is shown as "not playable".
enum SunlightGameState: Equatable, Hashable {
    case notInstalled, installed, installRequested, queued, downloading, paused, updateRequired, uninstalling
    case cancelled
    case other(String)

    init(raw: String) {
        switch raw {
        case "not_installed": self = .notInstalled
        case "installed": self = .installed
        case "install_requested": self = .installRequested
        case "queued": self = .queued
        case "downloading": self = .downloading
        case "paused": self = .paused
        case "update_required": self = .updateRequired
        case "uninstalling": self = .uninstalling
        case "cancelled", "canceled": self = .cancelled
        default: self = .other(raw)
        }
    }

    var raw: String {
        switch self {
        case .notInstalled: return "not_installed"
        case .installed: return "installed"
        case .installRequested: return "install_requested"
        case .queued: return "queued"
        case .downloading: return "downloading"
        case .paused: return "paused"
        case .updateRequired: return "update_required"
        case .uninstalling: return "uninstalling"
        case .cancelled: return "cancelled"
        case .other(let raw): return raw
        }
    }

    /// States listed in the downloads.
    var isActive: Bool {
        switch self {
        case .installRequested, .queued, .downloading, .paused, .uninstalling: return true
        default: return false
        }
    }
}

extension SunlightGameState: Codable {
    init(from decoder: Decoder) throws {
        self.init(raw: try decoder.singleValueContainer().decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

struct SunlightArtwork: Codable, Equatable, Hashable {
    var portrait: String?
    /// The portrait without the game's logo or title (`portrait_clean`),
    /// often missing; servers before it never send it.
    var portraitClean: String?
    var hero: String?
    var logo: String?
    var header: String?
    var icon: String?

    enum CodingKeys: String, CodingKey {
        case portrait, hero, logo, header, icon
        case portraitClean = "portrait_clean"
    }

    var isEmpty: Bool { [portrait, portraitClean, hero, logo, header, icon].allSatisfy { ($0 ?? "").isEmpty } }
}

struct SunlightProgress: Codable, Equatable, Hashable {
    var bytesDownloaded: Int64?
    var bytesTotal: Int64?
    var percent: Double?
    var speedBps: Double?
    /// 0 or missing when unknown.
    var etaSeconds: Int64?
    /// Steam: bytes written to disk so far, out of `bytesToStage` (newer
    /// servers, from the content log).
    var bytesStaged: Int64? = nil
    var bytesToStage: Int64? = nil

    enum CodingKeys: String, CodingKey {
        case percent
        case bytesDownloaded = "bytes_downloaded"
        case bytesTotal = "bytes_total"
        case speedBps = "speed_bps"
        case etaSeconds = "eta_seconds"
        case bytesStaged = "bytes_staged"
        case bytesToStage = "bytes_to_stage"
    }

    /// 0...1, from the percent or the byte counters.
    var fraction: Double? {
        if let percent { return min(max(percent / 100, 0), 1) }
        if let done = bytesDownloaded, let total = bytesTotal, total > 0 {
            return min(max(Double(done) / Double(total), 0), 1)
        }
        return nil
    }
}

/// One entry of the merged library (GET /v1/games).
struct SunlightGame: Codable, Equatable, Identifiable {
    var provider: String
    var id: String
    var name: String
    var installed: Bool?
    var owned: Bool?
    var state: SunlightGameState?
    var running: Bool?
    var sizeOnDisk: Int64?
    var installDir: String?
    var library: String?
    /// `library` for people: the emulator folder's label ("Switch"), a
    /// Steam library's label, else the path.
    var libraryLabel: String?
    /// `platform` for people ("Nintendo Switch").
    var platformName: String?
    /// The estimated download size, in bytes, of a game not installed.
    var installSize: Int64?
    var lastPlayed: Date?
    var playtimeMinutes: Int64?
    var artwork: SunlightArtwork?
    var progress: SunlightProgress?
    var steamAppID: Int?
    var platform: String?
    var categories: [String]?
    var tags: [String]?
    /// The user's marks, shared by every client of the PC ("marks").
    var favorite: Bool?
    var hidden: Bool?
    /// Sunlight's play history of the game ("activity").
    var activity: SunlightActivity?
    var details: SunlightDetails?
    /// "game", or "shortcut" for a launchable entry that is not a game
    /// (Desktop, Steam Big Picture: provider "system"). Missing: a game.
    var kind: String?

    enum CodingKeys: String, CodingKey {
        case provider, id, name, installed, owned, state, running, library, artwork, progress, platform, categories, tags, details, kind
        case favorite, hidden, activity
        case sizeOnDisk = "size_on_disk"
        case installDir = "install_dir"
        case libraryLabel = "library_label"
        case platformName = "platform_name"
        case installSize = "install_size"
        case lastPlayed = "last_played"
        case playtimeMinutes = "playtime_minutes"
        case steamAppID = "steam_appid"
    }

    /// "steam/570": unique across providers.
    var key: SunlightGameKey { SunlightGameKey(provider: provider, id: id) }

    var isInstalled: Bool {
        if let state { return state == .installed || state == .updateRequired || (state == .uninstalling && installed == true) }
        return installed ?? false
    }

    var currentState: SunlightGameState { state ?? (installed == true ? .installed : .notInstalled) }

    /// Desktop or Big Picture: launched from the top bar, never listed.
    var isShortcut: Bool { kind == "shortcut" }
}

struct SunlightActivity: Codable, Equatable {
    var lastPlayed: Date?
    var lastSessionSeconds: Int64?
    var totalSeconds: Int64?
    var sessions: Int?

    enum CodingKeys: String, CodingKey {
        case sessions
        case lastPlayed = "last_played"
        case lastSessionSeconds = "last_session_seconds"
        case totalSeconds = "total_seconds"
    }
}

struct SunlightGameKey: Hashable, Codable, CustomStringConvertible {
    var provider: String
    var id: String
    var description: String { "\(provider)/\(id)" }
}

struct SunlightDetails: Codable, Equatable {
    var shortDescription: String?
    var description: String?
    var developers: [String]?
    var publishers: [String]?
    var genres: [String]?
    var features: [String]?
    var releaseDate: String?
    /// "YYYY-MM-DD", "YYYY-MM" or "YYYY" (newer servers).
    var releaseDateISO: String?
    var releaseYear: Int?
    var website: String?
    var controllerSupport: String?
    var platforms: [String]?
    var metacritic: SunlightScore?
    var rating: Int?
    var screenshots: [SunlightMedia]?
    var movies: [SunlightMovie]?
    var source: String?
    var url: String?
    var language: String?

    enum CodingKeys: String, CodingKey {
        case description, developers, publishers, genres, features, website, platforms, metacritic, rating, screenshots, movies, source, url, language
        case shortDescription = "short_description"
        case releaseDate = "release_date"
        case releaseDateISO = "release_date_iso"
        case releaseYear = "release_year"
        case controllerSupport = "controller_support"
    }

    /// The year, from the newer fields or the end of the displayed date.
    var year: Int? {
        if let releaseYear, releaseYear > 0 { return releaseYear }
        if let iso = releaseDateISO, let y = Int(iso.prefix(4)) { return y }
        guard let text = releaseDate else { return nil }
        let digits = text.split { !$0.isNumber }.compactMap { Int($0) }
        return digits.first { $0 >= 1970 && $0 < 2200 }
    }
}

struct SunlightScore: Codable, Equatable {
    var score: Int?
    var url: String?
}

struct SunlightMedia: Codable, Equatable, Hashable {
    var thumbnail: String?
    var full: String?
}

struct SunlightMovie: Codable, Equatable {
    var name: String?
    var thumbnail: String?
    var mp4: String?
    var hls: String?
    var youtube: String?
}

struct SunlightGamesResponse: Decodable {
    var games: [SunlightGame]
}

/// GET /v1/shortcuts ("shortcuts").
struct SunlightShortcutsResponse: Decodable {
    var shortcuts: [SunlightGame]
}

// MARK: - Providers

struct SunlightCapabilities: Codable, Equatable {
    var launch: Bool?
    var stop: Bool?
    var install: Bool?
    var metadata: Bool?
    var artwork: Bool?
    var edit: Bool?
    /// Newer servers: cancel a download; pause (and resume) it; update a
    /// game; install into a chosen library.
    var cancel: Bool?
    var pause: Bool?
    var update: Bool?
    var installLibrary: Bool?

    enum CodingKeys: String, CodingKey {
        case launch, stop, install, metadata, artwork, edit, cancel, pause, update
        case installLibrary = "install_library"
    }
}

struct SunlightProviderInfo: Codable, Equatable {
    var id: String
    var name: String?
    var capabilities: SunlightCapabilities?
}

struct SunlightProvidersResponse: Decodable {
    var providers: [SunlightProviderInfo]
}

// MARK: - Downloads, sessions, launch

struct SunlightDownload: Codable, Equatable {
    var provider: String
    var id: String
    var name: String?
    var state: SunlightGameState?
    var progress: SunlightProgress?
    var requestedAt: Date?
    var updatedAt: Date?
    /// Set when the store client seems to wait for a confirmation on the PC.
    var hint: String?
    /// The open prompt the request waits for ("prompts"), e.g. where to
    /// install it.
    var promptID: String?
    /// A download the store client makes for another game (Steam Linux
    /// Runtime before a game): never a card of its own.
    var dependency: Bool?
    /// The game it is for, when known (an id of the same provider).
    var dependencyOf: String?

    enum CodingKeys: String, CodingKey {
        case provider, id, name, state, progress, hint, dependency
        case promptID = "prompt_id"
        case dependencyOf = "dependency_of"
        case requestedAt = "requested_at"
        case updatedAt = "updated_at"
    }

    var key: SunlightGameKey { SunlightGameKey(provider: provider, id: id) }
}

extension SunlightProgress {
    /// Lenient: a missing or odd field is nil, never a lost answer.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bytesDownloaded = SunlightLenient.int(c, .bytesDownloaded)
        bytesTotal = SunlightLenient.int(c, .bytesTotal)
        percent = SunlightLenient.double(c, .percent)
        speedBps = SunlightLenient.double(c, .speedBps)
        etaSeconds = SunlightLenient.int(c, .etaSeconds)
        bytesStaged = SunlightLenient.int(c, .bytesStaged)
        bytesToStage = SunlightLenient.int(c, .bytesToStage)
    }
}

extension SunlightDownload {
    /// Lenient: only the provider and id are required.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = try c.decode(String.self, forKey: .provider)
        id = try c.decode(String.self, forKey: .id)
        name = try? c.decode(String.self, forKey: .name)
        state = try? c.decode(SunlightGameState.self, forKey: .state)
        progress = try? c.decode(SunlightProgress.self, forKey: .progress)
        requestedAt = try? c.decode(Date.self, forKey: .requestedAt)
        updatedAt = try? c.decode(Date.self, forKey: .updatedAt)
        hint = try? c.decode(String.self, forKey: .hint)
        promptID = try? c.decode(String.self, forKey: .promptID)
        dependency = try? c.decode(Bool.self, forKey: .dependency)
        dependencyOf = SunlightLenient.string(c, .dependencyOf)
    }

    /// Never shown as a game: folded into its game's download.
    var isDependency: Bool { dependency == true }

    /// The game this runtime is installed for, when the server says.
    var parentKey: SunlightGameKey? {
        guard isDependency, let parent = dependencyOf, !parent.isEmpty else { return nil }
        return SunlightGameKey(provider: provider, id: parent)
    }
}

/// Decoding helpers that accept numbers written as strings and the other
/// way round.
enum SunlightLenient {
    static func int<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int64? {
        if let v = try? c.decode(Int64.self, forKey: key) { return v }
        if let v = try? c.decode(Double.self, forKey: key), v.isFinite { return Int64(v) }
        if let s = try? c.decode(String.self, forKey: key) { return Int64(s) ?? Double(s).map { Int64($0) } }
        return nil
    }

    static func double<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Double? {
        if let v = try? c.decode(Double.self, forKey: key) { return v }
        if let s = try? c.decode(String.self, forKey: key) { return Double(s) }
        return nil
    }

    static func string<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> String? {
        if let s = try? c.decode(String.self, forKey: key) { return s }
        if let v = try? c.decode(Int64.self, forKey: key) { return String(v) }
        return nil
    }
}

struct SunlightDownloadsResponse: Decodable {
    var downloads: [SunlightDownload]
}

struct SunlightSession: Codable, Equatable {
    var id: String
    var provider: String
    var gameID: String
    var name: String?
    /// starting, running, stopping, orphaned; `ended` in game.stopped
    /// (older servers keep the last live state there: `ended_at` tells).
    var state: String?
    var startedAt: Date?
    var endedAt: Date?
    /// exited, stopped, failed (superseded: another launch replaced it).
    var endReason: String?
    /// Why a failed game failed (`end_reason` failed): `error_code`, one of
    /// steam_not_responding, steam_logged_off, start_timeout (or none), and
    /// `error`, in the client's language when the code is known.
    var error: String? = nil
    var errorCode: String? = nil
    var exitCode: Int? = nil
    /// The game shows its window ("game_ready" servers): `readyReason` is
    /// fullscreen, window, timeout or immediate.
    var ready: Bool? = nil
    var readyAt: Date? = nil
    var readyReason: String? = nil
    /// The probes that decided it ("game_ready_probes").
    var detection: SunlightReadyDetection? = nil
    /// The launch waits for an answer on the PC (game.attention): the code
    /// (`steam_waiting_user`), Steam's step (`ShowEula`...) and a text in the
    /// client's language. Cleared once answered or the game started.
    var attentionCode: String? = nil
    var attentionDetail: String? = nil
    var attention: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, provider, name, state, ready, detection, attention
        case attentionCode = "attention_code"
        case attentionDetail = "attention_detail"
        case gameID = "game_id"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case endReason = "end_reason"
        case error
        case errorCode = "error_code"
        case exitCode = "exit_code"
        case readyAt = "ready_at"
        case readyReason = "ready_reason"
    }

    var key: SunlightGameKey { SunlightGameKey(provider: provider, id: gameID) }
    var isLive: Bool { endedAt == nil && state != "stopped" && state != "ended" }
}

struct SunlightPendingLaunch: Codable, Equatable {
    var provider: String
    var gameID: String
    var name: String?
    var expiresAt: Date?

    enum CodingKeys: String, CodingKey {
        case provider, name
        case gameID = "game_id"
        case expiresAt = "expires_at"
    }

    var key: SunlightGameKey { SunlightGameKey(provider: provider, id: gameID) }
}

/// POST /v1/games/{provider}/{id}/launch (202).
struct SunlightLaunchResponse: Decodable, Equatable {
    var pending: SunlightPendingLaunch?
    /// The Sunshine app to stream, which runs the queued game.
    var sunshineApp: String?
    /// Sessions of other games ("launch_options"): Sunshine would resume them.
    var running: [SunlightSession]?

    enum CodingKeys: String, CodingKey {
        case pending, running
        case sunshineApp = "sunshine_app"
    }
}

struct SunlightSessionsResponse: Decodable {
    var sessions: [SunlightSession]?
    var pending: SunlightPendingLaunch?
}

// MARK: - System

struct SunlightLibrary: Codable, Equatable {
    var provider: String?
    var path: String
    var label: String?
    var totalBytes: Int64?
    var freeBytes: Int64?
    /// Space taken by its installed games ("libraries").
    var usedBytes: Int64?
    var diskID: String?
    var games: Int?

    enum CodingKeys: String, CodingKey {
        case provider, path, label, games
        case totalBytes = "total_bytes"
        case freeBytes = "free_bytes"
        case usedBytes = "used_bytes"
        case diskID = "disk_id"
    }
}

struct SunlightDisk: Codable, Equatable {
    var id: String
    var totalBytes: Int64?
    var freeBytes: Int64?
    var usedBytes: Int64?
    var libraries: [String]?

    enum CodingKeys: String, CodingKey {
        case id, libraries
        case totalBytes = "total_bytes"
        case freeBytes = "free_bytes"
        case usedBytes = "used_bytes"
    }
}

/// GET /v1/libraries ("libraries").
struct SunlightLibraries: Decodable, Equatable {
    var libraries: [SunlightLibrary]?
    var disks: [SunlightDisk]?
    var totalBytes: Int64?
    var freeBytes: Int64?

    enum CodingKeys: String, CodingKey {
        case libraries, disks
        case totalBytes = "total_bytes"
        case freeBytes = "free_bytes"
    }
}

/// Answer of POST|DELETE .../favorite and .../hidden, and `marks.updated`.
struct SunlightMarks: Codable, Equatable {
    var provider: String
    var id: String
    var name: String?
    var favorite: Bool?
    var hidden: Bool?

    var key: SunlightGameKey { SunlightGameKey(provider: provider, id: id) }
}

/// GET /v1/system (only the parts Moonshine shows).
struct SunlightSystem: Decodable, Equatable {
    var name: String?
    var version: String?
    var platform: String?
    var libraries: [SunlightLibrary]?
}

// MARK: - Errors

/// `{"error": {"code": "not_found", "message": "..."}}`
struct SunlightErrorBody: Decodable {
    struct Detail: Decodable {
        var code: String?
        var message: String?
    }
    var error: Detail
}

// MARK: - Dates

enum SunlightJSON {
    /// Go writes RFC 3339 with up to nine fractional digits, which
    /// ISO8601DateFormatter does not read: the fraction is parsed apart.
    static func date(from text: String) -> Date? {
        var main = text
        var fraction = 0.0
        if let dot = text.firstIndex(of: ".") {
            let afterDot = text[text.index(after: dot)...]
            let digits = afterDot.prefix { $0.isNumber }
            fraction = Double("0." + digits) ?? 0
            main = String(text[..<dot]) + String(afterDot.dropFirst(digits.count))
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: main) else { return nil }
        // Go's zero time ("0001-01-01T00:00:00Z") means "unset".
        if date.timeIntervalSince1970 < -62_000_000_000 { return nil }
        return date.addingTimeInterval(fraction)
    }

    /// nil for a missing, unreadable or zero date.
    static func valid(_ date: Date?) -> Date? {
        guard let date, date > Date(timeIntervalSince1970: 86_400) else { return nil }
        return date
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        // A date that cannot be read must not lose the whole answer: it
        // decodes as `distantPast`, which `SunlightJSON.valid` drops.
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = (try? container.decode(String.self)) ?? ""
            return date(from: text) ?? .distantPast
        }
        return decoder
    }
}
