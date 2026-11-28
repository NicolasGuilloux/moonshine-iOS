import XCTest
@testable import SunlightKit

/// Reusing Sunshine's pairing ("sunshine_pairing"): which certificate to
/// trust, which mode to use, what a 401 means, what forgetting does.
final class SunlightAuthTests: XCTestCase {
    /// Stands for the DER certificate Moonlight pinned for a Sunshine host.
    private let sunshineDER = Data("sunshine certificate DER".utf8)
    private var sunshineFP: String { SunlightAuth.fingerprint(ofDER: sunshineDER) }
    private let sunlightFP = String(repeating: "ab", count: 32)

    private func info(features: [String]? = ["cancel", "sunshine_pairing"], fingerprint: String?) -> SunlightInfo {
        SunlightInfo(name: "PC", id: "s1", fingerprint: fingerprint, features: features)
    }

    // MARK: Fingerprint match

    func testFingerprintIsTheSHA256OfTheDER() {
        XCTAssertEqual(sunshineFP.count, 64)
        XCTAssertEqual(SunlightAuth.fingerprint(ofDER: Data("abc".utf8)),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testSunshineCertificateServedWithTheFeature() {
        XCTAssertTrue(SunlightAuth.servesSunshineCertificate(info: info(fingerprint: sunshineFP), sunshineCertificate: sunshineDER))
        // Fingerprints are compared whatever their spelling.
        let spaced = stride(from: 0, to: 64, by: 2).map { i -> String in
            let a = sunshineFP.index(sunshineFP.startIndex, offsetBy: i)
            return String(sunshineFP[a...sunshineFP.index(after: a)]).uppercased()
        }.joined(separator: ":")
        XCTAssertTrue(SunlightAuth.servesSunshineCertificate(info: info(fingerprint: spaced), sunshineCertificate: sunshineDER))
    }

    func testNoMatchWithoutTheFeatureOrWithAnotherCertificate() {
        // Older server: the certificate may even be Sunshine's, the feature decides.
        XCTAssertFalse(SunlightAuth.servesSunshineCertificate(info: info(features: ["cancel"], fingerprint: sunshineFP), sunshineCertificate: sunshineDER))
        XCTAssertFalse(SunlightAuth.servesSunshineCertificate(info: info(features: nil, fingerprint: sunshineFP), sunshineCertificate: sunshineDER))
        // Sunlight's own certificate (Sunshine's files unreadable).
        XCTAssertFalse(SunlightAuth.servesSunshineCertificate(info: info(fingerprint: sunlightFP), sunshineCertificate: sunshineDER))
        // Moonlight never paired with this host, or no fingerprint given.
        XCTAssertFalse(SunlightAuth.servesSunshineCertificate(info: info(fingerprint: sunshineFP), sunshineCertificate: nil))
        XCTAssertFalse(SunlightAuth.servesSunshineCertificate(info: info(fingerprint: sunshineFP), sunshineCertificate: Data()))
        XCTAssertFalse(SunlightAuth.servesSunshineCertificate(info: info(fingerprint: nil), sunshineCertificate: sunshineDER))
    }

    // MARK: Trusted certificate

    func testTrustedFingerprint() {
        // The pinned one.
        XCTAssertEqual(SunlightAuth.trustedFingerprint(observed: sunlightFP, pinned: sunlightFP, sunshineCertificate: nil), sunlightFP)
        // Sunlight switched to Sunshine's certificate: Moonlight already trusts it.
        XCTAssertEqual(SunlightAuth.trustedFingerprint(observed: sunshineFP, pinned: sunlightFP, sunshineCertificate: sunshineDER), sunshineFP)
        // Address typed by hand, nothing pinned yet: first use.
        XCTAssertEqual(SunlightAuth.trustedFingerprint(observed: sunlightFP, pinned: nil, sunshineCertificate: nil), sunlightFP)
        // Anything else changed: refuse.
        XCTAssertNil(SunlightAuth.trustedFingerprint(observed: "cd" + sunlightFP.dropFirst(2), pinned: sunlightFP, sunshineCertificate: sunshineDER))
        XCTAssertNil(SunlightAuth.trustedFingerprint(observed: nil, pinned: sunlightFP, sunshineCertificate: sunshineDER))
    }

    // MARK: Choosing the mode

    func testSunshineFirstThenToken() {
        let served = info(fingerprint: sunshineFP)
        XCTAssertEqual(SunlightAuth.modes(info: served, sunshineCertificate: sunshineDER, hasClientIdentity: true, hasToken: true), [.sunshine, .token])
        XCTAssertEqual(SunlightAuth.modes(info: served, sunshineCertificate: sunshineDER, hasClientIdentity: true, hasToken: false), [.sunshine])
    }

    func testFallbacks() {
        let served = info(fingerprint: sunshineFP)
        // No Moonlight identity to present.
        XCTAssertEqual(SunlightAuth.modes(info: served, sunshineCertificate: sunshineDER, hasClientIdentity: false, hasToken: true), [.token])
        // Feature absent: as before, the token or a PIN.
        let old = info(features: ["cancel"], fingerprint: sunshineFP)
        XCTAssertEqual(SunlightAuth.modes(info: old, sunshineCertificate: sunshineDER, hasClientIdentity: true, hasToken: true), [.token])
        XCTAssertEqual(SunlightAuth.modes(info: old, sunshineCertificate: sunshineDER, hasClientIdentity: true, hasToken: false), [])
        // Another certificate served.
        XCTAssertEqual(SunlightAuth.modes(info: info(fingerprint: sunlightFP), sunshineCertificate: sunshineDER, hasClientIdentity: true, hasToken: false), [])
        // Forgotten while Sunshine's pairing let it in.
        XCTAssertEqual(SunlightAuth.modes(info: served, sunshineCertificate: sunshineDER, hasClientIdentity: true, hasToken: false, sunshineAllowed: false), [])
    }

    func testMeConfirmsTheMode() throws {
        let me = try SunlightJSON.decoder().decode(SunlightMe.self, from: Data("""
        {"device": {"id": "sunshine:0b3c-11", "name": "iPhone"}, "auth": "sunshine", "extra": true}
        """.utf8))
        XCTAssertEqual(me.device?.id, "sunshine:0b3c-11")
        XCTAssertTrue(SunlightAuth.confirms(me, .sunshine))
        XCTAssertFalse(SunlightAuth.confirms(me, .token))
        XCTAssertFalse(SunlightAuth.confirms(SunlightMe(device: nil, auth: "token"), .sunshine))
    }

    func testInfoReadsTheTLSSource() throws {
        let info = try SunlightJSON.decoder().decode(SunlightInfo.self, from: Data("""
        {"name": "PC", "id": "s", "fingerprint": "aa", "tls_source": "sunshine", "features": ["sunshine_pairing"]}
        """.utf8))
        XCTAssertEqual(info.tlsSource, "sunshine")
    }

    // MARK: 401

    func testUnauthorizedWhileUsingSunshine() {
        // Not (or no longer) paired in Sunshine, a token left: use it.
        XCTAssertEqual(SunlightAuth.afterUnauthorized(.sunshine, modes: [.sunshine, .token]), .retry(.token))
        // Nothing left: unpaired, offering a PIN; no token to delete.
        XCTAssertEqual(SunlightAuth.afterUnauthorized(.sunshine, modes: [.sunshine]), .unpaired(deleteToken: false, sunshineRefused: true))
    }

    func testUnauthorizedWhileUsingTheToken() {
        XCTAssertEqual(SunlightAuth.afterUnauthorized(.token, modes: [.sunshine, .token]), .unpaired(deleteToken: true, sunshineRefused: false))
        XCTAssertEqual(SunlightAuth.afterUnauthorized(.token, modes: [.token]), .unpaired(deleteToken: true, sunshineRefused: false))
        // A mode that was not planned (state lost): unpaired.
        XCTAssertEqual(SunlightAuth.afterUnauthorized(.token, modes: []), .unpaired(deleteToken: true, sunshineRefused: false))
    }

    func testSunshinePairedErrorText() {
        let error = SunlightError(status: 409, body: Data(#"{"error": {"code": "sunshine_paired", "message": "unpair in Sunshine"}}"#.utf8))
        XCTAssertEqual(error, .http(status: 409, code: "sunshine_paired", message: "unpair in Sunshine"))
        XCTAssertTrue(error?.errorDescription?.contains("Sunshine") == true)
    }

    // MARK: Forget

    func testForgetThroughSunshineStaysLocal() {
        // Never DELETE /v1/pair: it would answer 409 sunshine_paired.
        XCTAssertEqual(SunlightAuth.forgetAction(mode: .sunshine, hasToken: false, supportsUnpair: true), .localOnly(sunshine: true))
        XCTAssertEqual(SunlightAuth.forgetAction(mode: .sunshine, hasToken: true, supportsUnpair: true), .localOnly(sunshine: true))
    }

    func testForgetWithAToken() {
        XCTAssertEqual(SunlightAuth.forgetAction(mode: .token, hasToken: true, supportsUnpair: true), .revokeToken)
        // Older servers without DELETE /v1/pair.
        XCTAssertEqual(SunlightAuth.forgetAction(mode: .token, hasToken: true, supportsUnpair: false), .localOnly(sunshine: false))
        // Unpaired, nothing to revoke.
        XCTAssertEqual(SunlightAuth.forgetAction(mode: nil, hasToken: false, supportsUnpair: true), .localOnly(sunshine: false))
    }
}
