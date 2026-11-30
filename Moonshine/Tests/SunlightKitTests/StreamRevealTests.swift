import XCTest
@testable import SunlightKit

final class StreamRevealTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }
    private typealias T = StreamReveal.Timing
    /// Far past every delay: a Sunlight game must still not lift by itself.
    private let hourLater: TimeInterval = 3600

    func testModes() {
        XCTAssertEqual(StreamReveal.mode(sunlightGame: false, desktop: false, resume: false, serverHasGameReady: true), .firstFrame)
        XCTAssertEqual(StreamReveal.mode(sunlightGame: true, desktop: true, resume: false, serverHasGameReady: true), .firstFrame)
        XCTAssertEqual(StreamReveal.mode(sunlightGame: true, desktop: false, resume: true, serverHasGameReady: false), .firstFrame)
        XCTAssertEqual(StreamReveal.mode(sunlightGame: true, desktop: false, resume: false, serverHasGameReady: true), .gameReady)
        XCTAssertEqual(StreamReveal.mode(sunlightGame: true, desktop: false, resume: false, serverHasGameReady: false), .manual)
    }

    func testDetectionReasons() {
        for reason in ["fullscreen", "window", "image", "log", "command", "immediate", "something-new", nil] {
            XCTAssertTrue(StreamReveal.isDetection(reason), "\(reason ?? "nil")")
        }
        XCTAssertFalse(StreamReveal.isDetection("timeout"))
    }

    func testNothingBeforeTheFirstFrame() {
        for mode in [StreamReveal.Mode.firstFrame, .gameReady, .manual] {
            var r = StreamReveal(mode: mode)
            XCTAssertEqual(r.phase, .connecting)
            r.connected(at: at(0))
            r.gameReady(at: at(1), reason: "fullscreen")
            XCTAssertNil(r.revealDate, "\(mode)")
            XCTAssertNil(r.offer(at: at(hourLater)), "\(mode)")
        }
    }

    func testFirstFrameRevealsRightAway() {
        var r = StreamReveal(mode: .firstFrame)
        r.connected(at: at(0))
        XCTAssertEqual(r.phase, .starting)
        r.firstFrame(at: at(2))
        XCTAssertFalse(r.shouldReveal(at: at(2)))
        XCTAssertTrue(r.shouldReveal(at: at(2 + T.firstFrameGrace)))
        XCTAssertNil(r.offer(at: at(hourLater)))
    }

    func testGameReadyWaitsForADetectionOnly() {
        var r = StreamReveal(mode: .gameReady)
        r.connected(at: at(0))
        r.firstFrame(at: at(1))
        XCTAssertEqual(r.phase, .starting)
        r.gameStarted(at: at(5))
        XCTAssertEqual(r.phase, .finishing)
        // No timer: started long ago, still covered.
        XCTAssertFalse(r.shouldReveal(at: at(hourLater)))
        let detection = SunlightReadyDetection(match: "any", elapsedMs: 39000, probes: [
            .init(type: "image", matched: true, score: 0.987, bestScore: 0.987, threshold: 0.9)])
        r.gameReady(at: at(12), reason: "image", detection: detection)
        XCTAssertTrue(r.detected)
        XCTAssertTrue(r.shouldReveal(at: at(12)))
        XCTAssertEqual(r.detection, detection)
        XCTAssertNil(r.offer(at: at(12)))
    }

    func testUnknownReasonIsADetection() {
        var r = StreamReveal(mode: .gameReady)
        r.firstFrame(at: at(1))
        r.gameReady(at: at(3), reason: "neural-net")
        XCTAssertTrue(r.shouldReveal(at: at(3)))
    }

    func testDetectionBeforeTheFirstFrame() {
        var r = StreamReveal(mode: .gameReady)
        r.gameReady(at: at(1), reason: "immediate")
        r.firstFrame(at: at(3))
        XCTAssertEqual(r.revealDate, at(3 + T.firstFrameGrace))
    }

    func testTimeoutOffersTheStreamWithoutRevealing() {
        var r = StreamReveal(mode: .gameReady)
        r.firstFrame(at: at(1))
        r.gameReady(at: at(46), reason: "timeout")
        XCTAssertFalse(r.detected)
        XCTAssertNil(r.revealDate)
        XCTAssertFalse(r.shouldReveal(at: at(hourLater)))
        XCTAssertEqual(r.offer(at: at(46)), .notDetected)
        // The first answer counts: a later one does not turn it into a detection.
        r.gameReady(at: at(50), reason: "fullscreen")
        XCTAssertEqual(r.offer(at: at(50)), .notDetected)
    }

    func testNoAnswerOffersTheStreamAfterALongWait() {
        var r = StreamReveal(mode: .gameReady)
        r.firstFrame(at: at(1))
        XCTAssertNil(r.offer(at: at(1 + T.noAnswerOffer - 0.1)))
        XCTAssertEqual(r.offer(at: at(1 + T.noAnswerOffer)), .noAnswer)
        XCTAssertFalse(r.shouldReveal(at: at(hourLater)))
        // A detection afterwards still lifts it.
        r.gameReady(at: at(80), reason: "window")
        XCTAssertNil(r.offer(at: at(80)))
        XCTAssertTrue(r.shouldReveal(at: at(80)))
    }

    func testOlderSunlightOffersTheStreamOnceFramesFlow() {
        var r = StreamReveal(mode: .manual)
        r.connected(at: at(0))
        XCTAssertNil(r.offer(at: at(0)))
        r.firstFrame(at: at(1))
        XCTAssertEqual(r.offer(at: at(1)), .noDetection)
        r.gameStarted(at: at(2))
        XCTAssertEqual(r.phase, .finishing)
        XCTAssertFalse(r.shouldReveal(at: at(hourLater)))
    }

    func testGameStoppedOffersTheStream() {
        for mode in [StreamReveal.Mode.gameReady, .manual] {
            var r = StreamReveal(mode: mode)
            r.firstFrame(at: at(1))
            r.gameStopped(at: at(4))
            XCTAssertEqual(r.offer(at: at(4)), .gameStopped, "\(mode)")
            XCTAssertFalse(r.shouldReveal(at: at(hourLater)), "\(mode)")
        }
    }

    func testFirstSignalWins() {
        var r = StreamReveal(mode: .gameReady)
        r.firstFrame(at: at(1))
        r.firstFrame(at: at(9))
        r.gameStarted(at: at(2))
        r.gameStarted(at: at(8))
        XCTAssertEqual(r.firstFrameAt, at(1))
        XCTAssertEqual(r.gameStartedAt, at(2))
    }
}
