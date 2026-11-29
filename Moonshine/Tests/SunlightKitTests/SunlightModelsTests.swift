import XCTest
@testable import SunlightKit

/// JSON taken from Sunlight's README ("API" section).
final class SunlightModelsTests: XCTestCase {
    private let decoder = SunlightJSON.decoder()

    func testGameFromReadme() throws {
        let json = """
        {
          "provider": "steam", "id": "1145360", "name": "Hades", "steam_appid": 1145360,
          "installed": false, "owned": true, "state": "downloading", "running": false,
          "size_on_disk": 2147483648, "install_dir": "/mnt/games/SteamLibrary/steamapps/common/Hades",
          "library": "/mnt/games/SteamLibrary", "build_id": "16012345",
          "last_played": "2024-11-26T05:46:40Z", "playtime_minutes": 1234,
          "categories": ["Action", "Indie", "RPG"], "tags": ["Single-player", "Full controller support", "Favorites"],
          "artwork": {
            "portrait": "https://cdn.cloudflare.steamstatic.com/steam/apps/1145360/library_600x900.jpg",
            "hero": ".../library_hero.jpg", "logo": ".../logo.png", "header": ".../header.jpg", "icon": "..."
          },
          "progress": {"bytes_downloaded": 5617283945, "bytes_total": 11234567890, "percent": 50,
                       "speed_bps": 31457280, "eta_seconds": 178}
        }
        """
        let game = try decoder.decode(SunlightGame.self, from: Data(json.utf8))
        XCTAssertEqual(game.key, SunlightGameKey(provider: "steam", id: "1145360"))
        XCTAssertEqual(game.name, "Hades")
        XCTAssertEqual(game.state, .downloading)
        XCTAssertFalse(game.isInstalled)
        XCTAssertEqual(game.owned, true)
        XCTAssertEqual(game.sizeOnDisk, 2_147_483_648)
        XCTAssertEqual(game.playtimeMinutes, 1234)
        XCTAssertEqual(game.steamAppID, 1_145_360)
        XCTAssertEqual(game.categories, ["Action", "Indie", "RPG"])
        XCTAssertEqual(game.tags?.last, "Favorites")
        XCTAssertEqual(game.artwork?.portrait, "https://cdn.cloudflare.steamstatic.com/steam/apps/1145360/library_600x900.jpg")
        // Servers before `portrait_clean` don't send it.
        XCTAssertNil(game.artwork?.portraitClean)
        XCTAssertEqual(game.progress?.fraction ?? 0, 0.5, accuracy: 0.0001)
        XCTAssertEqual(game.progress?.etaSeconds, 178)
        XCTAssertEqual(SunlightJSON.valid(game.lastPlayed), ISO8601DateFormatter().date(from: "2024-11-26T05:46:40Z"))
    }

    func testLogoFreePortrait() throws {
        let json = """
        {"portrait": "/v1/games/steam/1/artwork/portrait", "portrait_clean": "https://cdn2.steamgriddb.com/grid/clean.png",
         "hero": "https://cdn2.steamgriddb.com/hero/h.png"}
        """
        let artwork = try decoder.decode(SunlightArtwork.self, from: Data(json.utf8))
        XCTAssertEqual(artwork.portraitClean, "https://cdn2.steamgriddb.com/grid/clean.png")
        XCTAssertEqual(artwork.portrait, "/v1/games/steam/1/artwork/portrait")
        XCTAssertEqual(artwork.hero, "https://cdn2.steamgriddb.com/hero/h.png")
        XCTAssertFalse(try decoder.decode(SunlightArtwork.self, from: Data(#"{"portrait_clean": "x"}"#.utf8)).isEmpty)
        XCTAssertTrue(try decoder.decode(SunlightArtwork.self, from: Data(#"{"portrait_clean": null}"#.utf8)).isEmpty)
        // Encoded back under the server's name (artwork.updated, saved state).
        let encoded = String(decoding: try JSONEncoder().encode(artwork), as: UTF8.self)
        XCTAssertTrue(encoded.contains(#""portrait_clean""#))
    }

    func testDetailsFromReadme() throws {
        let json = """
        {"provider": "steam", "id": "1145360", "name": "Hades", "installed": true, "owned": true, "state": "installed",
         "artwork": {},
         "details": {
          "short_description": "...", "description": "plain text", "description_html": "...",
          "developers": ["Supergiant Games"], "publishers": ["Supergiant Games"],
          "genres": ["Action", "Indie", "RPG"], "features": ["Single-player", "Full controller support"],
          "release_date": "17 Sep, 2020", "website": "...", "required_age": 0, "controller_support": "full",
          "platforms": ["windows", "mac"], "metacritic": {"score": 93, "url": "..."},
          "screenshots": [{"thumbnail": "...", "full": "..."}], "movies": [{"name": "...", "thumbnail": "...", "mp4": "...", "hls": "..."}],
          "source": "steam-store", "language": "fr", "fetched_at": "2026-11-28T10:00:00Z"
         }}
        """
        let game = try decoder.decode(SunlightGame.self, from: Data(json.utf8))
        XCTAssertTrue(game.isInstalled)
        let details = try XCTUnwrap(game.details)
        XCTAssertEqual(details.description, "plain text")
        XCTAssertEqual(details.developers, ["Supergiant Games"])
        XCTAssertEqual(details.controllerSupport, "full")
        XCTAssertEqual(details.metacritic?.score, 93)
        XCTAssertEqual(details.screenshots?.count, 1)
        XCTAssertEqual(details.year, 2020)
    }

    func testNewerReleaseFieldsAndUnknownFields() throws {
        let json = """
        {"release_date": "bientôt", "release_date_iso": "2023-05", "release_year": 2023, "brand_new_field": {"x": 1}}
        """
        let details = try decoder.decode(SunlightDetails.self, from: Data(json.utf8))
        XCTAssertEqual(details.releaseDateISO, "2023-05")
        XCTAssertEqual(details.year, 2023)
    }

    func testUnknownStateIsKept() throws {
        let json = #"{"provider": "gog", "id": "1", "name": "X", "state": "verifying", "installed": true}"#
        let game = try decoder.decode(SunlightGame.self, from: Data(json.utf8))
        XCTAssertEqual(game.state, .other("verifying"))
        XCTAssertFalse(game.currentState.isActive)
    }

    func testMinimalGame() throws {
        // A custom game with nothing but the required fields.
        let json = #"{"provider": "custom", "id": "celeste", "name": "Celeste", "installed": true, "artwork": {"portrait": "/v1/games/custom/celeste/artwork/portrait"}}"#
        let game = try decoder.decode(SunlightGame.self, from: Data(json.utf8))
        XCTAssertTrue(game.isInstalled)
        XCTAssertEqual(game.currentState, .installed)
        XCTAssertNil(game.progress)
    }

    func testInfo() throws {
        let json = """
        {"name": "Tour", "id": "abc", "version": "0.3.0", "api_version": 2, "providers": ["steam", "custom"],
         "fingerprint": "AB:CD", "sunshine_id": "0123-4567", "paired": false}
        """
        let info = try decoder.decode(SunlightInfo.self, from: Data(json.utf8))
        XCTAssertEqual(info.apiVersion, 2)
        XCTAssertEqual(info.sunshineID, "0123-4567")
        XCTAssertEqual(info.paired, false)
        XCTAssertEqual(normalizedFingerprint(info.fingerprint), "abcd")
    }

    func testPairingAnswers() throws {
        let start = try decoder.decode(SunlightPairStart.self, from: Data(
            #"{"pair_id": "p1", "expires_at": "2026-11-28T10:05:00.123456789Z", "fingerprint": "ff"}"#.utf8))
        XCTAssertEqual(start.pairID, "p1")
        let expected = ISO8601DateFormatter().date(from: "2026-11-28T10:05:00Z")!.addingTimeInterval(0.123456789)
        XCTAssertEqual(start.expiresAt!.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.000001)

        let pending = try decoder.decode(SunlightPairStatus.self, from: Data(#"{"status": "pending"}"#.utf8))
        XCTAssertFalse(pending.isApproved)
        let approved = try decoder.decode(SunlightPairStatus.self, from: Data(
            #"{"status": "approved", "token": "t", "client_id": "c", "server_id": "s", "fingerprint": "ff"}"#.utf8))
        XCTAssertTrue(approved.isApproved)
        XCTAssertEqual(approved.token, "t")
    }

    func testLaunchAndSessions() throws {
        let launch = try decoder.decode(SunlightLaunchResponse.self, from: Data("""
        {"pending": {"provider": "steam", "game_id": "570", "name": "Dota 2", "client": "iPhone",
                     "requested_at": "2026-11-28T10:00:00Z", "expires_at": "2026-11-28T10:02:00Z"},
         "sunshine_app": "Sunlight"}
        """.utf8))
        XCTAssertEqual(launch.sunshineApp, "Sunlight")
        XCTAssertEqual(launch.pending?.gameID, "570")

        // README example, "started_at": "..." included: a bad date must not fail the rest.
        let session = try decoder.decode(SunlightSession.self, from: Data("""
        {"id": "40a478e645e7bc6f", "provider": "steam", "game_id": "570", "name": "Dota 2",
         "state": "running", "pid": 2037, "started_at": "...",
         "stream": {"app_name": "Sunlight", "width": 2560, "height": 1440, "fps": 120, "hdr": true}}
        """.utf8))
        XCTAssertEqual(session.key, SunlightGameKey(provider: "steam", id: "570"))
        XCTAssertTrue(session.isLive)
        XCTAssertNil(SunlightJSON.valid(session.startedAt))
    }

    func testProvidersAndCapabilities() throws {
        let json = """
        {"providers": [
          {"id": "steam", "name": "Steam", "capabilities": {"launch": true, "stop": true, "install": true, "metadata": true, "artwork": true, "edit": false,
                                                             "cancel": true, "pause": true, "install_library": true}},
          {"id": "custom", "name": "Custom games", "capabilities": {"launch": true, "stop": true, "install": false}}
        ]}
        """
        let providers = try decoder.decode(SunlightProvidersResponse.self, from: Data(json.utf8)).providers
        XCTAssertEqual(providers.first?.capabilities?.cancel, true)
        XCTAssertEqual(providers.first?.capabilities?.installLibrary, true)
        XCTAssertNil(providers.last?.capabilities?.cancel)
    }

    func testErrorBody() throws {
        let body = try decoder.decode(SunlightErrorBody.self, from: Data(
            #"{"error": {"code": "already_installed", "message": "game already installed"}}"#.utf8))
        XCTAssertEqual(body.error.code, "already_installed")
    }

    func testHTTPErrors() {
        XCTAssertNil(SunlightError(status: 204, body: Data()))
        XCTAssertEqual(SunlightError(status: 401, body: Data()), .unauthorized)
        for code in ["pair_denied", "pair_expired", "pair_not_found"] {
            let error = SunlightError(status: 404, body: Data(#"{"error": {"code": "\#(code)", "message": "m"}, "extra": 1}"#.utf8))
            XCTAssertEqual(error, .http(status: 404, code: code, message: "m"))
            XCTAssertNotEqual(error?.errorDescription, "m", "a French text for \(code)")
        }
        XCTAssertEqual(SunlightError(status: 500, body: Data("oops".utf8)), .http(status: 500, code: nil, message: nil))
    }

    func testDates() {
        XCTAssertNil(SunlightJSON.date(from: "0001-01-01T00:00:00Z"))
        XCTAssertNotNil(SunlightJSON.date(from: "2026-11-28T10:00:00+01:00"))
        XCTAssertNotNil(SunlightJSON.date(from: "2026-11-28T10:00:00.5Z"))
        XCTAssertNil(SunlightJSON.date(from: "..."))
    }

    func testScopedAddressesMakeValidURLs() {
        // Bonjour resolution gives "192.168.1.20%en0".
        XCTAssertEqual(SunlightEndpoint(host: "192.168.1.20%en0", port: 47900).baseURL.absoluteString, "https://192.168.1.20:47900")
        XCTAssertEqual(SunlightEndpoint(host: "fe80::1%en0", port: 47900).baseURL.absoluteString, "https://[fe80::1]:47900")
    }

    func testEndpointParsing() {
        XCTAssertEqual(SunlightEndpoint(parsing: "192.168.1.20"), SunlightEndpoint(host: "192.168.1.20", port: 47900))
        XCTAssertEqual(SunlightEndpoint(parsing: " pc.local:1234 "), SunlightEndpoint(host: "pc.local", port: 1234))
        XCTAssertEqual(SunlightEndpoint(parsing: "https://pc:47900/"), SunlightEndpoint(host: "pc", port: 47900))
        XCTAssertEqual(SunlightEndpoint(parsing: "[fe80::1]:47901"), SunlightEndpoint(host: "fe80::1", port: 47901))
        XCTAssertEqual(SunlightEndpoint(parsing: "fe80::1"), SunlightEndpoint(host: "fe80::1", port: 47900))
        XCTAssertNil(SunlightEndpoint(parsing: ""))
        XCTAssertNil(SunlightEndpoint(parsing: "pc:notaport"))
        XCTAssertEqual(SunlightEndpoint(host: "fe80::1").baseURL.absoluteString, "https://[fe80::1]:47900")
    }

    func testResolveArtwork() {
        let client = SunlightClient(endpoint: SunlightEndpoint(host: "192.168.1.20"), fingerprint: nil, token: nil)
        let local = client.resolve("/v1/games/custom/celeste/artwork/portrait")
        XCTAssertEqual(local?.absoluteString, "https://192.168.1.20:47900/v1/games/custom/celeste/artwork/portrait")
        XCTAssertTrue(client.isServerURL(local!))
        let cdn = client.resolve("https://cdn.example/a.jpg")!
        XCTAssertFalse(client.isServerURL(cdn))
        XCTAssertNil(client.resolve(""))
    }

    func testDiscoveryTXT() {
        let companion = DiscoveredCompanion(name: "Tour", txt: [
            "id": "srv1", "fp": "AA:bb", "api": "2", "version": "0.3.0", "stores": "steam, custom,lichii", "sunshine_id": "uuid-1",
        ])
        XCTAssertEqual(companion.serverID, "srv1")
        XCTAssertEqual(companion.fingerprint, "aabb")
        XCTAssertEqual(companion.apiVersion, 2)
        XCTAssertEqual(companion.stores, ["steam", "custom", "lichii"])
        XCTAssertEqual(companion.sunshineID, "uuid-1")
        let bare = DiscoveredCompanion(name: "Old", txt: ["sunshine_id": ""])
        XCTAssertNil(bare.sunshineID)
        XCTAssertEqual(bare.id, "Old")
    }

    // MARK: Additions listed in /v1/info "features"

    func testFeaturesActivityAndMarks() throws {
        let info = try SunlightJSON.decoder().decode(SunlightInfo.self, from: Data("""
        {"name": "PC", "id": "s", "api_version": 2, "features": ["cancel", "unpair", "activity", "marks"]}
        """.utf8))
        XCTAssertEqual(info.features, ["cancel", "unpair", "activity", "marks"])

        let game = try SunlightJSON.decoder().decode(SunlightGame.self, from: Data("""
        {"provider": "steam", "id": "570", "name": "Dota 2", "installed": true, "favorite": true,
         "activity": {"last_played": "2026-11-28T21:40:00Z", "last_session_seconds": 5400, "total_seconds": 72000, "sessions": 14}}
        """.utf8))
        XCTAssertEqual(game.favorite, true)
        XCTAssertNil(game.hidden)
        XCTAssertEqual(game.activity?.lastSessionSeconds, 5400)
        XCTAssertEqual(game.activity?.totalSeconds, 72000)
        XCTAssertEqual(game.activity?.sessions, 14)
        XCTAssertEqual(game.activity?.lastPlayed, SunlightJSON.date(from: "2026-11-28T21:40:00Z"))

        let marks = try SunlightJSON.decoder().decode(SunlightMarks.self, from: Data("""
        {"provider": "steam", "id": "570", "name": "Dota 2", "favorite": false, "hidden": true}
        """.utf8))
        XCTAssertEqual(marks.key, SunlightGameKey(provider: "steam", id: "570"))
        XCTAssertEqual(marks.hidden, true)
    }

    func testLibrariesFromReadme() throws {
        let libraries = try SunlightJSON.decoder().decode(SunlightLibraries.self, from: Data("""
        {"libraries": [{"provider": "steam", "path": "/home/steamheadless/.local/share/Steam", "total_bytes": 500107862016,
                        "free_bytes": 120034123776, "used_bytes": 210453397504, "disk_id": "2049", "games": 12},
                       {"provider": "steam", "path": "/mnt/games/GameLibrary/Steam", "label": "Games", "total_bytes": 4000787030016,
                        "free_bytes": 1820000000000, "used_bytes": 1500000000000, "disk_id": "2065", "games": 48}],
         "disks": [{"id": "2049", "total_bytes": 500107862016, "free_bytes": 120034123776, "used_bytes": 210453397504,
                    "libraries": ["/home/steamheadless/.local/share/Steam"]}, {"id": "2065", "...": "..."}],
         "total_bytes": 4500894892032, "free_bytes": 1940034123776, "used_bytes": 1710453397504}
        """.utf8))
        XCTAssertEqual(libraries.libraries?.count, 2)
        XCTAssertEqual(libraries.libraries?.last?.label, "Games")
        XCTAssertEqual(libraries.libraries?.first?.usedBytes, 210453397504)
        XCTAssertEqual(libraries.libraries?.first?.diskID, "2049")
        XCTAssertEqual(libraries.disks?.map(\.id), ["2049", "2065"])
        XCTAssertNil(libraries.disks?.last?.totalBytes)
        XCTAssertEqual(libraries.freeBytes, 1940034123776)
    }

    func testLaunchAnswerWithRunningSessions() throws {
        let answer = try SunlightJSON.decoder().decode(SunlightLaunchResponse.self, from: Data("""
        {"pending": {"provider": "steam", "game_id": "570", "name": "Dota 2", "queued_at": "2026-11-28T10:00:00Z", "expires_at": "2026-11-28T10:02:00Z"},
         "sunshine_app": "Sunlight",
         "running": [{"id": "a1", "provider": "steam", "game_id": "1145360", "name": "Hades", "state": "running", "started_at": "2026-11-28T09:00:00Z"}]}
        """.utf8))
        XCTAssertEqual(answer.sunshineApp, "Sunlight")
        XCTAssertEqual(answer.running?.count, 1)
        XCTAssertEqual(answer.running?.first?.name, "Hades")
        // Older servers: no "running".
        let old = try SunlightJSON.decoder().decode(SunlightLaunchResponse.self, from: Data(#"{"sunshine_app": "Sunlight"}"#.utf8))
        XCTAssertNil(old.running)
    }
}
