import XCTest
@testable import SunlightKit

/// Why a Sunshine or Sunlight request failed, and the popup's words.
final class MoonshineErrorsTests: XCTestCase {
    private func reply(_ code: Int, _ message: String? = nil, http: Int = 200, body: String?) -> SunshineReply {
        SunshineReply(statusCode: code, statusMessage: message, httpStatus: http, body: body.map { Data($0.utf8) })
    }

    // MARK: Sunshine (GameStream XML)

    func testGoodReplyIsNoIssue() {
        XCTAssertNil(MoonshineErrors.classify(reply(200, "OK", body: #"<root status_code="200"><gamesession>1</gamesession></root>"#)))
    }

    func testEmptyBodyIsAnInvalidResponse() {
        // Mewenn, 15:50: "Property tree is empty", nothing sent back.
        // Moonlight's parser leaves status_code at 0 and no message.
        XCTAssertEqual(MoonshineErrors.classify(reply(0, body: "")), .invalidResponse(.empty))
        XCTAssertEqual(MoonshineErrors.classify(reply(0, body: nil)), .invalidResponse(.empty))
        XCTAssertEqual(MoonshineErrors.classify(reply(0, body: " \n ")), .invalidResponse(.empty))
        let alert = MoonshineErrors.alert(.invalidResponse(.empty), action: "Lancement de Hades", host: "Mewenn", details: "")
        XCTAssertEqual(alert.title, "Sunshine a renvoyé une réponse invalide")
        XCTAssertEqual(alert.message, "C'est un bug de Sunshine sur Mewenn : redémarre Sunshine (ou le PC) puis réessaie.")
        XCTAssertEqual(alert.context, "Lancement de Hades · Mewenn")
        XCTAssertTrue(alert.canRetry)
    }

    func testTruncatedXML() {
        guard case .invalidResponse(.malformed(let error))? = MoonshineErrors.classify(reply(0, body: #"<?xml version="1.0"?><root status_code="200"><gamesess"#)) else {
            return XCTFail()
        }
        XCTAssertFalse(error.isEmpty)
        let details = MoonshineErrors.details(request: "launch", reply: reply(0, body: "<root"))
        XCTAssertTrue(details.contains("Requête : launch"))
        XCTAssertTrue(details.contains("XML : "))
        XCTAssertTrue(details.contains("Corps (5 octets) : <root"))
    }

    func testHTMLErrorPage() {
        let page = "<!DOCTYPE html><html><body><h1>502 Bad Gateway</h1></body></html>"
        XCTAssertEqual(MoonshineErrors.classify(reply(0, http: 502, body: page)), .invalidResponse(.html))
        let details = MoonshineErrors.details(request: "applist", reply: reply(0, http: 502, body: page))
        XCTAssertTrue(details.contains("HTTP : 502"))
        XCTAssertTrue(details.contains("Corps : page HTML"))
        let alert = MoonshineErrors.alert(.invalidResponse(.html), action: nil, host: nil, details: details)
        XCTAssertTrue(alert.message.contains("page web"))
    }

    func testXMLWithoutStatus() {
        XCTAssertEqual(MoonshineErrors.classify(reply(0, "Server Error", body: "<root><x>1</x></root>")), .invalidResponse(.noStatus))
    }

    func testSunshineStatusShowsItsMessage() {
        let r = reply(503, "Failed to initialize video capture/encoding. Is a display connected and turned on?",
                      body: #"<root status_code="503" status_message="Failed to initialize video capture/encoding. Is a display connected and turned on?"/>"#)
        let issue = MoonshineErrors.classify(r)
        XCTAssertEqual(issue, .sunshineStatus(code: 503, message: "Failed to initialize video capture/encoding. Is a display connected and turned on?"))
        let alert = MoonshineErrors.alert(issue!, action: "Lancement de Hades", host: "Mewenn", details: MoonshineErrors.details(request: "launch", reply: r))
        XCTAssertEqual(alert.title, "Sunshine a refusé la demande")
        XCTAssertTrue(alert.message.hasPrefix("« Failed to initialize video capture/encoding."))
        XCTAssertTrue(alert.details.contains("status_code : 503"))
        XCTAssertTrue(alert.details.contains("status_message : Failed"))
    }

    func testUnauthorizedIsPairing() {
        let issue = MoonshineErrors.classify(reply(401, "The client is not authorized. Certificate verification failed.", body: "<root status_code=\"401\"/>"))
        XCTAssertEqual(issue, .notPaired)
        XCTAssertFalse(MoonshineErrors.alert(.notPaired, action: nil, host: "Mewenn", details: "").canRetry)
    }

    func testNetworkErrors() {
        XCTAssertEqual(MoonshineErrors.classify(reply(-1001, "The request timed out.", http: 0, body: nil)), .timeout)
        XCTAssertEqual(MoonshineErrors.classify(reply(-1004, "Could not connect to the server.", http: 0, body: nil)),
                       .unreachable("Could not connect to the server."))
        XCTAssertEqual(MoonshineErrors.classify(reply(64, "Host is unreachable", http: 0, body: nil)), .unreachable("Host is unreachable"))
        XCTAssertEqual(MoonshineErrors.classify(reply(-1202, "The certificate for this server is invalid.", http: 0, body: nil)), .certificate)
        XCTAssertEqual(MoonshineErrors.classify(reply(-1200, nil, http: 0, body: nil)), .certificate)

        let details = MoonshineErrors.details(request: "serverinfo", reply: reply(-1001, "The request timed out.", http: 0, body: nil))
        XCTAssertTrue(details.contains("Erreur réseau : -1001 (The request timed out.)"))
        XCTAssertEqual(MoonshineErrors.alert(.timeout, action: nil, host: "Mewenn", details: "").title, "Sunshine ne répond pas")
        XCTAssertEqual(MoonshineErrors.alert(.unreachable(nil), action: nil, host: "Mewenn", details: "").title, "Mewenn est injoignable")
        XCTAssertFalse(MoonshineErrors.alert(.certificate, action: nil, host: nil, details: "").canRetry)
    }

    func testPreviewIsOneLine() {
        XCTAssertEqual(MoonshineErrors.preview(Data("a\nb\u{1}c".utf8)), "a b·c")
        XCTAssertTrue(MoonshineErrors.preview(Data(String(repeating: "x", count: 300).utf8)).hasSuffix("…"))
    }

    // MARK: Sunlight

    func testSunlightErrorPayload() throws {
        let body = Data(#"{"error":{"code":"provider_unavailable","message":"Steam ne répond pas sur le PC."}}"#.utf8)
        let error = try XCTUnwrap(SunlightError(status: 503, body: body))
        let issue = MoonshineErrors.classify(sunlight: error)
        XCTAssertEqual(issue, .sunlight(status: 503, code: "provider_unavailable", message: "Steam ne répond pas sur le PC."))
        let alert = MoonshineErrors.alert(issue, action: "Lancement de Hades", host: "Mewenn",
                                          details: MoonshineErrors.details(request: "POST /v1/games/steam/1/launch", sunlight: error),
                                          sunlightText: error.errorDescription)
        XCTAssertEqual(alert.title, "Sunlight a refusé la demande")
        XCTAssertEqual(alert.message, "Le client du magasin ne répond pas sur le PC.")
        XCTAssertTrue(alert.canRetry, "a 5xx may pass")
        XCTAssertTrue(alert.details.contains("code : provider_unavailable"))
        XCTAssertTrue(alert.details.contains("HTTP : 503"))

        let refused = try XCTUnwrap(SunlightError(status: 409, body: Data(#"{"error":{"code":"not_installed","message":"x"}}"#.utf8)))
        XCTAssertFalse(MoonshineErrors.alert(MoonshineErrors.classify(sunlight: refused), action: nil, host: nil, details: "").canRetry)
    }

    func testSunlightServerMessageWhenTheCodeIsUnknown() throws {
        let error = try XCTUnwrap(SunlightError(status: 500, body: Data(#"{"error":{"code":"weird","message":"Quelque chose a cassé."}}"#.utf8)))
        let alert = MoonshineErrors.alert(MoonshineErrors.classify(sunlight: error), action: nil, host: nil, details: "", sunlightText: nil)
        XCTAssertEqual(alert.message, "Quelque chose a cassé.")
    }

    func testSunlightTransportAndOthers() {
        XCTAssertEqual(MoonshineErrors.classify(sunlight: SunlightError.unauthorized), .sunlightUnauthorized)
        XCTAssertEqual(MoonshineErrors.classify(sunlight: SunlightError.pinMismatch), .certificate)
        XCTAssertEqual(MoonshineErrors.classify(sunlight: SunlightError.decoding("x")), .sunlightInvalid)
        XCTAssertEqual(MoonshineErrors.classify(sunlight: SunlightError.transport("offline")), .sunlightUnreachable("offline"))
        XCTAssertEqual(MoonshineErrors.classify(sunlight: SunlightError.timedOut), .sunlightUnreachable("Délai dépassé"))
        XCTAssertEqual(MoonshineErrors.classify(sunlight: URLError(.serverCertificateUntrusted)), .certificate)
        guard case .sunlightUnreachable = MoonshineErrors.classify(sunlight: URLError(.cannotConnectToHost)) else { return XCTFail() }
    }
}

/// A stream that does not start must end in a popup, never a silent
/// return to the menus or a launch screen that waits forever.
final class StreamFailureTests: XCTestCase {
    func testLaunchWithAnEmptyBody() {
        // Sunshine's C++ exception: HTTP 200? 500? an empty body either way.
        let failure = StreamFailure(step: .launch, reason: .status,
                                    reply: SunshineReply(statusCode: 0, statusMessage: nil, httpStatus: 500, body: Data()), message: nil)
        XCTAssertEqual(MoonshineErrors.issue(failure), .invalidResponse(.empty))
        let alert = MoonshineErrors.alert(failure, game: "Hades II", host: "Mewenn")
        XCTAssertEqual(alert.title, "Sunshine a renvoyé une réponse invalide")
        XCTAssertEqual(alert.context, "Lancement de Hades II · Mewenn")
        XCTAssertTrue(alert.details.contains("Requête : launch"))
        XCTAssertTrue(alert.details.contains("HTTP : 500"))
        XCTAssertTrue(alert.details.contains("Corps : vide"))
        XCTAssertTrue(alert.canRetry)
    }

    func testResumeRefused() {
        let reply = SunshineReply(statusCode: 503, statusMessage: "Failed to initialize video capture/encoding.", httpStatus: 200,
                                  body: Data(#"<root status_code="503" status_message="Failed to initialize video capture/encoding."/>"#.utf8))
        let alert = MoonshineErrors.alert(StreamFailure(step: .resume, reply: reply, message: reply.statusMessage), game: "Hades II", host: "Mewenn")
        XCTAssertEqual(alert.context, "Reprise de Hades II · Mewenn")
        XCTAssertEqual(alert.issue, .sunshineStatus(code: 503, message: "Failed to initialize video capture/encoding."))
        XCTAssertTrue(alert.details.contains("Moonlight : Failed to initialize"))
    }

    func testLaunchWithoutSession() {
        let reply = SunshineReply(statusCode: 200, statusMessage: "OK", httpStatus: 200,
                                  body: Data(#"<root status_code="200"><gamesession>0</gamesession></root>"#.utf8))
        let failure = StreamFailure(step: .launch, reason: .noSession, reply: reply, message: "Failed to launch app")
        XCTAssertEqual(MoonshineErrors.issue(failure), .notStarted)
        XCTAssertEqual(MoonshineErrors.alert(failure, game: "Hades II", host: nil).title, "Sunshine n'a pas démarré le jeu")
    }

    func testServerInfoFailures() {
        let timeout = StreamFailure(step: .serverInfo, reply: SunshineReply(statusCode: -1001, statusMessage: "The request timed out."))
        XCTAssertEqual(MoonshineErrors.issue(timeout), .timeout)
        XCTAssertEqual(MoonshineErrors.issue(StreamFailure(step: .serverInfo, reason: .notPaired, reply: SunshineReply(statusCode: 200))), .notPaired)
        XCTAssertEqual(MoonshineErrors.issue(StreamFailure(step: .serverInfo, reason: .missingTags, reply: SunshineReply(statusCode: 200))),
                       .invalidResponse(.noStatus))
        XCTAssertEqual(MoonshineErrors.issue(StreamFailure(step: .serverInfo, reason: .other, message: "GPU limit")), .other("GPU limit"))
    }

    func testConnectionStage() {
        let failure = StreamFailure(step: .connection(stage: "RTSP handshake", code: -1), message: "RTSP handshake failed with error -1")
        let alert = MoonshineErrors.alert(failure, game: "Hades II", host: "Mewenn")
        XCTAssertEqual(alert.title, "La connexion au stream a échoué")
        XCTAssertTrue(alert.message.contains("RTSP handshake"))
        XCTAssertTrue(alert.details.contains("Requête : connexion (RTSP handshake)"))
    }

    func testReasonsFromObjC() {
        XCTAssertEqual(StreamFailure.Reason(rawValue: "no_session"), .noSession)
        XCTAssertEqual(StreamFailure.Reason(rawValue: "missing_tags"), .missingTags)
        XCTAssertEqual(StreamFailure.Reason(rawValue: "not_paired"), .notPaired)
        XCTAssertEqual(StreamFailure.Reason(rawValue: "status"), .status)
    }
}
