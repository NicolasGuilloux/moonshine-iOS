//
//  MoonshineErrors.swift
//  Moonshine
//
//  Why a request to Sunshine (GameStream: serverinfo, applist, launch,
//  resume, quit, pair) or to Sunlight failed, in words a player can act
//  on: one popup per action the user started, with what failed, on which
//  PC, what to do, and the technical details for debugging.
//
//  Seen on Mewenn: Sunshine caught a C++ exception and answered launch
//  with an empty body ("Property tree is empty"). Moonlight-qt says
//  "Malformed XML"; Moonshine said nothing. Pure logic, kept apart from
//  the app so it can be tested.
//

import Foundation

/// What a Sunshine request got back, as Moonlight's HttpResponse holds it.
struct SunshineReply: Equatable {
    /// The `status_code` of the XML root; the NSURLError code (negative)
    /// when the request itself failed; 0 when no status could be read.
    var statusCode: Int
    var statusMessage: String?
    /// The HTTP status of the answer, 0 without one.
    var httpStatus: Int = 0
    /// The raw body.
    var body: Data?

    init(statusCode: Int, statusMessage: String? = nil, httpStatus: Int = 0, body: Data? = nil) {
        self.statusCode = statusCode
        self.statusMessage = statusMessage
        self.httpStatus = httpStatus
        self.body = body
    }
}

/// What went wrong, whatever the server.
enum MoonshineIssue: Equatable {
    enum InvalidBody: Equatable {
        /// No byte at all (Sunshine's "Property tree is empty").
        case empty
        /// A web page instead of XML (a proxy, another service).
        case html
        /// Not XML, or cut short: the parser's words.
        case malformed(String)
        /// XML without a status.
        case noStatus
    }

    /// Sunshine answered something that is not a GameStream reply.
    case invalidResponse(InvalidBody)
    /// Sunshine answered with an error status and its message.
    case sunshineStatus(code: Int, message: String?)
    /// Sunshine said OK but started nothing (no game session).
    case notStarted
    /// The PC does not answer: off, another network, Sunshine stopped.
    case unreachable(String?)
    case timeout
    /// The PC's certificate is not the saved one (TLS).
    case certificate
    /// Sunshine no longer knows this device (status 401).
    case notPaired
    /// Sunlight answered with an error (its code and localized message).
    case sunlight(status: Int?, code: String?, message: String?)
    /// Sunlight's reply could not be read.
    case sunlightInvalid
    case sunlightUnreachable(String?)
    case sunlightUnauthorized
    /// The stream's connection failed at a stage (RTSP, control, video...).
    case streamFailed(stage: String, code: Int)
    /// The game ended on the PC while its launch screen was up
    /// (game.stopped, or its session gone): `code` is Sunlight's
    /// `error_code`, when there is one.
    case gameEnded(LaunchStop.Kind, code: String?)
    case other(String?)
}

/// A stream that did not start: Moonlight's StreamManager (serverinfo,
/// launch, resume) or the connection after it.
struct StreamFailure: Equatable {
    enum Step: Equatable {
        case serverInfo, launch, resume
        case connection(stage: String, code: Int)
    }
    /// Why StreamManager gave up on a reply it got.
    enum Reason: String, Equatable {
        /// status_code is not 200, or no status could be read.
        case status
        /// status 200 but no game session (launch) or resume flag.
        case noSession = "no_session"
        /// serverinfo without its pairing, version or state tags.
        case missingTags = "missing_tags"
        case notPaired = "not_paired"
        /// Anything else StreamManager says (GPU limits...).
        case other
    }

    var step: Step
    var reason: Reason = .status
    var reply: SunshineReply?
    /// Moonlight's own words, often empty for the failures that matter.
    var message: String?

    var request: String {
        switch step {
        case .serverInfo: return "serverinfo"
        case .launch: return "launch"
        case .resume: return "resume"
        case .connection(let stage, _): return "connexion (\(stage))"
        }
    }
}

/// A popup: title, what to do, which action on which PC, and details.
struct MoonshineAlert: Identifiable, Equatable {
    let id = UUID()
    var issue: MoonshineIssue
    var title: String
    var message: String
    /// "Lancement de Hades", "Liste des jeux", "Quitter le jeu"...
    var action: String?
    var host: String?
    /// The technical error, under "Détails".
    var details: String
    var canRetry: Bool

    /// "Lancement de Hades · Tour Gaming".
    var context: String? {
        let parts = [action, host].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func == (a: MoonshineAlert, b: MoonshineAlert) -> Bool { a.id == b.id }
}

enum MoonshineErrors {
    /// The `NSURLErrorDomain` codes (negative), without Foundation's
    /// URLError so the values read the same in ObjC replies.
    enum URLCode {
        static let cancelled = -999
        static let timedOut = -1001
        static let cannotFindHost = -1003
        static let cannotConnect = -1004
        static let connectionLost = -1005
        static let notConnected = -1009
        static let secureConnectionFailed = -1200
        static let certificateRange = -1206 ... -1201
    }
    /// Moonlight's "Host is unreachable" (no HTTPS port).
    static let hostDown = 64

    // MARK: Classification

    /// nil when the reply is a good one (status 200).
    static func classify(_ reply: SunshineReply) -> MoonshineIssue? {
        let code = reply.statusCode
        if code < 0 || code == hostDown { return network(code: code, message: reply.statusMessage) }
        if code == 200 { return nil }
        if code == 0 {
            if let problem = bodyProblem(reply.body) { return .invalidResponse(problem) }
            return .invalidResponse(.noStatus)
        }
        if code == 401 { return .notPaired }
        return .sunshineStatus(code: code, message: cleaned(reply.statusMessage))
    }

    /// A failed request (NSURLError codes).
    static func network(code: Int, message: String?) -> MoonshineIssue {
        switch code {
        case URLCode.timedOut: return .timeout
        case URLCode.secureConnectionFailed, URLCode.certificateRange: return .certificate
        default: return .unreachable(cleaned(message))
        }
    }

    /// What is wrong with a body that gave no status, nil when it reads
    /// as XML with a root.
    static func bodyProblem(_ body: Data?) -> MoonshineIssue.InvalidBody? {
        guard let body, !body.isEmpty,
              !String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .empty
        }
        let head = String(decoding: body.prefix(512), as: UTF8.self).lowercased()
        if head.contains("<html") || head.contains("<!doctype html") { return .html }
        let parser = XMLParser(data: body)
        if !parser.parse() {
            let error = parser.parserError.map { describe($0 as NSError, line: parser.lineNumber) } ?? "XML invalide"
            return .malformed(error)
        }
        return nil
    }

    private static func describe(_ error: NSError, line: Int) -> String {
        let text = error.localizedDescription
        return line > 0 ? "\(text) (ligne \(line))" : text
    }

    /// A Sunlight (or any URLSession) error.
    static func classify(sunlight error: Error) -> MoonshineIssue {
        if let error = error as? SunlightError {
            switch error {
            case .unauthorized: return .sunlightUnauthorized
            case .http(let status, let code, let message): return .sunlight(status: status, code: code, message: cleaned(message))
            case .pinMismatch: return .certificate
            case .transport(let message): return .sunlightUnreachable(cleaned(message))
            case .timedOut: return .sunlightUnreachable("Délai dépassé")
            case .decoding: return .sunlightInvalid
            }
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            if ns.code == URLCode.secureConnectionFailed || URLCode.certificateRange.contains(ns.code) { return .certificate }
            return .sunlightUnreachable(cleaned(ns.localizedDescription))
        }
        return .other(cleaned((error as? LocalizedError)?.errorDescription ?? ns.localizedDescription))
    }

    private static func cleaned(_ text: String?) -> String? {
        let t = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? nil : t
    }

    // MARK: Words

    /// The popup for `issue`. `sunlightText`: the app's words for a
    /// Sunlight error code (SunlightError.errorDescription), if any.
    static func alert(_ issue: MoonshineIssue, action: String?, host: String?, details: String,
                      sunlightText: String? = nil) -> MoonshineAlert {
        let pc = host ?? "le PC"
        let title: String
        let message: String
        var retry = true
        switch issue {
        case .invalidResponse(let body):
            title = "Sunshine a renvoyé une réponse invalide"
            switch body {
            case .html:
                message = "Une page web est arrivée à la place de la réponse de Sunshine : un autre service répond peut-être sur ce port. Vérifie Sunshine sur \(pc), redémarre-le puis réessaie."
            default:
                message = "C'est un bug de Sunshine sur \(pc) : redémarre Sunshine (ou le PC) puis réessaie."
            }
        case .sunshineStatus(let code, let text):
            title = "Sunshine a refusé la demande"
            message = (text.map { "« \($0) »" } ?? "Erreur \(code)") + "\n\nSi le problème continue, redémarre Sunshine sur \(pc)."
        case .notStarted:
            title = "Sunshine n'a pas démarré le jeu"
            message = "Sunshine a répondu sans ouvrir de session. Vérifie l'application dans Sunshine (commande, dossier), ou redémarre Sunshine sur \(pc)."
        case .unreachable:
            title = "\(host ?? "Le PC") est injoignable"
            message = "Vérifie que le PC est allumé, sur le même réseau que cet appareil, et que Sunshine tourne."
        case .timeout:
            title = "Sunshine ne répond pas"
            message = "\(host ?? "Le PC") n'a pas répondu à temps. Vérifie que Sunshine tourne sur le PC, puis réessaie."
        case .certificate:
            title = "Problème d'appairage"
            message = "Le certificat de \(pc) ne correspond plus à celui enregistré (Sunshine réinstallé ?). Supprime ce PC puis appaire-le de nouveau."
            retry = false
        case .notPaired:
            title = "Appareil non appairé"
            message = "Sunshine sur \(pc) ne reconnaît plus cet appareil. Appaire-le de nouveau depuis la liste des PC."
            retry = false
        case .sunlight(let status, let code, let text):
            title = "Sunlight a refusé la demande"
            message = sunlightText ?? text ?? code.map { "Erreur « \($0) »" } ?? "Erreur \(status ?? 0)"
            // A server trouble may pass; a refusal (4xx) stays the same.
            retry = (status ?? 500) >= 500 || code == "too_many_requests"
        case .sunlightInvalid:
            title = "Sunlight a renvoyé une réponse invalide"
            message = "La réponse de Sunlight sur \(pc) est illisible. Mets Sunlight à jour ou redémarre-le, puis réessaie."
        case .sunlightUnreachable:
            title = "Sunlight est injoignable"
            message = "Sunlight ne répond pas sur \(pc). Vérifie que le PC est allumé et que Sunlight tourne."
        case .sunlightUnauthorized:
            title = "Sunlight a refusé l'appareil"
            message = "Le jeton de cet appareil a été révoqué sur \(pc). Appaire de nouveau Sunlight dans les réglages."
            retry = false
        case .streamFailed(let stage, let code):
            title = "La connexion au stream a échoué"
            message = "L'étape « \(stage) » a échoué (erreur \(code)). Vérifie le réseau et le pare-feu de \(pc), puis réessaie."
        case .gameEnded:
            // Built by alert(_ stop:game:host:), which knows the game.
            title = "Le jeu n'a pas démarré"
            message = sunlightText ?? "Réessaie dans un instant."
        case .other(let text):
            title = "Une erreur est survenue"
            message = text ?? "Réessaie dans un instant."
        }
        return MoonshineAlert(issue: issue, title: title, message: message, action: action, host: host,
                              details: details, canRetry: retry)
    }

    // MARK: Streams

    static func issue(_ failure: StreamFailure) -> MoonshineIssue {
        if case .connection(let stage, let code) = failure.step { return .streamFailed(stage: stage, code: code) }
        switch failure.reason {
        case .notPaired: return .notPaired
        case .missingTags: return .invalidResponse(.noStatus)
        case .other: return .other(cleaned(failure.message))
        case .noSession, .status:
            if let reply = failure.reply, let issue = classify(reply) { return issue }
            // A good status without a session: Sunshine started nothing.
            if failure.reason == .noSession || failure.reply?.statusCode == 200 { return .notStarted }
            return .other(cleaned(failure.message))
        }
    }

    /// The popup when the stream of `game` does not start.
    static func alert(_ failure: StreamFailure, game: String, host: String?) -> MoonshineAlert {
        let action = failure.step == .resume ? "Reprise de \(game)" : "Lancement de \(game)"
        var details = failure.reply.map { Self.details(request: failure.request, reply: $0) } ?? "Requête : \(failure.request)"
        if let message = cleaned(failure.message) { details += "\nMoonlight : \(message)" }
        return alert(issue(failure), action: action, host: host, details: details)
    }

    // MARK: Games that end during their launch

    /// Sunlight's `error_code` values for a failed launch.
    enum LaunchCode {
        static let steamNotResponding = "steam_not_responding"
        static let steamLoggedOff = "steam_logged_off"
        static let startTimeout = "start_timeout"
    }

    /// The error code of `stop`; for an older Sunlight without codes, the
    /// start timeout recognized from its English error.
    static func launchCode(_ stop: LaunchStop) -> String? {
        if let code = stop.errorCode { return code }
        if stop.kind == .failed, let error = stop.error?.lowercased(),
           error.contains("did not start in time") || error.contains("start timeout") {
            return LaunchCode.startTimeout
        }
        return nil
    }

    /// The popup when `game` ends on the PC before it is shown: the launch
    /// screen leaves and says why, with Sunlight's own (localized) words
    /// when it gave a known `error_code`.
    static func alert(_ stop: LaunchStop, game: String, host: String?) -> MoonshineAlert {
        let pc = host ?? "le PC"
        let code = launchCode(stop)
        let title: String
        let message: String
        switch stop.kind {
        case .failed:
            title = "Le jeu n'a pas démarré"
            if stop.errorCode != nil, let error = stop.error {
                message = error
            } else {
                switch code {
                case LaunchCode.steamNotResponding:
                    message = "Steam n'a pas lancé le jeu : le client Steam ne répond plus aux commandes. Redémarre Steam sur \(pc), puis réessaie."
                case LaunchCode.steamLoggedOff:
                    message = "Steam n'a pas lancé le jeu : le client Steam est déconnecté de son compte. Redémarre Steam sur \(pc) (ou reconnecte-toi), puis réessaie."
                case LaunchCode.startTimeout:
                    message = "\(game) n'a pas démarré à temps sur \(pc)."
                default:
                    message = "Sunlight n'a pas pu lancer \(game) sur \(pc). Réessaie ; si ça recommence, redémarre Steam ou le PC."
                }
            }
        case .exited:
            title = "Le jeu s'est fermé"
            let exit = stop.exitCode.flatMap { $0 != 0 ? " (code de sortie \($0))" : nil } ?? ""
            message = "\(game) s'est fermé sur \(pc) avant d'apparaître à l'écran\(exit). Réessaie ; s'il se ferme encore, lance-le une fois sur le PC pour voir ce qu'il affiche."
        case .stopped:
            title = "Le lancement a été interrompu"
            message = stop.endReason == "superseded"
                ? "Un autre jeu a été lancé sur \(pc) pendant le lancement de \(game)."
                : "Sunlight a arrêté \(game) sur \(pc) avant qu'il apparaisse à l'écran."
        case .vanished:
            title = "Le jeu ne tourne plus"
            message = "\(game) s'est arrêté sur \(pc) pendant son lancement, sans que Sunlight dise pourquoi. Réessaie."
        }
        var lines = [stop.kind == .vanished ? "Source : GET /v1/sessions (session disparue)" : "Événement : game.stopped"]
        if let id = stop.sessionID { lines.append("Session : \(id)") }
        if let reason = stop.endReason { lines.append("end_reason : \(reason)") }
        if let code = stop.errorCode { lines.append("error_code : \(code)") }
        if let exit = stop.exitCode, exit != 0 { lines.append("exit_code : \(exit)") }
        if let error = stop.error { lines.append("Erreur : \(error)") }
        return MoonshineAlert(issue: .gameEnded(stop.kind, code: code), title: title, message: message,
                              action: "Lancement de \(game)", host: host, details: lines.joined(separator: "\n"), canRetry: true)
    }

    /// The technical lines under "Détails".
    static func details(request: String, reply: SunshineReply) -> String {
        var lines = ["Requête : \(request)"]
        if reply.statusCode < 0 || reply.statusCode == hostDown {
            lines.append("Erreur réseau : \(reply.statusCode)" + (reply.statusMessage.map { " (\($0))" } ?? ""))
        } else {
            lines.append("status_code : \(reply.statusCode)")
            if let message = reply.statusMessage { lines.append("status_message : \(message)") }
        }
        if reply.httpStatus != 0 { lines.append("HTTP : \(reply.httpStatus)") }
        if reply.statusCode == 0, let problem = bodyProblem(reply.body) {
            switch problem {
            case .empty: lines.append("Corps : vide")
            case .html: lines.append("Corps : page HTML")
            case .malformed(let error): lines.append("XML : \(error)")
            case .noStatus: break
            }
        }
        if let body = reply.body, !body.isEmpty { lines.append("Corps (\(body.count) octets) : \(preview(body))") }
        return lines.joined(separator: "\n")
    }

    static func details(request: String, sunlight error: Error) -> String {
        var lines = ["Requête : \(request)"]
        if let error = error as? SunlightError {
            switch error {
            case .unauthorized: lines.append("HTTP : 401")
            case .http(let status, let code, let message):
                lines.append("HTTP : \(status)")
                if let code { lines.append("code : \(code)") }
                if let message { lines.append("message : \(message)") }
            case .pinMismatch: lines.append("Empreinte du certificat différente")
            case .transport(let message): lines.append("Réseau : \(message)")
            case .timedOut: lines.append("Réseau : délai dépassé")
            case .decoding(let message): lines.append("Décodage : \(message)")
            }
        } else {
            let ns = error as NSError
            lines.append("\(ns.domain) \(ns.code) : \(ns.localizedDescription)")
        }
        return lines.joined(separator: "\n")
    }

    /// The first bytes, printable, on one line.
    static func preview(_ body: Data, limit: Int = 160) -> String {
        let text = String(decoding: body.prefix(limit), as: UTF8.self)
        let flat = text.map { $0.isNewline ? " " : ($0.asciiValue.map { $0 < 32 } ?? false) ? "·" : $0 }
        return String(flat) + (body.count > limit ? "…" : "")
    }
}

extension StreamFailure {
    /// From StreamFrameViewController's launchFailureHandler dictionary.
    init(objc d: [String: Any]) {
        func int(_ key: String) -> Int? { (d[key] as? NSNumber)?.intValue ?? d[key] as? Int }
        switch d["step"] as? String {
        case "serverinfo": step = .serverInfo
        case "resume": step = .resume
        case "connection": step = .connection(stage: d["stage"] as? String ?? "?", code: int("errorCode") ?? 0)
        default: step = .launch
        }
        reason = Reason(rawValue: d["reason"] as? String ?? "") ?? .status
        if let code = int("statusCode") {
            reply = SunshineReply(statusCode: code, statusMessage: d["statusMessage"] as? String,
                                  httpStatus: int("httpStatus") ?? 0, body: d["body"] as? Data)
        } else {
            reply = nil
        }
        message = d["message"] as? String
    }
}
