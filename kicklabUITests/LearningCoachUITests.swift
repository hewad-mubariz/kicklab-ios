import XCTest

final class LearningCoachUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    /// `level` nil leaves the player unplaced, so the first-visit question opens.
    @MainActor
    private func launch(_ appearance: String = "light", level: String? = "starter") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-kicklab.welcome.completed", "YES", "--history-review", "empty",
            "-kicklab.appearance", appearance, "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-juggledude.notifications.session-completed", "NO", "-debug.overlaysVisible", "NO",
            "-juggledude.learn.voice.v1", "NO", "-juggledude.learn.practised.v1", "",
            "-juggledude.learn.stars.v1", "{}", "-juggledude.learn.level.v1", level ?? ""]
        app.launch()
        XCTAssertTrue(app.buttons["module-juggling"].waitForExistence(timeout: 20))
        app.mainTab("learn").tap()
        XCTAssertTrue(app.buttons["learn-start"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func waitForLabel(_ element: XCUIElement, _ label: String, timeout: TimeInterval = 6) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed, "\(element) never read \(label)")
    }

    /// Watch, practise with the coach, count the tries, get stars, and the next lesson opens.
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
        XCTAssertFalse(app.descendants(matching: .any)["learn-beats"].exists)
        XCTAssertFalse(app.buttons["learn-easier"].exists, "Make it easier lives in How it works, not on the watch screen")
        attach(app, "Lesson - watch")
        app.buttons["learn-steps"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["learn-steps-sheet"].waitForExistence(timeout: 5))
        attach(app, "Lesson - steps")
        app.swipeDown(velocity: .fast)

        XCTAssertTrue(app.buttons["learn-practice"].waitForExistence(timeout: 5))
        app.buttons["learn-practice"].tap()
        practiseWithoutCamera(app)
        XCTAssertTrue(app.staticTexts["learn-round"].waitForExistence(timeout: 5))
        waitForLabel(app.staticTexts["learn-round"], "TRY 1 OF 3", timeout: 12)
        attach(app, "Lesson - practise with me")
        app.buttons["learn-practice-done"].tap()
        XCTAssertTrue(app.buttons["learn-caught-2"].waitForExistence(timeout: 5))
        app.buttons["learn-caught-2"].tap()

        XCTAssertTrue(app.otherElements.matching(NSPredicate(format: "label == %@", "2 of 3 stars")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["learn-next"].waitForExistence(timeout: 5))
        attach(app, "Lesson - stars and unlock")
        app.buttons["learn-next"].tap()
        waitForLabel(app.staticTexts["learn-lesson-title"], "Find your laces.")
        app.buttons["Back to lessons"].tap()
        XCTAssertTrue(app.buttons["learn-start"].waitForExistence(timeout: 5))
        waitForLabel(app.staticTexts["learn-stage-title"], "Find your laces.")
        XCTAssertEqual(app.buttons["learn-lesson-touch-catch"].label, "One touch. One catch.. 2 of 3 stars")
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
        app.buttons["Normal speed"].tap()
        XCTAssertTrue(app.buttons["Half speed"].waitForExistence(timeout: 3))
        app.buttons["Front view"].tap()
        XCTAssertTrue(app.buttons["Side view"].waitForExistence(timeout: 3))
        app.buttons["learn-steps"].tap()
        app.buttons["Make it easier"].tap()
        waitForLabel(app.staticTexts["learn-lesson-title"], "One touch. One catch.")
        app.buttons["learn-steps"].tap()
        XCTAssertTrue(app.staticTexts["Drop it and gently lift it with your laces."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Make it easier"].exists)
    }

    /// First visit asks for a level; the answer picks the first lesson.
    @MainActor
    func testFirstVisitQuestionPlacesThePlayer() {
        let app = launch(level: nil)
        XCTAssertTrue(app.buttons["learn-place-player"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["learn-place-freestyle"].exists)
        XCTAssertTrue(app.buttons["learn-place-skilled"].label.contains("20 or more"))
        attach(app, "Learn - first visit")
        app.buttons["learn-place-player"].tap()
        waitForLabel(app.staticTexts["learn-stage-title"], "Keep it close.")
        XCTAssertEqual(app.buttons["learn-level-menu"].label, "Level Player")
        app.swipeUp()
        attach(app, "Learn - player shelf")
        XCTAssertTrue(app.buttons["learn-level-skilled"].waitForExistence(timeout: 5))
        app.buttons["learn-level-skilled"].tap()
        waitForLabel(app.staticTexts["learn-stage-title"], "Take it with you.")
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
