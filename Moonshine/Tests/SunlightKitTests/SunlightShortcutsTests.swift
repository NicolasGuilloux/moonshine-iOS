import XCTest
@testable import SunlightKit

/// Desktop and Big Picture: Sunlight's shortcuts when it offers them,
/// Sunshine's apps otherwise, never in a game list.
final class SunlightShortcutsTests: XCTestCase {
    private func shortcut(_ id: String, _ name: String) -> SunlightGame {
        SunlightGame(provider: "system", id: id, name: name, installed: true, kind: "shortcut")
    }
    private var both: [SunlightGame] { [shortcut("desktop", "Bureau"), shortcut("steam-bigpicture", "Steam Big Picture")] }

    func testButtonsUseSunlightShortcutsWithTheFeature() {
        let list = SunlightShortcuts.usable(both, connected: true, features: ["cancel", "shortcuts"])
        XCTAssertEqual(SunlightShortcuts.target(for: .desktop, shortcuts: list), .sunlight(both[0]))
        XCTAssertEqual(SunlightShortcuts.target(for: .bigPicture, shortcuts: list), .sunlight(both[1]))
        XCTAssertEqual(both[1].key, SunlightGameKey(provider: "system", id: "steam-bigpicture"))
    }

    func testButtonsFallBackToSunshineAppsWithoutIt() {
        // Older Sunlight without the feature.
        let old = SunlightShortcuts.usable(both, connected: true, features: ["cancel", "launch_options"])
        XCTAssertNil(old)
        // Sunlight absent, unpaired or unreachable.
        XCTAssertNil(SunlightShortcuts.usable(both, connected: false, features: ["shortcuts"]))
        XCTAssertNil(SunlightShortcuts.usable(both, connected: true, features: nil))
        // GET /v1/shortcuts not answered (yet, or failed).
        XCTAssertNil(SunlightShortcuts.usable(nil, connected: true, features: ["shortcuts"]))
        for button in ModeButton.allCases {
            XCTAssertEqual(SunlightShortcuts.target(for: button, shortcuts: nil), .sunshine)
        }
    }

    func testAButtonIsHiddenWhenItsShortcutIsMissing() {
        // No Steam provider: no Big Picture shortcut.
        let list = SunlightShortcuts.usable([shortcut("desktop", "Bureau")], connected: true, features: ["shortcuts"])
        XCTAssertEqual(SunlightShortcuts.target(for: .bigPicture, shortcuts: list), .hidden)
        XCTAssertEqual(SunlightShortcuts.target(for: .desktop, shortcuts: list), .sunlight(shortcut("desktop", "Bureau")))
        XCTAssertEqual(SunlightShortcuts.target(for: .desktop, shortcuts: []), .hidden)
        // Same id from another provider is not the shortcut.
        let impostor = SunlightGame(provider: "custom", id: "desktop", name: "Desktop", installed: true, kind: "shortcut")
        XCTAssertEqual(SunlightShortcuts.target(for: .desktop, shortcuts: [impostor]), .hidden)
    }

    func testShortcutsAreExcludedFromEveryList() throws {
        let decoded = try SunlightJSON.decoder().decode(SunlightGamesResponse.self, from: Data("""
        {"games": [
          {"provider": "steam", "id": "504230", "name": "Celeste", "installed": true, "kind": "game"},
          {"provider": "steam", "id": "1145360", "name": "Hades", "installed": true},
          {"provider": "system", "id": "desktop", "name": "Bureau", "installed": true, "kind": "shortcut"}
        ]}
        """.utf8)).games
        // A missing kind is a game.
        XCTAssertEqual(decoded.map(\.isShortcut), [false, false, true])
        XCTAssertEqual(SunlightShortcuts.games(decoded).map(\.name), ["Celeste", "Hades"])
    }

    func testModesListedAsGamesAreExcluded() {
        // A Sunlight that copies Sunshine's apps as custom games, without "kind".
        let list = [
            SunlightGame(provider: "custom", id: "desktop", name: "Desktop", installed: true),
            SunlightGame(provider: "custom", id: "steam-big-picture", name: "Steam Big Picture", installed: true),
            SunlightGame(provider: "custom", id: "bureau", name: "Bureau", installed: true),
            SunlightGame(provider: "system", id: "other", name: "Autre", installed: true),
            SunlightGame(provider: "custom", id: "zelda", name: "Zelda", installed: true),
            SunlightGame(provider: "steam", id: "1", name: "Desktop Dungeons", installed: true),
        ]
        XCTAssertEqual(SunlightShortcuts.games(list).map(\.name), ["Zelda", "Desktop Dungeons"])
        XCTAssertTrue(SunlightShortcuts.isModeName(" desktop "))
        XCTAssertFalse(SunlightShortcuts.isModeName(nil))
    }

    func testShortcutsResponse() throws {
        let response = try SunlightJSON.decoder().decode(SunlightShortcutsResponse.self, from: Data("""
        {"shortcuts": [{"provider": "system", "id": "steam-bigpicture", "name": "Steam Big Picture", "kind": "shortcut",
                        "installed": true, "artwork": {"portrait": "/v1/artwork/system/steam-bigpicture/portrait"}}]}
        """.utf8))
        XCTAssertEqual(response.shortcuts.first?.artwork?.portrait, "/v1/artwork/system/steam-bigpicture/portrait")
        XCTAssertTrue(response.shortcuts.first?.isShortcut == true)
    }
}
