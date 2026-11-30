//
//  SunlightAttention.swift
//  Moonshine
//
//  Downloads that need the user, in any state (an install, a cancel or an
//  uninstall): Sunlight's `install.attention` (the store client shows no
//  reaction, probably a dialog waiting for a click on the PC) and the
//  download's `hint` (why it waits, e.g. Steam removes the game once the
//  stream ends). Put-off prompts join them, so every screen can show them
//  in one banner. Kept apart from the app so it can be tested.
//

import Foundation

/// Which downloads got `install.attention`, until they move on.
struct SunlightAttention: Equatable {
    /// The download's state when the event came: a later state (or the
    /// download gone) means the client reacted.
    private(set) var flagged: [SunlightGameKey: SunlightGameState?] = [:]

    /// install.attention, for any state (requested, queued, downloading,
    /// paused, uninstalling). A runtime's wait shows under its game.
    mutating func attention(_ download: SunlightDownload) {
        guard !download.isDependency else { return }
        flagged[download.key] = .some(download.state)
    }

    /// A newer copy of the download (progress, the downloads list): clears
    /// the flag once its state changed.
    mutating func update(_ download: SunlightDownload) {
        guard let entry = flagged[download.key] else { return }
        if let state = download.state, state != entry { flagged[download.key] = nil }
    }

    /// download.state.
    mutating func stateChanged(_ key: SunlightGameKey, to state: SunlightGameState) {
        guard let entry = flagged[key], entry != state else { return }
        flagged[key] = nil
    }

    /// Finished, cancelled, expired or uninstalled: the download is gone.
    mutating func gone(_ key: SunlightGameKey) { flagged[key] = nil }

    /// A full downloads list (snapshot, reload): flags of downloads that
    /// are gone or in another state are dropped.
    mutating func sync(_ downloads: [SunlightGameKey: SunlightDownload]) {
        for (key, entry) in flagged {
            guard let download = downloads[key], download.state?.isActive ?? true else { flagged[key] = nil; continue }
            if let state = download.state, state != entry { flagged[key] = nil }
        }
    }

    mutating func clear() { flagged = [:] }

    func needsAttention(_ key: SunlightGameKey) -> Bool { flagged[key] != nil }
}

/// One line of the banner.
struct SunlightNotice: Equatable, Identifiable {
    enum Kind: Equatable {
        /// The PC waits for a click (install.attention).
        case attention
        /// A question of the provider (GET /v1/prompts, prompt.created).
        case prompt(id: String)
        /// The server says why the download waits (its `hint`).
        case waiting
        /// Sunshine is broken or stopped on the PC (Sunlight's
        /// `sunshine.status`), or answered a background refresh badly.
        case sunshine(hostID: String, canRestart: Bool)
    }

    /// The game it is about; nil for a question about no game.
    let key: SunlightGameKey?
    let kind: Kind
    let title: String
    let message: String

    var id: String {
        switch kind {
        case .prompt(let id): return "prompt:\(id)"
        case .sunshine(let hostID, _): return "sunshine:\(hostID)"
        default: return "game:\(key.map(\.description) ?? "")"
        }
    }
    /// About a download or a question (amber badge on Téléchargements).
    var isAttention: Bool {
        switch kind {
        case .attention, .prompt: return true
        case .waiting, .sunshine: return false
        }
    }
    /// Shown in amber.
    var isWarning: Bool { if case .waiting = kind { return false } else { return true } }
    var promptID: String? { if case .prompt(let id) = kind { return id } else { return nil } }
}

extension SunlightDownloads {
    /// "Désinstallation" or, for a game that was never installed (a partial
    /// download being removed), "Annulation".
    static func removalWord(installed: Bool?) -> String {
        installed == true ? "Désinstallation" : "Annulation"
    }

    /// The banner's notices: the PC waiting for a click first, then open
    /// questions, then waits the server explains. One per game (a download
    /// waiting on a question shows the question); runtimes never.
    /// `prompts`: the open prompts (empty without the feature).
    static func notices(_ downloads: [SunlightDownload], attention: SunlightAttention,
                        prompts: [SunlightPrompt] = [],
                        installed: (SunlightGameKey) -> Bool? = { _ in nil }) -> [SunlightNotice] {
        var list: [SunlightNotice] = []
        var used: Set<String> = []
        func promptNotice(_ p: SunlightPrompt, game: String?) -> SunlightNotice {
            used.insert(p.id)
            return SunlightNotice(key: p.gameKey, kind: .prompt(id: p.id), title: game ?? p.gameName ?? "Sunlight", message: p.title)
        }
        for download in visible(downloads) where download.state?.isActive ?? true {
            let name = download.name ?? download.id
            let prompt = download.promptID.flatMap { id in prompts.first { $0.id == id } }
                ?? prompts.first { $0.gameKey == download.key }
            if attention.needsAttention(download.key) {
                list.append(SunlightNotice(key: download.key, kind: .attention, title: "\(name) : action requise sur le PC",
                                           message: hint(download) ?? attentionText(download, installed: installed(download.key))))
            } else if let prompt {
                list.append(promptNotice(prompt, game: name))
            } else if let hint = hint(download) {
                list.append(SunlightNotice(key: download.key, kind: .waiting, title: waitingTitle(download, installed: installed(download.key)),
                                           message: hint))
            }
        }
        // Questions about no download (or a game whose banner says more).
        for p in prompts where !used.contains(p.id) && p.isOpen
            && !list.contains(where: { $0.key != nil && $0.key == p.gameKey && $0.kind == .attention }) {
            list.append(promptNotice(p, game: nil))
        }
        func rank(_ n: SunlightNotice) -> Int {
            switch n.kind { case .sunshine: return -1; case .attention: return 0; case .prompt: return 1; case .waiting: return 2 }
        }
        return list.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// The download after POST .../cancel succeeded: the server's answer,
    /// gone when the request was dropped (`not_installed`), kept while the
    /// store client removes a partial download (`uninstalling`, often with
    /// a hint: Steam waits for the stream to end). Without an answer (older
    /// server): a request the client never picked up is dropped, a started
    /// download is being removed. Never simply gone: that hid Steam's wait.
    static func afterCancel(_ current: SunlightDownload?, answer: SunlightDownload?) -> SunlightDownload? {
        if var answer, let state = answer.state {
            guard state.isActive else { return nil }
            if answer.name == nil { answer.name = current?.name }
            if answer.requestedAt == nil { answer.requestedAt = current?.requestedAt }
            return answer
        }
        guard var download = current, download.state != .installRequested else { return nil }
        if download.state != .uninstalling {
            download.state = .uninstalling
            download.progress = nil
            download.hint = nil
            download.promptID = nil
        }
        return download
    }

    /// Without the server's words: what the PC probably waits for.
    static func attentionText(_ download: SunlightDownload, installed: Bool?) -> String {
        let name = download.name ?? "ce jeu"
        switch download.state {
        case .uninstalling?:
            return installed == true ? "Confirme la désinstallation de \(name) sur le PC."
                                     : "Confirme l'annulation de \(name) sur le PC."
        case .installRequested?: return "Confirme l'installation de \(name) sur le PC."
        default: return "Steam attend peut-être une confirmation sur le PC pour \(name)."
        }
    }

    /// "Désinstallation de Hades", "Installation de Celeste"...
    static func waitingTitle(_ download: SunlightDownload, installed: Bool?) -> String {
        let name = download.name ?? download.id
        if download.state == .uninstalling { return "\(removalWord(installed: installed)) de \(name)" }
        return "Installation de \(name)"
    }
}
