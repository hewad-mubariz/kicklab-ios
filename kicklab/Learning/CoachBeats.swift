import SwiftUI

/// Where the coach's demonstration is in its loop. The stage writes it and the beat bar,
/// bubble and ring read it every frame, so updating it never redraws the page.
final class CoachClock {
    private(set) var media: Double = 0
    private(set) var stamp = Date.timeIntervalSinceReferenceDate
    private(set) var rate: Double = 0
    private(set) var duration: Double = 1
    /// The beats of whatever the stage is showing: a clip's measured timing or the built-in coach's.
    var sheet: CoachBeatSheet?

    func anchor(media: Double, rate: Double, duration: Double?) {
        self.media = media.isFinite ? media : 0
        self.rate = rate.isFinite ? rate : 0
        if let duration, duration.isFinite, duration > 0 { self.duration = duration }
        stamp = Date.timeIntervalSinceReferenceDate
    }

    func time(at date: Date) -> Double {
        let raw = media + (date.timeIntervalSinceReferenceDate - stamp) * rate
        let wrapped = raw.truncatingRemainder(dividingBy: duration)
        return wrapped < 0 ? wrapped + duration : wrapped
    }
}

struct CoachBeat: Equatable {
    let time: Double
    /// Index into the sheet's chips.
    let chip: Int
    /// What the coach's bubble says from this moment.
    let say: String
    /// The ball's centre at this touch in the 600 × 800 front clip.
    var ring: CGPoint?
}

/// The moments of one demonstration loop: DROP · ONE · TWO · CATCH.
struct CoachBeatSheet: Equatable {
    let duration: Double
    let chips: [String]
    /// The bubble before the first beat of a loop.
    let opening: String
    let beats: [CoachBeat]

    /// The beat whose chip is lit: from just before it until shortly after.
    func activeBeat(at time: Double) -> Int? {
        beats.lastIndex { time >= $0.time - 0.05 && time < $0.time + 0.42 }
    }

    /// The beat the bubble speaks for: the latest one already reached.
    func spokenBeat(at time: Double) -> Int? {
        beats.lastIndex { $0.time <= time + 0.05 }
    }

    func say(at time: Double) -> String {
        spokenBeat(at: time).map { beats[$0].say } ?? opening
    }
}

extension CoachBeatSheet {
    private static let hold = "Hold it at waist height."
    private static let drop = "Let it drop. Don't throw it."
    private static let laces = "Laces. Lock your ankle."
    private static let soft = "Soft hands. Reset."

    /// Timing and ball positions measured from the staged clip library (600 × 800, 30 fps).
    /// Touch and catch is the refined real capture (155 frames, new kit, 25 Nov) with its own timing;
    /// the others follow the built-in choreography, except Low touches, which runs four touches in 1.6 s.
    static func clip(_ move: CoachMove) -> CoachBeatSheet? {
        func beat(_ time: Double, _ chip: Int, _ say: String, _ x: CGFloat? = nil, _ y: CGFloat? = nil) -> CoachBeat {
            CoachBeat(time: time, chip: chip, say: say, ring: x.flatMap { x in y.map { CGPoint(x: x, y: $0) } })
        }
        switch move {
        case .touchCatch:
            return .init(duration: 5.167, chips: ["DROP", "TOUCH", "CATCH"], opening: hold, beats: [
                beat(0.5, 0, drop), beat(1.067, 1, laces, 220, 524), beat(1.6, 2, soft),
                beat(2.367, 0, drop), beat(2.933, 1, laces, 212, 570), beat(3.467, 2, soft)])
        case .otherFootCatch:
            return .init(duration: 3.033, chips: ["DROP", "TOUCH", "CATCH"], opening: "Ball over your other foot.", beats: [
                beat(0.75, 0, drop), beat(1.165, 1, "Same small touch. Other foot.", 230, 640), beat(1.825, 2, soft)])
        case .twoTouchCatch:
            return .init(duration: 3.667, chips: ["DROP", "ONE", "TWO", "CATCH"], opening: hold, beats: [
                beat(0.75, 0, drop), beat(1.165, 1, laces, 344, 640),
                beat(1.805, 2, "Same foot, same small lift.", 344, 636), beat(2.465, 3, soft)])
        case .alternatingCatch:
            return .init(duration: 3.667, chips: ["DROP", "ONE", "TWO", "CATCH"], opening: hold, beats: [
                beat(0.75, 0, drop), beat(1.165, 1, laces, 342, 636),
                beat(1.805, 2, "Now the other foot.", 230, 636), beat(2.465, 3, soft)])
        case .bounceCatch:
            return .init(duration: 2.967, chips: ["DROP", "BOUNCE", "CATCH"], opening: hold, beats: [
                beat(0.75, 0, drop), beat(1.2, 1, "Let it bounce. Watch it rise.", 286, 696), beat(1.734, 2, soft)])
        case .alternating:
            return .init(duration: 1.4, chips: ["ONE", "TWO"], opening: "Small touches.", beats: [
                beat(0, 0, "Soft touch on your laces.", 344, 640), beat(0.7, 1, "Other foot, same height.", 228, 640)])
        case .closeControl:
            return .init(duration: 1.4, chips: ["ONE", "TWO"], opening: "Keep it close.", beats: [
                beat(0, 0, "Small lift, straight up.", 332, 640), beat(0.7, 1, "Keep it close to you.", 240, 640)])
        case .otherFoot:
            return .init(duration: 1.4, chips: ["ONE", "TWO"], opening: "Your other foot only.", beats: [
                beat(0, 0, "Your other foot only.", 228, 636), beat(0.7, 1, "Same small touch.", 228, 636)])
        case .lowTouches:
            return .init(duration: 1.6, chips: ["1", "2", "3", "4"], opening: "Below the knee.", beats: [
                beat(0, 0, "Below the knee.", 258, 676), beat(0.4, 1, "Soft and quick.", 312, 670),
                beat(0.8, 2, "Keep it between your feet.", 282, 666), beat(1.2, 3, "Stay on your toes.", 326, 674)])
        case .changeHeight:
            return .init(duration: 1.6, chips: ["HIGH", "SETTLE"], opening: "Steady rhythm first.", beats: [
                beat(0, 0, "Lift it a little higher.", 344, 636), beat(0.88, 1, "Now settle back in.", 232, 600)])
        case .thigh:
            return .init(duration: 1.367, chips: ["FOOT", "THIGH"], opening: "A controlled foot touch.", beats: [
                beat(0, 0, "A controlled foot touch.", 344, 640), beat(0.67, 1, "Flat thigh. Soft pop.", 308, 332)])
        case .moving:
            return .init(duration: 2.8, chips: ["1", "2", "3", "4"], opening: "Steady touches.", beats: [
                beat(0, 0, "Steady touch.", 344, 640), beat(0.7, 1, "One small step sideways.", 292, 640),
                beat(1.4, 2, "Bring the rhythm along.", 408, 636), beat(2.1, 3, "Settle again.", 228, 636)])
        default:
            return nil
        }
    }

    /// The built-in coach's beats, taken from its choreography so they always match what it does.
    static func procedural(_ motion: CoachMotion) -> CoachBeatSheet {
        let plan = CoachChoreography(motion)
        let words = clip(CoachMove(rawValue: motion.rawValue) ?? .touchCatch)
        var chips: [String] = []
        var beats: [CoachBeat] = []
        func add(_ label: String, _ time: Float, _ say: String) {
            if !chips.contains(label) { chips.append(label) }
            beats.append(CoachBeat(time: Double(time), chip: chips.firstIndex(of: label)!, say: say))
        }
        let wordChips: [String] = words?.chips ?? []
        let contactWords: [CoachBeat] = (words?.beats ?? []).filter { beat in
            let chip = wordChips[beat.chip]
            return chip != "DROP" && chip != "CATCH"
        }
        if motion.endsWithCatch { add("DROP", plan.release, drop) }
        for (index, contact) in plan.contacts.enumerated() {
            let spoken: CoachBeat? = contactWords.isEmpty ? nil : contactWords[index % contactWords.count]
            let label: String = spoken.map { wordChips[$0.chip] } ?? "\(index + 1)"
            let isFloor = contact.kind == CoachChoreography.ContactKind.floor
            add(isFloor ? "BOUNCE" : label, contact.time, spoken?.say ?? laces)
        }
        if let catchTime = plan.catchTime { add("CATCH", catchTime, soft) }
        return CoachBeatSheet(duration: Double(plan.duration), chips: chips, opening: words?.opening ?? hold, beats: beats)
    }
}

/// DROP · ONE · TWO · CATCH, lit in time with the coach, with a playhead along the loop.
struct CoachBeatBar: View {
    let clock: CoachClock
    let playing: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing)) { context in
            let time = clock.time(at: context.date)
            let sheet = clock.sheet
            let active = sheet?.activeBeat(at: time).map { sheet!.beats[$0].chip }
            VStack(spacing: 9) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.12)).frame(height: 3)
                        if let sheet {
                            ForEach(Array(sheet.beats.enumerated()), id: \.offset) { _, beat in
                                Circle().fill(.white.opacity(0.35)).frame(width: 5, height: 5)
                                    .offset(x: proxy.size.width * beat.time / sheet.duration - 2.5)
                            }
                            Capsule().fill(TrainingHomeStyle.lime)
                                .frame(width: max(3, proxy.size.width * time / sheet.duration), height: 3)
                        }
                    }.frame(maxHeight: .infinity)
                }.frame(height: 8)
                HStack(spacing: 6) {
                    ForEach(Array((sheet?.chips ?? []).enumerated()), id: \.offset) { index, chip in
                        Text(chip)
                            .font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1.2)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(active == index ? TrainingHomeStyle.buttonInk : .white.opacity(0.55))
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .background(active == index ? TrainingHomeStyle.lime : .white.opacity(0.06), in: .rect(cornerRadius: 9))
                            .scaleEffect(active == index ? 1.05 : 1)
                            .animation(.snappy(duration: 0.18), value: active)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text((clock.sheet?.chips ?? []).joined(separator: ", ")))
        .accessibilityIdentifier("learn-beats")
    }
}

/// The coach's speech bubble: what matters at this moment of the move.
struct CoachBubble: View {
    let clock: CoachClock
    let playing: Bool
    /// Replaces the beat-synced line, e.g. a spoken practice cue.
    var override: String?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15, paused: !playing || override != nil)) { context in
            let line = override ?? clock.sheet?.say(at: clock.time(at: context.date)) ?? "Watch the coach."
            VStack(alignment: .leading, spacing: 3) {
                Text("COACH").font(.system(size: 9, weight: .heavy, design: .monospaced)).tracking(1.6)
                    .foregroundStyle(TrainingHomeStyle.buttonInk.opacity(0.6))
                Text(line).font(.system(size: 15, weight: .semibold)).foregroundStyle(TrainingHomeStyle.buttonInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.2), value: line)
                    .accessibilityIdentifier("learn-caption")
            }
            .padding(.horizontal, 13).padding(.vertical, 10)
            .background(TrainingHomeStyle.lime, in: .rect(cornerRadii: .init(topLeading: 16, bottomLeading: 4, bottomTrailing: 16, topTrailing: 16)))
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        }
    }
}

/// A ring that opens around the ball at each touch. Drawn in the clip's own pixel space,
/// so it only appears on a front-view clip whose touches were measured.
struct CoachTouchRing: View {
    let clock: CoachClock
    let playing: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing)) { context in
            let time = clock.time(at: context.date)
            Canvas { canvas, size in
                guard let sheet = clock.sheet else { return }
                let scale = size.width / 600
                for beat in sheet.beats {
                    guard let ring = beat.ring else { continue }
                    var age = time - beat.time
                    if age < 0 { age += sheet.duration }
                    guard age < 0.45 else { continue }
                    let progress = age / 0.45
                    let radius = (34 + 26 * progress) * scale
                    let centre = CGPoint(x: ring.x * scale, y: ring.y * scale)
                    let rect = CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)
                    canvas.stroke(Path(ellipseIn: rect), with: .color(TrainingHomeStyle.lime.opacity(1 - progress)),
                                  lineWidth: 3.5 * (1 - progress * 0.5))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
