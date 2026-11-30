import XCTest
@testable import SunlightKit

final class StreamRevealTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }
    private typealias T = StreamReveal.Timing

    func testModes() {
        XCTAssertEqual(StreamReveal.mode(sunlightGame: false, desktop: false, resume: false, serverHasGameReady: true), .firstFrame)
        XCTAssertEqual(StreamReveal.mode(sunlightGame: true, desktop: true, resume: false, serverHasGameReady: true), .firstFrame)
        XCTAssertEqual(StreamReveal.mode(sunlightGame: true, desktop: false, resume: true, serverHasGameReady: false), .firstFrame)
        XCTAssertEqual(StreamReveal.mode(sunlightGame: true, desktop: false, resume: false, serverHasGameReady: true), .gameReady)
        XCTAssertEqual(StreamReveal.mode(sunlightGame: true, desktop: false, resume: false, serverHasGameReady: false), .afterStart)
    }

    func testNothingBeforeTheFirstFrame() {
        for mode in [StreamReveal.Mode.firstFrame, .gameReady, .afterStart] {
            var r = StreamReveal(mode: mode)
            XCTAssertEqual(r.phase, .connecting)
            r.connected(at: at(0))
            r.gameReady(at: at(1), reason: "fullscreen")
            XCTAssertNil(r.revealDate, "\(mode)")
            XCTAssertFalse(r.shouldReveal(at: at(100)))
        }
    }

    func testFirstFrameRevealsRightAway() {
        var r = StreamReveal(mode: .firstFrame)
        r.connected(at: at(0))
        XCTAssertEqual(r.phase, .starting)
        r.firstFrame(at: at(2))
        XCTAssertFalse(r.shouldReveal(at: at(2)))
        XCTAssertTrue(r.shouldReveal(at: at(2 + T.firstFrameGrace)))
    }

    func testGameReadyWaitsForTheSignal() {
        var r = StreamReveal(mode: .gameReady)
        r.connected(at: at(0))
        r.firstFrame(at: at(1))
        XCTAssertEqual(r.phase, .starting)
        XCTAssertFalse(r.shouldReveal(at: at(10)))
        r.gameStarted(at: at(5))
        XCTAssertEqual(r.phase, .finishing)
        XCTAssertFalse(r.shouldReveal(at: at(12)))
        r.gameReady(at: at(12), reason: "fullscreen")
        XCTAssertTrue(r.shouldReveal(at: at(12)))
        XCTAssertEqual(r.readyReason, "fullscreen")
    }

    func testGameReadyBeforeTheFirstFrame() {
        var r = StreamReveal(mode: .gameReady)
        r.gameReady(at: at(1), reason: "immediate")
        r.firstFrame(at: at(3))
        XCTAssertEqual(r.revealDate, at(3 + T.firstFrameGrace))
    }

    func testGameReadyBackstop() {
        var r = StreamReveal(mode: .gameReady)
        r.firstFrame(at: at(1))
        XCTAssertFalse(r.shouldReveal(at: at(1 + T.readyCap - 0.1)))
        XCTAssertTrue(r.shouldReveal(at: at(1 + T.readyCap)))
    }

    func testAfterStartSettles() {
        var r = StreamReveal(mode: .afterStart)
        r.connected(at: at(0))
        r.firstFrame(at: at(1))
        r.gameStarted(at: at(6))
        XCTAssertFalse(r.shouldReveal(at: at(6 + T.settleAfterStart - 0.1)))
        XCTAssertTrue(r.shouldReveal(at: at(6 + T.settleAfterStart)))
    }

    func testAfterStartCountsFromTheFirstFrame() {
        // game.started came before any picture: the settle starts with the frames.
        var r = StreamReveal(mode: .afterStart)
        r.gameStarted(at: at(0))
        r.firstFrame(at: at(3))
        XCTAssertEqual(r.revealDate, at(3 + T.settleAfterStart))
    }

    func testAfterStartCap() {
        var r = StreamReveal(mode: .afterStart)
        r.firstFrame(at: at(1))
        XCTAssertEqual(r.revealDate, at(1 + T.fallbackCap))
        // A late game.started never pushes the reveal past the cap.
        r.gameStarted(at: at(1 + T.fallbackCap - 1))
        XCTAssertEqual(r.revealDate, at(1 + T.fallbackCap))
    }

    func testGameStoppedRevealsNow() {
        for mode in [StreamReveal.Mode.gameReady, .afterStart] {
            var r = StreamReveal(mode: mode)
            r.firstFrame(at: at(1))
            r.gameStopped(at: at(4))
            XCTAssertTrue(r.shouldReveal(at: at(4)), "\(mode)")
        }
    }

    func testFirstSignalWins() {
        var r = StreamReveal(mode: .afterStart)
        r.firstFrame(at: at(1))
        r.firstFrame(at: at(9))
        r.gameStarted(at: at(2))
        r.gameStarted(at: at(8))
        XCTAssertEqual(r.firstFrameAt, at(1))
        XCTAssertEqual(r.revealDate, at(2 + T.settleAfterStart))
    }
}
