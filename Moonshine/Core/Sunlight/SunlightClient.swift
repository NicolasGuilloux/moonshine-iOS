//
//  SunlightClient.swift
//  Moonshine
//
//  HTTPS client of a Sunlight server. Its certificate is self-signed, so
//  instead of the system trust the client pins the SHA-256 fingerprint of
//  the leaf certificate (given by mDNS `fp=`, /v1/info and the pairing
//  answers). Without a fingerprint yet (an address typed by hand), the
//  first certificate seen is accepted and reported, to be checked against
//  /v1/info and pinned from then on.
//

import CryptoKit
import Foundation
import Security

struct SunlightEndpoint: Codable, Hashable {
    static let defaultPort = 47900

    var host: String
    var port: Int = SunlightEndpoint.defaultPort

    var baseURL: URL {
        let bare = Self.unscoped(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")))
        let literal = bare.contains(":") ? "[\(bare)]" : bare
        return URL(string: "https://\(literal):\(port)") ?? URL(string: "https://invalid.invalid")!
    }

    /// The address without its interface scope ("%en0").
    static func unscoped(_ address: String) -> String {
        address.split(separator: "%", maxSplits: 1).first.map(String.init) ?? address
    }

    /// "192.168.1.20", "pc.local:47900", "[fe80::1]:47900".
    init?(parsing text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: "://") { text = String(text[range.upperBound...]) }
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("[") {
            guard let close = text.firstIndex(of: "]") else { return nil }
            host = String(text[text.index(after: text.startIndex)..<close])
            let rest = text[text.index(after: close)...]
            if rest.hasPrefix(":"), let p = Int(rest.dropFirst()) { port = p }
        } else if text.filter({ $0 == ":" }).count == 1, let colon = text.firstIndex(of: ":") {
            host = String(text[..<colon])
            guard let p = Int(text[text.index(after: colon)...]) else { return nil }
            port = p
        } else {
            host = text
        }
        guard !host.isEmpty, (1...65535).contains(port) else { return nil }
    }

    init(host: String, port: Int = SunlightEndpoint.defaultPort) {
        self.host = host
        self.port = port
    }
}

enum SunlightError: Error, Equatable, LocalizedError {
    /// The token was refused (revoked from the PC): pair again.
    case unauthorized
    case http(status: Int, code: String?, message: String?)
    /// The server's certificate is not the pinned one.
    case pinMismatch
    case transport(String)
    /// No answer in time (URLError.timedOut).
    case timedOut
    case decoding(String)

    var code: String? {
        if case .http(_, let code, _) = self { return code }
        return nil
    }

    var status: Int? {
        switch self {
        case .http(let status, _, _): return status
        case .unauthorized: return 401
        default: return nil
        }
    }

    /// The error of a non-2xx answer (`{"error": {"code", "message"}}`),
    /// nil for a 2xx.
    init?(status: Int, body: Data) {
        if (200..<300).contains(status) { return nil }
        if status == 401 { self = .unauthorized; return }
        let detail = try? SunlightJSON.decoder().decode(SunlightErrorBody.self, from: body).error
        self = .http(status: status, code: detail?.code, message: detail?.message)
    }

    var errorDescription: String? {
        switch self {
        case .unauthorized: return "Sunlight a refusé l'appareil : appaire-le de nouveau."
        case .http(_, let code, let message):
            switch code {
            case "already_installed": return "Ce jeu est déjà installé."
            case "not_installed": return "Ce jeu n'est pas installé."
            case "busy": return "Une opération est déjà en cours pour ce jeu."
            case "provider_unavailable": return "Le client du magasin ne répond pas sur le PC."
            case "not_supported": return "Ce jeu ne le permet pas."
            case "not_running": return "Ce jeu ne tourne pas."
            case "not_downloading": return "Aucun téléchargement en cours pour ce jeu."
            case "sunshine_paired": return "Cet appareil est appairé par Sunshine : retire-le dans Sunshine."
            case "pair_denied": return "L'appairage a été refusé sur le PC."
            case "pair_expired": return "Le code a expiré. Recommence l'appairage."
            case "pair_not_found": return "Le PC ne connaît plus cette demande d'appairage."
            case "invalid_option": return "Ce choix n'est pas disponible."
            case "prompt_not_found": return "Cette question n'existe plus sur le PC."
            case "prompt_closed": return "Quelqu'un a déjà répondu à cette question."
            case "too_many_requests": return "Trop de demandes en attente sur le PC, réessaie dans quelques minutes."
            default: return message ?? "Erreur de Sunlight"
            }
        case .pinMismatch: return "Le certificat de Sunlight a changé. Appaire de nouveau ce PC."
        case .transport(let message): return message
        case .timedOut: return "Sunlight n'a pas répondu à temps."
        case .decoding: return "Réponse de Sunlight illisible."
        }
    }
}

/// Lowercase hex without separators, the form Sunlight publishes.
func normalizedFingerprint(_ text: String?) -> String? {
    guard let text else { return nil }
    let hex = text.lowercased().filter { $0.isHexDigit }
    return hex.isEmpty ? nil : hex
}

/// Checks the server's certificate against the pinned fingerprint.
final class SunlightPinningDelegate: NSObject, URLSessionDelegate, URLSessionDataDelegate {
    private let lock = NSLock()
    private var pinned: String?
    private var observed: String?
    private var failed = false

    /// Called on the session's queue for streaming tasks (events).
    var onData: ((URLSessionDataTask, Data) -> Void)?
    var onResponse: ((URLSessionDataTask, URLResponse) -> URLSession.ResponseDisposition)?
    var onComplete: ((URLSessionTask, Error?) -> Void)?

    /// Answers the TLS client-certificate request ("sunshine_pairing").
    let identity: SunlightClientIdentity?

    init(fingerprint: String?, identity: SunlightClientIdentity? = nil) {
        pinned = normalizedFingerprint(fingerprint)
        self.identity = identity
    }

    var pinnedFingerprint: String? {
        get { lock.lock(); defer { lock.unlock() }; return pinned }
        set { lock.lock(); pinned = normalizedFingerprint(newValue); lock.unlock() }
    }

    /// The fingerprint of the last certificate seen.
    var observedFingerprint: String? { lock.lock(); defer { lock.unlock() }; return observed }

    /// True when the last connection was refused because of the pin.
    var lastFailedPin: Bool { lock.lock(); defer { lock.unlock() }; return failed }

    static func fingerprint(of trust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else { return nil }
        let der = SecCertificateCopyData(leaf) as Data
        return SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodClientCertificate {
            // Sunlight asks for a certificate without requiring one: with
            // none, the request goes on and the token (or a 401) decides.
            if let identity {
                completionHandler(.useCredential, identity.credential)
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
            return
        }
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let seen = Self.fingerprint(of: trust)
        lock.lock()
        observed = seen
        let expected = pinned
        let accept = seen != nil && (expected == nil || expected == seen)
        failed = !accept
        lock.unlock()
        if accept {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        completionHandler(onResponse?(dataTask, response) ?? .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        onData?(dataTask, data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        onComplete?(task, error)
    }
}

final class SunlightClient {
    let endpoint: SunlightEndpoint
    var token: String?
    /// Moonlight's client certificate, sent when Sunlight asks for one.
    let identity: SunlightClientIdentity?
    private let delegate: SunlightPinningDelegate
    private let session: URLSession
    private let decoder = SunlightJSON.decoder()

    /// `protocolClasses`: URLProtocol stubs, for tests.
    init(endpoint: SunlightEndpoint, fingerprint: String?, token: String?, identity: SunlightClientIdentity? = nil,
         timeout: TimeInterval = 15, protocolClasses: [AnyClass]? = nil) {
        self.endpoint = endpoint
        self.token = token
        self.identity = identity
        delegate = SunlightPinningDelegate(fingerprint: fingerprint, identity: identity)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.waitsForConnectivity = false
        if let protocolClasses { config.protocolClasses = protocolClasses + (config.protocolClasses ?? []) }
        session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    var pinnedFingerprint: String? {
        get { delegate.pinnedFingerprint }
        set { delegate.pinnedFingerprint = newValue }
    }

    var observedFingerprint: String? { delegate.observedFingerprint }

    // MARK: Requests

    func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Encodable? = nil) -> URLRequest {
        var components = URLComponents(url: endpoint.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // Sunlight words its errors and hints in the device's language.
        request.setValue(Self.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONEncoder().encode(AnyEncodable(body))
        }
        return request
    }

    /// Runs a request and returns the body of a 2xx answer.
    func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if delegate.lastFailedPin { throw SunlightError.pinMismatch }
            if (error as? URLError)?.code == .timedOut { throw SunlightError.timedOut }
            throw SunlightError.transport((error as NSError).localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw SunlightError.transport("Réponse invalide") }
        if let error = SunlightError(status: http.statusCode, body: data) { throw error }
        return data
    }

    /// "fr-FR, fr;q=0.9, en;q=0.8": the device's languages.
    static var acceptLanguage: String {
        let langs = Locale.preferredLanguages.prefix(4)
        guard !langs.isEmpty else { return "fr" }
        return langs.enumerated().map { i, l in i == 0 ? l : "\(l);q=\(String(format: "%.1f", 1 - Double(i) * 0.1))" }
            .joined(separator: ", ")
    }

    func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], as type: T.Type = T.self) async throws -> T {
        try decode(try await send(request("GET", path, query: query)))
    }

    func post<T: Decodable>(_ path: String, body: Encodable? = nil, as type: T.Type = T.self) async throws -> T {
        try decode(try await send(request("POST", path, body: body)))
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try decoder.decode(T.self, from: data) } catch { throw SunlightError.decoding("\(error)") }
    }

    // MARK: API

    func info() async throws -> SunlightInfo { try await get("v1/info") }

    /// How this client is authenticated ("sunshine_pairing" servers).
    func me() async throws -> SunlightMe { try await get("v1/me") }

    func startPairing(name: String, pin: String) async throws -> SunlightPairStart {
        try await post("v1/pair", body: ["name": name, "pin": pin])
    }

    func pairStatus(id: String) async throws -> SunlightPairStatus {
        try await get("v1/pair/\(id)")
    }

    /// Withdraws a pending request so its PIN leaves the PC ("pair_cancel").
    func cancelPairing(id: String) async throws {
        _ = try await send(request("DELETE", "v1/pair/\(id)"))
    }

    /// Revokes this device's own token (newer servers; 404 on older ones).
    func unpair() async throws {
        _ = try await send(request("DELETE", "v1/pair"))
    }

    func providers() async throws -> [SunlightProviderInfo] {
        try await get("v1/providers", as: SunlightProvidersResponse.self).providers
    }

    func games(refresh: Bool = false) async throws -> [SunlightGame] {
        try await get("v1/games", query: refresh ? [URLQueryItem(name: "refresh", value: "true")] : [],
                      as: SunlightGamesResponse.self).games
    }

    /// Desktop and Steam Big Picture as Sunlight launches them ("shortcuts").
    func shortcuts() async throws -> [SunlightGame] {
        try await get("v1/shortcuts", as: SunlightShortcutsResponse.self).shortcuts
    }

    func game(_ key: SunlightGameKey, language: String?, details: Bool = true) async throws -> SunlightGame {
        var query: [URLQueryItem] = []
        if let language { query.append(URLQueryItem(name: "lang", value: language)) }
        if !details { query.append(URLQueryItem(name: "details", value: "false")) }
        return try await get(gamePath(key), query: query)
    }

    func downloads() async throws -> [SunlightDownload] {
        try await get("v1/downloads", as: SunlightDownloadsResponse.self).downloads
    }

    func sessions() async throws -> SunlightSessionsResponse { try await get("v1/sessions") }

    func system() async throws -> SunlightSystem { try await get("v1/system") }

    @discardableResult
    func install(_ key: SunlightGameKey) async throws -> SunlightDownload? {
        let data = try await send(request("POST", gamePath(key) + "/install"))
        return try? decoder.decode(SunlightDownload.self, from: data)
    }

    func uninstall(_ key: SunlightGameKey) async throws {
        _ = try await send(request("POST", gamePath(key) + "/uninstall"))
    }

    /// `202` with the download after the cancel: `not_installed` when the
    /// request was dropped, `uninstalling` while the store client removes a
    /// partial download (nil from an older server).
    func cancel(_ key: SunlightGameKey) async throws -> SunlightDownload? {
        let data = try await send(request("POST", gamePath(key) + "/cancel"))
        return try? decoder.decode(SunlightDownload.self, from: data)
    }

    func pause(_ key: SunlightGameKey) async throws {
        _ = try await send(request("POST", gamePath(key) + "/pause"))
    }

    func resume(_ key: SunlightGameKey) async throws {
        _ = try await send(request("POST", gamePath(key) + "/resume"))
    }

    func update(_ key: SunlightGameKey) async throws {
        _ = try await send(request("POST", gamePath(key) + "/update"))
    }

    /// Queues the game for the Sunlight app. `timeoutSeconds` (servers with
    /// "launch_options") is how long the PC waits for the stream.
    func launch(_ key: SunlightGameKey, timeoutSeconds: Int? = nil) async throws -> SunlightLaunchResponse {
        try await post(gamePath(key) + "/launch", body: timeoutSeconds.map { ["timeout_seconds": $0] })
    }

    /// Sunshine's health ("sunshine_restart").
    func sunshineStatus() async throws -> SunlightSunshineStatus { try await get("v1/sunshine") }

    /// Restarts Sunshine on the PC: 202 `{"state": "restarting"}`; 409
    /// `sunshine_busy` or `sunshine_restarting`, 501 `not_supported`.
    func restartSunshine() async throws -> SunlightSunshineStatus? {
        let data = try await send(request("POST", "v1/sunshine/restart"))
        return try? decoder.decode(SunlightSunshineStatus.self, from: data)
    }

    /// Drops a queued launch ("launch_options").
    func cancelLaunch(_ key: SunlightGameKey) async throws {
        _ = try await send(request("DELETE", gamePath(key) + "/launch"))
    }

    /// Marks or unmarks a favorite ("marks").
    func setFavorite(_ key: SunlightGameKey, _ on: Bool) async throws -> SunlightMarks {
        try decode(try await send(request(on ? "POST" : "DELETE", gamePath(key) + "/favorite")))
    }

    /// Hides or shows a game ("marks").
    func setHidden(_ key: SunlightGameKey, _ on: Bool) async throws -> SunlightMarks {
        try decode(try await send(request(on ? "POST" : "DELETE", gamePath(key) + "/hidden")))
    }

    func libraries() async throws -> SunlightLibraries { try await get("v1/libraries") }

    // MARK: Prompts ("prompts")

    /// The open prompts.
    func prompts() async throws -> [SunlightPrompt] {
        try await get("v1/prompts", as: SunlightPromptsResponse.self).prompts
    }

    func prompt(id: String) async throws -> SunlightPrompt { try await get(promptPath(id)) }

    /// 400 invalid_option, 404 prompt_not_found, 409 prompt_closed.
    @discardableResult
    func answerPrompt(id: String, option: String) async throws -> SunlightPrompt? {
        let data = try await send(request("POST", promptPath(id) + "/answer", body: ["option": option]))
        return try? decoder.decode(SunlightPrompt.self, from: data)
    }

    /// Aborts the operation that asked (an install is dropped).
    func cancelPrompt(id: String) async throws {
        _ = try await send(request("POST", promptPath(id) + "/cancel"))
    }

    private func promptPath(_ id: String) -> String {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        return "v1/prompts/" + (id.addingPercentEncoding(withAllowedCharacters: allowed) ?? id)
    }

    func stop(_ key: SunlightGameKey) async throws {
        _ = try await send(request("POST", gamePath(key) + "/stop"))
    }

    /// An image served by Sunlight (local artwork of custom games), or any
    /// URL relative to the server.
    func data(at url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return try await send(request)
    }

    /// Absolute URL of an artwork value: a full URL, or a path on the server.
    func resolve(_ value: String?) -> URL? {
        guard let value, !value.isEmpty else { return nil }
        if value.hasPrefix("http://") || value.hasPrefix("https://") { return URL(string: value) }
        return URL(string: value, relativeTo: endpoint.baseURL)?.absoluteURL
    }

    /// True when `url` points at this server (and so needs the token).
    func isServerURL(_ url: URL) -> Bool {
        url.host?.lowercased() == endpoint.baseURL.host?.lowercased() && url.port == endpoint.port
    }

    private func gamePath(_ key: SunlightGameKey) -> String {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        let provider = key.provider.addingPercentEncoding(withAllowedCharacters: allowed) ?? key.provider
        let id = key.id.addingPercentEncoding(withAllowedCharacters: allowed) ?? key.id
        return "v1/games/\(provider)/\(id)"
    }

    // MARK: Events

    /// Opens GET /v1/events. The stream reconnects by itself until stopped.
    func events(onEvent: @escaping (SunlightEvent) -> Void,
                onState: @escaping (SunlightEventStream.State) -> Void) -> SunlightEventStream {
        let stream = SunlightEventStream(client: self, onEvent: onEvent, onState: onState)
        stream.start()
        return stream
    }

    fileprivate func makeStreamingSession(delegate: SunlightPinningDelegate) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        // Sunlight pings every 15 s.
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 24 * 3600
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }
}

/// The SSE connection, with reconnection after `retry:` (or 3 s, growing).
final class SunlightEventStream {
    enum State: Equatable { case connecting, open, closed, unauthorized, pinMismatch }

    private weak var client: SunlightClient?
    private let onEvent: (SunlightEvent) -> Void
    private let onState: (State) -> Void
    private let queue = DispatchQueue(label: "moonshine.sunlight.events")
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var parser = SSEParser()
    private var stopped = false
    private var failures = 0
    private var lastEventID: String?
    private var retryMilliseconds = 3000
    /// The last connection got a 200: the server closed a live stream.
    private var wasOpen = false

    fileprivate init(client: SunlightClient, onEvent: @escaping (SunlightEvent) -> Void,
                     onState: @escaping (State) -> Void) {
        self.client = client
        self.onEvent = onEvent
        self.onState = onState
    }

    func start() {
        queue.async { self.connect() }
    }

    func stop() {
        queue.async {
            self.stopped = true
            self.task?.cancel()
            self.session?.invalidateAndCancel()
            self.session = nil
        }
    }

    private func report(_ state: State) {
        DispatchQueue.main.async { self.onState(state) }
    }

    private func connect() {
        guard !stopped, let client else { return }
        // Same pin and identity as the client's requests.
        let delegate = SunlightPinningDelegate(fingerprint: client.pinnedFingerprint, identity: client.identity)
        delegate.onResponse = { [weak self] _, response in
            guard let self else { return .cancel }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 {
                self.queue.async { self.stopped = true }
                self.report(.unauthorized)
                return .cancel
            }
            guard status == 200 else { return .cancel }
            self.queue.async { self.failures = 0; self.wasOpen = true }
            self.report(.open)
            return .allow
        }
        delegate.onData = { [weak self] _, data in
            guard let self else { return }
            self.queue.async {
                let messages = self.parser.feed(data)
                if let id = self.parser.lastEventID { self.lastEventID = id }
                if let ms = self.parser.retryMilliseconds { self.retryMilliseconds = ms }
                for message in messages {
                    let event = SunlightEvent.decode(message)
                    DispatchQueue.main.async { self.onEvent(event) }
                }
            }
        }
        delegate.onComplete = { [weak self, weak delegate] _, _ in
            guard let self else { return }
            let pinFailed = delegate?.lastFailedPin ?? false
            self.queue.async { self.retry(pinFailed: pinFailed) }
        }
        var request = client.request("GET", "v1/events")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let lastEventID { request.setValue(lastEventID, forHTTPHeaderField: "Last-Event-ID") }
        session?.invalidateAndCancel()
        let session = client.makeStreamingSession(delegate: delegate)
        self.session = session
        parser = SSEParser()
        report(.connecting)
        let task = session.dataTask(with: request)
        self.task = task
        task.resume()
    }

    private func retry(pinFailed: Bool) {
        guard !stopped else { return }
        if pinFailed {
            stopped = true
            report(.pinMismatch)
            return
        }
        failures += 1
        report(.closed)
        let base = Double(retryMilliseconds) / 1000
        // A live stream the server closed (a revoked device, a restart):
        // reconnect at once, so a 401 shows without waiting.
        let delay = wasOpen ? 0.2 : min(base * pow(2, Double(min(failures - 1, 4))), 60)
        wasOpen = false
        queue.asyncAfter(deadline: .now() + delay) { self.connect() }
    }
}

/// Type-erased Encodable for request bodies.
private struct AnyEncodable: Encodable {
    let value: Encodable
    init(_ value: Encodable) { self.value = value }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}
