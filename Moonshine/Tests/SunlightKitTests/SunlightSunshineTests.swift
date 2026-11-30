import XCTest
@testable import SunlightKit

/// "Redémarrer Sunshine" ("sunshine_restart"): GET /v1/sunshine, POST
/// /v1/sunshine/restart and its errors, events, and the flow.
final class SunlightSunshineTests: XCTestCase {
    private func status(_ json: String) throws -> SunlightSunshineStatus {
        try SunlightJSON.decoder().decode(SunlightSunshineStatus.self, from: Data(json.utf8))
    }

    private func event(_ type: String, _ data: String) -> SunlightEvent {
        SunlightEvent.decode(SSEMessage(event: "message",
                                        data: #"{"id": 7, "type": "\#(type)", "time": "2026-11-30T15:52:00Z", "data": \#(data)}"#, id: "7"))
    }

    func testDecodesEachState() throws {
        let ok = try status(#"{"state":"ok","reason":"Sunshine répond.","reason_code":"ok","can_restart":true}"#)
        XCTAssertEqual(ok.state, .ok)
        XCTAssertTrue(ok.canRestart)
        XCTAssertFalse(ok.isTrouble)

        let unhealthy = try status("""
        {"state":"unhealthy","reason":"Sunshine renvoie des réponses vides (exception interne).","reason_code":"empty_replies",
         "last_error_at":"2026-11-30T15:50:41.123456789Z","can_restart":false,
         "busy_reason":"Un stream est en cours depuis l'iPad.","busy_code":"streaming"}
        """)
        XCTAssertEqual(unhealthy.state, .unhealthy)
        XCTAssertTrue(unhealthy.isTrouble)
        XCTAssertEqual(unhealthy.reasonCode, "empty_replies")
        XCTAssertNotNil(unhealthy.lastErrorAt)
        XCTAssertEqual(unhealthy.busyReason, "Un stream est en cours depuis l'iPad.")
        XCTAssertEqual(unhealthy.busyCode, "streaming")
        XCTAssertEqual(unhealthy.label, "Ne répond plus correctement")

        XCTAssertEqual(try status(#"{"state":"down","can_restart":true}"#).state, .down)
        XCTAssertEqual(try status(#"{"state":"restarting","can_restart":false}"#).state, .restarting)
        let odd = try status(#"{"state":"sleeping"}"#)
        XCTAssertEqual(odd.state, .other("sleeping"))
        XCTAssertFalse(odd.canRestart, "missing can_restart: no button")
    }

    func testEvents() {
        guard case .sunshineStatus(let s) = event("sunshine.status", #"{"state":"unhealthy","reason":"x","reason_code":"y","can_restart":true}"#) else {
            return XCTFail()
        }
        XCTAssertEqual(s.state, .unhealthy)
        XCTAssertTrue(s.canRestart)
        guard case .sunshineRestarted(let ok) = event("sunshine.restarted", #"{"ok":true}"#) else { return XCTFail() }
        XCTAssertEqual(ok, SunlightSunshineRestarted(ok: true))
        guard case .sunshineRestarted(let bad) = event("sunshine.restarted", #"{"ok":false,"error":"Sunshine ne démarre pas."}"#) else {
            return XCTFail()
        }
        XCTAssertEqual(bad.error, "Sunshine ne démarre pas.")
    }

    func testBlocker() {
        XCTAssertEqual(SunshineRestartFlow.blocker(status: nil, streaming: true), "Un stream est en cours sur cet appareil.")
        XCTAssertNil(SunshineRestartFlow.blocker(status: nil, streaming: false))
        XCTAssertNil(SunshineRestartFlow.blocker(status: SunlightSunshineStatus(state: .unhealthy), streaming: false))
        XCTAssertEqual(SunshineRestartFlow.blocker(status: SunlightSunshineStatus(state: .ok, canRestart: false, busyReason: "Un jeu tourne."),
                                                   streaming: false), "Un jeu tourne.")
        XCTAssertEqual(SunshineRestartFlow.blocker(status: SunlightSunshineStatus(state: .restarting, canRestart: false), streaming: false),
                       "Sunshine redémarre déjà.")
    }

    func testHappyPath() {
        var flow = SunshineRestartFlow()
        flow.ask()
        XCTAssertEqual(flow.phase, .confirming)
        flow.start()
        XCTAssertTrue(flow.isBusy)
        flow.dismiss()
        XCTAssertEqual(flow.phase, .restarting, "cannot dismiss while it runs")
        flow.restarted(SunlightSunshineRestarted(ok: true))
        XCTAssertEqual(flow.phase, .succeeded)
    }

    func testStatusOkEndsTheRestart() {
        var flow = SunshineRestartFlow()
        flow.start()
        flow.status(SunlightSunshineStatus(state: .restarting))
        XCTAssertEqual(flow.phase, .restarting)
        flow.status(SunlightSunshineStatus(state: .ok))
        XCTAssertEqual(flow.phase, .succeeded)
    }

    func testRestartedWithError() {
        var flow = SunshineRestartFlow()
        flow.start()
        flow.restarted(SunlightSunshineRestarted(ok: false, error: "Sunshine ne démarre pas."))
        XCTAssertEqual(flow.phase, .failed("Sunshine ne démarre pas."))
    }

    func testSomeoneElsesRestartShowsNothing() {
        var flow = SunshineRestartFlow()
        flow.restarted(SunlightSunshineRestarted(ok: true))
        XCTAssertEqual(flow.phase, .idle)
        flow.status(SunlightSunshineStatus(state: .ok))
        XCTAssertEqual(flow.phase, .idle)
    }

    func testErrorCodes() throws {
        func refused(_ status: Int, _ body: String) throws -> SunshineRestartFlow.Phase {
            var flow = SunshineRestartFlow()
            flow.start()
            flow.refused(try XCTUnwrap(SunlightError(status: status, body: Data(body.utf8))))
            return flow.phase
        }
        XCTAssertEqual(try refused(409, #"{"error":{"code":"sunshine_busy","message":"Un stream est en cours depuis l'iPad."}}"#),
                       .failed("Un stream est en cours depuis l'iPad."))
        XCTAssertEqual(try refused(409, #"{"error":{"code":"sunshine_restarting","message":"x"}}"#), .restarting)
        XCTAssertEqual(try refused(501, #"{"error":{"code":"not_supported","message":"x"}}"#),
                       .failed("Sunlight ne sait pas redémarrer Sunshine sur ce PC."))
        XCTAssertEqual(try refused(404, #"{"error":{"code":"not_found","message":"x"}}"#),
                       .failed("Mets Sunlight à jour sur le PC pour redémarrer Sunshine."))
        var flow = SunshineRestartFlow()
        flow.start()
        flow.refused(SunlightError.transport("offline"))
        XCTAssertEqual(flow.phase, .failed("offline"))
    }

    func testPollingAndGivingUp() {
        var flow = SunshineRestartFlow()
        let t0 = Date()
        flow.start(at: t0)
        XCTAssertFalse(flow.shouldPoll(now: t0.addingTimeInterval(2), lastPoll: nil))
        XCTAssertTrue(flow.shouldPoll(now: t0.addingTimeInterval(9), lastPoll: nil))
        XCTAssertFalse(flow.shouldPoll(now: t0.addingTimeInterval(10), lastPoll: t0.addingTimeInterval(9)))
        flow.tick(now: t0.addingTimeInterval(30))
        XCTAssertEqual(flow.phase, .restarting)
        flow.tick(now: t0.addingTimeInterval(91))
        guard case .failed = flow.phase else { return XCTFail() }
    }
}
