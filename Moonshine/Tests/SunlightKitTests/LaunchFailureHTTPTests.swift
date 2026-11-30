import XCTest
@testable import SunlightKit

/// A mocked HTTP layer (URLProtocol): what Sunlight answers to a launch or
/// a restart, and that every failure ends in a popup with its details.
final class LaunchFailureHTTPTests: XCTestCase {
    /// Answers every request with the next canned reply.
    final class Stub: URLProtocol {
        struct Reply { var status: Int; var body: String; var error: URLError? = nil }
        static var replies: [Reply] = []
        static var seen: [URLRequest] = []
        private static let lock = NSLock()

        static func next(_ request: URLRequest) -> Reply? {
            lock.lock(); defer { lock.unlock() }
            seen.append(request)
            return replies.isEmpty ? nil : replies.removeFirst()
        }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            guard let reply = Self.next(request) else {
                client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)); return
            }
            if let error = reply.error { client?.urlProtocol(self, didFailWithError: error); return }
            let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private let hades = SunlightGameKey(provider: "steam", id: "1145350")

    override func setUp() {
        Stub.replies = []
        Stub.seen = []
    }

    private func client() -> SunlightClient {
        SunlightClient(endpoint: SunlightEndpoint(host: "192.168.2.4"), fingerprint: nil, token: "t", protocolClasses: [Stub.self])
    }

    /// What StreamLauncher shows when POST launch fails.
    private func launchAlert(_ reply: Stub.Reply) async -> MoonshineAlert? {
        Stub.replies = [reply]
        do {
            _ = try await client().launch(hades)
            return nil
        } catch {
            let request = "POST /v1/games/steam/1145350/launch"
            return MoonshineErrors.alert(MoonshineErrors.classify(sunlight: error), action: "Lancement de Hades", host: "Mewenn",
                                         details: MoonshineErrors.details(request: request, sunlight: error),
                                         sunlightText: (error as? SunlightError)?.errorDescription)
        }
    }

    func testLaunchErrorPayloadSurfaces() async throws {
        let alert = try await XCTUnwrapAsync(await launchAlert(.init(status: 503,
            body: #"{"error":{"code":"provider_unavailable","message":"Steam ne répond pas sur le PC."}}"#)))
        XCTAssertEqual(alert.title, "Sunlight a refusé la demande")
        XCTAssertEqual(alert.context, "Lancement de Hades · Mewenn")
        XCTAssertTrue(alert.details.contains("HTTP : 503"))
        XCTAssertTrue(alert.details.contains("code : provider_unavailable"))
        XCTAssertTrue(alert.canRetry)
    }

    func testLaunchEmptyBodySurfaces() async throws {
        let alert = try await XCTUnwrapAsync(await launchAlert(.init(status: 500, body: "")))
        XCTAssertEqual(alert.issue, .sunlight(status: 500, code: nil, message: nil))
        XCTAssertTrue(alert.details.contains("HTTP : 500"))
    }

    func testLaunchGarbageWith200Surfaces() async throws {
        let alert = try await XCTUnwrapAsync(await launchAlert(.init(status: 200, body: "<html>proxy</html>")))
        XCTAssertEqual(alert.issue, .sunlightInvalid)
        XCTAssertEqual(alert.title, "Sunlight a renvoyé une réponse invalide")
    }

    func testLaunchTimeoutAndRefusedConnection() async throws {
        let timeout = try await XCTUnwrapAsync(await launchAlert(.init(status: 0, body: "", error: URLError(.timedOut))))
        XCTAssertEqual(timeout.title, "Sunlight est injoignable")
        XCTAssertTrue(timeout.details.contains("délai dépassé"))
        let refused = try await XCTUnwrapAsync(await launchAlert(.init(status: 0, body: "", error: URLError(.cannotConnectToHost))))
        XCTAssertEqual(refused.title, "Sunlight est injoignable")
    }

    func testLaunchSuccessIsNoAlert() async {
        let ok = await launchAlert(.init(status: 200, body: #"{"app":"Sunlight","pending":{"provider":"steam","game_id":"1145350"}}"#))
        XCTAssertNil(ok)
    }

    func testRequestsCarryTheLanguage() async throws {
        Stub.replies = [.init(status: 200, body: #"{"state":"ok","can_restart":true}"#)]
        _ = try await client().sunshineStatus()
        XCTAssertFalse(Stub.seen.first?.value(forHTTPHeaderField: "Accept-Language")?.isEmpty ?? true)
    }

    func testRestartAnswers() async throws {
        Stub.replies = [.init(status: 202, body: #"{"state":"restarting"}"#)]
        let accepted = try await client().restartSunshine()
        XCTAssertEqual(accepted?.state, .restarting)
        XCTAssertEqual(Stub.seen.last?.httpMethod, "POST")
        XCTAssertEqual(Stub.seen.last?.url?.path, "/v1/sunshine/restart")

        Stub.replies = [.init(status: 409, body: #"{"error":{"code":"sunshine_busy","message":"Quelqu'un joue sur le PC."}}"#)]
        var flow = SunshineRestartFlow()
        flow.start()
        do { _ = try await client().restartSunshine(); XCTFail() } catch { flow.refused(error) }
        XCTAssertEqual(flow.phase, .failed("Quelqu'un joue sur le PC."))
    }

    /// Sunlight's final codes (live on Mewenn): the status as served, the
    /// busy refusal in the error envelope, 501 when no Sunshine is found.
    func testSunshineFinalCodes() async throws {
        Stub.replies = [.init(status: 200, body: #"{"state":"unhealthy","reason":"Sunshine renvoie des réponses vides.","reason_code":"internal_error","last_error_at":"2026-11-30T15:50:12Z","can_restart":false,"busy_reason":"Un stream est en cours.","busy_code":"streaming"}"#)]
        let status = try await client().sunshineStatus()
        XCTAssertEqual(status.state, .unhealthy)
        XCTAssertEqual(status.reasonCode, "internal_error")
        XCTAssertEqual(status.busyCode, "streaming")
        XCTAssertNotNil(status.lastErrorAt)
        XCTAssertEqual(SunshineRestartFlow.blocker(status: status, streaming: false), "Un stream est en cours.")

        Stub.replies = [.init(status: 409, body: #"{"error":{"code":"sunshine_busy","message":"Un jeu est en cours sur le PC.","busy_code":"game_running"}}"#)]
        var flow = SunshineRestartFlow()
        flow.start()
        do { _ = try await client().restartSunshine(); XCTFail() } catch { flow.refused(error) }
        XCTAssertEqual(flow.phase, .failed("Un jeu est en cours sur le PC."))

        Stub.replies = [.init(status: 501, body: #"{"error":{"code":"not_supported","message":"Sunshine introuvable."}}"#)]
        do { _ = try await client().sunshineStatus(); XCTFail() } catch {
            XCTAssertTrue(SunshineRestart.unavailable(error))
        }
        XCTAssertFalse(SunshineRestart.unavailable(SunlightError.http(status: 500, code: nil, message: nil)))
    }

    /// StreamFrameViewController's dictionary, as Moonlight fills it when
    /// Sunshine answers launch with nothing.
    func testObjCFailureDictionary() {
        let failure = StreamFailure(objc: ["step": "launch", "reason": "status", "statusCode": NSNumber(value: 0),
                                           "httpStatus": NSNumber(value: 200), "body": Data()])
        XCTAssertEqual(failure.step, .launch)
        XCTAssertEqual(MoonshineErrors.issue(failure), .invalidResponse(.empty))
        let stage = StreamFailure(objc: ["step": "connection", "stage": "RTSP handshake", "errorCode": NSNumber(value: 60)])
        XCTAssertEqual(stage.step, .connection(stage: "RTSP handshake", code: 60))
        XCTAssertNil(stage.reply)
    }
}

private func XCTUnwrapAsync<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    try XCTUnwrap(value, file: file, line: line)
}
