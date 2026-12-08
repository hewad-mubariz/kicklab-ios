import UIKit
import RealityKit
import XCTest
@testable import kicklab

final class LearnProgressTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() {
        suite = "learn-progress-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    func testBundledStudioLibraryHasModelsPostersAndMeasuredContacts() throws {
        let moves: [CoachMove] = [.touchCatch, .lacesSlow, .otherFootCatch, .twoTouchCatch, .alternatingCatch,
                                  .alternating, .closeControl, .otherFoot, .lowTouches, .changeHeight, .thigh, .moving, .aroundTheWorld, .aroundWorldLift, .bounceAroundWorld]
        for move in moves {
            let pair = try XCTUnwrap(CoachDemoMedia.available(for: move), move.rawValue)
            XCTAssertEqual(pair.move, move)
            let model = try XCTUnwrap(pair.modelURL)
            XCTAssertTrue(model.path.hasPrefix(Bundle.main.bundlePath + "/"))
            let poster = try XCTUnwrap(pair.posterURL)
            XCTAssertNotNil(UIImage(contentsOfFile: poster.path))
            let sheet = try XCTUnwrap(pair.studioBeats)
            for beat in sheet.beats {
                let withoutTouch = ["DROP", "CATCH", "CIRCLE"].contains(sheet.chips[beat.chip])
                XCTAssertEqual(beat.ring == nil, withoutTouch)
                XCTAssertEqual(beat.worldContact == nil, withoutTouch)
                XCTAssertLessThan(beat.time, sheet.duration)
            }
        }
        let trick = try XCTUnwrap(CoachDemoMedia.available(for: .aroundTheWorld))
        XCTAssertEqual(trick.studioBeats?.chips, ["SET", "LIFT", "CIRCLE", "TOUCH"])
        XCTAssertTrue(trick.move.opensAtHalfSpeed)
        XCTAssertFalse(trick.move.opensOnSide)
        let lift = try XCTUnwrap(CoachDemoMedia.available(for: .aroundWorldLift))
        XCTAssertEqual(lift.studioBeats?.chips, ["LIFT"])
        XCTAssertNotEqual(lift.modelURL, trick.modelURL)
        let bounce = try XCTUnwrap(CoachDemoMedia.available(for: .bounceAroundWorld))
        XCTAssertEqual(bounce.studioBeats?.chips, ["BOUNCE", "LIFT", "CIRCLE", "TOUCH"])
        XCTAssertNotEqual(bounce.modelURL, trick.modelURL)
        let starter = try XCTUnwrap(CoachDemoMedia.available(for: .touchCatch))
        XCTAssertEqual(starter.studioBeats?.beats.map(\.chip), [0, 1, 2])
        let detail = try XCTUnwrap(CoachDemoMedia.available(for: .lacesSlow))
        XCTAssertEqual(detail.studioBeats?.chips, ["LACES"])
        XCTAssertNotEqual(detail.modelURL, starter.modelURL)
    }

    @MainActor
    func testEveryPlayableLessonAndTeachingStageHasMatching3DAnimation() async throws {
        let catalog = LearnProgress(defaults: defaults)
        let lessons = LearnLevel.ladder.flatMap { catalog.lessons(in: $0) }
        let moves = Set(lessons.map(\.move) + [.lacesSlow, .aroundWorldLift, .bounceAroundWorld, .aroundTheWorld])
        for move in moves {
            let media = try XCTUnwrap(CoachDemoMedia.available(for: move), move.rawValue)
            let url = try XCTUnwrap(media.modelURL, move.rawValue)
            XCTAssertEqual(url.lastPathComponent, move.stem + "Studio.usdz")
            let sheet = try XCTUnwrap(media.studioBeats)
            let model = try await Entity(contentsOf: url)
            let animation = try XCTUnwrap(model.availableAnimations.first, move.rawValue)
            XCTAssertEqual(animation.definition.duration, sheet.duration, accuracy: 0.001, move.rawValue)
            XCTAssertGreaterThan(model.visualBounds(relativeTo: nil).extents.y, 1, move.rawValue)
        }
    }

    func testStudioBundleContainsNoLessonMovies() throws {
        let media = try XCTUnwrap(CoachDemoMedia.available(for: .touchCatch))
        let directory = try XCTUnwrap(media.modelURL).deletingLastPathComponent()
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        XCTAssertFalse(files.contains { ["mov", "mp4"].contains($0.pathExtension.lowercased()) })
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    @MainActor
    private func progress(clips: Set<CoachMove> = []) -> LearnProgress {
        LearnProgress(defaults: defaults, hasClip: { clips.contains($0) })
    }

    func testCatchCheckKeepsTheCameraCountAndCapsStarsAtCompletedTries() {
        let measured = LearnTryResult(tries: [2, 1], goal: 1)
        XCTAssertEqual(measured.confirmingCatches(0).stars, 0)
        let checked = measured.confirmingCatches(1)
        XCTAssertEqual(checked.stars, 1)
        XCTAssertEqual(checked.touches, 3)
        XCTAssertEqual(checked.bestInARow, 2)
        XCTAssertFalse(checked.selfReported)
        XCTAssertEqual(measured.confirmingCatches(3).stars, 2)
    }

    @MainActor
    func testCurriculumCoversEveryLevelWithItsPlannedLessons() {
        let counts = Dictionary(grouping: LearnLesson.all, by: \.level).mapValues(\.count)
        XCTAssertEqual(counts[.starter], 4)
        XCTAssertEqual(counts[.builder], 7)
        XCTAssertEqual(counts[.player], 7)
        XCTAssertEqual(counts[.skilled], 8)
        XCTAssertEqual(counts[.freestyle], 4)
        XCTAssertEqual(counts[.fix], 5)
        XCTAssertEqual(CoachMove.allCases.count, 45)
        for lesson in LearnLesson.all where lesson.level != .fix {
            XCTAssertEqual(lesson.steps.count, 3, lesson.id)
            XCTAssertEqual(lesson.practiceCues.count, 3, lesson.id)
            XCTAssertFalse(lesson.target.isEmpty, lesson.id)
        }
    }

    @MainActor
    func testWithoutClipsTheBuiltInCoachShowsAvailableLessons() {
        let progress = progress()
        XCTAssertEqual(progress.lessons(in: .starter).map(\.id), ["touch-catch", "find-laces", "other-foot-catch"])
        XCTAssertEqual(progress.lessons(in: .builder).map(\.id), ["two-touch", "alternate-catch", "steady-five"])
        XCTAssertEqual(progress.lessons(in: .player).count, 5)
        XCTAssertEqual(progress.lessons(in: .skilled).map(\.id), ["move-with-ball"])
        XCTAssertTrue(progress.lessons(in: .freestyle).isEmpty)
        XCTAssertEqual(progress.availableLevels, [.starter, .builder, .player, .skilled])
        XCTAssertEqual(progress.placementAnswer(for: .skilled), "20 or more")
        XCTAssertEqual(progress.comingCount(in: .freestyle), 4)
        let shown = LearnLevel.ladder.flatMap { progress.lessons(in: $0) }
        XCTAssertEqual(Set(shown.compactMap(\.motion)), Set(CoachMotion.allCases).subtracting([.bounceCatch]))
    }

    @MainActor
    func testAFilmedClipAddsItsLessonInPlace() {
        let progress = progress(clips: [.bounceTouchCatch, .aroundTheWorld])
        XCTAssertEqual(progress.lessons(in: .starter).map(\.id),
                       ["touch-catch", "find-laces", "other-foot-catch"])
        XCTAssertEqual(progress.lessons(in: .builder).first?.id, "bounce-touch-catch")
        XCTAssertTrue(progress.isUnlocked(.lesson("two-touch")))
        XCTAssertEqual(progress.lessons(in: .skilled).map(\.id), ["move-with-ball", "around-world"])
        XCTAssertTrue(progress.lessons(in: .freestyle).isEmpty)
        let trick = LearnLesson.lesson("around-world")
        XCTAssertEqual(progress.lesson(after: .lesson("move-with-ball")), trick)
        XCTAssertTrue(progress.isUnlocked(trick))
        let withFreestyle = self.progress(clips: [.footStall])
        XCTAssertEqual(withFreestyle.availableLevels, LearnLevel.ladder)
        XCTAssertEqual(withFreestyle.placementAnswer(for: .skilled), "20 to 49")
    }

    @MainActor
    func testHiddenPlacementAndStarsReturnWhenTheClipIsInstalled() {
        defaults.set(LearnLevel.freestyle.rawValue, forKey: LearnProgress.levelKey)
        defaults.set(["around-world": 2], forKey: LearnProgress.starsKey)
        var clips: Set<CoachMove> = []
        let progress = LearnProgress(defaults: defaults, hasClip: { clips.contains($0) })
        XCTAssertEqual(progress.placedLevel, .freestyle)
        XCTAssertEqual(progress.homeLevel, .skilled)
        XCTAssertEqual(progress.nextLesson(in: progress.homeLevel)?.id, "move-with-ball")
        XCTAssertFalse(progress.isUnlocked(.lesson("around-world")))
        XCTAssertEqual(progress.stars(for: .lesson("around-world")), 2)

        clips.formUnion([.aroundTheWorld, .footStall])
        progress.refreshLibrary()
        XCTAssertEqual(progress.homeLevel, .freestyle)
        XCTAssertTrue(progress.isUnlocked(.lesson("around-world")))
        XCTAssertEqual(progress.stars(for: .lesson("around-world")), 2)

        clips.removeAll()
        progress.refreshLibrary()
        XCTAssertEqual(progress.visibleLevel(for: .freestyle), .skilled)
        XCTAssertEqual(progress.placedLevel, .freestyle)
    }

    @MainActor
    func testFixesRequireBothDemonstrationsAndTheirPracticeLesson() {
        let original = progress()
        XCTAssertEqual(original.readyFixes.map(\.id), ["fix-weak-foot"])
        XCTAssertEqual(original.lessons(in: .fix).map(\.id), ["fix-weak-foot"])
        XCTAssertFalse(original.isUnlocked(.lesson("fix-too-high")))

        let withMistakes = progress(clips: [.mistakeHigh, .readyStance])
        XCTAssertEqual(withMistakes.readyFixes.map(\.id), ["fix-too-high", "fix-late", "fix-weak-foot"])
        XCTAssertEqual(LearnFix.all.first { $0.id == "fix-late" }?.lessonID, "touch-catch")
    }

    @MainActor
    func testAStarOpensTheNextLessonAndEveryLevelStaysOpen() {
        let progress = progress()
        let touch = LearnLesson.lesson("touch-catch"), laces = LearnLesson.lesson("find-laces")
        XCTAssertTrue(progress.isUnlocked(touch))
        XCTAssertFalse(progress.isUnlocked(laces))
        for level in LearnLevel.ladder { if let first = progress.lessons(in: level).first { XCTAssertTrue(progress.isUnlocked(first)) } }
        XCTAssertEqual(progress.nextLesson(in: .starter), touch)

        XCTAssertNil(progress.record(touch, stars: 0))
        XCTAssertFalse(progress.isUnlocked(laces))
        XCTAssertEqual(progress.record(touch, stars: 2), laces)
        XCTAssertTrue(progress.isUnlocked(laces))
        XCTAssertEqual(progress.nextLesson(in: .starter), laces)
        XCTAssertNil(progress.record(touch, stars: 1), "A lower score keeps the best one.")
        XCTAssertEqual(progress.doneCount(in: .starter), 1)
        XCTAssertEqual(self.progress().stars(for: touch), 2)
    }

    @MainActor
    func testRetiredBounceDrillCannotAppearEvenWithItsClipAndSavedStars() {
        let retiredID = "bounce-catch"
        defaults.set([retiredID: 2, "bounce-touch-catch": 1], forKey: LearnProgress.starsKey)
        let progress = progress(clips: [.bounceCatch, .bounceTouchCatch])
        XCTAssertFalse(LearnLesson.all.contains { $0.id == retiredID || $0.move == .bounceCatch || $0.easierID == retiredID })
        XCTAssertFalse(progress.lessons(in: .starter).contains { $0.move == .bounceTouchCatch })
        XCTAssertTrue(progress.isUnlocked(.lesson("find-laces")))
        XCTAssertEqual(progress.stars(for: .lesson("bounce-touch-catch")), 1)
        XCTAssertEqual(progress.doneCount(in: .starter), 0)
        XCTAssertEqual(progress.nextLesson(in: .starter), .lesson("touch-catch"))
        XCTAssertEqual(progress.stars(for: .lesson("touch-catch")), 0)
    }

    @MainActor
    func testTheLastLessonOfALevelLeadsIntoTheNextLevel() {
        let progress = progress()
        XCTAssertEqual(progress.lesson(after: .lesson("other-foot-catch")), .lesson("two-touch"))
        XCTAssertEqual(progress.lesson(after: .lesson("move-with-ball")), nil)
        for lesson in progress.lessons(in: .starter) { progress.record(lesson, stars: 1) }
        progress.place(.starter)
        XCTAssertTrue(progress.isComplete(.starter))
        XCTAssertEqual(progress.homeLevel, .builder)
    }

    @MainActor
    func testReportedFeetPersistPerDrillAndSuggestionsNeverCountAsPractice() {
        let saved = progress()
        let starter = LearnLesson.lesson("other-foot-catch")
        let rhythm = LearnLesson.lesson("other-foot-rhythm")
        XCTAssertEqual(LearnLesson.lesson("touch-catch").footDrill, starter.footDrill)
        XCTAssertEqual(LearnLesson.lesson("find-laces").footDrill, starter.footDrill)
        XCTAssertEqual(LearnLesson.lesson("keep-close").footDrill, rhythm.footDrill)
        XCTAssertNil(saved.feetTried(in: .touchAndCatch))
        saved.setFeetTried(.left, in: .touchAndCatch)
        let suggested = saved.feetTried(in: .touchAndCatch)?.untriedFoot
        XCTAssertEqual(suggested, .right)
        XCTAssertEqual(saved.previewMove(for: starter), .touchCatch)
        XCTAssertEqual(saved.previewMove(for: rhythm), .otherFoot)
        for (foot, catchMove, runMove) in [(BodySide.right, CoachMove.touchCatch, CoachMove.closeControl),
                                            (.left, .otherFootCatch, .otherFoot)] {
            for (base, move) in [(starter, catchMove), (rhythm, runMove)] {
                let demo = base.coaching(foot)
                XCTAssertEqual(demo.id, base.id)
                XCTAssertEqual(demo.move, move)
                XCTAssertTrue(demo.cue.contains(foot.rawValue))
                XCTAssertEqual(demo.steps.first, demo.cue)
                XCTAssertEqual(demo.practiceCues.first, demo.cue)
                XCTAssertEqual(demo.check, base.check)
            }
        }
        XCTAssertEqual(progress().feetTried(in: .touchAndCatch), .left)
        XCTAssertNil(progress().feetTried(in: .shortRun))
        XCTAssertEqual(PractisedFeet.right.including(.right), .right)
        XCTAssertEqual(PractisedFeet.right.including(nil), .right)
        saved.setFeetTried(PractisedFeet.right.including(.left), in: .touchAndCatch)
        XCTAssertEqual(progress().feetTried(in: .touchAndCatch), .both)
        XCTAssertNil(progress().feetTried(in: .touchAndCatch)?.untriedFoot)
        XCTAssertEqual(saved.stars(for: starter), 0)
    }

    #if DEBUG
    @MainActor
    func testResetOnboardingReplaysPlacementAndDemoKeepingPractice() {
        let saved = progress()
        let lesson = LearnLesson.lesson("touch-catch")
        saved.place(.player)
        saved.markIntroOffered()
        saved.markDemoSeen(for: lesson)
        saved.record(lesson, stars: 2)
        saved.setFeetTried(.left, in: .shortRun)
        defaults.set(lesson.id, forKey: LearnProgress.pathStartKey)
        defaults.set(false, forKey: "juggledude.learn.voice.v1")

        LearnProgress.resetOnboardingForReview(defaults: defaults)
        let reopened = progress()
        XCTAssertTrue(reopened.offersIntro)
        XCTAssertFalse(reopened.hasSeenDemo(for: lesson))
        XCTAssertNil(defaults.string(forKey: LearnProgress.pathStartKey))
        XCTAssertEqual(reopened.stars(for: lesson), 2)
        XCTAssertEqual(reopened.feetTried(in: .shortRun), .left)
        XCTAssertEqual(defaults.object(forKey: "juggledude.learn.voice.v1") as? Bool, false)
    }

    @MainActor
    func testLearnReviewResetRestoresFirstVisitAndPreservesAppSettings() {
        let saved = progress()
        saved.place(.player)
        saved.record(.lesson("touch-catch"), stars: 2)
        saved.setFeetTried(.both, in: .touchAndCatch)
        saved.setFeetTried(.left, in: .shortRun)
        defaults.set("two-touch", forKey: "juggledude.learn.practised.v1")
        defaults.set(false, forKey: "juggledude.learn.voice.v1")
        defaults.set("back", forKey: "juggledude.learn.camera.position")
        defaults.set(true, forKey: "kicklab.welcome.completed")

        LearnProgress.resetForReview(defaults: defaults)
        let fresh = progress()
        XCTAssertTrue(fresh.needsLevelChoice)
        XCTAssertTrue(fresh.stars.isEmpty)
        XCTAssertNil(fresh.feetTried(in: .touchAndCatch))
        XCTAssertNil(fresh.feetTried(in: .shortRun))
        XCTAssertNil(defaults.object(forKey: "juggledude.learn.voice.v1"))
        XCTAssertNil(defaults.object(forKey: "juggledude.learn.camera.position"))
        XCTAssertTrue(defaults.bool(forKey: "kicklab.welcome.completed"))
    }
    #endif

    @MainActor
    func testIntroOpensByItselfOnlyOnce() {
        XCTAssertTrue(progress().offersIntro)
        progress().markIntroOffered()
        XCTAssertFalse(progress().offersIntro)
        // Skipping leaves the level open to choose from the chip.
        XCTAssertTrue(progress().needsLevelChoice)
    }

    @MainActor
    func testFirstLearnVisitNeedsAnExplicitLevelAndKeepsExistingProgress() {
        XCTAssertTrue(progress().needsLevelChoice)
        defaults.set("starter", forKey: LearnProgress.levelKey)
        XCTAssertTrue(progress().needsLevelChoice)
        defaults.set(["touch-catch": 1], forKey: LearnProgress.starsKey)
        XCTAssertFalse(progress().needsLevelChoice)
        defaults.removeObject(forKey: LearnProgress.starsKey)
        defaults.set("skilled", forKey: LearnProgress.levelKey)
        XCTAssertFalse(progress().needsLevelChoice)
        progress().place(.starter)
        XCTAssertFalse(progress().needsLevelChoice)
        progress().place(.player)
        XCTAssertEqual(progress().homeLevel, .player)
    }

    @MainActor
    func testEarlierPractiseCheckInsKeepOneStar() {
        defaults.set("touch-catch,two-touch", forKey: "juggledude.learn.practised.v1")
        let progress = progress()
        XCTAssertEqual(progress.stars(for: .lesson("touch-catch")), 1)
        XCTAssertEqual(progress.stars(for: .lesson("two-touch")), 1)
        XCTAssertEqual(progress.stars(for: .lesson("find-laces")), 0)
    }

    @MainActor
    func testPlacementIsRemembered() {
        XCTAssertNil(progress().placedLevel)
        progress().place(.player)
        XCTAssertEqual(progress().placedLevel, .player)
        XCTAssertEqual(progress().homeLevel, .player)
    }

    @MainActor
    func testThirtySecondTestPlacesByTheLongestRun() {
        XCTAssertEqual(LearnLevel.placement(bestRun: 0), .starter)
        XCTAssertEqual(LearnLevel.placement(bestRun: 1), .builder)
        XCTAssertEqual(LearnLevel.placement(bestRun: 4), .builder)
        XCTAssertEqual(LearnLevel.placement(bestRun: 5), .player)
        XCTAssertEqual(LearnLevel.placement(bestRun: 19), .player)
        XCTAssertEqual(LearnLevel.placement(bestRun: 20), .skilled)
        XCTAssertEqual(LearnLevel.placement(bestRun: 50), .freestyle)
    }

    @MainActor
    func testStarsAreTheTriesThatReachedTheGoal() {
        let camera = LearnTryResult(tries: [2, 1, 3], goal: 2)
        XCTAssertEqual(camera.stars, 2)
        XCTAssertEqual(camera.touches, 6)
        XCTAssertEqual(camera.bestInARow, 3)
        XCTAssertEqual(LearnTryResult(tries: [9, 9, 9, 9], goal: 1).stars, 3)
        XCTAssertEqual(LearnTryResult(tries: [], goal: 1).stars, 0)
        let counted = LearnTryResult.selfCheck(caught: 2)
        XCTAssertEqual(counted.stars, 2)
        XCTAssertTrue(counted.selfReported)
        XCTAssertEqual(LearnTryResult.selfCheck(caught: 7).stars, 3)
    }

    @MainActor
    func testBuiltInBeatsFollowTheChoreography() {
        let sheet = CoachBeatSheet.procedural(.twoTouchCatch)
        XCTAssertEqual(sheet.chips, ["DROP", "ONE", "TWO", "CATCH"])
        for (beat, expected) in zip(sheet.beats, [0.75, 1.165, 1.805, 2.465]) {
            XCTAssertEqual(beat.time, expected, accuracy: 0.01)
        }
        XCTAssertEqual(CoachBeatSheet.procedural(.bounceCatch).chips, ["DROP", "BOUNCE", "CATCH"])
        XCTAssertEqual(CoachBeatSheet.procedural(.thigh).chips, ["FOOT", "THIGH"])
        for motion in CoachMotion.allCases {
            let sheet = CoachBeatSheet.procedural(motion)
            XCTAssertEqual(sheet.duration, motion.duration, accuracy: 0.001)
            XCTAssertEqual(sheet.beats.count, CoachChoreography(motion).contacts.count + (motion.endsWithCatch ? 2 : 0), motion.rawValue)
        }
    }

    @MainActor
    func testHandAnimatedClipsKeepTheChoreographyTiming() {
        // The real touch-and-catch capture and the four-touch Low touches clip have their own timing.
        for motion in CoachMotion.allCases where ![.touchCatch, .lowTouches].contains(motion) {
            let clip = try? XCTUnwrap(CoachBeatSheet.clip(CoachMove(rawValue: motion.rawValue)!))
            let built = CoachBeatSheet.procedural(motion)
            XCTAssertEqual(clip?.chips, built.chips, motion.rawValue)
            XCTAssertEqual(clip?.duration ?? 0, built.duration, accuracy: 0.04, motion.rawValue)
            for (a, b) in zip(clip?.beats ?? [], built.beats) { XCTAssertEqual(a.time, b.time, accuracy: 0.02, motion.rawValue) }
        }
    }

    @MainActor
    func testTheBubbleSpeaksForTheLatestBeat() {
        let sheet = CoachBeatSheet.clip(.twoTouchCatch)!
        XCTAssertEqual(sheet.say(at: 0.2), "Hold it at waist height.")
        XCTAssertEqual(sheet.say(at: 1.3), "Laces. Lock your ankle.")
        XCTAssertEqual(sheet.say(at: 3.0), "Soft hands. Reset.")
        XCTAssertEqual(sheet.activeBeat(at: 1.17), 1)
        XCTAssertNil(sheet.activeBeat(at: 3.4))
        XCTAssertTrue(sheet.beats.filter { sheet.chips[$0.chip] == "ONE" || sheet.chips[$0.chip] == "TWO" }.allSatisfy { $0.ring != nil })
    }

    @MainActor
    func testTheClockWrapsTheLoopAndHoldsWhenPaused() {
        let clock = CoachClock()
        clock.anchor(media: 3.5, rate: 1, duration: 4)
        XCTAssertEqual(clock.time(at: Date().addingTimeInterval(1)), 0.5, accuracy: 0.02)
        clock.anchor(media: 1.25, rate: 0, duration: 4)
        XCTAssertEqual(clock.time(at: Date().addingTimeInterval(10)), 1.25, accuracy: 0.001)
        clock.anchor(media: 1, rate: 0.5, duration: nil)
        XCTAssertEqual(clock.time(at: Date().addingTimeInterval(2)), 2, accuracy: 0.02)
    }

    @MainActor
    func testAMoveBorrowsItsFallbackClipUntilItHasItsOwn() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("learn-clips-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func touch(_ name: String) { FileManager.default.createFile(atPath: directory.appendingPathComponent(name).path, contents: Data([0])) }

        XCTAssertNil(CoachDemoMedia.resolve(for: .lacesSlow, in: directory))
        touch("TouchCatchFront.mp4")
        XCTAssertNil(CoachDemoMedia.resolve(for: .touchCatch, in: directory), "Both angles are needed.")
        touch("TouchCatchSide.mp4")
        XCTAssertEqual(CoachDemoMedia.resolve(for: .lacesSlow, in: directory)?.move, .touchCatch)
        touch("LacesSlowFront.mp4"); touch("LacesSlowSide.mp4")
        XCTAssertEqual(CoachDemoMedia.resolve(for: .lacesSlow, in: directory)?.move, .lacesSlow)
        XCTAssertEqual(CoachDemoMedia.resolve(for: .lacesSlow, in: directory)?.playback,
                       .clips(front: directory.appendingPathComponent("LacesSlowFront.mp4"),
                              side: directory.appendingPathComponent("LacesSlowSide.mp4")))
    }
}
