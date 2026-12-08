import Combine
import Foundation

/// What a finished try earned. Stars are the tries that reached the lesson's goal, up to three.
struct LearnTryResult: Equatable {
    var tries: [Int]
    var goal: Int
    /// The player counted the tries themselves; the camera didn't.
    var selfReported = false
    /// Why a camera try missed even with enough touches (dropped, too high, same foot), by try.
    var misses: [LearnTryMiss?] = []

    private(set) var confirmedCatches: Int? = nil

    func confirmingCatches(_ count: Int) -> Self {
        var result = self
        result.confirmedCatches = max(0, min(count, tries.count, 3))
        return result
    }

    var stars: Int { confirmedCatches ?? min(3, tries.indices.filter(hit).count) }

    /// A try reached its goal and nothing else went wrong.
    func hit(_ index: Int) -> Bool {
        guard tries.indices.contains(index) else { return false }
        return tries[index] >= max(1, goal) && miss(index) == nil
    }

    func miss(_ index: Int) -> LearnTryMiss? { misses.indices.contains(index) ? misses[index] : nil }
    var touches: Int { tries.reduce(0, +) }
    var bestInARow: Int { tries.max() ?? 0 }

    static func selfCheck(caught: Int) -> Self {
        Self(tries: Array(repeating: 1, count: min(3, max(0, caught))) + Array(repeating: 0, count: 3 - min(3, max(0, caught))),
             goal: 1, selfReported: true)
    }
}

/// Stars, unlocks and the level chosen on the first visit. Kept on this device.
@MainActor
final class LearnProgress: ObservableObject {
    static let shared = LearnProgress()
    static let starsKey = "juggledude.learn.stars.v1"
    static let levelKey = "juggledude.learn.level.v1"
    static let choseLevelKey = "juggledude.learn.choseLevel.v1"
    static let pathStartKey = "juggledude.learn.pathStart.v1"
    private static let demoSeenPrefix = "juggledude.learn.demo."
    static let introOfferedKey = "juggledude.learn.introOffered.v1"
    private static let legacyPractisedKey = "juggledude.learn.practised.v1"

    @Published private(set) var stars: [String: Int]
    @Published private(set) var placedLevel: LearnLevel?
    /// Moves this device can show: the built-in coach's, plus any with an installed clip.
    @Published private(set) var available: Set<CoachMove> {
        didSet { if available != oldValue { readyLessons = [:] } }
    }
    /// Each level's ready lessons. Drawing Learn asks for these dozens of times per update.
    private var readyLessons: [LearnLevel: [LearnLesson]] = [:]
    private let defaults: UserDefaults
    private let hasClip: (CoachMove) -> Bool

    init(defaults: UserDefaults = .standard, hasClip: ((CoachMove) -> Bool)? = nil) {
        let hasClip = hasClip ?? { CoachDemoMedia.available(for: $0) != nil }
        self.defaults = defaults
        self.hasClip = hasClip
        var saved = (defaults.dictionary(forKey: Self.starsKey) as? [String: Int]) ?? [:]
        // Lessons checked in as "practised" before stars existed keep one star.
        if let practised = defaults.string(forKey: Self.legacyPractisedKey) {
            for id in practised.split(separator: ",").map(String.init) where saved[id] == nil { saved[id] = 1 }
        }
        stars = saved
        placedLevel = defaults.string(forKey: Self.levelKey).flatMap(LearnLevel.init(rawValue:))
        available = Self.scan(hasClip)
    }

    #if DEBUG
    /// Replay placement and the opening demo on a review device while keeping earned stars.
    static func resetOnboardingForReview(defaults: UserDefaults = .standard) {
        for key in [levelKey, choseLevelKey, introOfferedKey, pathStartKey] {
            defaults.removeObject(forKey: key)
        }
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(demoSeenPrefix) {
            defaults.removeObject(forKey: key)
        }
    }

    /// Clear the on-device lesson preferences before constructing the Learn tab.
    static func resetForReview(defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("juggledude.learn.") {
            defaults.removeObject(forKey: key)
        }
    }
    #endif

    private static func scan(_ hasClip: (CoachMove) -> Bool) -> Set<CoachMove> {
        Set(CoachMove.allCases.filter { $0.motion != nil || hasClip($0) })
    }

    /// Clips can be added while the app runs; check again when Learn appears.
    func refreshLibrary() {
        let fresh = Self.scan(hasClip)
        if fresh != available { available = fresh }
    }

    func isReady(_ lesson: LearnLesson) -> Bool {
        if lesson.level == .fix, let fix = LearnFix.all.first(where: { $0.id == lesson.id }) { return isReady(fix) }
        return available.contains(lesson.move)
    }
    /// A comparison needs both demonstrations; a shortcut only needs its lesson.
    func isReady(_ fix: LearnFix) -> Bool {
        isReady(LearnLesson.lesson(fix.lessonID)) && (fix.opensLesson || (available.contains(fix.mistake) && available.contains(fix.fix)))
    }
    var readyFixes: [LearnFix] { LearnFix.all.filter(isReady) }
    func lessons(in level: LearnLevel) -> [LearnLesson] {
        if let cached = readyLessons[level] { return cached }
        let list = LearnLesson.lessons(in: level).filter(isReady)
        readyLessons[level] = list
        return list
    }
    var availableLevels: [LearnLevel] { LearnLevel.ladder.filter { !lessons(in: $0).isEmpty } }

    /// Keep saved placement intact while showing a level with a demonstration today.
    func visibleLevel(for requested: LearnLevel) -> LearnLevel {
        availableLevels.last { ($0.number ?? 0) <= (requested.number ?? 1) } ?? .starter
    }

    func placementAnswer(for level: LearnLevel) -> String {
        guard level == availableLevels.last else { return level.answer }
        switch level {
        case .skilled: return "20 or more"
        case .player: return "5 or more"
        case .builder: return "1 or more"
        default: return level.answer
        }
    }
    /// Lessons planned for a level whose move isn't on this device yet.
    func comingCount(in level: LearnLevel) -> Int { LearnLesson.lessons(in: level).count - lessons(in: level).count }
    func hasSeenDemo(for lesson: LearnLesson) -> Bool {
        defaults.bool(forKey: Self.demoSeenPrefix + lesson.id)
    }

    func markDemoSeen(for lesson: LearnLesson) {
        defaults.set(true, forKey: Self.demoSeenPrefix + lesson.id)
    }

    func stars(for lesson: LearnLesson) -> Int { stars[lesson.id] ?? 0 }
    func doneCount(in level: LearnLevel) -> Int { lessons(in: level).filter { stars(for: $0) > 0 }.count }
    func isComplete(_ level: LearnLevel) -> Bool {
        let list = lessons(in: level)
        return !list.isEmpty && list.allSatisfy { stars(for: $0) > 0 }
    }

    /// The first lesson of every level is open. Each later one opens once the lesson before it has a star.
    func isUnlocked(_ lesson: LearnLesson) -> Bool {
        guard isReady(lesson) else { return false }
        // The trick includes its own beginner progression and a direct practice path.
        if lesson.level == .fix || lesson.move == .aroundTheWorld { return true }
        // The two-touch drill was already open to everyone in Builder.
        if lesson.move == .twoTouchCatch { return true }
        // Keep the laces lesson open for players who reached it through the old Starter sequence.
        if lesson.move == .lacesSlow && (stars["bounce-touch-catch"] ?? 0) > 0 { return true }
        let list = lessons(in: lesson.level)
        guard let index = list.firstIndex(of: lesson) else { return false }
        return index == 0 || stars(for: lesson) > 0 || stars(for: list[index - 1]) > 0
    }

    /// The level Learn opens on: where the player was placed, moved on past finished levels.
    var homeLevel: LearnLevel {
        let levels = availableLevels
        var level = visibleLevel(for: placedLevel ?? .starter)
        while isComplete(level), let index = levels.firstIndex(of: level), index + 1 < levels.count {
            level = levels[index + 1]
        }
        return level
    }

    /// The lesson to play next in a level: the first open one without a star, else the last one.
    func nextLesson(in level: LearnLevel) -> LearnLesson? {
        let list = lessons(in: level)
        return list.first { isUnlocked($0) && stars(for: $0) == 0 } ?? list.last
    }

    /// The lesson after this one, moving into the next level with lessons after the last.
    func lesson(after lesson: LearnLesson) -> LearnLesson? {
        let list = lessons(in: lesson.level)
        if let index = list.firstIndex(of: lesson), index + 1 < list.count { return list[index + 1] }
        var level = lesson.level.next
        while let current = level {
            if let first = lessons(in: current).first { return first }
            level = current.next
        }
        return nil
    }

    /// Keeps the best stars for a lesson. Returns the lesson this result newly opened, if any.
    @discardableResult
    func record(_ lesson: LearnLesson, stars earned: Int) -> LearnLesson? {
        let following = self.lesson(after: lesson)
        let wasOpen = following.map(isUnlocked) ?? true
        guard earned > stars(for: lesson) else { return nil }
        stars[lesson.id] = min(3, earned)
        defaults.set(stars, forKey: Self.starsKey)
        guard let following, !wasOpen, isUnlocked(following) else { return nil }
        return following
    }

    func feetTried(in drill: LearnFootDrill) -> PractisedFeet? {
        defaults.string(forKey: "juggledude.learn.feet.\(drill.rawValue)").flatMap(PractisedFeet.init(rawValue:))
    }

    func previewMove(for lesson: LearnLesson) -> CoachMove {
        guard lesson.teachesBothSides, let drill = lesson.footDrill else { return lesson.move }
        return lesson.coaching(feetTried(in: drill)?.untriedFoot).move
    }

    func setFeetTried(_ feet: PractisedFeet?, in drill: LearnFootDrill) {
        guard feet != feetTried(in: drill) else { return }
        objectWillChange.send()
        defaults.set(feet?.rawValue, forKey: "juggledude.learn.feet.\(drill.rawValue)")
    }

    var needsLevelChoice: Bool {
        guard let placedLevel else { return true }
        // Older versions also saved Starter when the sheet was swiped away.
        return placedLevel == .starter && stars.isEmpty && !defaults.bool(forKey: Self.choseLevelKey)
    }

    /// The first-visit intro fills Learn until a level is picked; after that the level chip offers every level.
    var offersIntro: Bool { needsLevelChoice && !defaults.bool(forKey: Self.introOfferedKey) }

    func markIntroOffered() {
        defaults.set(true, forKey: Self.introOfferedKey)
    }

    func place(_ level: LearnLevel) {
        defaults.set(true, forKey: Self.choseLevelKey)
        placedLevel = level
        defaults.set(level.rawValue, forKey: Self.levelKey)
    }
}
