//
//  LibrarySource.swift
//  Moonshine
//
//  Where the library of a PC comes from. A usable Sunlight replaces
//  Sunshine's app list entirely; without one, the list is Sunshine's, as
//  before Sunlight existed. Kept apart from the app so it can be tested.
//

import Foundation

/// The companion of a PC, as far as the library is concerned.
enum CompanionPhase: Equatable {
    /// No Sunlight known for this PC.
    case absent
    /// Known but not paired (or paired no more: a 401).
    case unpaired
    /// Being reached and authenticated.
    case connecting
    /// Authenticated (Sunshine's pairing or a token); `libraryLoaded` once
    /// its games arrived.
    case connected(libraryLoaded: Bool)
    case unreachable
}

enum LibrarySource: Equatable {
    /// Only the games Sunlight returns.
    case sunlight
    /// Sunshine's app list.
    case sunshine
    /// Sunlight is on its way: show a short loading state rather than
    /// flash Sunshine's apps first.
    case waiting

    /// How long a PC known to have a Sunlight is waited for.
    static let waitLimit: TimeInterval = 4

    /// `waited`: how long the companion has been waited for since the PC
    /// was selected (or the app came back).
    static func choose(_ phase: CompanionPhase, waited: TimeInterval, limit: TimeInterval = waitLimit) -> LibrarySource {
        switch phase {
        case .connected(libraryLoaded: true):
            return .sunlight
        case .connecting, .connected(libraryLoaded: false):
            return waited < limit ? .waiting : .sunshine
        case .absent, .unpaired, .unreachable:
            return .sunshine
        }
    }

    /// Sunlight serves the artwork and metadata (SteamGridDB on the PC):
    /// the app's own SteamGridDB lookups are for PCs that only have
    /// Sunshine. `sunlightConnected`: the PC's Sunlight is connected and
    /// authenticated, so it is the one serving the artwork.
    static func usesOwnSteamGridDB(sunlightConnected: Bool, hasKey: Bool) -> Bool {
        hasKey && !sunlightConnected
    }
}
