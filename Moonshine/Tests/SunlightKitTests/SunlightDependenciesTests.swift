import XCTest
@testable import SunlightKit

/// Steam runtimes installed with a game ("dependency"), live progress
/// fields, the server's hint, and missing or odd fields.
final class SunlightDependenciesTests: XCTestCase {
    /// GET /v1/downloads while Steam installs two runtimes before Silksong.
    static let fixture = """
    {"downloads":[
      {"provider":"steam","id":"1030300","name":"Hollow Knight: Silksong","state":"queued",
       "requested_at":"2026-11-29T20:00:00Z","hint":"Steam installe d'abord des composants requis."},
      {"provider":"steam","id":"1391110","name":"Steam Linux Runtime 2.0 (soldier)","state":"downloading",
       "dependency":true,"dependency_of":"1030300","requested_at":"2026-11-29T20:00:01Z",
       "progress":{"bytes_downloaded":104857600,"bytes_total":209715200,"bytes_staged":157286400,
                   "bytes_to_stage":314572800,"percent":50,"speed_bps":20971520,"eta_seconds":5}},
      {"provider":"steam","id":"1628350","name":"Steam Linux Runtime 3.0 (sniper)","state":"queued",
       "dependency":true,"dependency_of":"1030300","requested_at":"2026-11-29T20:00:02Z"},
      {"provider":"steam","id":"1070560","name":"Steam Linux Runtime 1.0 (scout)","state":"downloading",
       "dependency":true},
      {"provider":"steam","id":"620","name":"Portal 2","state":"downloading",
       "progress":{"bytes_downloaded":12000000000,"bytes_total":12000000000,"percent":100,"speed_bps":0,"eta_seconds":0}}
    ]}
    """

    private func downloads() throws -> [SunlightDownload] {
        try SunlightJSON.decoder().decode(SunlightDownloadsResponse.self, from: Data(Self.fixture.utf8)).downloads
    }

    private let silksong = SunlightGameKey(provider: "steam", id: "1030300")

    func testDecodesDependenciesAndLiveProgress() throws {
        let list = try downloads()
        XCTAssertEqual(list.count, 5)
        let soldier = list[1]
        XCTAssertTrue(soldier.isDependency)
        XCTAssertEqual(soldier.dependencyOf, "1030300")
        XCTAssertEqual(soldier.parentKey, silksong)
        XCTAssertEqual(soldier.progress?.bytesStaged, 157_286_400)
        XCTAssertEqual(soldier.progress?.bytesToStage, 314_572_800)
        XCTAssertEqual(soldier.progress?.etaSeconds, 5)
        XCTAssertEqual(soldier.progress?.fraction, 0.5)
        // A game is not a dependency; one without a parent has no parent key.
        XCTAssertFalse(list[0].isDependency)
        XCTAssertNil(list[0].parentKey)
        XCTAssertTrue(list[3].isDependency)
        XCTAssertNil(list[3].parentKey)
        // Verifying and committing: 100 %.
        XCTAssertEqual(list[4].progress?.fraction, 1)
    }

    func testDependenciesAreNeverCards() throws {
        let visible = SunlightDownloads.visible(try downloads())
        XCTAssertEqual(visible.map(\.id), ["1030300", "620"])
    }

    func testDependenciesFoldIntoTheirGame() throws {
        let list = try downloads()
        let deps = SunlightDownloads.dependencies(of: silksong, in: list)
        XCTAssertEqual(deps.map(\.id), ["1391110", "1628350"], "oldest request first")
        XCTAssertTrue(SunlightDownloads.dependencies(of: SunlightGameKey(provider: "steam", id: "620"), in: list).isEmpty)
        // Another provider with the same id is another game.
        XCTAssertTrue(SunlightDownloads.dependencies(of: SunlightGameKey(provider: "lichii", id: "1030300"), in: list).isEmpty)
        // A finished runtime is no longer listed under its game.
        var done = list
        done[1].state = .installed
        XCTAssertEqual(SunlightDownloads.dependencies(of: silksong, in: done).map(\.id), ["1628350"])
    }

    func testDependencyLine() throws {
        let list = try downloads()
        XCTAssertEqual(SunlightDownloads.dependencyLine(list[1], french: true),
                       "Installation de Steam Linux Runtime 2.0 (soldier)… (prérequis) · 50 %")
        XCTAssertEqual(SunlightDownloads.dependencyLine(list[2], french: true),
                       "Installation de Steam Linux Runtime 3.0 (sniper)… (prérequis)")
        XCTAssertEqual(SunlightDownloads.dependencyLine(list[2], french: false),
                       "Installing Steam Linux Runtime 3.0 (sniper)… (required)")
        var nameless = list[2]
        nameless.name = nil
        XCTAssertEqual(SunlightDownloads.dependencyLine(nameless, french: true),
                       "Installation d'un composant requis…")
    }

    func testTheServerHintIsShownAsIs() throws {
        let list = try downloads()
        XCTAssertEqual(SunlightDownloads.hint(list[0]), "Steam installe d'abord des composants requis.")
        XCTAssertNil(SunlightDownloads.hint(list[4]))
        var blank = list[0]
        blank.hint = "  "
        XCTAssertNil(SunlightDownloads.hint(blank))
        XCTAssertNil(SunlightDownloads.hint(nil))
    }

    func testEventsCarryTheDependency() {
        func message(_ type: String, _ data: String) -> SSEMessage {
            SSEMessage(event: type, data: #"{"id":1,"type":"\#(type)","data":\#(data)}"#, id: "1")
        }
        guard case .downloadState(let change) = SunlightEvent.decode(message("download.state",
            #"{"provider":"steam","id":"1391110","name":"Steam Linux Runtime 2.0 (soldier)","from":"queued","to":"downloading","dependency":true,"dependency_of":"1030300"}"#)) else {
            return XCTFail("download.state")
        }
        XCTAssertTrue(change.isDependency)
        XCTAssertEqual(change.dependencyOf, "1030300")
        guard case .installFinished(let ref) = SunlightEvent.decode(message("install.finished",
            #"{"provider":"steam","id":"1391110","name":"Steam Linux Runtime 2.0 (soldier)","dependency":true,"dependency_of":"1030300"}"#)) else {
            return XCTFail("install.finished")
        }
        XCTAssertTrue(ref.isDependency)
        guard case .downloadProgress(let d) = SunlightEvent.decode(message("download.progress",
            #"{"provider":"steam","id":"1391110","state":"downloading","dependency":true,"dependency_of":"1030300","progress":{"percent":75}}"#)) else {
            return XCTFail("download.progress")
        }
        XCTAssertEqual(d.parentKey, silksong)
        // Older servers: no field, a plain game.
        guard case .installFinished(let game) = SunlightEvent.decode(message("install.finished",
            #"{"provider":"steam","id":"1030300","name":"Hollow Knight: Silksong"}"#)) else {
            return XCTFail("install.finished")
        }
        XCTAssertFalse(game.isDependency)
    }

    func testMissingAndOddFieldsAreTolerated() throws {
        let json = """
        {"downloads":[
          {"provider":"steam","id":"1"},
          {"provider":"steam","id":"2","state":"downloading","progress":{"bytes_downloaded":"1024","bytes_total":2048.0,
           "percent":null,"speed_bps":"fast","eta_seconds":-1},"dependency":"yes","dependency_of":1030300},
          {"provider":"steam","id":"3","progress":null,"requested_at":"soon","hint":42}
        ]}
        """
        let list = try SunlightJSON.decoder().decode(SunlightDownloadsResponse.self, from: Data(json.utf8)).downloads
        XCTAssertEqual(list.map(\.id), ["1", "2", "3"])
        XCTAssertNil(list[0].state)
        XCTAssertNil(list[0].progress)
        XCTAssertFalse(list[0].isDependency)
        XCTAssertEqual(list[1].progress?.bytesDownloaded, 1024)
        XCTAssertEqual(list[1].progress?.bytesTotal, 2048)
        XCTAssertNil(list[1].progress?.speedBps)
        XCTAssertEqual(list[1].progress?.fraction, 0.5)
        XCTAssertFalse(list[1].isDependency, "an odd value is not a dependency")
        XCTAssertEqual(list[1].dependencyOf, "1030300")
        XCTAssertNil(list[2].progress)
        XCTAssertNil(SunlightJSON.valid(list[2].requestedAt))
        XCTAssertNil(list[2].hint)
        XCTAssertEqual(SunlightDownloads.visible(list).count, 3)
    }
}
