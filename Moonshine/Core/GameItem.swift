//
//  GameItem.swift
//  Moonshine
//
//  One game of the library: a Sunshine app, a Sunlight game, or both when
//  the PC lists the same game in Sunshine and in Sunlight.
//

import Foundation

struct GameItem: Identifiable, Equatable {
    let hostID: String
    /// The Sunshine app, streamed directly.
    let app: TemporaryApp?
    /// The game as Sunlight knows it: install state, artwork, metadata.
    let remote: SunlightGame?

    init(app: TemporaryApp, remote: SunlightGame? = nil) {
        hostID = app.host?.uuid ?? ""
        self.app = app
        self.remote = remote
    }

    init(remote: SunlightGame, hostID: String) {
        self.hostID = hostID
        app = nil
        self.remote = remote
    }

    /// The Sunshine app id when there is one, so per-game settings and the
    /// last session saved before Sunlight still apply; "sunlight:steam/570"
    /// otherwise.
    var id: String {
        if let appID = app?.id { return appID }
        return Self.remoteID(remote?.key ?? SunlightGameKey(provider: "", id: ""))
    }

    static func remoteID(_ key: SunlightGameKey) -> String { "sunlight:\(key)" }

    var name: String { remote?.name ?? app?.name ?? "" }

    var key: SunlightGameKey? { remote?.key }

    /// A Sunshine app is installed by definition; Sunlight says for its games.
    var isInstalled: Bool { remote?.isInstalled ?? true }

    var state: SunlightGameState { remote?.currentState ?? .installed }

    var host: TemporaryHost? { app?.host }

    static func == (a: GameItem, b: GameItem) -> Bool {
        a.hostID == b.hostID && a.app === b.app && a.remote == b.remote
    }

    /// Names compared without case, accents, marks and punctuation, to
    /// match a Sunshine app to a Sunlight game.
    static func matchKey(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init).joined()
    }
}
