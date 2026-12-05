import XCTest

@testable import Agent44Core

/// The motion contract (agent44-nextjs docs/sdk/motion.md): the same numbers as every client.
final class MotionTests: XCTestCase {
    func testTokensMatchTheContract() {
        XCTAssertEqual(
            [Agent44Motion.micro, Agent44Motion.short, Agent44Motion.medium, Agent44Motion.long, Agent44Motion.exit], [0.12, 0.2, 0.28, 0.34, 0.24])
        XCTAssertEqual([Agent44Motion.typingLoop, Agent44Motion.scanLoop, Agent44Motion.blinkLoop], [1.2, 1.8, 5.5])
        XCTAssertTrue(Agent44Motion.enter == (0.33, 1, 0.68, 1))
        XCTAssertTrue(Agent44Motion.leave == (0.32, 0, 0.67, 0))
        XCTAssertTrue(Agent44Motion.move == (0.65, 0, 0.35, 1))
        XCTAssertEqual(Agent44Motion.springDamping / (2 * Agent44Motion.springStiffness.squareRoot()), 0.8, accuracy: 1e-9)
    }

    func testCurvesAndBeats() {
        XCTAssertEqual(Agent44Motion.cubicBezier(Agent44Motion.move, 0.5), 0.5, accuracy: 0.01)
        XCTAssertGreaterThan(Agent44Motion.cubicBezier(Agent44Motion.enter, 0.25), 0.5)
        XCTAssertEqual(Agent44Motion.blink(0.5), 1)
        XCTAssertEqual(Agent44Motion.blink(0.95), 0.1, accuracy: 1e-9)
        XCTAssertEqual(Agent44Motion.typingDot(0, at: 0.4), 1, accuracy: 0.01)
        XCTAssertEqual(Agent44Motion.typingDot(1, at: 0.4 + 1.0 / 6), 1, accuracy: 0.01)
    }

    func testOnlyMessagesThatArriveLaterComeIn() {
        let first = Agent44Motion.entrances(ids: ["a", "b"], mine: [:], known: nil)
        XCTAssertEqual(first.delays, [:], "the first load is drawn as it is")
        let next = Agent44Motion.entrances(ids: ["a", "b", "c", "d", "e", "f", "g"], mine: ["d": true], known: first.known)
        XCTAssertEqual(next.delays["c"], 0)
        XCTAssertEqual(next.delays["d"], 0, "the user's own rises at once")
        XCTAssertEqual(next.delays["e"]!, 0.04, accuracy: 1e-9)
        XCTAssertEqual(next.delays["g"]!, 0.12, accuracy: 1e-9, "at most three steps")
        XCTAssertNil(next.delays["a"])
    }
}
