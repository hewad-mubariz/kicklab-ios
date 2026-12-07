import Foundation

/// Five levels and a shelf of fixes. Every level stays open: its first lesson can always be
/// started, and each lesson after it unlocks once the one before has a star.
enum LearnLevel: String, CaseIterable, Identifiable {
    case starter, builder, player, skilled, freestyle, fix
    var id: String { rawValue }

    /// The levels a player climbs. Fix it sits beside them.
    static let ladder: [LearnLevel] = [.starter, .builder, .player, .skilled, .freestyle]

    var title: String {
        switch self {
        case .starter: "Starter"
        case .builder: "Builder"
        case .player: "Player"
        case .skilled: "Skilled"
        case .freestyle: "Freestyle"
        case .fix: "Fix it"
        }
    }
    var number: Int? { Self.ladder.firstIndex(of: self).map { $0 + 1 } }
    var who: String {
        switch self {
        case .starter: "Never juggled. Kids and first-timers."
        case .builder: "You can do 1 to 4 in a row."
        case .player: "You can do 5 to 19."
        case .skilled: "You can do 20 to 49."
        case .freestyle: "50 or more, ready for tricks."
        case .fix: "Short fixes for common problems."
        }
    }
    /// The first-visit question's answer for this level.
    var answer: String {
        switch self {
        case .starter: "Still learning my first touch"
        case .builder: "1 to 4"
        case .player: "5 to 19"
        case .skilled: "20 to 49"
        case .freestyle: "50 or more"
        case .fix: ""
        }
    }
    var next: LearnLevel? {
        guard let index = Self.ladder.firstIndex(of: self), index + 1 < Self.ladder.count else { return nil }
        return Self.ladder[index + 1]
    }
    /// The 30-second camera test places by the longest run the counter saw.
    static func placement(bestRun: Int) -> LearnLevel {
        switch bestRun {
        case ..<1: .starter
        case 1..<5: .builder
        case 5..<20: .player
        case 20..<50: .skilled
        default: .freestyle
        }
    }
}

/// The twelve movements the built-in coach can perform without a clip.
enum CoachMotion: String, CaseIterable {
    case bounceCatch, touchCatch, otherFootCatch, twoTouchCatch, alternatingCatch
    case alternating, closeControl, otherFoot, lowTouches, changeHeight, moving, thigh

    var duration: Double { Double(CoachChoreography(self).duration) }
    var endsWithCatch: Bool {
        [.bounceCatch, .touchCatch, .otherFootCatch, .twoTouchCatch, .alternatingCatch].contains(self)
    }
}

/// Every movement the coach needs. A lesson appears once its move can be shown: either the
/// built-in coach performs it, or a captured clip for it is installed.
enum CoachMove: String, CaseIterable {
    // Lessons
    case touchCatch, bounceCatch, otherFootCatch, twoTouchCatch, alternatingCatch, alternating
    case bounceTouchCatch, lacesSlow, thighCatch, touchBounceRally, solePickup, tenRun
    case closeControl, otherFoot, lowTouches, changeHeight, thigh, thighAlternate, headCatch
    case moving, walkForward, headRally, chestToFoot, ladderUp, insideFoot, outsideFoot
    case footStall, aroundTheWorld, heelFlick, crossover, shoulderPop
    // Contact replay and bounce-assisted practice inside Around the World.
    case aroundWorldLift, bounceAroundWorld
    // Mistakes filmed on purpose, and the ready stance
    case mistakeForward, mistakeSpin, mistakeHigh, readyStance
    // Coach reactions
    case idle, yourTurn, celebrate, tryAgain, wave, countIn, thumbsUp, sitOnBall

    /// The built-in performance, when there is one.
    var motion: CoachMotion? { CoachMotion(rawValue: rawValue) ?? fallback?.motion }
    /// Shown instead until this move has its own clip.
    var fallback: CoachMove? { self == .lacesSlow ? .touchCatch : nil }
    var opensOnSide: Bool { self == .lacesSlow }
    var opensAtHalfSpeed: Bool { self == .lacesSlow || self == .aroundTheWorld }
    /// File stem of the clip pair: `TouchCatchFront.mp4` and `TouchCatchSide.mp4`.
    var stem: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

enum LearnFootDrill: String {
    case touchAndCatch, shortRun
}

/// Feet the player says they have actually tried in a drill.
enum PractisedFeet: String, CaseIterable {
    case left, right, both

    var title: String {
        switch self {
        case .left: "Left"
        case .right: "Right"
        case .both: "Both"
        }
    }

    var untriedFoot: BodySide? { BodySide(rawValue: rawValue)?.opposite }

    func including(_ previous: Self?) -> Self {
        guard let previous, previous != self else { return self }
        return .both
    }
}

struct LearnLesson: Identifiable, Equatable {
    /// How a try is judged. The counter sees foot and thigh touches; anything else the player counts.
    enum Check: Equatable {
        case camera(touches: Int)
        case selfCheck
    }

    let id: String
    let level: LearnLevel
    let title: String
    let summary: String
    private(set) var move: CoachMove
    let target: String
    private(set) var cue: String
    private(set) var steps: [String]
    private(set) var practiceCues: [String]
    let easierID: String
    let check: Check

    var motion: CoachMotion? { move.motion }
    var touchesPerTry: Int? { if case .camera(let touches) = check { touches } else { nil } }

    var footDrill: LearnFootDrill? {
        switch move {
        case .touchCatch, .lacesSlow, .otherFootCatch: .touchAndCatch
        case .closeControl, .otherFoot: .shortRun
        default: nil
        }
    }

    var teachesBothSides: Bool { move == .otherFootCatch || move == .otherFoot }

    /// The studio has matching left- and right-foot performances of both drills.
    func coaching(_ foot: BodySide?) -> Self {
        guard teachesBothSides, let foot else { return self }
        var copy = self
        if move == .otherFootCatch {
            copy.move = foot == .left ? .otherFootCatch : .touchCatch
            copy.cue = foot == .left ? "One touch with your left foot, then catch." : "One touch with your right foot, then catch."
        } else {
            copy.move = foot == .left ? .otherFoot : .closeControl
            copy.cue = foot == .left ? "Try a short run with your left foot." : "Try a short run with your right foot."
        }
        copy.steps[0] = copy.cue
        copy.practiceCues[0] = copy.cue
        return copy
    }

    static func lesson(_ id: String) -> LearnLesson { all.first { $0.id == id } ?? starter[0] }
    static func lessons(in level: LearnLevel) -> [LearnLesson] { all.filter { $0.level == level } }

    static let all: [LearnLesson] = starter + builder + player + skilled + freestyle + fixes

    private static let starter: [LearnLesson] = [
        .init(id: "touch-catch", level: .starter, title: "One touch. One catch.",
              summary: "Your first little keepy-uppy starts here.", move: .touchCatch,
              target: "Try 3 single touches, catching each one", cue: "A gentle touch. Then catch and reset.",
              steps: ["Hold the ball just in front of your kicking foot.", "Drop it and gently lift it with your laces.", "Catch the ball. That completes the repetition."],
              practiceCues: ["Let's try one. Drop, a gentle touch, and catch.", "Keep it close. Aim to lift the ball back toward your hands.", "One more, when you're ready. A touch, a catch, and reset."],
              easierID: "touch-catch", check: .camera(touches: 1)),
        .init(id: "find-laces", level: .starter, title: "Find your laces.",
              summary: "A slow, close look at where the ball meets your foot.", move: .lacesSlow,
              target: "Try 3 touches on the flat top of your foot", cue: "Toes up. Laces flat to the sky.",
              steps: ["Lift your toes a little so the top of your foot is flat.", "Let the ball land on your laces, not your toes.", "Catch it and check: did it go straight up?"],
              practiceCues: ["Toes up, laces flat. Drop, touch, catch.", "If it spins back at you, flatten your foot.", "One more. Straight up, then catch."],
              easierID: "touch-catch", check: .camera(touches: 1)),
        .init(id: "other-foot-catch", level: .starter, title: "Meet your other foot.",
              summary: "Give both sides a comfortable starting point.", move: .otherFootCatch,
              target: "Try 3 touch-and-catches on one foot", cue: "One small lift, then catch.",
              steps: ["Start with the foot you want to practise.", "Drop the ball over that foot and give it one small lift.", "Catch and reset after every attempt."],
              practiceCues: ["One gentle touch, then catch.", "Take your time. We are practising one touch, not a record.", "Try another. Keep the drop close to your foot."],
              easierID: "touch-catch", check: .camera(touches: 1)),
        .init(id: "thigh-catch", level: .starter, title: "Drop, thigh, catch.",
              summary: "Your first thigh touch.", move: .thighCatch,
              target: "Try 3 thigh touches, catching each one", cue: "Thigh flat. A soft pop.",
              steps: ["Hold the ball above one thigh.", "Lift your knee so your thigh is flat, and drop the ball onto it.", "Let it pop up softly, then catch."],
              practiceCues: ["Drop it onto a flat thigh. Then catch.", "Use the middle of your thigh, away from the knee.", "One more. A soft pop, then catch."],
              easierID: "touch-catch", check: .camera(touches: 1))
    ]

    private static let builder: [LearnLesson] = [
        .init(id: "bounce-touch-catch", level: .builder, title: "Bounce, touch, catch.",
              summary: "One bounce gives you time for one touch.", move: .bounceTouchCatch,
              target: "Try 3 bounces with a soft touch, then catch", cue: "Let it bounce. Then a soft touch.",
              steps: ["Drop the ball and let it bounce once.", "As it comes down again, lift it with your laces.", "Catch it, then start again."],
              practiceCues: ["Drop it, let it bounce, then one soft touch.", "No rush. The bounce gives you time.", "One more. Bounce, touch, catch."],
              easierID: "touch-catch", check: .camera(touches: 1)),
        .init(id: "two-touch", level: .builder, title: "Make it two.",
              summary: "Connect two touches before your catch.", move: .twoTouchCatch,
              target: "Try 3 sets of two touches and a catch", cue: "One. Two. Catch. You set the pace.",
              steps: ["Start with your comfortable foot.", "Lift the ball twice, keeping the touches small.", "Catch after the second touch, then start again."],
              practiceCues: ["Let's connect two. One, two, then catch.", "If it gets away, reset with one touch and a catch.", "Try your next pair. Give yourself time between attempts."],
              easierID: "touch-catch", check: .camera(touches: 2)),
        .init(id: "touch-bounce", level: .builder, title: "Touch. Bounce. Touch.",
              summary: "Let it bounce between touches.", move: .touchBounceRally,
              target: "Try 3 rallies of three touches", cue: "Touch, let it bounce, touch again.",
              steps: ["Drop the ball and give it a soft touch.", "Let it bounce once on the ground.", "Touch it again. Keep going for three."],
              practiceCues: ["Touch, bounce, touch. Let the ground help you.", "Small touches. The bounce gives you time.", "One more rally. Three touches if you can."],
              easierID: "bounce-touch-catch", check: .camera(touches: 3)),
        .init(id: "alternate-catch", level: .builder, title: "A little left. A little right.",
              summary: "Share two touches between your feet.", move: .alternatingCatch,
              target: "Try 3 alternating pairs, then catch", cue: "One foot, then the other. Keep it gentle.",
              steps: ["Start with one small lift.", "Guide the next touch to your other foot.", "Catch after the pair and reset your balance."],
              practiceCues: ["One foot, then the other, then catch. Let's try together.", "Keep the transfer small. You can reset after each pair.", "Another pair when you're ready. Stay relaxed."],
              easierID: "other-foot-catch", check: .camera(touches: 2)),
        .init(id: "steady-five", level: .builder, title: "Find your rhythm.",
              summary: "Build a short run you can repeat.", move: .alternating,
              target: "Try 3 runs of up to 5 touches", cue: "Small touches. Time to get ready for the next.",
              steps: ["Start with two comfortable touches.", "Add another when the ball stays within reach.", "Reset whenever you need. Try to repeat a controlled run."],
              practiceCues: ["Start with a short run. Two or three touches is fine.", "Keep it close. Give yourself time for the next touch.", "Try another run. Stop and reset whenever you need."],
              easierID: "alternate-catch", check: .camera(touches: 5)),
        .init(id: "pick-it-up", level: .builder, title: "Start without hands.",
              summary: "Roll it back and lift it up.", move: .solePickup,
              target: "Try 3 pick-ups into two touches", cue: "Roll it back. Scoop it up.",
              steps: ["Put your sole on top of the ball and roll it toward you.", "As it rolls onto your laces, lift it up.", "Give it two touches, then catch."],
              practiceCues: ["Roll it back with your sole, then lift it.", "Let it roll onto your laces before you lift.", "One more. Roll, lift, two touches."],
              easierID: "two-touch", check: .camera(touches: 2)),
        .init(id: "count-ten", level: .builder, title: "Your first ten.",
              summary: "Ten in a row, then catch.", move: .tenRun,
              target: "Try 3 runs toward ten touches", cue: "Count them. Small and steady.",
              steps: ["Start with a touch you trust.", "Keep every touch at the same small height.", "Catch at ten, or whenever it gets away."],
              practiceCues: ["Let's count to ten together. Small touches.", "Same height every time. Stay on your toes.", "Last run. Count out loud if it helps."],
              easierID: "steady-five", check: .camera(touches: 10))
    ]

    private static let player: [LearnLesson] = [
        .init(id: "keep-close", level: .player, title: "Keep it close.",
              summary: "For the moments when the ball runs away.", move: .closeControl,
              target: "Try 3 short runs within comfortable reach", cue: "Bring the ball up, toward you.",
              steps: ["Choose a clear space and start with a short run.", "Use a small lift rather than a forward kick.", "If you start chasing, catch or reset and begin again."],
              practiceCues: ["Let's keep it close. Start with just a few touches.", "If you are chasing the ball, reset. Try a smaller lift.", "One more short run. Focus on where the ball goes."],
              easierID: "two-touch", check: .camera(touches: 5)),
        .init(id: "other-foot-rhythm", level: .player, title: "Give both feet a voice.",
              summary: "Build a little rhythm on each foot.", move: .otherFoot,
              target: "Try 3 short runs on one foot", cue: "Keep each touch small and close.",
              steps: ["Start with the foot you want to practise.", "Try two controlled touches before adding a third.", "Return to touch-and-catch whenever you need."],
              practiceCues: ["Try a short run on one foot.", "Two controlled touches are a useful start. Keep it manageable.", "Try again. A catch between attempts is completely fine."],
              easierID: "other-foot-catch", check: .camera(touches: 3)),
        .init(id: "low-touches", level: .player, title: "Low touches.",
              summary: "A compact rhythm. Keep the ball close and below your knees.", move: .lowTouches,
              target: "Try 3 short runs of controlled low touches", cue: "Soft touches. Keep the ball close.",
              steps: ["Start with a short alternating run, using gentle touches with your laces.", "Keep each lift below your knees and the ball between your feet.", "Stay balanced. Catch and reset if you need to chase it."],
              practiceCues: ["Let's try together. Gentle left, gentle right. Keep the ball low.", "A soft lift, close to you. Keep your upper body relaxed.", "One more short run. If you start chasing, catch and reset."],
              easierID: "keep-close", check: .camera(touches: 6)),
        .init(id: "change-height", level: .player, title: "Change the height.",
              summary: "Choose a higher touch, then return to your rhythm.", move: .changeHeight,
              target: "Try a higher touch followed by a controlled lower touch", cue: "Lift a little higher. Then settle back in.",
              steps: ["Begin with a steady, comfortable rhythm.", "Make one deliberate, slightly higher lift.", "Let it return, then try a smaller touch. Reset as needed."],
              practiceCues: ["Start with your usual rhythm. Try one slightly higher lift.", "Watch it come back. Return to a smaller touch.", "Try the change again. Keep it within a comfortable height."],
              easierID: "steady-five", check: .camera(touches: 4)),
        .init(id: "foot-thigh", level: .player, title: "Foot, meet thigh.",
              summary: "Explore a new contact and return to your foot.", move: .thigh,
              target: "Try one foot-to-thigh transition, then reset", cue: "Lift toward your thigh. Give it a soft landing.",
              steps: ["Lift the ball toward your thigh with a controlled foot touch.", "Raise your thigh to meet it, using the thigh rather than the kneecap.", "Try returning to a foot touch, or catch and reset."],
              practiceCues: ["Try a controlled lift toward your thigh. Catch if you need.", "Use the broad part of your thigh, away from your kneecap.", "Try the transition again. Keep it comfortable."],
              easierID: "change-height", check: .camera(touches: 3)),
        .init(id: "thigh-thigh", level: .player, title: "Thigh to thigh.",
              summary: "Left thigh, right thigh.", move: .thighAlternate,
              target: "Try 3 runs of four thigh touches", cue: "Flat thigh. Swap sides.",
              steps: ["Start with a pop on one thigh.", "Let it drift across and meet it with the other thigh.", "Keep the pops small and even."],
              practiceCues: ["One thigh, then the other. Small pops.", "Keep your thigh flat so the ball goes straight up.", "One more run. Left, right, left, right."],
              easierID: "foot-thigh", check: .camera(touches: 4)),
        .init(id: "head-catch", level: .player, title: "Throw, head, catch.",
              summary: "Your first header.", move: .headCatch,
              target: "Try 3 headers, catching each one", cue: "Eyes open. Forehead, not the top of your head.",
              steps: ["Throw the ball up gently from your chest.", "Meet it with your forehead and keep your eyes on it.", "Catch it as it comes down."],
              practiceCues: ["A small throw, a header, a catch.", "Use your forehead. Keep your eyes open.", "One more. Soft header, then catch."],
              easierID: "touch-catch", check: .selfCheck)
    ]

    private static let skilled: [LearnLesson] = [
        .init(id: "move-with-ball", level: .skilled, title: "Take it with you.",
              summary: "Add one small sideways step to your control.", move: .moving,
              target: "Try a short run with one small sideways step", cue: "One small step. Bring your rhythm along.",
              steps: ["Check you have clear space on both sides.", "Start a steady run, then shift one small step sideways.", "Settle again before trying another step."],
              practiceCues: ["Find your rhythm, then try one small sideways step.", "Settle your balance before moving again.", "Another try. Keep the step small and the ball within reach."],
              easierID: "keep-close", check: .camera(touches: 6)),
        .init(id: "walk-line", level: .skilled, title: "Walk the line.",
              summary: "Five steps forward, still juggling.", move: .walkForward,
              target: "Try 3 runs of five steps forward", cue: "Touch, step. Touch, step.",
              steps: ["Start a steady run on the spot.", "Push each touch a little forward and step after it.", "Stop and settle after five steps."],
              practiceCues: ["Touch a little forward, then step after it.", "Small steps. The ball goes first, you follow.", "One more walk. Five steps, then settle."],
              easierID: "move-with-ball", check: .camera(touches: 10)),
        .init(id: "head-rally", level: .skilled, title: "Head, head, head.",
              summary: "Keep it up with your head.", move: .headRally,
              target: "Try 3 runs of three headers", cue: "Bend your knees. Push from your legs.",
              steps: ["Throw the ball above your head.", "Bend your knees and push up through your forehead.", "Keep the headers small and straight up."],
              practiceCues: ["Throw it up and keep it on your head.", "Use your legs, not your neck.", "One more run. Small and straight up."],
              easierID: "head-catch", check: .selfCheck),
        .init(id: "chest-down", level: .skilled, title: "Chest and back down.",
              summary: "Chest, then foot.", move: .chestToFoot,
              target: "Try 3 chest touches into a foot touch", cue: "Lean back. Let the chest cushion it.",
              steps: ["Throw the ball up in front of you.", "Lean back a little and let it land on your chest.", "Let it drop to your foot, touch, then catch."],
              practiceCues: ["Throw, chest, then a foot touch.", "Lean back so the ball stays close.", "One more. Chest, foot, catch."],
              easierID: "foot-thigh", check: .selfCheck),
        .init(id: "climb-ladder", level: .skilled, title: "Climb the ladder.",
              summary: "Foot, thigh, head, catch.", move: .ladderUp,
              target: "Try 3 climbs from foot to head", cue: "Each touch a little higher.",
              steps: ["Start with a foot touch.", "Send it to your thigh, then up to your head.", "Catch it after the header."],
              practiceCues: ["Foot, thigh, head, catch. One step at a time.", "Each touch only needs to reach the next part.", "Last climb. Foot, thigh, head."],
              easierID: "foot-thigh", check: .selfCheck),
        .init(id: "inside-foot", level: .skilled, title: "Inside foot.",
              summary: "Cushion it with the inside.", move: .insideFoot,
              target: "Try 3 runs of five inside-foot touches", cue: "Knee out. Inside of the foot flat.",
              steps: ["Turn your knee out so the inside of your foot faces up.", "Lift the ball with the flat inside of your foot.", "Keep the touches small and in front of you."],
              practiceCues: ["Knee out, inside of the foot. Small touches.", "Keep the ball in front of your body.", "One more run on the inside."],
              easierID: "keep-close", check: .camera(touches: 5)),
        .init(id: "outside-foot", level: .skilled, title: "Outside foot.",
              summary: "Flick it up with the outside.", move: .outsideFoot,
              target: "Try 3 runs of five outside-foot touches", cue: "Toes in. A small flick.",
              steps: ["Turn your toes in a little.", "Lift the ball with the outside of your foot.", "Keep it close; the outside sends it sideways fast."],
              practiceCues: ["Toes in, a small outside flick.", "Small and close. It drifts sideways quickly.", "One more run on the outside."],
              easierID: "inside-foot", check: .camera(touches: 5)),
        .init(id: "around-world", level: .skilled, title: "Around the World.",
              summary: "Brush up under one edge of the ball and circle it with the same foot.",
              move: .aroundTheWorld, target: "Try 3 inside circles and count the ones you juggle out of",
              cue: "Brush up, circle inwards, then take the next touch.",
              steps: ["Trace one circle without the ball first. Start toward your standing leg.",
                      "For the easier version, let it bounce once. As it drops, brush up just off centre underneath it. Start moving your foot toward your standing leg as the ball leaves your boot.",
                      "From a juggle, circle straight from the lift. Bring your foot down the outside and take the next touch with the same laces."],
              practiceCues: ["First try. Brush up under the edge and start your circle in the same motion.",
                             "Next try. Bring your knee up so your boot clears the top.",
                             "Last try. Get your laces underneath in time for the next touch."],
              easierID: "change-height", check: .selfCheck)
    ]

    private static let freestyle: [LearnLesson] = [
        .init(id: "foot-stall", level: .freestyle, title: "Stop it on your laces.",
              summary: "Catch and hold it on the foot.", move: .footStall,
              target: "Try 3 stalls of two seconds", cue: "Soft ankle. Let it settle.",
              steps: ["Juggle a few touches to get ready.", "As the ball drops, bring your foot up to meet it softly.", "Hold it still on your laces for two seconds."],
              practiceCues: ["A few touches, then catch it on your laces.", "Give with your foot as it lands.", "One more stall. Hold it still."],
              easierID: "low-touches", check: .selfCheck),
        .init(id: "heel-flick", level: .freestyle, title: "Heel flick.",
              summary: "Lift it up from behind.", move: .heelFlick,
              target: "Try 3 heel flicks into a catch", cue: "Ball between your feet. Flick it up behind you.",
              steps: ["Hold the ball between your feet.", "Jump and kick your heels up behind you.", "Catch the ball as it comes over your head."],
              practiceCues: ["Ball between your feet, jump and flick.", "Kick your heels up toward your back.", "One more flick. Then catch."],
              easierID: "pick-it-up", check: .selfCheck),
        .init(id: "crossover", level: .freestyle, title: "Crossover.",
              summary: "Pass it across your body.", move: .crossover,
              target: "Try 3 runs of four crossovers", cue: "Inside of the foot. Across to the other side.",
              steps: ["Juggle a few touches on your strong foot.", "Use the inside of your foot to send it across your body.", "Meet it with your other foot and keep going."],
              practiceCues: ["Across your body with the inside of your foot.", "Small and controlled. Let the other foot meet it.", "One more run of crossovers."],
              easierID: "inside-foot", check: .camera(touches: 4)),
        .init(id: "shoulder-pop", level: .freestyle, title: "Shoulder pop.",
              summary: "Head to shoulder and back.", move: .shoulderPop,
              target: "Try 3 head-shoulder-head pops", cue: "Shoulder up. A small pop back to your head.",
              steps: ["Start with a header.", "Let it drop to your shoulder and lift the shoulder to pop it.", "Head it again, then catch."],
              practiceCues: ["Head, shoulder, head, catch.", "Shrug your shoulder to pop it up.", "One more. Head, shoulder, head."],
              easierID: "head-rally", check: .selfCheck)
    ]

    /// Opened from "Stuck on something?" as fixes, not as lessons in a level.
    private static let fixes: [LearnLesson] = [
        .init(id: "fix-runs-away", level: .fix, title: "It runs away from me.", summary: "Toe down next to toe up.",
              move: .mistakeForward, target: "", cue: "", steps: [], practiceCues: [], easierID: "keep-close", check: .selfCheck),
        .init(id: "fix-spins", level: .fix, title: "It spins back at me.", summary: "Toe poke next to flat laces.",
              move: .mistakeSpin, target: "", cue: "", steps: [], practiceCues: [], easierID: "find-laces", check: .selfCheck),
        .init(id: "fix-too-high", level: .fix, title: "It goes too high.", summary: "Hard kick next to a soft lift.",
              move: .mistakeHigh, target: "", cue: "", steps: [], practiceCues: [], easierID: "low-touches", check: .selfCheck),
        .init(id: "fix-late", level: .fix, title: "I'm always too late.", summary: "Stiff legs next to soft knees.",
              move: .readyStance, target: "", cue: "", steps: [], practiceCues: [], easierID: "touch-catch", check: .selfCheck),
        .init(id: "fix-weak-foot", level: .fix, title: "My other foot is weak.", summary: "Straight to the other-foot lessons.",
              move: .otherFootCatch, target: "", cue: "", steps: [], practiceCues: [], easierID: "other-foot-catch", check: .selfCheck)
    ]
}
