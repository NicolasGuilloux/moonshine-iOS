import XCTest
@testable import SunlightKit

final class SunlightPairingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func start(_ fingerprint: String? = "AA:BB") -> SunlightPairStart {
        SunlightPairStart(pairID: "p1", expiresAt: now.addingTimeInterval(300), fingerprint: fingerprint)
    }

    func testPIN() {
        for length in [1, 4, 6, 12] {
            let pin = SunlightPairingMachine.makePIN(length: length)
            XCTAssertEqual(pin.count, min(max(length, 4), 8))
            XCTAssertTrue(pin.allSatisfy(\.isNumber))
        }
    }

    func testHappyPath() {
        var machine = SunlightPairingMachine(expectedFingerprint: "aabb")
        machine.start(pin: "1234")
        XCTAssertEqual(machine.phase, .starting(pin: "1234"))
        XCTAssertFalse(machine.shouldPoll)
        machine.started(start(), now: now)
        XCTAssertEqual(machine.phase, .waiting(pin: "1234", pairID: "p1", expiresAt: now.addingTimeInterval(300)))
        XCTAssertTrue(machine.shouldPoll)
        XCTAssertEqual(machine.pairID, "p1")

        machine.polled(SunlightPairStatus(status: "pending"))
        XCTAssertTrue(machine.shouldPoll)
        machine.polled(SunlightPairStatus(status: "approved", token: "tok", clientID: "c1", serverID: "s", fingerprint: "AABB"))
        XCTAssertEqual(machine.phase, .approved(token: "tok", fingerprint: "aabb", clientID: "c1"))
        XCTAssertFalse(machine.shouldPoll)
    }

    func testFingerprintLearnedFromStart() {
        var machine = SunlightPairingMachine()
        machine.start(pin: "0000")
        machine.started(start("CC"), now: now)
        XCTAssertEqual(machine.expectedFingerprint, "cc")
        machine.polled(SunlightPairStatus(status: "approved", token: "tok", fingerprint: nil))
        XCTAssertEqual(machine.phase, .approved(token: "tok", fingerprint: "cc", clientID: nil))
    }

    func testFingerprintMismatchFails() {
        var machine = SunlightPairingMachine(expectedFingerprint: "aabb")
        machine.start(pin: "1234")
        machine.started(start("ffff"), now: now)
        guard case .failed = machine.phase else { return XCTFail("\(machine.phase)") }

        var second = SunlightPairingMachine(expectedFingerprint: "aabb")
        second.start(pin: "1234")
        second.started(start(), now: now)
        second.polled(SunlightPairStatus(status: "approved", token: "tok", fingerprint: "ffff"))
        guard case .failed = second.phase else { return XCTFail("\(second.phase)") }
    }

    func testApprovedWithoutTokenFails() {
        var machine = SunlightPairingMachine()
        machine.start(pin: "1234")
        machine.started(start(), now: now)
        machine.polled(SunlightPairStatus(status: "approved", token: nil))
        guard case .failed = machine.phase else { return XCTFail() }
    }

    func testExpiry() {
        var machine = SunlightPairingMachine()
        machine.start(pin: "1234")
        machine.started(start(), now: now)
        machine.tick(now: now.addingTimeInterval(299))
        XCTAssertTrue(machine.shouldPoll)
        machine.tick(now: now.addingTimeInterval(301))
        XCTAssertEqual(machine.phase, .expired)
    }

    func testUnreadableExpiryUsesDefaultLifetime() {
        var machine = SunlightPairingMachine()
        machine.start(pin: "1234")
        machine.started(SunlightPairStart(pairID: "p", expiresAt: .distantPast, fingerprint: nil), now: now)
        XCTAssertEqual(machine.phase, .waiting(pin: "1234", pairID: "p", expiresAt: now.addingTimeInterval(SunlightPairingMachine.defaultLifetime)))
    }

    func test404WhileWaitingMeansExpiredOrRejected() {
        var machine = SunlightPairingMachine()
        machine.start(pin: "1234")
        machine.started(start(), now: now)
        machine.failed(SunlightError.http(status: 404, code: "not_found", message: nil))
        XCTAssertEqual(machine.phase, .expired)
    }

    private func waiting() -> SunlightPairingMachine {
        var machine = SunlightPairingMachine()
        machine.start(pin: "1234")
        machine.started(start(), now: now)
        return machine
    }

    private func gone(_ code: String) -> Error {
        SunlightError(status: 404, body: Data(#"{"error": {"code": "\#(code)", "message": "pairing request gone"}}"#.utf8))!
    }

    func testDeniedOnThePC() {
        var machine = waiting()
        machine.failed(gone("pair_denied"))
        XCTAssertEqual(machine.phase, .denied)
        XCTAssertTrue(machine.phase.isFinished)
        XCTAssertFalse(machine.shouldPoll)
        XCTAssertNil(machine.phase.pin)
    }

    func testExpiredOnThePC() {
        var machine = waiting()
        machine.failed(gone("pair_expired"))
        XCTAssertEqual(machine.phase, .expired)
    }

    func testUnknownRequest() {
        var machine = waiting()
        machine.failed(gone("pair_not_found"))
        XCTAssertEqual(machine.phase, .failed(SunlightPairingMachine.notFoundMessage))
    }

    func testOlderServersAndUnreadableBodiesMeanExpired() {
        var machine = waiting()
        machine.failed(SunlightError(status: 404, body: Data("404 page not found".utf8))!)
        XCTAssertEqual(machine.phase, .expired)
    }

    func testDenialAfterCancelIsIgnored() {
        var machine = waiting()
        machine.cancel()
        machine.failed(gone("pair_denied"))
        XCTAssertEqual(machine.phase, .idle)
    }

    func testRestartAfterDenial() {
        var machine = waiting()
        machine.failed(gone("pair_denied"))
        machine.start(pin: "5678")
        XCTAssertEqual(machine.phase, .starting(pin: "5678"))
        machine.started(start(), now: now)
        XCTAssertTrue(machine.shouldPoll)
    }

    func testTransientErrorsAreTolerated() {
        var machine = SunlightPairingMachine()
        machine.start(pin: "1234")
        machine.started(start(), now: now)
        for _ in 0..<SunlightPairingMachine.maxTransientFailures {
            machine.failed(SunlightError.transport("offline"))
            XCTAssertTrue(machine.shouldPoll)
        }
        machine.polled(SunlightPairStatus(status: "pending"))   // resets the count
        for _ in 0..<SunlightPairingMachine.maxTransientFailures { machine.failed(SunlightError.transport("offline")) }
        XCTAssertTrue(machine.shouldPoll)
        machine.failed(SunlightError.transport("offline"))
        guard case .failed = machine.phase else { return XCTFail() }
    }

    func testStartErrors() {
        var machine = SunlightPairingMachine()
        machine.start(pin: "1234")
        machine.failed(SunlightError.http(status: 429, code: "too_many_requests", message: "too many"))
        guard case .failed(let message) = machine.phase else { return XCTFail() }
        XCTAssertTrue(message.contains("Trop de demandes"))
    }

    func testCancelAndLateAnswersAreIgnored() {
        var machine = SunlightPairingMachine()
        machine.start(pin: "1234")
        machine.cancel()
        machine.started(start(), now: now)
        XCTAssertEqual(machine.phase, .idle)
        machine.polled(SunlightPairStatus(status: "approved", token: "tok"))
        XCTAssertEqual(machine.phase, .idle)
    }
}

final class SunlightFormatTests: XCTestCase {
    func testFormats() {
        XCTAssertEqual(SunlightFormat.bytes(512), "512 o")
        XCTAssertEqual(SunlightFormat.bytes(2_147_483_648), "2,1 Go")
        XCTAssertEqual(SunlightFormat.bytes(11_234_567_890), "11,2 Go")
        XCTAssertEqual(SunlightFormat.speed(31_457_280), "31,5 Mo/s")
        XCTAssertEqual(SunlightFormat.duration(45), "45 s")
        XCTAssertEqual(SunlightFormat.duration(178), "3 min")
        XCTAssertEqual(SunlightFormat.duration(3900), "1 h 05")
        XCTAssertEqual(SunlightFormat.playtime(minutes: 45), "45 min")
        XCTAssertEqual(SunlightFormat.playtime(minutes: 90), "1,5 h")
        XCTAssertEqual(SunlightFormat.percent(0.505), "50 %")
        let line = SunlightFormat.progressLine(SunlightProgress(bytesDownloaded: 5_617_283_945, bytesTotal: 11_234_567_890,
                                                                percent: 50, speedBps: 31_457_280, etaSeconds: 178))
        XCTAssertEqual(line, "5,6 Go sur 11,2 Go · 31,5 Mo/s · 3 min restantes")
        XCTAssertNil(SunlightFormat.progressLine(SunlightProgress()))
    }
}
