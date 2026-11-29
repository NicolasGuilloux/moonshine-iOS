import XCTest
@testable import SunlightKit

/// Finding Sunlight at a paired PC's addresses, without Bonjour.
final class SunlightProbeTests: XCTestCase {
    private let der = Data("Sunshine certificate DER".utf8)
    private var fingerprint: String { SunlightAuth.fingerprint(ofDER: der) }

    private func host(paired: Bool = true, cert: Data? = nil, addresses: [String?] = ["192.168.1.20"],
                      manual: SunlightEndpoint? = nil) -> SunlightProbeHost {
        SunlightProbeHost(uuid: "0B3C-11AA", paired: paired, serverCert: cert ?? der, addresses: addresses, manualEndpoint: manual)
    }

    private func info(fingerprint: String?, sunshineID: String? = nil) -> SunlightInfo {
        SunlightInfo(name: "PC", id: "s1", fingerprint: fingerprint, sunshineID: sunshineID, features: ["sunshine_pairing"])
    }

    // MARK: Candidates

    func testCandidateAddressesFromAHost() {
        // Active, local, external, IPv6, manual; ports dropped (Sunshine's),
        // duplicates and empty values skipped.
        let h = host(addresses: ["192.168.1.20:47989", "192.168.1.20", "203.0.113.7", "[fe80::1%en0]:47989", nil, "PC.lan", ""])
        XCTAssertEqual(SunlightProbe.candidates(for: h), [
            SunlightEndpoint(host: "192.168.1.20"), SunlightEndpoint(host: "203.0.113.7"),
            SunlightEndpoint(host: "fe80::1%en0"), SunlightEndpoint(host: "pc.lan"),
        ])
        XCTAssertTrue(SunlightProbe.candidates(for: h).allSatisfy { $0.port == 47900 })
    }

    func testAManualAddressWithItsPortComesFirst() {
        let manual = SunlightEndpoint(host: "10.0.0.5", port: 48000)
        XCTAssertEqual(SunlightProbe.candidates(for: host(manual: manual)).first, manual)
        XCTAssertEqual(SunlightProbe.candidates(for: host(manual: manual)).count, 2)
    }

    // MARK: Acceptance

    func testAcceptedWhenItServesThePinnedCertificate() {
        XCTAssertTrue(SunlightProbe.accepts(info(fingerprint: fingerprint), observedFingerprint: fingerprint, host: host()))
        // Same id, other case.
        XCTAssertTrue(SunlightProbe.accepts(info(fingerprint: fingerprint, sunshineID: "0b3c-11aa"),
                                            observedFingerprint: fingerprint, host: host()))
    }

    func testAnotherSunshineIdIsRejected() {
        XCTAssertFalse(SunlightProbe.accepts(info(fingerprint: fingerprint, sunshineID: "OTHER"),
                                             observedFingerprint: fingerprint, host: host()))
    }

    func testADifferentCertificateIsRejected() {
        let other = String(repeating: "ab", count: 32)
        // Its own certificate (Sunshine's not readable), or another PC.
        XCTAssertFalse(SunlightProbe.accepts(info(fingerprint: other), observedFingerprint: other, host: host()))
        // Names the right one but serves another.
        XCTAssertFalse(SunlightProbe.accepts(info(fingerprint: fingerprint), observedFingerprint: other, host: host()))
        XCTAssertFalse(SunlightProbe.accepts(info(fingerprint: nil), observedFingerprint: fingerprint, host: host()))
    }

    // MARK: Which hosts

    func testNoProbeForUnpairedHosts() async {
        XCTAssertFalse(SunlightProbe.shouldProbe(host(paired: false)))
        // Paired but no pinned certificate: nothing to recognize it by.
        XCTAssertFalse(SunlightProbe.shouldProbe(host(cert: Data())))
        XCTAssertTrue(SunlightProbe.shouldProbe(host()))
        let asked = Counter()
        let found = await SunlightProbe.find(host(paired: false)) { _, _ in asked.add(); return nil }
        XCTAssertNil(found)
        XCTAssertEqual(asked.value, 0, "nothing sent for an unpaired host")
    }

    // MARK: Probing

    func testEveryAddressIsAskedAndTheMatchingOneWins() async {
        let h = host(addresses: ["192.168.1.20", "10.8.0.2", "fe80::1"])
        let asked = Counter()
        let found = await SunlightProbe.find(h) { endpoint, expected in
            asked.add()
            XCTAssertEqual(expected, self.fingerprint, "pinned to the expected certificate")
            guard endpoint.host == "10.8.0.2" else { return nil }
            return (self.info(fingerprint: self.fingerprint, sunshineID: "0B3C-11AA"), self.fingerprint)
        }
        XCTAssertEqual(found?.endpoint, SunlightEndpoint(host: "10.8.0.2"))
        XCTAssertEqual(asked.value, 3)
    }

    func testFallbackWhenNothingAnswers() async {
        // Silence everywhere: nil within the timeout, not after the hang.
        let start = Date()
        let found = await SunlightProbe.find(host(addresses: ["192.168.1.20", "10.8.0.2"]), timeout: 0.3) { _, _ in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            return nil
        }
        XCTAssertNil(found)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        // Only another machine answers.
        let other = String(repeating: "cd", count: 32)
        let wrong = await SunlightProbe.find(host()) { _, _ in (self.info(fingerprint: other), other) }
        XCTAssertNil(wrong)
    }

    func testBackoffAfterThreeFailures() {
        var backoff = SunlightProbeBackoff()
        backoff.event("pc")
        XCTAssertTrue(backoff.mayProbe("pc"))
        XCTAssertEqual(backoff.failed("pc"), SunlightProbe.retryDelays[0])
        XCTAssertEqual(backoff.failed("pc"), SunlightProbe.retryDelays[1])
        XCTAssertNil(backoff.failed("pc"), "third failure: wait for an event")
        XCTAssertFalse(backoff.mayProbe("pc"))
        // The PC comes online, moves, or the app comes back.
        backoff.event("pc")
        XCTAssertTrue(backoff.mayProbe("pc"))
        _ = backoff.failed("pc")
        backoff.succeeded("pc")
        XCTAssertTrue(backoff.mayProbe("pc"))
    }
}

/// Counts calls from concurrent tasks.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}
