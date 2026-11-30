import XCTest
@testable import SunlightKit

final class SunlightEventsTests: XCTestCase {
    func testParserHandlesSplitChunksCommentsAndCRLF() {
        var parser = SSEParser()
        let stream = "retry: 3000\n\n: ping\n\nid: 7\r\nevent: library.changed\r\ndata: {\"id\":7,\"type\":\"library.changed\"}\r\n\r\n"
        let bytes = Array(stream.utf8)
        var messages: [SSEMessage] = []
        // Feed one byte at a time: lines must survive any cut.
        for byte in bytes { messages += parser.feed(Data([byte])) }
        XCTAssertEqual(messages, [SSEMessage(event: "library.changed", data: #"{"id":7,"type":"library.changed"}"#, id: "7")])
        XCTAssertEqual(parser.retryMilliseconds, 3000)
        XCTAssertEqual(parser.lastEventID, "7")
    }

    func testMultilineDataAndDefaultEvent() {
        var parser = SSEParser()
        let messages = parser.feed(Data("data: a\ndata:b\n\ndata\n\n".utf8))
        XCTAssertEqual(messages.map(\.data), ["a\nb", ""])
        XCTAssertEqual(messages.first?.event, "message")
    }

    func testIncompleteMessageIsHeld() {
        var parser = SSEParser()
        XCTAssertTrue(parser.feed(Data("event: x\ndata: 1\n".utf8)).isEmpty)
        XCTAssertEqual(parser.feed(Data("\n".utf8)).count, 1)
    }

    private func event(_ type: String, _ data: String) -> SunlightEvent {
        SunlightEvent.decode(SSEMessage(event: type, data: #"{"id": 1, "type": "\#(type)", "time": "2026-11-28T10:00:00.123Z", "data": \#(data)}"#, id: "1"))
    }

    func testSnapshot() {
        let e = event("snapshot", """
        {"downloads": [{"provider": "steam", "id": "1145360", "name": "Hades", "state": "downloading",
                        "progress": {"bytes_downloaded": 1, "bytes_total": 4, "percent": 25, "speed_bps": 10},
                        "updated_at": "2026-11-28T10:00:00Z"}],
         "sessions": []}
        """)
        guard case .snapshot(let snapshot) = e else { return XCTFail("\(e)") }
        XCTAssertEqual(snapshot.downloads?.first?.state, .downloading)
        XCTAssertEqual(snapshot.downloads?.first?.progress?.fraction ?? 0, 0.25, accuracy: 0.001)
    }

    func testDownloadEvents() {
        let download = #"{"provider": "steam", "id": "1", "name": "A", "state": "install_requested", "progress": {"bytes_downloaded": 0, "bytes_total": 0, "percent": 0, "speed_bps": 0}, "updated_at": "2026-11-28T10:00:00Z", "hint": "Confirm on the PC"}"#
        guard case .installAttention(let d) = event("install.attention", download) else { return XCTFail() }
        XCTAssertEqual(d.hint, "Confirm on the PC")
        XCTAssertEqual(d.state, .installRequested)
        guard case .downloadProgress = event("download.progress", download) else { return XCTFail() }
        guard case .installRequested = event("install.requested", download) else { return XCTFail() }

        guard case .downloadState(let change) = event("download.state", #"{"provider": "steam", "id": "1", "name": "A", "from": "queued", "to": "downloading"}"#) else { return XCTFail() }
        XCTAssertEqual(change.from, .queued)
        XCTAssertEqual(change.to, .downloading)
    }

    func testGameRefEvents() {
        let ref = #"{"provider": "steam", "id": "1", "name": "A"}"#
        XCTAssertEqual(event("install.finished", ref), .installFinished(SunlightGameRef(provider: "steam", id: "1", name: "A")))
        XCTAssertEqual(event("install.expired", ref), .installExpired(SunlightGameRef(provider: "steam", id: "1", name: "A")))
        XCTAssertEqual(event("install.cancelled", ref), .installCancelled(SunlightGameRef(provider: "steam", id: "1", name: "A")))
        XCTAssertEqual(event("uninstall.finished", ref), .uninstallFinished(SunlightGameRef(provider: "steam", id: "1", name: "A")))
        XCTAssertEqual(event("metadata.updated", #"{"provider": "steam", "id": "1"}"#), .metadataUpdated(SunlightGameRef(provider: "steam", id: "1", name: nil)))
        guard case .artworkUpdated(let art) = event("artwork.updated", #"{"provider": "steam", "id": "1", "name": "A", "artwork": {"portrait": "p"}}"#) else { return XCTFail() }
        XCTAssertEqual(art.artwork?.portrait, "p")
    }

    func testLibraryChangedWithoutData() {
        let e = SunlightEvent.decode(SSEMessage(event: "library.changed", data: #"{"id": 3, "type": "library.changed", "time": "2026-11-28T10:00:00Z"}"#, id: "3"))
        XCTAssertEqual(e, .libraryChanged)
    }

    func testSessionEvents() {
        let session = #"{"id": "s", "provider": "steam", "game_id": "570", "name": "Dota 2", "state": "running", "started_at": "2026-11-28T10:00:00Z", "stream": {}}"#
        guard case .session(let type, let s) = event("game.started", session) else { return XCTFail() }
        XCTAssertEqual(type, "game.started")
        XCTAssertEqual(s.gameID, "570")
        guard case .launchRequested(let p) = event("game.launch_requested", #"{"provider": "steam", "game_id": "570", "name": "Dota 2", "requested_at": "2026-11-28T10:00:00Z", "expires_at": "2026-11-28T10:02:00Z"}"#) else { return XCTFail() }
        XCTAssertEqual(p.gameID, "570")
    }

    func testGameReady() {
        // Session fields, as game.started, plus the reason ("game_ready").
        let ready = #"{"id": "s1", "provider": "steam", "game_id": "570", "name": "Dota 2", "state": "running", "ready": true, "ready_at": "2026-11-28T10:00:30Z", "ready_reason": "fullscreen", "reason": "fullscreen"}"#
        guard case .gameReady(let r) = event("game.ready", ready) else { return XCTFail() }
        XCTAssertEqual(r, SunlightGameReady(sessionID: "s1", provider: "steam", gameID: "570", name: "Dota 2", reason: "fullscreen"))
        XCTAssertEqual(r.key, SunlightGameKey(provider: "steam", id: "570"))
        // Only ready_reason, or only `id` for the game.
        guard case .gameReady(let r2) = event("game.ready", #"{"provider": "system", "id": "desktop", "ready_reason": "immediate"}"#) else { return XCTFail() }
        XCTAssertEqual(r2.key, SunlightGameKey(provider: "system", id: "desktop"))
        XCTAssertNil(r2.sessionID)
        XCTAssertEqual(r2.reason, "immediate")
        XCTAssertEqual(event("game.ready", #"{"provider": "steam"}"#), .other(type: "game.ready"))
    }

    /// Payloads as Sunlight 2d976a2 sends them (README "Detection details"),
    /// from runs on Mewenn.
    func testGameReadyDetectionFullscreen() {
        let json = """
        {"id": "a1", "provider": "steam", "game_id": "1030300", "name": "Hollow Knight: Silksong", "state": "running",
         "started_at": "2026-11-30T09:00:00Z", "ready": true, "ready_at": "2026-11-30T09:00:36Z", "ready_reason": "fullscreen",
         "detection": {"match": "any", "elapsed_ms": 36001,
                       "probes": [{"type": "fullscreen", "matched": true, "checks": 36, "state": "fullscreen"}]},
         "reason": "fullscreen"}
        """
        guard case .gameReady(let r) = event("game.ready", json) else { return XCTFail() }
        XCTAssertEqual(r.reason, "fullscreen")
        XCTAssertEqual(r.detection, SunlightReadyDetection(match: "any", elapsedMs: 36001, probes: [
            .init(type: "fullscreen", matched: true, checks: 36, state: "fullscreen")]))
        XCTAssertEqual(r.detection?.matchedProbe(reason: r.reason)?.type, "fullscreen")
        XCTAssertEqual(SunlightFormat.readyTitle(reason: r.reason, detection: r.detection), "Fenêtre plein écran détectée")
    }

    func testGameReadyDetectionImage() {
        let json = """
        {"id": "a2", "provider": "steam", "game_id": "1030300", "name": "Hollow Knight: Silksong", "state": "running",
         "ready": true, "ready_reason": "image",
         "detection": {"match": "any", "elapsed_ms": 39012,
                       "probes": [{"type": "fullscreen", "matched": false, "checks": 39, "state": "shown"},
                                  {"type": "image", "matched": true, "checks": 20, "score": 0.987, "best_score": 0.987, "threshold": 0.9}]},
         "reason": "image"}
        """
        guard case .gameReady(let r) = event("game.ready", json) else { return XCTFail() }
        let probe = r.detection?.matchedProbe(reason: "image")
        XCTAssertEqual(probe, .init(type: "image", matched: true, checks: 20, score: 0.987, bestScore: 0.987, threshold: 0.9))
        XCTAssertEqual(SunlightFormat.readyTitle(reason: r.reason, detection: r.detection), "Écran du jeu reconnu (0,99 / 0,90)")
    }

    func testGameReadyDetectionTimeoutExplainsItself() {
        let json = """
        {"id": "a3", "provider": "custom", "game_id": "the-legend-of-zelda-ocarina-of-time", "name": "Zelda", "state": "running",
         "ready": true, "ready_reason": "timeout",
         "detection": {"match": "any", "elapsed_ms": 45003, "error": "no display",
                       "probes": [{"type": "fullscreen", "matched": false, "checks": 45, "state": "none"},
                                  {"type": "image", "matched": false, "checks": 0, "error": "no display"},
                                  {"type": "image", "matched": false, "checks": 22, "score": 0.41, "best_score": 0.62, "threshold": 0.9},
                                  {"type": "log", "matched": false, "checks": 45, "error": "open /games/longshot.log: no such file"},
                                  {"matched": true}]},
         "reason": "timeout"}
        """
        guard case .gameReady(let r) = event("game.ready", json) else { return XCTFail() }
        XCTAssertEqual(r.reason, "timeout")
        XCTAssertFalse(StreamReveal.isDetection(r.reason))
        // A probe without a type is skipped, not the event.
        XCTAssertEqual(r.detection?.probes.count, 4)
        XCTAssertNil(r.detection?.matchedProbe(reason: r.reason))
        XCTAssertEqual(r.detection?.error, "no display")
        XCTAssertEqual(SunlightFormat.notReadyDetails(r.detection),
                       "Plein écran : aucune fenêtre · Image : no display · Image : meilleur score 0,62 / 0,90 · Journal : open /games/longshot.log: no such file")
    }

    func testGameReadyDetectionLenient() {
        // Not an object: ignored, the event stays.
        guard case .gameReady(let r) = event("game.ready", #"{"id": "s", "provider": "steam", "game_id": "570", "reason": "window", "detection": "window"}"#) else { return XCTFail() }
        XCTAssertEqual(r.reason, "window")
        XCTAssertEqual(r.detection?.probes ?? [], [])
        // Odd fields: a missing `matched` is false, a float elapsed_ms is read.
        guard case .gameReady(let r2) = event("game.ready", #"{"id": "s", "provider": "steam", "game_id": "570", "reason": "log", "detection": {"elapsed_ms": 49000.5, "probes": [{"type": "log"}, {"type": "log", "matched": true, "checks": "x"}]}}"#) else { return XCTFail() }
        XCTAssertEqual(r2.detection?.elapsedMs, 49000)
        XCTAssertEqual(r2.detection?.probes.map(\.matched), [false, true])
        XCTAssertNil(r2.detection?.probes.last?.checks)
        XCTAssertEqual(SunlightFormat.readyTitle(reason: r2.reason, detection: r2.detection), "Signal du jeu détecté (journal)")
        // Without detection, the reason names the step.
        XCTAssertEqual(SunlightFormat.readyTitle(reason: "window", detection: nil), "Fenêtre du jeu détectée")
        XCTAssertEqual(SunlightFormat.readyTitle(reason: "neural", detection: nil), "Jeu détecté")
        XCTAssertNil(SunlightFormat.notReadyDetails(nil))
    }

    func testSessionReadyFields() throws {
        let json = """
        {"sessions": [{"id": "s1", "provider": "steam", "game_id": "570", "state": "running", "ready": true, "ready_at": "2026-11-28T10:00:30Z", "ready_reason": "timeout",
                       "detection": {"match": "any", "elapsed_ms": 45000, "probes": [{"type": "log", "matched": false, "checks": 45}]}},
                      {"id": "s2", "provider": "steam", "game_id": "620", "state": "starting"}]}
        """
        let list = try SunlightJSON.decoder().decode(SunlightSessionsResponse.self, from: Data(json.utf8)).sessions ?? []
        XCTAssertEqual(list.first?.ready, true)
        XCTAssertEqual(list.first?.readyReason, "timeout")
        XCTAssertNotNil(list.first?.readyAt)
        // The session carries the detection too.
        XCTAssertEqual(list.first?.detection?.probes.first?.type, "log")
        // Older servers: no ready fields.
        XCTAssertNil(list.last?.ready)
        XCTAssertNil(list.last?.readyReason)
    }

    func testUnknownAndBrokenEvents() {
        XCTAssertEqual(event("pairing.requested", #"{"id": "p", "name": "iPad", "expires_at": "2026-11-28T10:05:00Z"}"#), .other(type: "pairing.requested"))
        XCTAssertEqual(event("something.new", "{}"), .other(type: "something.new"))
        XCTAssertEqual(event("install.finished", #""not an object""#), .other(type: "install.finished"))
        // No `event:` line: the type comes from the JSON.
        let e = SunlightEvent.decode(SSEMessage(event: "message", data: #"{"type": "library.changed"}"#, id: nil))
        XCTAssertEqual(e, .libraryChanged)
    }

    func testActivityAndMarksEvents() {
        let activity = event("activity.updated", """
        {"provider": "steam", "id": "570", "name": "Dota 2",
         "activity": {"last_played": "2026-11-28T21:40:00Z", "last_session_seconds": 5400, "total_seconds": 72000, "sessions": 14},
         "session": {"session_id": "40a478e645e7bc6f", "provider": "steam", "game_id": "570", "seconds": 5400, "end_reason": "exited"}}
        """)
        guard case .activityUpdated(let update) = activity else { return XCTFail("\(activity)") }
        XCTAssertEqual(update.key, SunlightGameKey(provider: "steam", id: "570"))
        XCTAssertEqual(update.activity?.sessions, 14)

        let marks = event("marks.updated", #"{"provider": "steam", "id": "570", "name": "Dota 2", "favorite": true, "hidden": false}"#)
        XCTAssertEqual(marks, .marksUpdated(SunlightMarks(provider: "steam", id: "570", name: "Dota 2", favorite: true, hidden: false)))

        let cancelled = event("game.launch_cancelled", #"{"provider": "steam", "game_id": "570", "name": "Dota 2", "queued_at": "2026-11-28T10:00:00Z"}"#)
        XCTAssertEqual(cancelled, .launchCancelled(SunlightPendingLaunch(provider: "steam", gameID: "570", name: "Dota 2", expiresAt: nil)))

        // Unknown events are kept as "other", and the stream goes on.
        XCTAssertEqual(event("game.launch_postponed", #"{"provider": "steam"}"#), .other(type: "game.launch_postponed"))
    }
}
