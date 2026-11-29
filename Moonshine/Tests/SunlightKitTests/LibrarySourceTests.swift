import XCTest
@testable import SunlightKit

/// Sunlight replaces Sunshine's app list.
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
}
