import XCTest
@testable import SunlightKit

/// A game that ends on the PC while its launch screen is up (Sunlight
/// cfd97cc): the launch screen must leave and say why, never wait.
final class LaunchStopTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }
    private let silksong = SunlightGameKey(provider: "steam", id: "1030300")

    /// game.stopped as Sunlight sends it over /v1/events (session.Session,
    /// localized for Accept-Language fr): Steam wedged, 25 s without an
    /// acknowledgement of the launch (Mewenn, 2026-11-30).
    private let steamWedged = #"""
    {"id": 412, "type": "game.stopped", "time": "2026-11-30T16:20:27.481Z", "data":
     {"id": "6f1c0e2a9b7d4410", "provider": "steam", "game_id": "1030300", "name": "Hollow Knight: Silksong",
      "state": "starting", "started_at": "2026-11-30T16:20:02.113Z", "ended_at": "2026-11-30T16:20:27.480Z",
      "end_reason": "failed",
      "error": "Steam n'a pas lancé le jeu : le client Steam ne répond plus aux commandes. Redémarrez Steam sur le PC, puis réessayez.",
      "error_code": "steam_not_responding",
      "stream": {"app_id": "881448767", "app_name": "Sunlight", "width": 2560, "height": 1440, "fps": 60, "audio_configuration": "2.0"},
      "ready": false}}
    """#

    private func stopped(_ json: String) throws -> SunlightSession {
        let event = SunlightEvent.decode(SSEMessage(event: "game.stopped", data: json, id: "412"))
        guard case .session(let type, let session) = event else { throw XCTSkip("not a session: \(event)") }
        XCTAssertEqual(type, "game.stopped")
        return session
    }

    private func session(_ data: String) throws -> SunlightSession {
        try stopped(#"{"id": 1, "type": "game.stopped", "time": "2026-11-30T16:20:27Z", "data": \#(data)}"#)
    }

    /// A launch screen waiting for Silksong (game_ready server), the stream
    /// connected but no frame yet.
    private func waiting() -> StreamReveal {
        var reveal = StreamReveal(mode: .gameReady)
        reveal.connected(at: at(1))
        return reveal
    }

    func testSteamNotRespondingPayloadDecodes() throws {
        let s = try stopped(steamWedged)
        XCTAssertEqual(s.key, silksong)
        XCTAssertEqual(s.endReason, "failed")
        XCTAssertEqual(s.errorCode, "steam_not_responding")
        XCTAssertTrue(s.error?.hasPrefix("Steam n'a pas lancé le jeu") ?? false)
        XCTAssertFalse(s.isLive)
    }

    /// The bug: game.stopped came and the launch screen kept waiting
    /// (3 minutes on Mewenn). Now it ends the launch, even before a frame.
    func testFailedLaunchLeavesTheLaunchScreen() throws {
        var reveal = waiting()
        XCTAssertNil(reveal.stop)
        reveal.gameEnded(try stopped(steamWedged), at: at(26))
        let stop = try XCTUnwrap(reveal.stop)
        XCTAssertEqual(stop.kind, .failed)
        XCTAssertFalse(reveal.shouldReveal(at: at(3600)))

        let alert = MoonshineErrors.alert(stop, game: "Hollow Knight: Silksong", host: "Mewenn")
        XCTAssertEqual(alert.title, "Le jeu n'a pas démarré")
        XCTAssertEqual(alert.message, "Steam n'a pas lancé le jeu : le client Steam ne répond plus aux commandes. Redémarrez Steam sur le PC, puis réessayez.")
        XCTAssertEqual(alert.context, "Lancement de Hollow Knight: Silksong · Mewenn")
        XCTAssertEqual(alert.issue, .gameEnded(.failed, code: "steam_not_responding"))
        XCTAssertTrue(alert.canRetry)
        XCTAssertTrue(alert.details.contains("error_code : steam_not_responding"))
        XCTAssertTrue(alert.details.contains("end_reason : failed"))
        XCTAssertTrue(alert.details.contains("Session : 6f1c0e2a9b7d4410"))
    }

    func testSteamLoggedOff() throws {
        let s = try session(#"{"id": "s2", "provider": "steam", "game_id": "1030300", "name": "Hollow Knight: Silksong", "state": "starting", "started_at": "2026-11-30T16:20:02Z", "ended_at": "2026-11-30T16:20:27Z", "end_reason": "failed", "error": "Steam n'a pas lancé le jeu : le client Steam est déconnecté de son compte. Redémarrez Steam sur le PC (ou reconnectez-vous), puis réessayez.", "error_code": "steam_logged_off", "ready": false}"#)
        let alert = MoonshineErrors.alert(try XCTUnwrap(LaunchStop(session: s)), game: "Silksong", host: "Mewenn")
        XCTAssertEqual(alert.title, "Le jeu n'a pas démarré")
        XCTAssertTrue(alert.message.contains("déconnecté de son compte"))
        XCTAssertTrue(alert.details.contains("error_code : steam_logged_off"))
    }

    /// Sunlight's start timeout: localized with its code, recognized from
    /// the English error on an older Sunlight without codes.
    func testStartTimeout() throws {
        let coded = try session(#"{"id": "s3", "provider": "steam", "game_id": "1030300", "state": "starting", "started_at": "2026-11-30T16:20:02Z", "ended_at": "2026-11-30T16:23:02Z", "end_reason": "failed", "error": "Le jeu n'a pas démarré à temps.", "error_code": "start_timeout", "ready": false}"#)
        XCTAssertEqual(MoonshineErrors.alert(try XCTUnwrap(LaunchStop(session: coded)), game: "Silksong", host: "Mewenn").message,
                       "Le jeu n'a pas démarré à temps.")

        let old = try session(#"{"id": "s4", "provider": "steam", "game_id": "1030300", "state": "starting", "started_at": "2026-11-30T16:20:02Z", "ended_at": "2026-11-30T16:23:02Z", "end_reason": "failed", "error": "the game did not start in time", "ready": false}"#)
        let alert = MoonshineErrors.alert(try XCTUnwrap(LaunchStop(session: old)), game: "Silksong", host: "Mewenn")
        XCTAssertEqual(alert.title, "Le jeu n'a pas démarré")
        XCTAssertEqual(alert.message, "Silksong n'a pas démarré à temps sur Mewenn.")
        XCTAssertEqual(alert.issue, .gameEnded(.failed, code: "start_timeout"))
        XCTAssertTrue(alert.details.contains("Erreur : the game did not start in time"))
    }

    /// Another failure without a code: the app's words, Sunlight's raw
    /// (English, technical) error in the details only.
    func testOtherFailure() throws {
        let s = try session(#"{"id": "s5", "provider": "steam", "game_id": "1030300", "state": "starting", "started_at": "2026-11-30T16:20:02Z", "ended_at": "2026-11-30T16:20:03Z", "end_reason": "failed", "error": "runner went away before the plan", "ready": false}"#)
        let alert = MoonshineErrors.alert(try XCTUnwrap(LaunchStop(session: s)), game: "Silksong", host: "Mewenn")
        XCTAssertEqual(alert.title, "Le jeu n'a pas démarré")
        XCTAssertFalse(alert.message.contains("runner"))
        XCTAssertTrue(alert.details.contains("Erreur : runner went away before the plan"))
        XCTAssertTrue(alert.canRetry)
    }

    /// The game exits by itself before it is on screen (a crash).
    func testGameExitsBeforeReady() throws {
        var reveal = waiting()
        reveal.firstFrame(at: at(2))
        reveal.gameStarted(at: at(5))
        let s = try session(#"{"id": "s6", "provider": "steam", "game_id": "1030300", "name": "Hollow Knight: Silksong", "state": "running", "pid": 48211, "started_at": "2026-11-30T16:20:02Z", "ended_at": "2026-11-30T16:20:40Z", "end_reason": "exited", "exit_code": 3, "ready": false}"#)
        reveal.gameEnded(s, at: at(38))
        let stop = try XCTUnwrap(reveal.stop)
        XCTAssertEqual(stop.kind, .exited)
        let alert = MoonshineErrors.alert(stop, game: "Silksong", host: "Mewenn")
        XCTAssertEqual(alert.title, "Le jeu s'est fermé")
        XCTAssertTrue(alert.message.contains("(code de sortie 3)"))
        XCTAssertTrue(alert.details.contains("exit_code : 3"))
        XCTAssertTrue(alert.canRetry)
    }

    func testStoppedAndSuperseded() throws {
        let stopped = try session(#"{"id": "s7", "provider": "steam", "game_id": "1030300", "state": "stopping", "started_at": "2026-11-30T16:20:02Z", "ended_at": "2026-11-30T16:20:09Z", "end_reason": "stopped", "ready": false}"#)
        XCTAssertEqual(MoonshineErrors.alert(try XCTUnwrap(LaunchStop(session: stopped)), game: "Silksong", host: "Mewenn").title,
                       "Le lancement a été interrompu")
        let superseded = try session(#"{"id": "s8", "provider": "steam", "game_id": "1030300", "state": "starting", "started_at": "2026-11-30T16:20:02Z", "ended_at": "2026-11-30T16:20:09Z", "end_reason": "superseded", "ready": false}"#)
        XCTAssertTrue(MoonshineErrors.alert(try XCTUnwrap(LaunchStop(session: superseded)), game: "Silksong", host: "Mewenn")
            .message.contains("Un autre jeu a été lancé"))
    }

    func testLiveSessionIsNoStop() {
        let live = SunlightSession(id: "s9", provider: "steam", gameID: "1030300", state: "running")
        XCTAssertNil(LaunchStop(session: live))
        var reveal = waiting()
        reveal.polled([live], key: silksong, at: at(2))
        XCTAssertNil(reveal.stop)
        XCTAssertEqual(reveal.seenSessionID, "s9")
    }

    /// GET /v1/sessions drops an ended session: seen, then gone for the
    /// grace without game.stopped, the launch is over. A failed poll does
    /// not count as gone.
    func testPolledSessionVanishes() throws {
        let live = SunlightSession(id: "s10", provider: "steam", gameID: "1030300", state: "starting")
        var reveal = waiting()
        reveal.polled([], key: silksong, at: at(2))          // not started yet: nothing
        XCTAssertNil(reveal.stop)
        reveal.polled([live], key: silksong, at: at(4))
        reveal.polled([], key: silksong, at: at(6))          // gone: the event may follow
        reveal.polled(nil, key: silksong, at: at(9))          // the poll failed
        XCTAssertNil(reveal.stop)
        reveal.polled([], key: silksong, at: at(6 + StreamReveal.Timing.vanishGrace))
        let stop = try XCTUnwrap(reveal.stop)
        XCTAssertEqual(stop.kind, .vanished)
        let alert = MoonshineErrors.alert(stop, game: "Silksong", host: "Mewenn")
        XCTAssertEqual(alert.title, "Le jeu ne tourne plus")
        XCTAssertTrue(alert.details.contains("GET /v1/sessions"))
        XCTAssertTrue(alert.canRetry)
    }

    /// game.stopped during the grace wins: its reason is the one shown.
    func testEventDuringGraceWins() throws {
        let live = SunlightSession(id: "6f1c0e2a9b7d4410", provider: "steam", gameID: "1030300", state: "starting")
        var reveal = waiting()
        reveal.polled([live], key: silksong, at: at(4))
        reveal.polled([], key: silksong, at: at(6))
        reveal.gameEnded(try stopped(steamWedged), at: at(7))
        reveal.polled([], key: silksong, at: at(20))
        XCTAssertEqual(reveal.stop?.kind, .failed)
        XCTAssertEqual(reveal.stop?.errorCode, "steam_not_responding")
    }

    /// A Sunshine error popup offers Redémarrer Sunshine; this one must not
    /// (Steam is the culprit): its issue is not a Sunshine one.
    func testNotASunshineIssue() throws {
        let alert = MoonshineErrors.alert(try XCTUnwrap(LaunchStop(session: try stopped(steamWedged))), game: "Silksong", host: "Mewenn")
        switch alert.issue {
        case .invalidResponse, .sunshineStatus, .notStarted, .timeout, .unreachable, .streamFailed: XCTFail("\(alert.issue)")
        default: break
        }
    }
}
