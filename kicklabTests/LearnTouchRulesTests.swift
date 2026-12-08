import CoreGraphics
import XCTest
@testable import kicklab

@MainActor
final class LearnTouchRulesTests: XCTestCase {
    func testLessonsAskForTheirFootHeightAndCatch() {
        let other = LearnTouchRules.lesson("other-foot-catch")
        XCTAssertEqual(other.feet, .switchEachTry)
        XCTAssertTrue(other.endsWithCatch)
        XCTAssertEqual(LearnTouchRules.lesson("other-foot-rhythm").feet, .switchEachTry)
        XCTAssertFalse(LearnTouchRules.lesson("other-foot-rhythm").endsWithCatch)
        XCTAssertEqual(LearnTouchRules.lesson("alternate-catch").feet, .alternate)
        XCTAssertEqual(LearnTouchRules.lesson("low-touches").ceiling, .waist)
        XCTAssertEqual(LearnTouchRules.lesson("keep-close").ceiling, .chest)
        for id in ["touch-catch", "find-laces", "thigh-catch", "two-touch"] {
            XCTAssertTrue(LearnTouchRules.lesson(id).endsWithCatch, id)
        }
        let plain = LearnTouchRules.lesson("steady-five")
        XCTAssertEqual(plain.feet, .any)
        XCTAssertNil(plain.ceiling)
        XCTAssertFalse(plain.endsWithCatch)
    }

    /// Feet are only compared, so a camera that swaps left and right still judges correctly.
    func testBothFeetDrillWantsEachTryOnTheOtherFoot() {
        let rules = LearnTouchRules.lesson("other-foot-catch")
        // The first try can use either foot.
        XCTAssertEqual(rules.judge(.left, previous: nil, previousTry: nil, firstInTry: true), .counts)
        XCTAssertEqual(rules.judge(.right, previous: nil, previousTry: .left, firstInTry: true), .counts)
        XCTAssertEqual(rules.judge(.left, previous: nil, previousTry: .left, firstInTry: true), .useOtherFoot)
        // Only the start of a try is checked, and unknown feet count.
        XCTAssertEqual(rules.judge(.left, previous: .right, previousTry: .left, firstInTry: false), .counts)
        XCTAssertEqual(rules.judge(nil, previous: nil, previousTry: .left, firstInTry: true), .counts)
    }

    func testAlternatingDrillEndsOnTheSameFootTwice() {
        let rules = LearnTouchRules.lesson("alternate-catch")
        XCTAssertEqual(rules.judge(.left, previous: nil, previousTry: nil, firstInTry: true), .counts)
        XCTAssertEqual(rules.judge(.right, previous: .left, previousTry: nil, firstInTry: false), .counts)
        XCTAssertEqual(rules.judge(.left, previous: .left, previousTry: nil, firstInTry: false), .sameFootTwice)
        XCTAssertEqual(rules.judge(nil, previous: .left, previousTry: nil, firstInTry: false), .counts)
        XCTAssertEqual(LearnTouchRules.lesson("steady-five").judge(.left, previous: .left, previousTry: .left, firstInTry: true), .counts)
    }

    func testBodyLinesFollowTheStandingPlayer() {
        var body = LearnBodyFrame()
        XCTAssertNil(body.y(0.5))
        for _ in 0..<5 { body.observe(CGRect(x: 0.4, y: 0.1, width: 0.2, height: 0.8)) }
        // A raised knee or a crouch in one box doesn't move the lines.
        body.observe(CGRect(x: 0.4, y: 0.3, width: 0.2, height: 0.6))
        XCTAssertEqual(body.y(0.5) ?? 0, 0.5, accuracy: 0.001)
        XCTAssertEqual(body.y(0) ?? 0, 0.1, accuracy: 0.001)
        // Too small to be the player.
        body.observe(CGRect(x: 0, y: 0, width: 0.05, height: 0.05))
        XCTAssertEqual(body.y(1) ?? 0, 0.9, accuracy: 0.001)
    }

    private func standing() -> LearnBodyFrame {
        var body = LearnBodyFrame()
        for _ in 0..<5 { body.observe(CGRect(x: 0.4, y: 0.1, width: 0.2, height: 0.8)) }
        return body
    }

    func testABallHeldInFrontOfTheBodyIsACatch() {
        let body = standing()
        let start = Date()
        var watch = LearnCatchWatch(started: start)
        XCTAssertNil(watch.observe(ball: CGPoint(x: 0.5, y: 0.88), body: body, at: start))
        XCTAssertNil(watch.observe(ball: CGPoint(x: 0.5, y: 0.45), body: body, at: start + 0.2))
        XCTAssertNil(watch.observe(ball: CGPoint(x: 0.5, y: 0.40), body: body, at: start + 0.35))
        XCTAssertNil(watch.observe(ball: CGPoint(x: 0.5, y: 0.41), body: body, at: start + 0.5))
        XCTAssertEqual(watch.observe(ball: CGPoint(x: 0.5, y: 0.41), body: body, at: start + 0.8), .caught)
    }

    func testABallThatRisesAndFallsToTheFloorIsADrop() {
        let body = standing()
        let start = Date()
        var watch = LearnCatchWatch(started: start)
        XCTAssertNil(watch.observe(ball: CGPoint(x: 0.5, y: 0.85), body: body, at: start))
        XCTAssertNil(watch.observe(ball: CGPoint(x: 0.5, y: 0.5), body: body, at: start + 0.25))
        XCTAssertNil(watch.observe(ball: CGPoint(x: 0.5, y: 0.7), body: body, at: start + 0.5))
        XCTAssertEqual(watch.observe(ball: CGPoint(x: 0.5, y: 0.83), body: body, at: start + 0.65), .dropped)
    }

    func testAFlightPastTheChestIsNotACatch() {
        let body = standing()
        let start = Date()
        var watch = LearnCatchWatch(started: start)
        for (step, y) in [0.85, 0.6, 0.45, 0.38, 0.45, 0.6].enumerated() {
            XCTAssertNil(watch.observe(ball: CGPoint(x: 0.5, y: y), body: body, at: start + Double(step) * 0.12))
        }
    }

    func testABallThatDisappearsIntoTheHandsIsACatch() {
        let body = standing()
        let start = Date()
        var watch = LearnCatchWatch(started: start)
        _ = watch.observe(ball: CGPoint(x: 0.5, y: 0.5), body: body, at: start)
        XCTAssertNil(watch.observe(ball: nil, body: body, at: start + 0.1))
        XCTAssertEqual(watch.observe(ball: nil, body: body, at: start + 0.55), .caught)
    }

    func testAnotherTouchOrTheTimeoutSettleTheCatch() {
        let body = standing()
        let start = Date()
        var watch = LearnCatchWatch(started: start)
        XCTAssertEqual(watch.touched(), .keptGoing)
        _ = watch.observe(ball: CGPoint(x: 0.5, y: 0.8), body: body, at: start + 0.1)
        XCTAssertNil(watch.timedOut(at: start + 1))
        XCTAssertEqual(watch.timedOut(at: start + LearnCatchWatch.window), .dropped)
        let quiet = LearnCatchWatch(started: start)
        XCTAssertEqual(quiet.timedOut(at: start + LearnCatchWatch.window), .caught)
    }

    func testMissedTriesDoNotEarnStars() {
        let result = LearnTryResult(tries: [1, 1, 1], goal: 1, misses: [nil, .dropped, nil])
        XCTAssertEqual(result.stars, 2)
        XCTAssertTrue(result.hit(0))
        XCTAssertFalse(result.hit(1))
        XCTAssertEqual(result.miss(1), .dropped)
        XCTAssertNil(result.miss(5))
        XCTAssertEqual(LearnTryResult(tries: [2, 1], goal: 2).stars, 1)
    }
}
