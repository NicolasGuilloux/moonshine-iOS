//
//  SunlightShortcuts.swift
//  Moonshine
//
//  Desktop and Steam Big Picture, the buttons at the top of Options. With a Sunlight
//  that lists "shortcuts", they launch its shortcuts (provider "system")
//  like any Sunlight game; otherwise Sunshine's own apps, as before.
//  Shortcuts are never part of a game list. Kept apart from the app so it
//  can be tested.
//

import Foundation

enum ModeButton: CaseIterable, Equatable {
    case bigPicture, desktop

    /// The id of the matching shortcut of Sunlight's `system` provider.
    var shortcutID: String {
        switch self {
        case .bigPicture: return "steam-bigpicture"
        case .desktop: return "desktop"
        }
    }
}

enum ModeTarget: Equatable {
    /// Sunlight's shortcut: POST launch, then the Sunshine app it names.
    case sunlight(SunlightGame)
    /// Sunshine's app of the same name, as before Sunlight.
    case sunshine
    /// Sunlight does not offer it (no Steam: no Big Picture).
    case hidden
}

enum SunlightShortcuts {
    static let feature = "shortcuts"
    static let provider = "system"

    /// `shortcuts`: what GET /v1/shortcuts returned, or nil when Sunlight
    /// is not connected, lacks the feature, or has not answered yet.
    static func target(for button: ModeButton, shortcuts: [SunlightGame]?) -> ModeTarget {
        guard let shortcuts else { return .sunshine }
        if let shortcut = shortcuts.first(where: { $0.provider == provider && $0.id == button.shortcutID }) {
            return .sunlight(shortcut)
        }
        return .hidden
    }

    /// The list to use for the buttons: only from a connected Sunlight that
    /// lists the feature.
    static func usable(_ shortcuts: [SunlightGame]?, connected: Bool, features: [String]?) -> [SunlightGame]? {
        guard connected, features?.contains(feature) == true else { return nil }
        return shortcuts
    }

    /// Desktop and Steam Big Picture by name ("Bureau" in French): what
    /// Sunshine calls its mode apps, and what a Sunlight that imports
    /// Sunshine's apps lists as plain games.
    static func isModeName(_ name: String?) -> Bool {
        let n = (name ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        return n.contains("big picture") || n == "desktop" || n == "bureau"
    }

    /// Games only: shortcuts never appear in the library, Home or any list.
    /// GET /v1/games leaves them out already; this is the safety net, also
    /// for the `system` provider and for Desktop and Big Picture listed as
    /// games (a custom entry copied from Sunshine, without "kind").
    static func games(_ list: [SunlightGame]) -> [SunlightGame] {
        list.filter { !$0.isShortcut && $0.provider != provider && !isModeName($0.name) }
    }
}
