import XCTest

final class LearningCoachUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    /// `level` nil leaves the player unplaced, so the first-visit question opens.
    @MainActor
    private func launch(_ appearance: String = "light", level: String? = "starter") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-kicklab.welcome.completed", "YES", "--history-review", "empty", "--reset-learn",
            "-kicklab.appearance", appearance, "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-juggledude.notifications.session-completed", "NO", "-debug.overlaysVisible", "NO",
            "-juggledude.learn.voice.v1", "NO", "-juggledude.learn.practised.v1", "",
            "-juggledude.learn.choseLevel.v1", level == nil ? "NO" : "YES",
            "-juggledude.learn.stars.v1", "{}", "-juggledude.learn.level.v1", level ?? ""]
        app.launch()
        XCTAssertTrue(app.buttons["module-juggling"].waitForExistence(timeout: 20))
        app.mainTab("learn").tap()
        XCTAssertTrue(app.buttons[level == nil ? "learn-onboarding-start" : "learn-start"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func waitForLabel(_ element: XCUIElement, _ label: String, timeout: TimeInterval = 6) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed, "\(element) never read \(label)")
    }

    /// Watch, practise with the coach, count the tries, see why they earned stars, and the next lesson opens.
    @MainActor
    func testStarterLessonEarnsStarsAndUnlocksTheNext() {
        let app = launch()
        attach(app, "Learn - coach stage")
        XCTAssertEqual(app.staticTexts["learn-stage-title"].label, "One touch. One catch.")
        XCTAssertTrue(app.descendants(matching: .any)["learn-touch-cover"].firstMatch.exists)
        XCTAssertFalse(app.buttons["learn-lesson-bounce-catch"].exists)
        XCTAssertFalse(app.buttons["learn-lesson-bounce-touch-catch"].exists)
        XCTAssertEqual(app.buttons["learn-lesson-find-laces"].label, "Find your laces.. Locked")
        app.buttons["learn-start"].tap()

        XCTAssertTrue(app.buttons["learn-practice"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["learn-caption"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["learn-steps"].firstMatch.exists, "The move's steps sit under the coach")
        XCTAssertEqual(app.staticTexts["learn-goal"].label, "Goal: 1 touch in each try · 3 tries")
        XCTAssertFalse(app.buttons["learn-easier"].exists, "Make it easier appears after a try that didn't work")
        XCTAssertEqual(app.buttons["learn-practice"].label, "My turn · 3 tries")
        attach(app, "Lesson - watch")

        app.buttons["learn-practice"].tap()
        practiseWithoutCamera(app)
        XCTAssertTrue(app.staticTexts["learn-round"].waitForExistence(timeout: 5))
        let firstTry = app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label == %@",
                                                             "learn-round", "TRY 1 OF 3")).firstMatch
        XCTAssertTrue(firstTry.waitForExistence(timeout: 15))
        attach(app, "Lesson - practise with me")
        app.buttons["learn-practice-done"].tap()
        XCTAssertTrue(app.buttons["learn-caught-2"].waitForExistence(timeout: 5))
        app.buttons["learn-caught-2"].tap()

        XCTAssertTrue(app.otherElements.matching(NSPredicate(format: "label == %@", "2 of 3 stars")).firstMatch.waitForExistence(timeout: 5))
        waitForLabel(app.staticTexts["learn-result-title"], "2 of 3 tries worked.")
        XCTAssertTrue(app.buttons["learn-next"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["learn-tried-right"].exists, "Nothing is asked after the result")
        attach(app, "Lesson - stars and unlock")
        app.buttons["learn-continue"].tap()
        waitForLabel(app.staticTexts["learn-lesson-title"], "Find your laces.")
        app.buttons["Back to lessons"].tap()
        XCTAssertTrue(app.buttons["learn-start"].waitForExistence(timeout: 5))
        waitForLabel(app.staticTexts["learn-stage-title"], "Find your laces.")
        XCTAssertEqual(app.buttons["learn-lesson-touch-catch"].label, "One touch. One catch.. 2 of 3 stars")
    }

    @MainActor
    func testLessonKeepsMovingWithVoiceReplayAndOptional3DControls() {
        let app = launch("dark", level: "builder")
        app.buttons["learn-start"].tap()
        let replay = app.buttons["learn-replay"]
        XCTAssertTrue(replay.waitForExistence(timeout: 10))
        XCTAssertFalse(app.sliders["learn-model-time"].exists)
        waitForLabel(replay, "Hear it again")
        // The Builder loop lasts 2.5 seconds. Compare the rendered player after two complete loops.
        Thread.sleep(forTimeInterval: 5.3)
        assertCoachMoves(in: app)
        replay.tap()
        waitForLabel(replay, "Hear it again")
        assertCoachMoves(in: app)
        XCTAssertTrue(app.buttons["learn-practice"].exists)
        attach(app, "Juggling lesson - ready for your turn")
        app.buttons["learn-explore"].tap()
        let pause = app.buttons["Pause animation"]
        XCTAssertTrue(pause.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["View in your space"].exists)
        pause.tap()
        let slider = app.sliders.firstMatch
        XCTAssertTrue(slider.isEnabled)
        slider.adjust(toNormalizedSliderPosition: 0.6)
        app.buttons["Front view"].tap()
        XCTAssertTrue(app.buttons["Side view"].exists)
        XCTAssertTrue(app.buttons["Play animation"].exists)
        app.buttons["learn-exit-explore"].tap()
        XCTAssertFalse(slider.exists)
        waitForLabel(replay, "Hear it again")
    }

    @MainActor
    private func assertCoachMoves(in app: XCUIApplication) {
        func coachPixels() -> Data? {
            let frame = app.screenshot().image
            guard let image = frame.cgImage else { return nil }
            let w = CGFloat(image.width), h = CGFloat(image.height)
            // Exclude the status bar, text and controls.
            let feetAndBall = CGRect(x: 0.22 * w, y: 0.26 * h, width: 0.56 * w, height: 0.27 * h)
            return image.cropping(to: feetAndBall).flatMap { UIImage(cgImage: $0).pngData() }
        }
        let first = coachPixels()
        XCTAssertNotNil(first)
        for _ in 0..<4 {
            Thread.sleep(forTimeInterval: 0.3)
            if let next = coachPixels(), next != first { return }
        }
        XCTFail("The coach stayed on the same frame.")
    }

    @MainActor
    func testStarterReplayAndGermanCoachCue() {
        let app = XCUIApplication()
        app.launchArguments = ["--open-tab", "learn", "--open-lesson", "touch-catch",
                               "-AppleLanguages", "(de)"]
        app.launch()
        let replay = app.buttons["learn-replay"]
        XCTAssertTrue(replay.waitForExistence(timeout: 12))
        XCTAssertEqual(app.staticTexts["learn-caption"].label, "Ein sanfter Kontakt. Dann fangen und neu ansetzen.")
        XCTAssertEqual(app.staticTexts["learn-goal"].label, "Ziel: 1 Kontakt pro Versuch · 3 Versuche")
        XCTAssertEqual(app.buttons["learn-practice"].label, "Ich bin dran · 3 Versuche")
        XCTAssertEqual(app.staticTexts["learn-lesson-title"].label, "Ein Kontakt. Einmal fangen.")
        let speaker = app.buttons["learn-voice"]
        let wasMuted = speaker.label == "Trainerstimme einschalten"
        if wasMuted { speaker.tap() }
        waitForLabel(speaker, "Trainer stummschalten")
        waitForLabel(replay, "Noch mal anhören")
        replay.tap()
        waitForLabel(replay, "Noch mal anhören")
        speaker.tap()
        waitForLabel(speaker, "Trainerstimme einschalten")
        if !wasMuted { speaker.tap() }
    }

    /// A camera lesson without a camera (the Simulator) offers to practise without it.
    @MainActor
    func testTryWithMeFallsBackWithoutACamera() {
        let app = launch("dark", level: "builder")
        XCTAssertEqual(app.staticTexts["learn-stage-title"].label, "Make it two.")
        app.buttons["learn-start"].tap()
        XCTAssertTrue(app.buttons["learn-practice"].waitForExistence(timeout: 8))
        app.buttons["learn-practice"].tap()
        practiseWithoutCamera(app)
        XCTAssertTrue(app.buttons["learn-practice-done"].waitForExistence(timeout: 8))
        app.buttons["learn-practice-done"].tap()
        app.buttons["learn-caught-3"].tap()
        XCTAssertTrue(app.otherElements.matching(NSPredicate(format: "label == %@", "3 of 3 stars")).firstMatch.waitForExistence(timeout: 5))
        app.buttons["Back to lessons"].tap()
    }

    @MainActor
    private func practiseWithoutCamera(_ app: XCUIApplication) {
        // The camera permission prompt can appear before the try screen does, so answer it first.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // Buttons on the try screen take the screen's identifier, so this one is found by its label.
        let fallback = app.buttons["Practise without the camera"]
        let deadline = Date().addingTimeInterval(20)
        while !fallback.exists, Date() < deadline {
            for title in ["Allow", "OK", "Don’t Allow", "Don't Allow"] where springboard.alerts.buttons[title].exists {
                springboard.alerts.buttons[title].tap()
            }
            _ = fallback.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(app.descendants(matching: .any)["learn-try-screen"].exists)
        attach(app, "Try with me - no camera")
        fallback.tap()
    }

    @MainActor
    func testEasierLessonEndsAtOneFootTouch() {
        let app = launch(level: "builder")
        app.buttons["learn-start"].tap()
        XCTAssertTrue(app.buttons["Normal speed"].waitForExistence(timeout: 8))
        app.buttons["Normal speed"].tap()
        XCTAssertTrue(app.buttons["Half speed"].waitForExistence(timeout: 3))
        app.buttons["Front view"].tap()
        XCTAssertTrue(app.buttons["Side view"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["learn-easier"].exists)
        app.buttons["learn-practice"].tap()
        practiseWithoutCamera(app)
        XCTAssertTrue(app.buttons["learn-practice-done"].waitForExistence(timeout: 8))
        app.buttons["learn-practice-done"].tap()
        app.buttons["learn-caught-0"].tap()
        waitForLabel(app.staticTexts["learn-result-title"], "Not yet. That's normal.")
        XCTAssertTrue(app.buttons["learn-try-again"].exists)
        attach(app, "Lesson - not yet")
        app.buttons["learn-easier"].tap()
        waitForLabel(app.staticTexts["learn-lesson-title"], "One touch. One catch.")
        XCTAssertEqual(app.staticTexts["learn-goal"].label, "Goal: 1 touch in each try · 3 tries")
    }

    /// First visit: the coach, one question while he shows each level, then the player's path.
    @MainActor
    func testFirstVisitQuestionPlacesThePlayer() {
        let app = launch(level: nil)
        attach(app, "Learn - welcome")
        app.buttons["learn-onboarding-start"].tap()
        XCTAssertTrue(app.buttons["learn-place-player"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["learn-place-freestyle"].exists)
        XCTAssertTrue(app.buttons["learn-place-skilled"].label.contains("20 or more"))
        app.buttons["learn-place-player"].tap()
        waitForLabel(app.buttons["learn-place-confirm"], "That's me · Player")
        attach(app, "Learn - pick your level")
        app.buttons["learn-place-confirm"].tap()
        XCTAssertTrue(app.staticTexts["learn-path-title"].waitForExistence(timeout: 5))
        attach(app, "Learn - your path")
        app.buttons["learn-path-browse"].tap()
        waitForLabel(app.staticTexts["learn-stage-title"], "Keep it close.")
        XCTAssertEqual(app.buttons["learn-level-menu"].label, "Level Player")
        app.mainTab("home").tap()
        app.mainTab("learn").tap()
        XCTAssertTrue(app.buttons["learn-start"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["learn-onboarding-start"].exists)
        app.buttons["learn-level-menu"].tap()
        XCTAssertTrue(app.buttons["learn-level-skilled"].waitForExistence(timeout: 5))
        attach(app, "Learn - levels")
        app.buttons["learn-level-skilled"].tap()
        waitForLabel(app.staticTexts["learn-stage-title"], "Take it with you.")
    }

    /// Start lesson 1 at the end of onboarding opens the lesson straight away.
    @MainActor
    func testOnboardingStartsTheFirstLesson() {
        let app = launch(level: nil)
        app.buttons["learn-onboarding-start"].tap()
        XCTAssertTrue(app.buttons["learn-place-confirm"].waitForExistence(timeout: 8))
        app.buttons["learn-place-confirm"].tap()
        XCTAssertTrue(app.buttons["learn-path-start"].waitForExistence(timeout: 5))
        app.buttons["learn-path-start"].tap()
        waitForLabel(app.staticTexts["learn-lesson-title"], "One touch. One catch.", timeout: 10)
        let skip = app.buttons["learn-demo-skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 3))
        skip.tap()
        practiseWithoutCamera(app)
        app.buttons["learn-watch-again"].tap()
        XCTAssertTrue(skip.waitForExistence(timeout: 3))
        // Let the replay finish by itself. Returning to this step then goes straight to the tries.
        let camera = app.descendants(matching: .any)["learn-try-screen"].firstMatch
        XCTAssertTrue(camera.waitForExistence(timeout: 14))
        app.buttons["Close"].firstMatch.tap()
        app.buttons["learn-close"].tap()
        app.buttons["learn-start"].tap()
        XCTAssertTrue(camera.waitForExistence(timeout: 6))
        XCTAssertFalse(skip.exists)
    }

    /// Unfinished comparisons stay hidden; the ready other-foot shortcut still works.
    @MainActor
    func testUnfinishedFixesAreHiddenAndTheReadyShortcutOpens() {
        let app = launch("dark")
        app.swipeUp()
        XCTAssertTrue(app.buttons["learn-stuck-fix-weak-foot"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["learn-stuck-fix-too-high"].exists)
        XCTAssertFalse(app.buttons["learn-stuck-fix-runs-away"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["learn-coming"].exists)
        XCTAssertFalse(app.buttons["learn-level-freestyle"].exists)
        attach(app, "Learn - ready lessons and actions only")
        app.buttons["learn-stuck-fix-weak-foot"].tap()
        waitForLabel(app.staticTexts["learn-lesson-title"], "Meet your other foot.", timeout: 8)
        XCTAssertFalse(app.buttons["learn-fix"].exists)
        app.buttons["Back to lessons"].tap()
    }

    /// The foot is picked before the try, the coach switches with it, and nothing is asked afterwards.
    /// The next visit starts on the foot not practised yet.
    @MainActor
    func testOtherFootPicksTheFootBeforeTheTry() {
        let app = launch("dark")
        app.swipeUp()
        let shortcut = app.buttons["learn-stuck-fix-weak-foot"]
        XCTAssertTrue(shortcut.waitForExistence(timeout: 5))
        shortcut.tap()

        let caption = app.staticTexts["learn-caption"]
        waitForLabel(caption, "One touch with your left foot, then catch.", timeout: 8)
        XCTAssertTrue(app.descendants(matching: .any)["learn-coach-otherFootCatch"].firstMatch.exists)
        app.buttons["learn-use-right"].tap()
        waitForLabel(caption, "One touch with your right foot, then catch.")
        XCTAssertTrue(app.descendants(matching: .any)["learn-coach-touchCatch"].firstMatch.exists)
        attach(app, "Other foot - pick the foot")
        app.buttons["learn-practice"].tap()
        practiseWithoutCamera(app)
        app.buttons["learn-practice-done"].tap()
        app.buttons["learn-caught-1"].tap()
        XCTAssertTrue(app.staticTexts["learn-result-title"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["learn-tried-right"].exists)
        app.buttons["Back to lessons"].tap()
        shortcut.tap()
        waitForLabel(caption, "One touch with your left foot, then catch.", timeout: 8)
    }

    @MainActor
    func testSavedUnfinishedLevelOpensAPlayableLesson() {
        let app = launch("dark", level: "freestyle")
        XCTAssertEqual(app.staticTexts["learn-stage-title"].label, "Take it with you.")
        XCTAssertEqual(app.buttons["learn-level-menu"].label, "Level Skilled")
        XCTAssertFalse(app.staticTexts["COMING SOON"].exists)
        app.buttons["learn-level-menu"].tap()
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Freestyle")).firstMatch.exists)
        attach(app, "Learn - available levels only")
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    /// A stable capture window for the local animated design preview.
    @MainActor
    func testCoachMotionPreviewForReview() {
        let app = launch()
        app.buttons["learn-start"].tap()
        XCTAssertTrue(app.buttons["learn-practice"].waitForExistence(timeout: 8))
        print("LEARN_PREVIEW_READY")
        sleep(16)
        attach(app, "Coach - animated preview")
    }
}
