import XCTest
@testable import SunlightKit

/// Sunlight 16f8149: Steam waiting for the user during a launch
/// (game.attention), the final `ended` state, the new game fields and the
/// labels built from them.
final class SunlightAttentionLaunchTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func event(_ type: String, _ data: String) -> SunlightEvent {
        SunlightEvent.decode(SSEMessage(event: type, data: #"{"id": 1, "type": "\#(type)", "time": "2026-11-30T20:10:00Z", "data": \#(data)}"#, id: "1"))
    }

    private let waiting = #"{"id": "s1", "provider": "steam", "game_id": "480", "name": "Spacewar", "state": "starting", "started_at": "2026-11-30T20:10:00Z", "ready": false, "attention_code": "steam_waiting_user", "attention_detail": "ShowEula", "attention": "Steam attend l'acceptation du contrat de licence du jeu sur le PC : affichez le stream pour répondre."}"#
    private let cleared = #"{"id": "s1", "provider": "steam", "game_id": "480", "name": "Spacewar", "state": "starting", "started_at": "2026-11-30T20:10:00Z", "ready": false}"#

    private func session(_ json: String) throws -> SunlightSession {
        try SunlightJSON.decoder().decode(SunlightSession.self, from: Data(json.utf8))
    }

    // MARK: Decoding

    func testGameAttentionEvent() {
        guard case .session(let type, let s) = event("game.attention", waiting) else { return XCTFail("game.attention not read") }
        XCTAssertEqual(type, "game.attention")
        XCTAssertEqual(s.attentionCode, "steam_waiting_user")
        XCTAssertEqual(s.attentionDetail, "ShowEula")
        XCTAssertTrue(s.attention?.hasPrefix("Steam attend") == true)
        XCTAssertTrue(s.isLive)
        XCTAssertEqual(LaunchAttention(session: s), LaunchAttention(code: "steam_waiting_user", detail: "ShowEula", text: s.attention))
        // Cleared: the same event without the fields.
        guard case .session(_, let c) = event("game.attention", cleared) else { return XCTFail() }
        XCTAssertNil(LaunchAttention(session: c))
    }

    func testStoppedSessionEnded() throws {
        let json = #"{"id": "s1", "provider": "steam", "game_id": "480", "state": "ended", "ended_at": "2026-11-30T20:13:00Z", "end_reason": "failed", "error_code": "steam_waiting_user", "error": "Steam attendait une réponse sur le PC.", "attention_detail": "ShowEula"}"#
        guard case .session(let type, let s) = event("game.stopped", json) else { return XCTFail() }
        XCTAssertEqual(type, "game.stopped")
        XCTAssertEqual(s.state, "ended")
        XCTAssertFalse(s.isLive)
        let stop = try XCTUnwrap(LaunchStop(session: s))
        XCTAssertEqual(stop.kind, .failed)
        XCTAssertEqual(stop.errorCode, "steam_waiting_user")
        // Sunlight's localized words make the popup.
        let alert = MoonshineErrors.alert(stop, game: "Spacewar", host: "Mewenn")
        XCTAssertEqual(alert.title, "Le jeu n'a pas démarré")
        XCTAssertEqual(alert.message, "Steam attendait une réponse sur le PC.")
        // `ended` alone (no ended_at) is over too.
        XCTAssertFalse(try session(#"{"id": "s", "provider": "steam", "game_id": "1", "state": "ended", "end_reason": "exited"}"#).isLive)
    }

    func testNewGameFields() throws {
        let game = try SunlightJSON.decoder().decode(SunlightGame.self, from: Data("""
        {"provider": "lichii", "id": "cadence-of-hyrule", "name": "Cadence of Hyrule", "installed": true, "state": "installed",
         "library": "switch", "library_label": "Switch", "platform": "switch", "platform_name": "Nintendo Switch",
         "size_on_disk": 1840000000}
        """.utf8))
        XCTAssertEqual(game.libraryLabel, "Switch")
        XCTAssertEqual(game.platformName, "Nintendo Switch")
        XCTAssertNil(game.installSize)
        let steam = try SunlightJSON.decoder().decode(SunlightGame.self, from: Data("""
        {"provider": "steam", "id": "945360", "name": "Among Us", "installed": false, "state": "not_installed", "install_size": 1100000000}
        """.utf8))
        XCTAssertEqual(steam.installSize, 1_100_000_000)
    }

    // MARK: Labels

    func testLocation() {
        var game = SunlightGame(provider: "lichii", id: "c", name: "C", installed: true, state: .installed)
        game.library = "switch"
        XCTAssertEqual(SunlightFormat.location(game, providerName: "Lichii"), "switch")
        game.libraryLabel = "Switch"
        XCTAssertEqual(SunlightFormat.location(game, providerName: "Lichii"), "Switch")
        var noLibrary = SunlightGame(provider: "lichii", id: "c", name: "C", installed: true, state: .installed)
        noLibrary.platform = "switch"
        XCTAssertEqual(SunlightFormat.location(noLibrary, providerName: "Lichii"), "SWITCH")
        noLibrary.platformName = "Nintendo Switch"
        XCTAssertEqual(SunlightFormat.location(noLibrary, providerName: "Lichii"), "Nintendo Switch")
        var steam = SunlightGame(provider: "steam", id: "1", name: "G", installed: true, state: .installed)
        steam.library = "/mnt/games/GameLibrary/Steam"
        XCTAssertEqual(SunlightFormat.location(steam, providerName: "Steam"), "Steam")
        steam.libraryLabel = "Games"
        XCTAssertEqual(SunlightFormat.location(steam, providerName: "Steam"), "Games")
        // Not installed and nowhere yet.
        XCTAssertNil(SunlightFormat.location(SunlightGame(provider: "steam", id: "2", name: "G", installed: false), providerName: "Steam"))
    }

    func testSize() {
        var game = SunlightGame(provider: "steam", id: "945360", name: "Among Us", installed: false, state: .notInstalled)
        XCTAssertNil(SunlightFormat.size(game, downloadTotal: nil))
        game.installSize = 1_100_000_000
        XCTAssertEqual(SunlightFormat.size(game, downloadTotal: nil), "≈ 1,1 Go")
        // A download in progress knows better.
        XCTAssertEqual(SunlightFormat.size(game, downloadTotal: 1_053_296_000), "1,1 Go")
        game.installed = true
        game.state = .installed
        game.sizeOnDisk = 667_000_000
        XCTAssertEqual(SunlightFormat.size(game, downloadTotal: nil), "667 Mo")
        // The estimate never stands for an installed game's size.
        game.sizeOnDisk = nil
        XCTAssertNil(SunlightFormat.size(game, downloadTotal: nil))
    }

    func testSizesInDecimalUnitsLikeSunlight() {
        // Sunlight's texts: 1 Go = 10^9 bytes ("6,5 To libres").
        XCTAssertEqual(SunlightFormat.bytes(6_500_000_000_000), "6,5 To")
        XCTAssertEqual(SunlightFormat.bytes(1_000_000_000), "1 Go")
        XCTAssertEqual(SunlightFormat.bytes(999_000_000), "999 Mo")
        XCTAssertEqual(SunlightFormat.bytes(119_000_000), "119 Mo")
        XCTAssertEqual(SunlightFormat.bytes(1_800_000), "2 Mo")
    }

    func testNoLastSession() {
        XCTAssertEqual(SunlightFormat.noLastSession(playtimeMinutes: nil), "Jamais lancé")
        XCTAssertEqual(SunlightFormat.noLastSession(playtimeMinutes: 0), "Jamais lancé")
        XCTAssertEqual(SunlightFormat.noLastSession(playtimeMinutes: 300), "Date inconnue")
    }

    // MARK: The launch screen

    func testAttentionOffersTheStreamRightAway() throws {
        var r = StreamReveal(mode: .gameReady)
        r.connected(at: at(0))
        r.attentionChanged(try session(waiting))
        // No frame yet: nothing to show.
        XCTAssertNil(r.offer(at: at(1)))
        r.firstFrame(at: at(1))
        XCTAssertEqual(r.offer(at: at(1)), .attention)
        XCTAssertEqual(r.attention?.detail, "ShowEula")
        XCTAssertFalse(r.shouldReveal(at: at(3600)), "never lifts by itself while Steam waits")
        XCTAssertEqual(r.phase, .starting)
    }

    func testAttentionClearedThenTheGameIsDetected() throws {
        var r = StreamReveal(mode: .gameReady)
        r.firstFrame(at: at(1))
        r.attentionChanged(try session(waiting))
        XCTAssertEqual(r.offer(at: at(2)), .attention)
        // Answered: game.attention without the fields; the wait goes on.
        r.attentionChanged(try session(cleared))
        XCTAssertNil(r.attention)
        XCTAssertNil(r.offer(at: at(3)))
        r.gameStarted(at: at(10))
        r.gameReady(at: at(12), reason: "fullscreen")
        XCTAssertTrue(r.shouldReveal(at: at(12)))
        XCTAssertNil(r.offer(at: at(12)))
    }

    func testTheGameStartingClearsTheAttention() throws {
        var r = StreamReveal(mode: .gameReady)
        r.firstFrame(at: at(1))
        r.attentionChanged(try session(waiting))
        r.gameStarted(at: at(20))
        XCTAssertNil(r.attention)
        // A late attention copy for a game that runs is ignored.
        r.attentionChanged(try session(waiting))
        XCTAssertNil(r.attention)
        XCTAssertEqual(r.phase, .finishing)
    }

    func testNobodyAnsweredFailsWithTheUsualPopup() throws {
        var r = StreamReveal(mode: .gameReady)
        r.firstFrame(at: at(1))
        r.attentionChanged(try session(waiting))
        let ended = try session(#"{"id": "s1", "provider": "steam", "game_id": "480", "state": "ended", "ended_at": "2026-11-30T20:13:00Z", "end_reason": "failed", "error_code": "steam_waiting_user", "error": "Personne n'a répondu.", "attention_detail": "ShowEula"}"#)
        r.gameEnded(ended, at: at(180))
        XCTAssertEqual(r.stop?.errorCode, "steam_waiting_user")
        XCTAssertEqual(r.offer(at: at(180)), .gameStopped, "the attention never outlives the game")
        // An ended copy clears it too.
        r.attentionChanged(ended)
        XCTAssertNil(r.attention)
    }

    func testOlderServerWithoutDetectionShowsTheAttentionToo() throws {
        var r = StreamReveal(mode: .manual)
        r.firstFrame(at: at(1))
        XCTAssertEqual(r.offer(at: at(1)), .noDetection)
        r.attentionChanged(try session(waiting))
        XCTAssertEqual(r.offer(at: at(1)), .attention)
    }

    func testAttentionTexts() {
        let eula = LaunchAttention(code: "steam_waiting_user", detail: "ShowEula")
        XCTAssertEqual(eula.headline, "Steam attend une réponse sur le PC")
        XCTAssertEqual(eula.question, "contrat de licence à accepter")
        XCTAssertTrue(eula.message.hasPrefix("Steam attend une réponse sur le PC : contrat de licence à accepter."))
        // Sunlight's own words win.
        XCTAssertEqual(LaunchAttention(code: "steam_waiting_user", detail: "ShowEula", text: "Texte du serveur.").message, "Texte du serveur.")
        XCTAssertEqual(LaunchAttention(code: "steam_waiting_user", detail: "Other").question, "une réponse est attendue")
    }
}
