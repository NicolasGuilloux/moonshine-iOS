import XCTest
@testable import SunlightKit

/// Sunlight replaces Sunshine's app list; SteamGridDB is the app's own
/// only for PCs that have just Sunshine.
final class LibrarySourceTests: XCTestCase {
    private let limit = LibrarySource.waitLimit

    // MARK: Which list

    func testConnectedSunlightIsTheOnlySource() {
        // Through Sunshine's pairing or a token alike: authenticated, games in.
        XCTAssertEqual(LibrarySource.choose(.connected(libraryLoaded: true), waited: 0), .sunlight)
        // Long after the wait, still Sunlight only.
        XCTAssertEqual(LibrarySource.choose(.connected(libraryLoaded: true), waited: 3600), .sunlight)
    }

    func testNoUsableSunlightMeansSunshine() {
        // Absent: no wait at all, Sunshine's list as before Sunlight.
        XCTAssertEqual(LibrarySource.choose(.absent, waited: 0), .sunshine)
        // Not paired, or a 401 (back to unpaired).
        XCTAssertEqual(LibrarySource.choose(.unpaired, waited: 0), .sunshine)
        // Unreachable.
        XCTAssertEqual(LibrarySource.choose(.unreachable, waited: 0), .sunshine)
    }

    func testConnectingWaitsThenFallsBackToSunshine() {
        XCTAssertEqual(LibrarySource.choose(.connecting, waited: 0), .waiting)
        XCTAssertEqual(LibrarySource.choose(.connecting, waited: limit - 0.1), .waiting)
        XCTAssertEqual(LibrarySource.choose(.connecting, waited: limit), .sunshine)
        // Authenticated but the games are not in yet: same.
        XCTAssertEqual(LibrarySource.choose(.connected(libraryLoaded: false), waited: 1), .waiting)
        XCTAssertEqual(LibrarySource.choose(.connected(libraryLoaded: false), waited: limit + 1), .sunshine)
        // The library arrives after the timeout: Sunlight takes over.
        XCTAssertEqual(LibrarySource.choose(.connected(libraryLoaded: true), waited: limit + 5), .sunlight)
    }

    func testTheWaitIsShort() {
        XCTAssertGreaterThan(limit, 1)
        XCTAssertLessThanOrEqual(limit, 5)
    }

    // MARK: SteamGridDB

    func testSteamGridDBIsOffWhenSunlightIsPresent() {
        XCTAssertFalse(LibrarySource.usesOwnSteamGridDB(sunlightConnected: true, hasKey: true))
        XCTAssertFalse(LibrarySource.usesOwnSteamGridDB(sunlightConnected: true, hasKey: false))
    }

    func testSteamGridDBWorksAsBeforeWithoutSunlight() {
        XCTAssertTrue(LibrarySource.usesOwnSteamGridDB(sunlightConnected: false, hasKey: true))
        XCTAssertFalse(LibrarySource.usesOwnSteamGridDB(sunlightConnected: false, hasKey: false))
    }

    // MARK: The Sunshine page

    func testSunshinePageInFrenchAndEnglish() {
        let fr = SunshineSettingsText(languages: ["fr-FR", "en-US"])
        let en = SunshineSettingsText(languages: ["en-GB"])
        XCTAssertEqual(fr.title, "Sunshine")
        XCTAssertEqual(en.title, "Sunshine")
        XCTAssertEqual(fr.managedBySunlight,
                       "Sunlight fournit déjà les jaquettes et les métadonnées (SteamGridDB est géré par Sunlight).")
        XCTAssertTrue(en.managedBySunlight.hasPrefix("Sunlight already provides"))
        XCTAssertNotEqual(fr.intro, en.intro)
        // Any other language: English.
        XCTAssertFalse(SunshineSettingsText(languages: ["de-DE"]).french)
        XCTAssertFalse(SunshineSettingsText(languages: []).french)
    }

    func testOptionsRowValue() {
        let fr = SunshineSettingsText(languages: ["fr"])
        XCTAssertEqual(fr.rowValue(managedBySunlight: true, keySuffix: "abcd"), "Géré par Sunlight")
        XCTAssertEqual(fr.rowValue(managedBySunlight: false, keySuffix: "abcd"), "SteamGridDB · •••• abcd")
        XCTAssertEqual(fr.rowValue(managedBySunlight: false, keySuffix: nil), "SteamGridDB non configuré")
        XCTAssertEqual(SunshineSettingsText(languages: ["en"]).rowValue(managedBySunlight: true, keySuffix: nil), "Managed by Sunlight")
    }
}
