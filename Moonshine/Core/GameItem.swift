//
//  GameItem.swift
//  Moonshine
//
//  One game of the library: a Sunlight game when the PC's Sunlight is
//  usable, a Sunshine app otherwise. Never both: Sunlight replaces
//  Sunshine's app list, and its games stream through the Sunshine app it
//  names.
//

import Foundation

struct GameItem: Identifiable, Equatable {
    let hostID: String
    /// The Sunshine app, streamed directly.
    let app: TemporaryApp?
    /// The game as Sunlight knows it: install state, artwork, metadata.
    let remote: SunlightGame?

    init(app: TemporaryApp) {
        hostID = app.host?.uuid ?? ""
        self.app = app
        remote = nil
    }

    init(remote: SunlightGame, hostID: String) {
        self.hostID = hostID
        app = nil
        self.remote = remote
    }

    /// The Sunshine app id for a Sunshine app; "sunlight:steam/570" for a
    /// Sunlight game.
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
    /// find the Sunshine app Sunlight names.
    static func matchKey(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init).joined()
    }
}
