//
//  SunlightLiveTests.swift
//  Moonshine
//
//  Runs the client against a real Sunlight server. Skipped unless these
//  are set (a throwaway server: the test pairs, denies and revokes):
//
//    SUNLIGHT_LIVE_ADDRESS  127.0.0.1:47900
//    SUNLIGHT_LIVE_BIN      the sunlight binary (admin commands, launch runner)
//    SUNLIGHT_LIVE_DATA     the server's --data-dir
//    SUNLIGHT_LIVE_SOCKET   the server's --control-socket
//    SUNLIGHT_LIVE_GAME     provider/id of an installed game whose command
//                           lasts more than 30 s (play history), e.g. custom/celeste
//    SUNLIGHT_LIVE_OTHER    provider/id of a second installed game
//

#if os(macOS)
import XCTest
@testable import SunlightKit

final class SunlightLiveTests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    /// Events and stream states, filled from the main queue.
    private final class Recorder {
        private let lock = NSLock()
        private var _events: [SunlightEvent] = []
        private var _states: [(SunlightEventStream.State, Date)] = []
        func add(_ event: SunlightEvent) { lock.lock(); _events.append(event); lock.unlock() }
        func add(_ state: SunlightEventStream.State) { lock.lock(); _states.append((state, Date())); lock.unlock() }
        var events: [SunlightEvent] { lock.lock(); defer { lock.unlock() }; return _events }
        var states: [(SunlightEventStream.State, Date)] { lock.lock(); defer { lock.unlock() }; return _states }
    }

    private func key(_ text: String?) throws -> SunlightGameKey {
        let parts = (text ?? "").split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw XCTSkip("SUNLIGHT_LIVE_GAME / SUNLIGHT_LIVE_OTHER: provider/id") }
        return SunlightGameKey(provider: parts[0], id: parts[1])
    }

    @discardableResult
    private func cli(_ args: String...) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: env["SUNLIGHT_LIVE_BIN"]!)
        process.arguments = args + ["--data-dir", env["SUNLIGHT_LIVE_DATA"]!]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    /// Polls `condition` every 100 ms for up to `seconds`.
    private func eventually(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return condition()
    }

    /// POST /v1/pair, then GET /v1/pair/{id} through the state machine
    /// until it leaves the waiting phase (or `act` settles it).
    private func pair(_ client: SunlightClient, fingerprint: String, name: String,
                      act: (String, String) throws -> Void) async throws -> SunlightPairingMachine {
        var machine = SunlightPairingMachine(expectedFingerprint: fingerprint)
        let pin = SunlightPairingMachine.makePIN()
        machine.start(pin: pin)
        machine.started(try await client.startPairing(name: name, pin: pin))
        let id = try XCTUnwrap(machine.pairID)
        try act(pin, id)
        for _ in 0..<20 where machine.shouldPoll {
            do { machine.polled(try await client.pairStatus(id: id)) } catch { machine.failed(error) }
            if machine.shouldPoll { try await Task.sleep(nanoseconds: 300_000_000) }
        }
        return machine
    }

    func testAgainstALiveServer() async throws {
        guard let address = env["SUNLIGHT_LIVE_ADDRESS"], env["SUNLIGHT_LIVE_BIN"] != nil, env["SUNLIGHT_LIVE_DATA"] != nil else {
            throw XCTSkip("Set SUNLIGHT_LIVE_* to run against a live Sunlight")
        }
        let game = try key(env["SUNLIGHT_LIVE_GAME"])
        let other = try key(env["SUNLIGHT_LIVE_OTHER"])
        let endpoint = try XCTUnwrap(SunlightEndpoint(parsing: address))

        // Info and trust on first use.
        let anonymous = SunlightClient(endpoint: endpoint, fingerprint: nil, token: nil)
        let info = try await anonymous.info()
        let fingerprint = try XCTUnwrap(normalizedFingerprint(info.fingerprint))
        XCTAssertEqual(anonymous.observedFingerprint, fingerprint, "the certificate is the one /v1/info names")
        for feature in ["pair_denied", "pair_cancel", "unpair", "marks", "activity", "libraries", "launch_options"] {
            XCTAssertTrue(info.features?.contains(feature) == true, "feature \(feature)")
        }
        let client = SunlightClient(endpoint: endpoint, fingerprint: fingerprint, token: nil)

        // Cancel: the PIN leaves the pending list, the id is then unknown.
        var cancelledID = ""
        _ = try await pair(client, fingerprint: fingerprint, name: "Live test (cancel)") { _, id in
            cancelledID = id
            XCTAssertTrue(try cli("pair", "list").contains(id))
        }
        try await client.cancelPairing(id: cancelledID)
        XCTAssertFalse(try cli("pair", "list").contains(cancelledID), "withdrawn from the PC")
        var machine = SunlightPairingMachine(expectedFingerprint: fingerprint)
        machine.start(pin: "0000")
        machine.started(SunlightPairStart(pairID: cancelledID, expiresAt: nil, fingerprint: fingerprint))
        do { machine.polled(try await client.pairStatus(id: cancelledID)) } catch { machine.failed(error) }
        XCTAssertEqual(machine.phase, .failed(SunlightPairingMachine.notFoundMessage))
        do {
            try await client.cancelPairing(id: cancelledID)
            XCTFail("a second DELETE should answer 404")
        } catch {
            guard case .http(404, "pair_not_found", _)? = error as? SunlightError else { return XCTFail("\(error)") }
        }

        // Deny on the PC.
        let denied = try await pair(client, fingerprint: fingerprint, name: "Live test (deny)") { _, id in
            try cli("pair", "deny", id)
        }
        XCTAssertEqual(denied.phase, .denied)

        // Approve on the PC.
        let approved = try await pair(client, fingerprint: fingerprint, name: "Live test") { pin, _ in
            try cli("pair", "approve", pin)
        }
        guard case .approved(let token, let fp, let clientID) = approved.phase else {
            return XCTFail("not approved: \(approved.phase)")
        }
        XCTAssertEqual(fp, fingerprint)
        let authed = SunlightClient(endpoint: endpoint, fingerprint: fingerprint, token: token)
        let me = try await authed.info()
        XCTAssertEqual(me.paired, true)

        // Live events.
        let recorder = Recorder()
        let stream = authed.events(onEvent: { recorder.add($0) }, onState: { recorder.add($0) })
        defer { stream.stop() }
        let opened = await eventually(5) { recorder.states.contains { $0.0 == .open } }
        XCTAssertTrue(opened, "event stream open")

        let games = try await authed.games()
        XCTAssertTrue(games.contains { $0.key == game && $0.isInstalled }, "\(game) installed")

        // Favorites and hidden games.
        let favorite = try await authed.setFavorite(game, true)
        XCTAssertEqual(favorite.favorite, true)
        let markEvent = await eventually(3) { recorder.events.contains { if case .marksUpdated(let m) = $0 { return m.key == game && m.favorite == true }; return false } }
        XCTAssertTrue(markEvent, "marks.updated")
        let detail = try await authed.game(game, language: "fr", details: false)
        XCTAssertEqual(detail.favorite, true)
        let hidden = try await authed.setHidden(game, true)
        XCTAssertEqual(hidden.hidden, true)
        let listed = try await authed.games()
        XCTAssertEqual(listed.first { $0.key == game }?.hidden, true)
        let shown = try await authed.setHidden(game, false)
        XCTAssertNotEqual(shown.hidden, true)
        let unfavorite = try await authed.setFavorite(game, false)
        XCTAssertNotEqual(unfavorite.favorite, true)

        // Disk space.
        let libraries = try await authed.libraries()
        XCTAssertFalse(libraries.libraries?.isEmpty ?? true, "libraries")
        XCTAssertFalse(libraries.disks?.isEmpty ?? true, "disks")
        XCTAssertNotNil(libraries.libraries?.first?.diskID)

        // Launch options: queue with a timeout, then give up.
        let queued = try await authed.launch(other, timeoutSeconds: 30)
        XCTAssertEqual(queued.pending?.key, other)
        XCTAssertNotNil(queued.sunshineApp)
        XCTAssertEqual(queued.running ?? [], [])
        try await authed.cancelLaunch(other)
        let cancelEvent = await eventually(3) { recorder.events.contains { if case .launchCancelled(let l) = $0 { return l.key == other }; return false } }
        XCTAssertTrue(cancelEvent, "game.launch_cancelled")
        do {
            try await authed.cancelLaunch(other)
            XCTFail("nothing queued any more")
        } catch {
            guard case .http(409, "not_pending", _)? = error as? SunlightError else { return XCTFail("\(error)") }
        }

        // Play history: run the queued game like Sunshine would, 30 s or more.
        _ = try await authed.launch(game, timeoutSeconds: 30)
        let runner = Process()
        runner.executableURL = URL(fileURLWithPath: env["SUNLIGHT_LIVE_BIN"]!)
        runner.arguments = ["launch"] + (env["SUNLIGHT_LIVE_SOCKET"].map { ["--control-socket", $0] } ?? [])
        runner.standardOutput = FileHandle.nullDevice
        runner.standardError = FileHandle.nullDevice
        try runner.run()
        let started = await eventually(10) { recorder.events.contains { if case .session("game.started", let s) = $0 { return s.key == game }; return false } }
        XCTAssertTrue(started, "game.started")
        // While it runs, another launch lists it in `running`.
        let second = try await authed.launch(other, timeoutSeconds: 30)
        XCTAssertTrue(second.running?.contains { $0.key == game } == true, "running lists \(game)")
        try await authed.cancelLaunch(other)
        let played = await eventually(60) { recorder.events.contains { if case .activityUpdated(let a) = $0 { return a.key == game }; return false } }
        XCTAssertTrue(played, "activity.updated")
        runner.waitUntilExit()
        let activity = try await authed.game(game, language: "fr", details: false).activity
        XCTAssertGreaterThanOrEqual(activity?.sessions ?? 0, 1)
        XCTAssertGreaterThanOrEqual(activity?.lastSessionSeconds ?? 0, 30)

        // Revoking the device closes the stream; the reconnect gets a 401.
        let revokedAt = Date()
        try cli("clients", "revoke", try XCTUnwrap(clientID))
        let unauthorized = await eventually(5) { recorder.states.contains { $0.0 == .unauthorized } }
        XCTAssertTrue(unauthorized, "401 on the event stream")
        if let at = recorder.states.first(where: { $0.0 == .unauthorized })?.1 {
            XCTAssertLessThan(at.timeIntervalSince(revokedAt), 2, "seen at once")
            print("live: revocation seen after \(String(format: "%.2f", at.timeIntervalSince(revokedAt))) s")
        }
        do {
            _ = try await authed.games()
            XCTFail("the revoked token still works")
        } catch {
            XCTAssertEqual(error as? SunlightError, .unauthorized)
        }
    }
}
#endif
