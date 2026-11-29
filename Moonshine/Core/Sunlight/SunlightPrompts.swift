//
//  SunlightPrompts.swift
//  Moonshine
//
//  Questions a provider asks during an operation ("prompts"): where to
//  install a Steam game, a confirmation... Sunlight lists the open ones
//  (GET /v1/prompts), announces them (`prompt.created`, `prompt.closed`)
//  and takes the answer of the first device (POST .../answer, .../cancel).
//  The queue below decides what the app shows; it is kept apart from the
//  app so it can be tested.
//

import Foundation

struct SunlightPromptOption: Codable, Equatable, Identifiable {
    var id: String
    var label: String
    var detail: String?
    var recommended: Bool?
    var disabled: Bool?
    var disabledReason: String?

    enum CodingKeys: String, CodingKey {
        case id, label, detail, recommended, disabled
        case disabledReason = "disabled_reason"
    }

    var isEnabled: Bool { disabled != true }
    var isRecommended: Bool { recommended == true }
}

struct SunlightPrompt: Codable, Equatable, Identifiable {
    var id: String
    var provider: String
    var gameID: String?
    var gameName: String?
    /// "choice" or "confirm" (options "ok" and "cancel").
    var kind: String
    var title: String
    var message: String?
    var options: [SunlightPromptOption]
    var createdAt: Date?
    var expiresAt: Date?
    /// open, answered, cancelled, expired.
    var state: String?
    var answer: String?

    enum CodingKeys: String, CodingKey {
        case id, provider, kind, title, message, options, state, answer
        case gameID = "game_id"
        case gameName = "game_name"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
    }

    init(id: String, provider: String, gameID: String? = nil, gameName: String? = nil, kind: String = "choice",
         title: String, message: String? = nil, options: [SunlightPromptOption], createdAt: Date? = nil,
         expiresAt: Date? = nil, state: String? = "open", answer: String? = nil) {
        self.id = id
        self.provider = provider
        self.gameID = gameID
        self.gameName = gameName
        self.kind = kind
        self.title = title
        self.message = message
        self.options = options
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.state = state
        self.answer = answer
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        provider = (try? c.decode(String.self, forKey: .provider)) ?? ""
        gameID = try? c.decode(String.self, forKey: .gameID)
        gameName = try? c.decode(String.self, forKey: .gameName)
        kind = (try? c.decode(String.self, forKey: .kind)) ?? "choice"
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        message = try? c.decode(String.self, forKey: .message)
        options = (try? c.decode([SunlightPromptOption].self, forKey: .options)) ?? []
        createdAt = SunlightJSON.valid(try? c.decode(Date.self, forKey: .createdAt))
        expiresAt = SunlightJSON.valid(try? c.decode(Date.self, forKey: .expiresAt))
        state = try? c.decode(String.self, forKey: .state)
        answer = try? c.decode(String.self, forKey: .answer)
    }

    var isOpen: Bool { state == nil || state == "open" }
    var isConfirm: Bool { kind == "confirm" }

    /// The game it is about, when it names one.
    var gameKey: SunlightGameKey? {
        guard let gameID, !gameID.isEmpty, !provider.isEmpty else { return nil }
        return SunlightGameKey(provider: provider, id: gameID)
    }

    func option(_ id: String) -> SunlightPromptOption? { options.first { $0.id == id } }

    /// A "choice" gets a Cancel of its own (POST .../cancel); a "confirm"
    /// already has its "cancel" option.
    var hasCancelRow: Bool { !isConfirm }

    /// Rows of the sheet: the options, then Cancel for a choice.
    var rowCount: Int { options.count + (hasCancelRow ? 1 : 0) }

    func isSelectable(row: Int) -> Bool {
        if row >= 0, row < options.count { return options[row].isEnabled }
        return hasCancelRow && row == options.count
    }

    /// The recommended option when it can be chosen, else the first one
    /// that can, else Cancel.
    var initialRow: Int {
        if let i = options.firstIndex(where: { $0.isRecommended && $0.isEnabled }) { return i }
        if let i = options.firstIndex(where: \.isEnabled) { return i }
        return hasCancelRow ? options.count : 0
    }

    /// Up or down on the controller: the next row that can be chosen;
    /// disabled options are skipped. Stays put at either end.
    func row(after row: Int, step: Int) -> Int {
        var next = row + step
        while next >= 0, next < rowCount {
            if isSelectable(row: next) { return next }
            next += step
        }
        return row
    }
}

/// `prompt.closed`: answered (here or elsewhere), cancelled or expired.
struct SunlightPromptClosed: Codable, Equatable {
    var id: String
    var state: String
    var answer: String?
}

/// `prompt.created` carries `{"prompt": {...}}`.
struct SunlightPromptCreated: Codable, Equatable {
    var prompt: SunlightPrompt
}

struct SunlightPromptsResponse: Decodable {
    var prompts: [SunlightPrompt]
}

enum SunlightPrompts {
    static let feature = "prompts"

    static func enabled(features: [String]?) -> Bool { features?.contains(feature) ?? false }
}

/// What to tell the user after a prompt left the queue.
enum SunlightPromptNote: Equatable {
    /// Another device (or an assistant, or the web UI) answered first.
    case answeredElsewhere
    case cancelledElsewhere
    case expired
    /// The option is no longer offered (400 invalid_option): the prompt stays.
    case invalidOption
    /// Any other error: the prompt stays, the message is shown.
    case failed(String)
}

/// The open prompts of the connected Sunlight and what the app shows.
struct SunlightPromptQueue: Equatable {
    enum Action: Equatable {
        case answer(String)
        case cancel
    }

    /// Open prompts, oldest first.
    private(set) var open: [SunlightPrompt] = []
    /// "Later": not shown until reopened (game page, download card) or
    /// the next connection.
    private(set) var deferred: Set<String> = []
    /// Asked to show this one first.
    private(set) var preferred: String?
    /// Answers and cancels sent from here, not yet confirmed.
    private(set) var pending: [String: Action] = [:]

    /// The prompt the sheet shows, if any.
    var presented: SunlightPrompt? {
        if let preferred, !deferred.contains(preferred), let p = open.first(where: { $0.id == preferred }) { return p }
        return open.first { !deferred.contains($0.id) }
    }

    func prompt(_ id: String) -> SunlightPrompt? { open.first { $0.id == id } }

    /// The open prompt about a game, shown on its page and download card.
    func prompt(for key: SunlightGameKey) -> SunlightPrompt? { open.first { $0.gameKey == key } }

    func isPending(_ id: String) -> Bool { pending[id] != nil }

    /// GET /v1/prompts, on every connection: shows them all again.
    mutating func load(_ prompts: [SunlightPrompt]) {
        open = Self.sorted(prompts.filter(\.isOpen))
        deferred = []
        let ids = Set(open.map(\.id))
        pending = pending.filter { ids.contains($0.key) }
        preferred = nil
    }

    /// Disconnected, another PC, or a server without the feature.
    mutating func clear() { self = SunlightPromptQueue() }

    /// Applies an event. Without the feature nothing changes. Returns a note
    /// when a prompt the user could see closed without their answer.
    @discardableResult
    mutating func handle(_ event: SunlightEvent, enabled: Bool) -> SunlightPromptNote? {
        guard enabled else { return nil }
        switch event {
        case .promptCreated(let prompt): created(prompt); return nil
        case .promptClosed(let closed): return self.closed(closed)
        default: return nil
        }
    }

    mutating func created(_ prompt: SunlightPrompt) {
        guard prompt.isOpen else { return }
        if let i = open.firstIndex(where: { $0.id == prompt.id }) { open[i] = prompt } else { open.append(prompt) }
        open = Self.sorted(open)
    }

    /// `prompt.closed`, or a GET that found it closed.
    @discardableResult
    mutating func closed(_ closed: SunlightPromptClosed) -> SunlightPromptNote? {
        guard let prompt = prompt(closed.id) else { pending[closed.id] = nil; return nil }
        let wasVisible = presented?.id == prompt.id
        let mine = pending[closed.id]
        remove(closed.id)
        // Our own answer or cancel: nothing to say.
        if mine != nil { return nil }
        guard wasVisible else { return nil }
        switch closed.state {
        case "answered": return .answeredElsewhere
        case "cancelled", "canceled": return .cancelledElsewhere
        case "expired": return .expired
        default: return nil
        }
    }

    mutating func later(_ id: String) {
        deferred.insert(id)
        if preferred == id { preferred = nil }
    }

    /// "Choisir l'emplacement": shows it again, before any other.
    mutating func reopen(_ id: String) {
        guard prompt(id) != nil else { return }
        deferred.remove(id)
        preferred = id
    }

    /// Starts an answer. False, with nothing to send, for an unknown or
    /// disabled option, a closed prompt or one already being answered.
    mutating func beginAnswer(_ id: String, option: String) -> Bool {
        guard pending[id] == nil, let prompt = prompt(id), let choice = prompt.option(option), choice.isEnabled else { return false }
        pending[id] = .answer(option)
        return true
    }

    mutating func beginCancel(_ id: String) -> Bool {
        guard pending[id] == nil, prompt(id) != nil else { return false }
        pending[id] = .cancel
        return true
    }

    /// The server's answer to POST .../answer or .../cancel.
    @discardableResult
    mutating func finish(_ id: String, error: Error?) -> SunlightPromptNote? {
        let action = pending[id]
        guard let error else {
            remove(id)
            return nil
        }
        pending[id] = nil
        let sunlight = error as? SunlightError
        switch (sunlight?.status, sunlight?.code) {
        case (409, _), (_, "prompt_closed"):
            // Someone else was first: the prompt is gone, quietly for a cancel.
            remove(id)
            return action == .cancel ? nil : .answeredElsewhere
        case (404, _), (_, "prompt_not_found"):
            remove(id)
            return action == .cancel ? nil : .expired
        case (400, _), (_, "invalid_option"):
            return .invalidOption
        default:
            return .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// The prompt again (GET /v1/prompts/{id}), after an invalid option.
    mutating func replace(_ prompt: SunlightPrompt) {
        if prompt.isOpen { created(prompt) } else { remove(prompt.id) }
    }

    /// Drops prompts past their expiry, in case `prompt.closed` was missed.
    mutating func expire(now: Date = Date()) {
        for p in open where (p.expiresAt.map { $0 <= now } ?? false) && pending[p.id] == nil { remove(p.id) }
    }

    private mutating func remove(_ id: String) {
        open.removeAll { $0.id == id }
        deferred.remove(id)
        pending[id] = nil
        if preferred == id { preferred = nil }
    }

    private static func sorted(_ list: [SunlightPrompt]) -> [SunlightPrompt] {
        list.enumerated().sorted { a, b in
            let da = a.element.createdAt ?? .distantPast, db = b.element.createdAt ?? .distantPast
            return da == db ? a.offset < b.offset : da < db
        }.map(\.element)
    }
}

/// The words of the prompt sheet, in French and in English.
struct SunlightPromptText {
    let french: Bool

    init(languages: [String] = Locale.preferredLanguages) {
        french = languages.first?.lowercased().hasPrefix("fr") ?? false
    }

    private func t(_ fr: String, _ en: String) -> String { french ? fr : en }

    var cancel: String { t("Annuler", "Cancel") }
    var later: String { t("Plus tard", "Later") }
    var recommended: String { t("Recommandé", "Recommended") }
    var chooseLocation: String { t("Choisir l'emplacement", "Choose location") }
    var answerOnPrompt: String { t("Répondre", "Answer") }
    var waitingForAnswer: String { t("Sunlight attend ta réponse", "Sunlight is waiting for your answer") }

    func note(_ note: SunlightPromptNote) -> String {
        switch note {
        case .answeredElsewhere: return t("Réponse déjà donnée sur un autre appareil", "Already answered on another device")
        case .cancelledElsewhere: return t("Question annulée", "Question cancelled")
        case .expired: return t("La question a expiré", "The question expired")
        case .invalidOption: return t("Ce choix n'est plus disponible", "This choice is no longer available")
        case .failed(let message): return message
        }
    }

    func isError(_ note: SunlightPromptNote) -> Bool {
        switch note {
        case .invalidOption, .failed: return true
        default: return false
        }
    }
}
