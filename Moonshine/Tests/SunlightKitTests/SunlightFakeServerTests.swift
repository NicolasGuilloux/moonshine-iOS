//
//  SunlightFakeServerTests.swift
//  Moonshine
//
//  The client against a fake Sunlight speaking real TLS on 127.0.0.1: it
//  serves a "Sunshine" certificate, asks for a client certificate without
//  requiring one, and authenticates a request by Sunshine's paired client
//  certificates, else by bearer token, else 401 (the "sunshine_pairing"
//  contract). Certificates are made with /usr/bin/openssl in a temporary
//  directory and imported in memory only: no keychain, no real identity.
//

#if os(macOS)
import XCTest
@testable import SunlightKit

/// Throwaway certificates in a temporary directory: the fake Sunshine's,
/// and two client identities (one paired in the fake Sunshine, one not).
private struct TestCertificates {
    let dir: URL
    let serverDER: Data
    let paired: SunlightClientIdentity
    let pairedDER: Data
    let stranger: SunlightClientIdentity

    static func make() throws -> TestCertificates {
        let openssl = "/usr/bin/openssl"
        guard FileManager.default.isExecutableFile(atPath: openssl) else { throw XCTSkip("no \(openssl)") }
        guard #available(macOS 15, *) else { throw XCTSkip("in-memory PKCS#12 import needs macOS 15") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sunlight-tls-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func run(_ args: [String]) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: openssl)
            p.arguments = args
            p.currentDirectoryURL = dir
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { throw XCTSkip("openssl \(args.first ?? "") failed") }
        }
        func make(_ name: String, cn: String) throws -> (p12: Data, der: Data) {
            try run(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", "\(name).key", "-out", "\(name).pem",
                     "-days", "2", "-subj", "/CN=\(cn)"])
            try run(["x509", "-in", "\(name).pem", "-outform", "der", "-out", "\(name).der"])
            try run(["pkcs12", "-export", "-inkey", "\(name).key", "-in", "\(name).pem", "-out", "\(name).p12",
                     "-passout", "pass:limelight", "-certpbe", "PBE-SHA1-3DES", "-keypbe", "PBE-SHA1-3DES", "-macalg", "sha1"])
            return (try Data(contentsOf: dir.appendingPathComponent("\(name).p12")),
                    try Data(contentsOf: dir.appendingPathComponent("\(name).der")))
        }
        let server = try make("sunshine", cn: "Sunshine Gamestream Host")
        let paired = try make("paired", cn: "NVIDIA GameStream Client")
        // Another CN only for the fake server's OpenSSL, which looks trust
        // anchors up by subject.
        let stranger = try make("stranger", cn: "Other GameStream Client")
        guard let pairedIdentity = SunlightClientIdentity.load(p12: paired.p12),
              let strangerIdentity = SunlightClientIdentity.load(p12: stranger.p12) else {
            throw XCTSkip("PKCS#12 import failed")
        }
        return TestCertificates(dir: dir, serverDER: server.der, paired: pairedIdentity, pairedDER: paired.der,
                                stranger: strangerIdentity)
    }
}

/// A fake Sunlight in Python (its ssl module can ask for a client
/// certificate without requiring one, which Network.framework cannot on
/// macOS), with Sunlight's authentication rules: a client certificate
/// listed as paired in Sunshine, else a bearer token, else 401. The paired
/// list is read again on every request, like sunshine_state.json; event
/// streams of a device no longer listed are closed.
private final class FakeSunlight {
    struct Request: Decodable {
        var path: String
        var authorization: String?
        var cert: String?
    }

    static let script = #"""
import json, os, ssl, sys, threading, time, hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

d = sys.argv[1]
fingerprint = hashlib.sha256(open(os.path.join(d, "sunshine.der"), "rb").read()).hexdigest()
tokens = {"tok"}
game = {"provider": "steam", "id": "504230", "name": "Celeste", "installed": True}
shortcuts = [
    {"provider": "system", "id": "desktop", "name": "Bureau", "kind": "shortcut", "installed": True},
    {"provider": "system", "id": "steam-bigpicture", "name": "Steam Big Picture", "kind": "shortcut", "installed": True},
]
prompts = {"p1": {"id": "p1", "provider": "steam", "game_id": "504230", "game_name": "Celeste", "kind": "choice",
                  "title": "Où installer Celeste ?", "created_at": "2026-11-29T10:00:00Z", "expires_at": "2026-11-29T10:10:00Z",
                  "state": "open", "options": [
                      {"id": "/mnt/games", "label": "Jeux", "detail": "412 Go libres", "recommended": True},
                      {"id": "/home/steam", "label": "Système", "detail": "1 Go libre", "disabled": True,
                       "disabled_reason": "Pas assez de place"}]}}
lock = threading.Lock()

def paired():
    try:
        return set(open(os.path.join(d, "paired.txt")).read().split())
    except OSError:
        return set()

class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass

    def identify(self):
        der = self.connection.getpeercert(binary_form=True)
        cert = hashlib.sha256(der).hexdigest() if der else None
        auth = self.headers.get("Authorization")
        with lock:
            with open(os.path.join(d, "requests.jsonl"), "a") as f:
                f.write(json.dumps({"path": self.path, "authorization": auth, "cert": cert}) + "\n")
        if cert and cert in paired():
            return "sunshine", cert
        if auth and auth.startswith("Bearer ") and auth[7:] in tokens:
            return "token", cert
        return None, cert

    def send(self, status, body):
        data = json.dumps(body).encode() if body is not None else b""
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(data)
        self.close_connection = True

    def unauthorized(self):
        self.send(401, {"error": {"code": "unauthorized", "message": "no"}})

    def do_GET(self):
        auth, cert = self.identify()
        if self.path == "/v1/info":
            return self.send(200, {"name": "Fake PC", "id": "fake", "api_version": 2, "fingerprint": fingerprint,
                                   "tls_source": "sunshine", "paired": auth is not None,
                                   "features": ["cancel", "unpair", "sunshine_pairing", "shortcuts", "prompts"]})
        if self.path == "/v1/me":
            if not auth: return self.unauthorized()
            return self.send(200, {"device": {"id": "sunshine:5d1e" if auth == "sunshine" else "c1", "name": "Test"}, "auth": auth})
        if self.path == "/v1/shortcuts":
            if not auth: return self.unauthorized()
            return self.send(200, {"shortcuts": shortcuts})
        if self.path == "/v1/prompts":
            if not auth: return self.unauthorized()
            return self.send(200, {"prompts": [p for p in prompts.values() if p["state"] == "open"]})
        if self.path.startswith("/v1/prompts/"):
            if not auth: return self.unauthorized()
            p = prompts.get(self.path.split("/")[3])
            if not p: return self.send(404, {"error": {"code": "prompt_not_found", "message": "no such prompt"}})
            return self.send(200, p)
        if self.path == "/v1/games":
            if not auth: return self.unauthorized()
            # A shortcut slipped in, as if the server listed everything.
            return self.send(200, {"games": [game, shortcuts[0]]})
        if self.path == "/v1/events":
            if not auth: return self.unauthorized()
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-cache")
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(b'retry: 200\nid: 1\nevent: library.changed\ndata: {"id": 1, "type": "library.changed", "data": {}}\n\n')
            created = {"id": 2, "type": "prompt.created", "data": {"prompt": prompts["p1"]}}
            self.wfile.write(b"id: 2\nevent: prompt.created\ndata: " + json.dumps(created).encode() + b"\n\n")
            self.wfile.flush()
            # Like a revoke: the stream of a device unpaired in Sunshine ends.
            while auth != "sunshine" or cert in paired():
                time.sleep(0.05)
            self.close_connection = True
            return
        self.send(404, {"error": {"code": "not_found", "message": "no such endpoint"}})

    def do_POST(self):
        auth, _ = self.identify()
        length = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(length) or b"{}") if length else {}
        if not auth: return self.unauthorized()
        parts = self.path.split("/")
        if len(parts) == 5 and parts[2] == "prompts" and parts[4] in ("answer", "cancel"):
            with lock:
                p = prompts.get(parts[3])
                if not p: return self.send(404, {"error": {"code": "prompt_not_found", "message": "no such prompt"}})
                if p["state"] != "open": return self.send(409, {"error": {"code": "prompt_closed", "message": "already closed"}})
                if parts[4] == "cancel":
                    p["state"] = "cancelled"
                    return self.send(200, p)
                option = next((o for o in p["options"] if o["id"] == body.get("option")), None)
                if not option or option.get("disabled"):
                    return self.send(400, {"error": {"code": "invalid_option", "message": "no such option"}})
                p["state"], p["answer"] = "answered", option["id"]
                return self.send(200, p)
        if len(parts) == 6 and parts[2] == "games" and parts[5] == "launch":
            entry = next((g for g in [game] + shortcuts if g["provider"] == parts[3] and g["id"] == parts[4]), None)
            if not entry: return self.send(404, {"error": {"code": "game_not_found", "message": "no such game"}})
            return self.send(200, {"pending": {"provider": entry["provider"], "game_id": entry["id"], "name": entry["name"]},
                                   "sunshine_app": "Sunlight", "running": []})
        self.send(404, {"error": {"code": "not_found", "message": "no such endpoint"}})

    def do_DELETE(self):
        auth, _ = self.identify()
        if self.path == "/v1/pair":
            if auth == "sunshine":
                return self.send(409, {"error": {"code": "sunshine_paired", "message": "unpair in Sunshine"}})
            if not auth: return self.unauthorized()
            return self.send(204, None)
        self.send(404, {"error": {"code": "not_found", "message": "no such endpoint"}})

ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain(os.path.join(d, "sunshine.pem"), os.path.join(d, "sunshine.key"))
# Ask, do not require. Both client certificates are trust anchors only so
# that the handshake accepts them; who is paired is decided per request.
ctx.verify_mode = ssl.CERT_OPTIONAL
ctx.load_verify_locations(os.path.join(d, "clients.pem"))
server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
server.daemon_threads = True
server.socket = ctx.wrap_socket(server.socket, server_side=True)
with open(os.path.join(d, "port"), "w") as f:
    f.write(str(server.server_address[1]))
server.serve_forever()
"""#

    private let dir: URL
    private let process = Process()
    private(set) var port: UInt16 = 0
    let fingerprint: String

    init(certificates: TestCertificates) throws {
        dir = certificates.dir
        fingerprint = SunlightAuth.fingerprint(ofDER: certificates.serverDER)
        guard let python = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"]
                .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { throw XCTSkip("no python3") }
        let clients = try Data(contentsOf: dir.appendingPathComponent("paired.pem")) + Data(contentsOf: dir.appendingPathComponent("stranger.pem"))
        try clients.write(to: dir.appendingPathComponent("clients.pem"))
        try SunlightAuth.fingerprint(ofDER: certificates.pairedDER).write(to: dir.appendingPathComponent("paired.txt"), atomically: true, encoding: .utf8)
        let script = dir.appendingPathComponent("fake_sunlight.py")
        try Self.script.write(to: script, atomically: true, encoding: .utf8)
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = ["-I", script.path, dir.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
    }

    func start() async throws {
        try process.run()
        let portFile = dir.appendingPathComponent("port")
        for _ in 0..<100 {
            if let text = try? String(contentsOf: portFile, encoding: .utf8), let port = UInt16(text) {
                self.port = port
                return
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw XCTSkip("the fake server did not start")
    }

    func stop() {
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: dir)
    }

    var requests: [Request] {
        guard let text = try? String(contentsOf: dir.appendingPathComponent("requests.jsonl"), encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONDecoder().decode(Request.self, from: Data($0.utf8)) }
    }

    /// Unpaired in Sunshine: refused at once, its streams closed.
    func unpairAll() throws {
        try "".write(to: dir.appendingPathComponent("paired.txt"), atomically: true, encoding: .utf8)
    }
}

final class SunlightFakeServerTests: XCTestCase {
    private var certificates: TestCertificates!
    private var server: FakeSunlight!
    private var endpoint: SunlightEndpoint { SunlightEndpoint(host: "127.0.0.1", port: Int(server.port)) }

    override func setUp() async throws {
        certificates = try TestCertificates.make()
        server = try FakeSunlight(certificates: certificates)
        try await server.start()
    }

    override func tearDown() {
        server?.stop()
    }

    private func client(token: String? = nil, identity: SunlightClientIdentity? = nil, fingerprint: String? = nil) -> SunlightClient {
        SunlightClient(endpoint: endpoint, fingerprint: fingerprint ?? server.fingerprint, token: token, identity: identity)
    }

    func testTheServedCertificateIsTheOneMoonlightPinned() async throws {
        let probe = SunlightClient(endpoint: endpoint, fingerprint: nil, token: nil)
        let info = try await probe.info()
        XCTAssertEqual(probe.observedFingerprint, SunlightAuth.fingerprint(ofDER: certificates.serverDER))
        XCTAssertTrue(SunlightAuth.servesSunshineCertificate(info: info, sunshineCertificate: certificates.serverDER))
        XCTAssertEqual(SunlightAuth.modes(info: info, sunshineCertificate: certificates.serverDER, hasClientIdentity: true, hasToken: false), [.sunshine])
        XCTAssertEqual(SunlightAuth.trustedFingerprint(observed: probe.observedFingerprint, pinned: "ab", sunshineCertificate: certificates.serverDER),
                       server.fingerprint)
        // The probe sent nothing to authenticate with.
        XCTAssertNil(server.requests.last?.authorization)
        XCTAssertNil(server.requests.last?.cert)
    }

    func testSunshineIdentityWithoutToken() async throws {
        let me = try await client(identity: certificates.paired).me()
        XCTAssertTrue(SunlightAuth.confirms(me, .sunshine))
        XCTAssertEqual(me.device?.id, "sunshine:5d1e")
        let request = try XCTUnwrap(server.requests.last)
        XCTAssertNil(request.authorization, "no bearer token in Sunshine mode")
        XCTAssertEqual(request.cert, SunlightAuth.fingerprint(ofDER: certificates.pairedDER), "Moonlight's client certificate")
    }

    func testUnknownCertificateFallsBackToTheTokenOr401() async throws {
        // Not paired in that Sunshine: ignored, the token decides.
        let withToken = try await client(token: "tok", identity: certificates.stranger).me()
        XCTAssertTrue(SunlightAuth.confirms(withToken, .token))
        do {
            _ = try await client(identity: certificates.stranger).me()
            XCTFail("unknown certificate and no token")
        } catch {
            XCTAssertEqual(error as? SunlightError, .unauthorized)
        }
        do {
            _ = try await client().me()
            XCTFail("nothing presented")
        } catch {
            XCTAssertEqual(error as? SunlightError, .unauthorized)
        }
    }

    func testPinnedToTheSunshineCertificate() async throws {
        do {
            _ = try await client(identity: certificates.paired, fingerprint: String(repeating: "0", count: 64)).me()
            XCTFail("another certificate was pinned")
        } catch {
            XCTAssertEqual(error as? SunlightError, .pinMismatch)
        }
        // The identity is never sent to a server that failed the pin.
        XCTAssertFalse(server.requests.contains { $0.path == "/v1/me" })
    }

    func testDeletePairAnswersSunshinePaired() async throws {
        do {
            try await client(identity: certificates.paired).unpair()
            XCTFail("unpairing happens in Sunshine")
        } catch {
            guard case .http(409, "sunshine_paired", _)? = error as? SunlightError else { return XCTFail("\(error)") }
        }
    }

    func testShortcutsLaunchLikeGamesAndStayOutOfLists() async throws {
        let client = client(identity: certificates.paired)
        let info = try await client.info()
        let shortcuts = try await client.shortcuts()
        XCTAssertEqual(shortcuts.map(\.id), ["desktop", "steam-bigpicture"])
        XCTAssertTrue(shortcuts.allSatisfy(\.isShortcut))
        // The buttons use them while connected with the feature.
        let usable = SunlightShortcuts.usable(shortcuts, connected: true, features: info.features)
        guard case .sunlight(let desktop) = SunlightShortcuts.target(for: .desktop, shortcuts: usable) else { return XCTFail("desktop") }
        // Launched through the standard endpoint, streamed through the app Sunlight names.
        let answer = try await client.launch(desktop.key, timeoutSeconds: 30)
        XCTAssertEqual(answer.sunshineApp, "Sunlight")
        XCTAssertEqual(answer.pending?.gameID, "desktop")
        XCTAssertEqual(server.requests.last?.path, "/v1/games/system/desktop/launch")
        // Even if a server lists one with the games, the library never shows it.
        let games = SunlightShortcuts.games(try await client.games())
        XCTAssertEqual(games.map(\.name), ["Celeste"])
    }

    func testPromptsAnswerFirstWinsThenConflict() async throws {
        let client = client(identity: certificates.paired)
        let features = try await client.info().features
        XCTAssertTrue(SunlightPrompts.enabled(features: features))
        var queue = SunlightPromptQueue()
        queue.load(try await client.prompts())
        guard let shown = queue.presented else { return XCTFail("the sheet shows on connect") }
        XCTAssertEqual(shown.title, "Où installer Celeste ?")
        XCTAssertEqual(shown.options[shown.initialRow].id, "/mnt/games")

        // The server refuses a disabled option even if a client sent it.
        do {
            try await client.answerPrompt(id: "p1", option: "/home/steam")
            XCTFail("disabled option accepted")
        } catch {
            XCTAssertEqual((error as? SunlightError)?.code, "invalid_option")
        }

        // Another device answers first...
        let other = self.client(token: "tok")
        let answered = try await other.answerPrompt(id: "p1", option: "/mnt/games")
        XCTAssertEqual(answered?.state, "answered")
        XCTAssertEqual(server.requests.last?.path, "/v1/prompts/p1/answer")

        // ...so this one gets 409 and closes the sheet with a note.
        XCTAssertTrue(queue.beginAnswer("p1", option: "/mnt/games"))
        do {
            try await client.answerPrompt(id: "p1", option: "/mnt/games")
            XCTFail("second answer accepted")
        } catch {
            XCTAssertEqual(queue.finish("p1", error: error), .answeredElsewhere)
        }
        XCTAssertNil(queue.presented)
        let closed = try await client.prompt(id: "p1")
        XCTAssertEqual(closed.answer, "/mnt/games")
        let left = try await client.prompts()
        XCTAssertTrue(left.isEmpty)
        // Cancel after the answer: 409 too.
        do {
            try await client.cancelPrompt(id: "p1")
            XCTFail("cancel of a closed prompt")
        } catch {
            XCTAssertEqual((error as? SunlightError)?.status, 409)
        }
        do {
            try await client.cancelPrompt(id: "nope")
            XCTFail("unknown prompt")
        } catch {
            XCTAssertEqual((error as? SunlightError)?.code, "prompt_not_found")
        }
    }

    func testProbeFindsItByThePinnedCertificate() async throws {
        // Nothing listens on 47900 here: only the address with its port answers.
        let manual = SunlightEndpoint(host: "127.0.0.1", port: Int(server.port))
        let host = SunlightProbeHost(uuid: "fake-sunshine", paired: true, serverCert: certificates.serverDER,
                                     addresses: ["127.0.0.1"], manualEndpoint: manual)
        let found = await SunlightProbe.find(host)
        XCTAssertEqual(found?.endpoint, manual)
        XCTAssertTrue(found?.info.features?.contains("sunshine_pairing") == true)
        XCTAssertNil(server.requests.last?.authorization, "nothing secret sent")
        // Pinned for another certificate: refused at the handshake.
        var other = host
        other.serverCert = certificates.pairedDER
        let refused = await SunlightProbe.find(other)
        XCTAssertNil(refused)
    }

    func testEventsUseTheIdentityAndEndWhenUnpairedInSunshine() async throws {
        final class States: @unchecked Sendable {
            let lock = NSLock()
            var list: [SunlightEventStream.State] = []
            var events: [SunlightEvent] = []
        }
        let states = States()
        // The stream holds its client weakly: the app's store keeps it.
        let sunshineClient = client(identity: certificates.paired)
        let stream = sunshineClient.events(onEvent: { event in
            states.lock.lock(); states.events.append(event); states.lock.unlock()
        }, onState: { state in
            states.lock.lock(); states.list.append(state); states.lock.unlock()
        })
        defer { stream.stop(); _ = sunshineClient }
        func wait(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                if condition() { return true }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            return condition()
        }
        let opened = await wait(5) { states.lock.lock(); defer { states.lock.unlock() }; return states.list.contains(.open) && states.events.contains(.libraryChanged) }
        XCTAssertTrue(opened, "stream open with the Sunshine identity")
        let prompted = await wait(3) {
            states.lock.lock(); defer { states.lock.unlock() }
            return states.events.contains { if case .promptCreated(let p) = $0 { return p.id == "p1" }; return false }
        }
        XCTAssertTrue(prompted, "prompt.created read from the stream")
        XCTAssertEqual(server.requests.last { $0.path == "/v1/events" }?.cert, SunlightAuth.fingerprint(ofDER: certificates.pairedDER))
        XCTAssertNil(server.requests.last { $0.path == "/v1/events" }?.authorization)

        try server.unpairAll()
        let refused = await wait(3) { states.lock.lock(); defer { states.lock.unlock() }; return states.list.contains(.unauthorized) }
        XCTAssertTrue(refused, "401 on reconnect after Sunshine forgot the device")
    }
}
#endif
