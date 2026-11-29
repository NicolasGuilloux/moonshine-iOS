//
//  SunlightDependencies.swift
//  Moonshine
//
//  Downloads the store client makes for a game (Steam Linux Runtime before
//  a game: `"dependency": true`, `"dependency_of": "<game id>"`) are never
//  games nor cards: they are folded into their game's download, as a line
//  under it, or hidden when the game is unknown. Kept apart from the app so
//  it can be tested.
//

import Foundation

enum SunlightDownloads {
    /// The downloads lists and counters show: games only.
    static func visible(_ list: [SunlightDownload]) -> [SunlightDownload] {
        list.filter { !$0.isDependency }
    }

    /// The runtimes being installed for `game`, oldest request first.
    static func dependencies(of game: SunlightGameKey, in list: [SunlightDownload]) -> [SunlightDownload] {
        list.filter { $0.parentKey == game && ($0.state?.isActive ?? true) }
            .sorted { ($0.requestedAt ?? .distantPast, $0.name ?? $0.id) < ($1.requestedAt ?? .distantPast, $1.name ?? $1.id) }
    }

    /// The server's own words about a download (localized by its
    /// `--language`): why it waits, what to confirm on the PC.
    static func hint(_ download: SunlightDownload?) -> String? {
        guard let text = download?.hint?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    /// "Installation de Steam Linux Runtime 3.0 (soldier)… (prérequis) · 42 %".
    static func dependencyLine(_ download: SunlightDownload, french: Bool = SunlightDownloads.french) -> String {
        var line: String
        if let name = download.name, !name.isEmpty {
            line = french ? "Installation de \(name)… (prérequis)" : "Installing \(name)… (required)"
        } else {
            line = french ? "Installation d'un composant requis…" : "Installing a required component…"
        }
        if download.state == .downloading || download.state == .paused, let fraction = download.progress?.fraction {
            line += " · " + SunlightFormat.percent(fraction)
        }
        return line
    }

    static var french: Bool { Locale.preferredLanguages.first?.lowercased().hasPrefix("fr") ?? true }
}
