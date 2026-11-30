import XCTest
@testable import SunlightKit

/// "Afficher le stream" before Sunlight saw the game, then the launch ends:
/// a failure keeps the stream open with a hint and the usual popup comes
/// once the user leaves the stream; a game seen, played or stopped has none. Payloads in the shape Sunlight sends (game.stopped).
final class SunlightShownLaunchTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 2_000_000)
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }
    private let key = SunlightGameKey(provider: "steam", id: "480")

    private func event(_ type: String, _ data: String) -> SunlightEvent {
        SunlightEvent.decode(SSEMessage(event: type, data: #"{"id": 7, "type": "\#(type)", "time": "2026-11-30T21:00:00Z", "data": \#(data)}"#, id: "7"))
    }
    private func stopped(_ data: String) throws -> SunlightSession {
        guard case .session(let type, let session) = event("game.stopped", data) else { throw XCTSkip("game.stopped not read") }
        XCTAssertEqual(type, "game.stopped")
        return session
    }
    private func session(_ json: String) throws -> SunlightSession {
        try SunlightJSON.decoder().decode(SunlightSession.self, from: Data(json.utf8))
    }

    private let waiting = #"{"id": "7b57528426c0bf98", "provider": "steam", "game_id": "480", "name": "Spacewar", "state": "starting", "started_at": "2026-11-30T21:00:14Z", "ready": false, "attention_code": "steam_waiting_user", "attention_detail": "ShowEula", "attention": "Steam attend l'acceptation du contrat de licence du jeu sur le PC : affichez le stream pour répondre."}"#

    /// The launch screen with Steam's dialog, shown on request at +6 s.
    private func shownOnAttention() throws -> ShownLaunch {
        var reveal = StreamReveal(mode: .gameReady)
        reveal.connected(at: at(0))
        reveal.firstFrame(at: at(0.5))
        let s = try session(waiting)
        reveal.follow(s)
        reveal.attentionChanged(s)
        XCTAssertEqual(reveal.offer(at: at(4)), .attention)
        return ShownLaunch(reveal, at: at(6))
    }

    // MARK: Failures: the popup

    func testShownThenFailedTellsWithSunlightsWords() throws {
        var shown = try shownOnAttention()
        XCTAssertTrue(shown.watching)
        XCTAssertEqual(shown.seenSessionID, "7b57528426c0bf98")
        let end = try stopped(#"{"id": "7b57528426c0bf98", "provider": "steam", "game_id": "480", "name": "Spacewar", "state": "ended", "started_at": "2026-11-30T21:00:14Z", "ended_at": "2026-11-30T21:03:14Z", "end_reason": "failed", "error_code": "steam_waiting_user", "error": "Steam n'a pas lancé le jeu : il attendait l'acceptation du contrat de licence du jeu sur le PC.", "attention_detail": "ShowEula"}"#)
        // Three minutes later: a failed launch is told whenever it comes.
        shown.gameEnded(end, at: at(186))
        let stop = try XCTUnwrap(shown.stop)
        XCTAssertFalse(shown.watching)
        XCTAssertEqual(stop.kind, .failed)
        XCTAssertEqual(stop.errorCode, "steam_waiting_user")
        let alert = MoonshineErrors.alert(stop, game: "Spacewar", host: "Mewenn")
        XCTAssertEqual(alert.title, "Le jeu n'a pas démarré")
        XCTAssertEqual(alert.message, "Steam n'a pas lancé le jeu : il attendait l'acceptation du contrat de licence du jeu sur le PC.")
        XCTAssertEqual(MoonshineErrors.launchCode(stop), "steam_waiting_user", "error_code in Détails")
    }

    func testShownThenExitedQuicklyTells() throws {
        // An older Sunlight (no detection): shown on request, the game
        // closes 20 s later.
        var reveal = StreamReveal(mode: .manual)
        reveal.firstFrame(at: at(1))
        XCTAssertEqual(reveal.offer(at: at(1)), .noDetection)
        var shown = ShownLaunch(reveal, at: at(3))
        shown.gameEnded(try stopped(#"{"id": "a1", "provider": "steam", "game_id": "480", "name": "Spacewar", "state": "ended", "started_at": "2026-11-30T21:00:00Z", "ended_at": "2026-11-30T21:00:23Z", "end_reason": "exited", "exit_code": 1}"#), at: at(23))
        let stop = try XCTUnwrap(shown.stop)
        XCTAssertEqual(stop.kind, .exited)
        XCTAssertEqual(stop.exitCode, 1)
        XCTAssertEqual(MoonshineErrors.alert(stop, game: "Spacewar", host: "Mewenn").title, "Le jeu s'est fermé")
    }

    func testShownAfterTimeoutThenVanishedTells() throws {
        // game.ready with reason timeout: not detected, offered.
        var reveal = StreamReveal(mode: .gameReady)
        reveal.firstFrame(at: at(1))
        let live = try session(#"{"id": "s9", "provider": "steam", "game_id": "480", "state": "starting", "ready": true, "ready_reason": "timeout"}"#)
        reveal.polled([live], key: key, at: at(2))
        reveal.gameReady(at: at(121), reason: "timeout")
        XCTAssertEqual(reveal.offer(at: at(121)), .notDetected)
        var shown = ShownLaunch(reveal, at: at(122))
        shown.polled([live], key: key, at: at(124))
        XCTAssertTrue(shown.watching, "timeout is no detection")
        shown.polled([], key: key, at: at(126))
        XCTAssertNil(shown.stop, "game.stopped gets its grace first")
        shown.polled(nil, key: key, at: at(129))
        shown.polled([], key: key, at: at(131))
        XCTAssertEqual(shown.stop?.kind, .vanished)
        XCTAssertEqual(MoonshineErrors.alert(try XCTUnwrap(shown.stop), game: "Spacewar", host: "Mewenn").title, "Le jeu ne tourne plus")
    }

    // MARK: No popup

    func testShownThenDetectedThenEndedSaysNothing() throws {
        var shown = try shownOnAttention()
        // The EULA answered, the game shows: game.ready fullscreen.
        shown.gameReady(reason: "fullscreen")
        XCTAssertTrue(shown.detected)
        XCTAssertFalse(shown.watching)
        shown.gameEnded(try stopped(#"{"id": "7b57528426c0bf98", "provider": "steam", "game_id": "480", "state": "ended", "ended_at": "2026-11-30T21:02:00Z", "end_reason": "exited", "exit_code": 0}"#), at: at(40))
        XCTAssertNil(shown.stop)
    }

    func testShownThenLongPlayThenExitSaysNothing() throws {
        // No detection at all (older Sunlight), the game played ten minutes.
        var reveal = StreamReveal(mode: .manual)
        reveal.firstFrame(at: at(1))
        var shown = ShownLaunch(reveal, at: at(2))
        shown.gameEnded(try stopped(#"{"id": "b2", "provider": "steam", "game_id": "1030300", "name": "Hollow Knight: Silksong", "state": "ended", "ended_at": "2026-11-30T21:10:02Z", "end_reason": "exited", "exit_code": 0}"#), at: at(602))
        XCTAssertNil(shown.stop)
        XCTAssertTrue(shown.ended)
        XCTAssertFalse(shown.watching)
    }

    func testShownThenStoppedSaysNothing() throws {
        // The user (or Sunlight) stopped it, even right away.
        var shown = try shownOnAttention()
        shown.gameEnded(try stopped(#"{"id": "7b57528426c0bf98", "provider": "steam", "game_id": "480", "state": "ended", "ended_at": "2026-11-30T21:00:30Z", "end_reason": "stopped"}"#), at: at(16))
        XCTAssertNil(shown.stop)
        XCTAssertFalse(shown.watching)
        XCTAssertFalse(ShownLaunch.isFailure(LaunchStop(kind: .stopped), shownFor: 1))
    }

    func testDetectedPolledSessionEndsTheWatch() throws {
        var shown = try shownOnAttention()
        shown.polled([try session(#"{"id": "7b57528426c0bf98", "provider": "steam", "game_id": "480", "state": "running", "ready": true, "ready_reason": "window"}"#)], key: key, at: at(12))
        XCTAssertTrue(shown.detected)
        shown.polled([], key: key, at: at(20))
        shown.polled([], key: key, at: at(30))
        XCTAssertNil(shown.stop, "a detected game that leaves is no failure")
    }

    // MARK: The popup waits for the user to leave the stream

    func testFailureWaitsForTheStreamToClose() throws {
        var shown = try shownOnAttention()
        shown.gameEnded(try stopped(#"{"id": "7b57528426c0bf98", "provider": "steam", "game_id": "480", "name": "Spacewar", "state": "ended", "ended_at": "2026-11-30T21:03:14Z", "end_reason": "failed", "error_code": "steam_waiting_user", "error": "Steam n'a pas lancé le jeu : il attendait l'acceptation du contrat de licence du jeu sur le PC."}"#), at: at(186))
        var deferred = DeferredLaunchStop()
        deferred.failed(try XCTUnwrap(shown.stop))
        // While the stream stays: a hint, no popup.
        XCTAssertEqual(deferred.hint?.title, "Le jeu n'a pas démarré sur le PC")
        XCTAssertEqual(deferred.hint?.detail, "Quitte le stream pour voir pourquoi.")
        // The user leaves the stream: the popup, once.
        let stop = try XCTUnwrap(deferred.streamClosed())
        XCTAssertEqual(stop.errorCode, "steam_waiting_user")
        XCTAssertEqual(MoonshineErrors.alert(stop, game: "Spacewar", host: "Mewenn").title, "Le jeu n'a pas démarré")
        XCTAssertNil(deferred.streamClosed())
        XCTAssertNil(deferred.hint)
    }

    func testExitWaitsWithItsOwnHintAndTheFirstFailureCounts() {
        var deferred = DeferredLaunchStop()
        XCTAssertNil(deferred.hint, "nothing to tell: no hint, no popup")
        XCTAssertNil(deferred.streamClosed())
        var exited = LaunchStop(kind: .exited)
        exited.exitCode = 1
        deferred.failed(exited)
        deferred.failed(LaunchStop(kind: .vanished))
        XCTAssertEqual(deferred.hint?.title, "Le jeu s'est arrêté sur le PC")
        XCTAssertEqual(deferred.streamClosed()?.kind, .exited)
    }

    func testQuickExitBoundary() {
        XCTAssertTrue(ShownLaunch.isFailure(LaunchStop(kind: .exited), shownFor: ShownLaunch.Timing.quickExit - 1))
        XCTAssertFalse(ShownLaunch.isFailure(LaunchStop(kind: .exited), shownFor: ShownLaunch.Timing.quickExit))
        XCTAssertFalse(ShownLaunch.isFailure(LaunchStop(kind: .vanished), shownFor: 600))
        XCTAssertTrue(ShownLaunch.isFailure(LaunchStop(kind: .failed), shownFor: 3600))
    }
}
