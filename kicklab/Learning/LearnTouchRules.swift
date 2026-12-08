import CoreGraphics
import Foundation

/// Why a camera try missed its goal, beyond too few touches.
enum LearnTryMiss: String, Equatable {
    /// A touch-and-catch try where the ball reached the floor instead of the hands.
    case dropped
    /// The player kept juggling instead of catching after the goal touch.
    case notCaught
    /// A low or close drill where the ball flew above its line.
    case tooHigh
    /// An alternating drill where one foot touched twice in a row.
    case sameFoot

    /// The short label on the try tile and the between-tries card.
    var label: String {
        switch self {
        case .dropped: "Dropped"
        case .notCaught: "No catch"
        case .tooHigh: "Too high"
        case .sameFoot: "Same foot"
        }
    }
}

/// What a lesson asks of each touch, checked live from the camera. Whenever the camera can't
/// tell (no foot read, no body in view) the touch gets the benefit of the doubt.
struct LearnTouchRules: Equatable {
    enum Feet: Equatable {
        case any
        /// Every touch with this foot; the other foot's touches don't count.
        case only(TouchFoot)
        /// Each touch with the other foot from the one before.
        case alternate
    }

    /// The highest line the ball may fly to after a touch.
    enum Ceiling: Equatable {
        case chest, waist

        /// Down from the top of the head, as a share of standing height.
        var fraction: CGFloat { self == .chest ? 0.28 : 0.5 }
        var line: String { self == .chest ? "Too high. Keep it below your chest." : "Too high. Keep it below your waist." }
    }

    var feet: Feet = .any
    var ceiling: Ceiling?
    var endsWithCatch = false

    /// The lesson's rules. `foot` is the side picked before the try, for the one-foot drills.
    static func lesson(_ id: String, foot: BodySide?) -> Self {
        var rules = Self()
        switch id {
        case "other-foot-catch", "other-foot-rhythm":
            if let foot { rules.feet = .only(foot == .left ? .left : .right) }
        case "alternate-catch":
            rules.feet = .alternate
        default:
            break
        }
        switch id {
        case "low-touches": rules.ceiling = .waist
        case "keep-close": rules.ceiling = .chest
        default: break
        }
        rules.endsWithCatch = ["touch-catch", "find-laces", "other-foot-catch", "thigh-catch",
                               "bounce-touch-catch", "two-touch", "alternate-catch"].contains(id)
        return rules
    }

    enum FootVerdict: Equatable {
        case counts
        /// The touch doesn't count; the player is asked for the other foot.
        case wrongFoot(expected: TouchFoot)
        /// The try ends: the same foot touched twice in an alternating drill.
        case sameFootTwice
    }

    /// `previous` is the foot of the touch before in this try, nil for the first touch or when unknown.
    func judge(_ foot: TouchFoot?, previous: TouchFoot?) -> FootVerdict {
        switch feet {
        case .any:
            return .counts
        case .only(let expected):
            guard let foot, foot != expected else { return .counts }
            return .wrongFoot(expected: expected)
        case .alternate:
            guard let foot, let previous, foot == previous else { return .counts }
            return .sameFootTwice
        }
    }

    /// The spoken nudge after a touch with the wrong foot.
    static func wrongFootLine(_ expected: TouchFoot) -> String {
        expected == .left ? "That was your right foot. Use your left." : "That was your left foot. Use your right."
    }
}

/// The player's standing height in the picture, from the person box over the last few seconds.
/// A median keeps a raised leg, a crouch or one bad box from moving the lines.
struct LearnBodyFrame: Equatable {
    private var tops: [CGFloat] = []
    private var bottoms: [CGFloat] = []
    private static let window = 32

    mutating func observe(_ person: CGRect) {
        guard person.height > 0.15 else { return }
        tops.append(person.minY)
        bottoms.append(person.maxY)
        if tops.count > Self.window { tops.removeFirst(); bottoms.removeFirst() }
    }

    var isKnown: Bool { tops.count >= 3 }

    /// The image y (0 top, 1 bottom) a share of the way down from the head to the feet.
    func y(_ fraction: CGFloat) -> CGFloat? {
        guard isKnown else { return nil }
        let top = Self.median(tops), bottom = Self.median(bottoms)
        return top + (bottom - top) * fraction
    }

    private static func median(_ values: [CGFloat]) -> CGFloat {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }
}

/// After the goal touch of a touch-and-catch try: did the ball end in the hands or on the floor?
/// Watches the ball centre against the body: it must first rise above the knees, then either rest
/// in front of the body (caught) or fall back below the knees (dropped).
struct LearnCatchWatch: Equatable {
    enum Outcome: Equatable { case caught, dropped, keptGoing }

    let started: Date
    private var rose = false
    private var restingSince: Date?
    private var restingY: CGFloat?
    private var lastInBand: Date?
    private var lostSince: Date?
    private var lastSeenLow = false
    /// Up to this long to see the catch.
    static let window: TimeInterval = 2.5
    /// Held still in front of the body this long counts as a catch.
    static let hold: TimeInterval = 0.35

    init(started: Date) { self.started = started }

    /// `ball` is the ball centre in the image (0–1, y down), nil when the detector lost it.
    mutating func observe(ball: CGPoint?, body: LearnBodyFrame, at now: Date) -> Outcome? {
        guard let knee = body.y(0.72), let floor = body.y(0.86), let top = body.y(-0.05), let belt = body.y(0.62) else {
            return nil
        }
        guard let ball else {
            // Hidden in the hands: lost right after being in front of the body, and still gone a moment later.
            let lost = lostSince ?? now
            lostSince = lost
            if rose, let lastInBand, lost.timeIntervalSince(lastInBand) <= 0.3, now.timeIntervalSince(lost) >= 0.4 {
                return .caught
            }
            return nil
        }
        lostSince = nil
        if ball.y <= knee { rose = true }
        lastSeenLow = ball.y > knee
        if rose, ball.y >= floor { return .dropped }
        if ball.y >= top, ball.y <= belt {
            lastInBand = now
            if let restingY, abs(ball.y - restingY) <= 0.03, let since = restingSince {
                if now.timeIntervalSince(since) >= Self.hold { return .caught }
            } else {
                restingY = ball.y
                restingSince = now
            }
        } else {
            restingY = nil
            restingSince = nil
        }
        return nil
    }

    /// Another touch before any catch.
    func touched() -> Outcome { .keptGoing }

    /// Out of time: a ball last seen low (or rolling away) was dropped; otherwise give the catch.
    func timedOut(at now: Date) -> Outcome? {
        guard now.timeIntervalSince(started) >= Self.window else { return nil }
        return lastSeenLow ? .dropped : .caught
    }
}
