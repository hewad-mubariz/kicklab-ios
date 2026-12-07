import AVFoundation
import Photos
import SwiftUI
import XCTest
@testable import kicklab

/// Device integration checks: exercise real capture callbacks, model loading
/// and file writing, rather than asserting a stand-alone state flag.
final class CameraRecordingLifecycleTests: XCTestCase {
    @MainActor
    func testLessonWatchdogReportsMissingFramesAndRecovery() async {
        let log = LessonCameraLog()
        let stalled = expectation(description: "No frames arrived")
        let recovered = expectation(description: "Frames resumed")
        log.start(session: AVCaptureSession(), context: "watchdog-regression") { paused in
            if paused { stalled.fulfill() } else { recovered.fulfill() }
        }
        defer { log.stop() }
        log.expectingFrames(true)
        await fulfillment(of: [stalled], timeout: 10)
        log.frame()
        await fulfillment(of: [recovered], timeout: 4)
    }

    @MainActor
    func testTutorKeepsSelectedLensAndDeliversFramesOnBothCameras() async throws {
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized &&
                          AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) != nil,
                          "Requires a phone with camera access already granted")
        let key = "juggledude.learn.camera.position"
        let previous = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }
        UserDefaults.standard.set("front", forKey: key)
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
        for lens in [AVCaptureDevice.Position.back, .front] {
            let counter = LearnCounter()
            let preview = UIHostingController(rootView: CameraPreview(session: counter.camera.captureSession, lessonLog: counter.log))
            preview.view.frame = window.bounds
            window.addSubview(preview.view)
            defer { counter.stop(); preview.view.removeFromSuperview() }
            counter.start(context: "lens-regression")
            try await waitFor { counter.canSwitch }
            XCTAssertNotEqual(counter.position, lens, "A new lesson should remember the last selected lens")
            counter.flip()
            try await waitFor { counter.position == lens && counter.state == .ready }
            try await Task.sleep(for: .seconds(1))
            XCTAssertEqual(counter.position, lens, "Readiness must not flip the lens back")
            XCTAssertTrue(counter.begin())
            try await waitFor { counter.camera.isRecording && counter.camera.recordingElapsed >= 25 }
            XCTAssertGreaterThan(counter.camera.processedFrames, 3)
            XCTAssertFalse(counter.camera.captureSession.inputs.contains { ($0 as? AVCaptureDeviceInput)?.device.hasMediaType(.audio) == true })
            XCTAssertFalse(counter.stalled)
            counter.stop()
            try await waitFor { !counter.camera.isFinishingRecording }
            XCTAssertNil(counter.camera.recordingError)
        }
        // Let the tutor finish removing its temporary recording before the host exits.
        try await Task.sleep(for: .seconds(4))
    }

    @MainActor
    func testVideoOnlyRecordsBothLensesWithoutTrackingAndCanReopen() async throws {
        try requireCamera()
        let camera = CameraSession(pipeline: .videoOnly)
        defer { camera.stop() }
        let logsBefore = benchmarkFiles()
        camera.start()
        try await waitFor { camera.canRecord }
        for lens in [AVCaptureDevice.Position.back, .front] {
            if camera.cameraPosition != lens {
                camera.flipCamera()
                try await waitFor { camera.canRecord && camera.cameraPosition == lens }
            }
            XCTAssertFalse(camera.isTrackingReady)
            XCTAssertFalse(camera.isPreparingTracking)
            camera.startRecording()
            try await waitFor { camera.isRecording && camera.recordingElapsed >= 1 }
            camera.stop() // Same path used when the app goes to the background.
            try await waitFor { !camera.isFinishingRecording }
            XCTAssertNil(camera.recordingError)
            XCTAssertEqual(camera.processedFrames, 0)
            XCTAssertEqual(camera.capturePerformance.analysisOffered, 0)
            XCTAssertEqual(camera.performance.model, "Not loaded")
            XCTAssertTrue(camera.recordedTrack.isEmpty)
            XCTAssertTrue(camera.recordedTouches.isEmpty)
            XCTAssertEqual(camera.capturePerformance.selectedFPS, 60)
            XCTAssertGreaterThan(camera.capturePerformance.writtenFrames, 30)
            let file = try XCTUnwrap(camera.recordingURL)
            let asset = AVURLAsset(url: file)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let size = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let fps = try await track.load(.nominalFrameRate)
            XCTAssertEqual(min(size.width, size.height), 720)
            XCTAssertEqual(fps, 60, accuracy: 1)
            XCTAssertEqual(transform, .identity, "RotationCoordinator already orients the recorded pixels")
            try FileManager.default.removeItem(at: file)
            camera.clearRecording()
            camera.start()
            try await waitFor { camera.canRecord }
        }
        XCTAssertEqual(benchmarkFiles(), logsBefore, "Plain recording must not start any detector benchmark")
        camera.startRecording()
        camera.stop()
        try await waitFor { !camera.isFinishingRecording }
        XCTAssertFalse(camera.isPreparingRecording)
        XCTAssertNil(camera.recordingURL, "Cancelling pending startup must not open the previous video")
    }

    @MainActor
    func testPreviewRecordStopAndReopen() async throws {
        try requireCamera()
        let camera = CameraSession()
        defer { camera.stop() }
        let logsBefore = benchmarkFiles()
        camera.start()
        try await waitFor { camera.isReady && camera.isTrackingReady }
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(camera.isRecording)
        XCTAssertEqual(camera.processedFrames, 0)
        XCTAssertEqual(camera.performance.model, "Not loaded")
        XCTAssertNil(camera.recordingURL)
        XCTAssertEqual(benchmarkFiles(), logsBefore, "Preview must not create inference logs")

        camera.startRecording()
        try await waitFor { camera.isRecording && camera.processedFrames >= 3 }
        XCTAssertEqual(camera.performance.model, "RF-DETR Small FP16 · dev.8 · 0.40")
        let live = try XCTUnwrap(camera.performance.live)
        XCTAssertGreaterThanOrEqual(live.frames, 3)
        XCTAssertGreaterThan(live.totalMS, 0)
        XCTAssertGreaterThan(live.detectorMS, 0)
        XCTAssertGreaterThanOrEqual(live.totalMS, live.detectorMS)
        XCTAssertNil(camera.recordingError)
        XCTAssertGreaterThan(benchmarkFiles().count, logsBefore.count)

        camera.stopRecording()
        try await waitFor { !camera.isFinishingRecording }
        XCTAssertFalse(camera.isRecording)
        XCTAssertFalse(camera.isPreparingRecording)
        XCTAssertEqual(camera.performance.model, "Not loaded")
        XCTAssertEqual(camera.fps, 0)
        XCTAssertNil(camera.ballBox)
        XCTAssertNil(camera.personBox)
        let file = try XCTUnwrap(camera.recordingURL)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let duration = try await AVURLAsset(url: file).load(.duration)
        XCTAssertGreaterThan(duration.seconds, 0)
        let framesAtStop = camera.processedFrames
        let finishedLog = try XCTUnwrap(camera.performance.logURL)
        let logAtStop = try Data(contentsOf: finishedLog)

        camera.stop()
        camera.start()
        try await waitFor { camera.isReady && camera.isTrackingReady }
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(camera.isRecording)
        XCTAssertEqual(camera.processedFrames, framesAtStop)
        XCTAssertEqual(camera.performance.model, "Not loaded")
        XCTAssertEqual(try Data(contentsOf: finishedLog), logAtStop,
                       "Reopening must not resume inference or append metrics")

        // A second explicit press is the only way to restart the pipeline.
        camera.startRecording()
        try await waitFor { camera.isRecording && camera.processedFrames >= 3 }
        camera.stop()
        try await waitFor { !camera.isFinishingRecording }
        XCTAssertFalse(camera.isReady)
        XCTAssertEqual(camera.performance.model, "Not loaded")
        if let secondFile = camera.recordingURL { try? FileManager.default.removeItem(at: secondFile) }
    }

    @MainActor
    func testClosingCancelsPendingStartup() async throws {
        try requireCamera()
        let camera = CameraSession()
        defer { camera.stop() }
        camera.start()
        camera.stop()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(camera.isReady)
        XCTAssertFalse(camera.isTrackingReady)
        XCTAssertFalse(camera.isPreparingTracking)
        XCTAssertEqual(camera.performance.model, "Not loaded")

        camera.start()
        try await waitFor { camera.isReady && camera.isTrackingReady }
        camera.startRecording()
        camera.stop() // Cancel before the queued writer startup can produce frames.
        try await waitFor { !camera.isFinishingRecording }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(camera.isRecording)
        XCTAssertFalse(camera.isPreparingRecording)
        XCTAssertFalse(camera.isReady)
        XCTAssertEqual(camera.processedFrames, 0)
        XCTAssertNil(camera.recordingURL)
        XCTAssertEqual(camera.performance.model, "Not loaded")
    }

    @MainActor
    func testWarmupCanBeCancelledAndLensSwitchKeepsPreparedTracking() async throws {
        try requireCamera()
        let camera = CameraSession()
        defer { camera.stop() }
        camera.start()
        try await waitFor { camera.isReady }
        camera.stop()
        XCTAssertFalse(camera.isTrackingReady)
        XCTAssertFalse(camera.isPreparingTracking)
        camera.start()
        try await waitFor { camera.isReady && camera.isTrackingReady }
        camera.flipCamera()
        XCTAssertTrue(camera.isTrackingReady, "Lens changes must not discard the prepared model")
        try await waitFor { camera.isReady && camera.cameraPosition == .front }
        XCTAssertFalse(camera.isPreparingTracking)
        XCTAssertFalse(camera.isRecording)
        XCTAssertEqual(camera.processedFrames, 0)
        XCTAssertNil(camera.recordingURL)
    }

    #if DEBUG
    /// Capture-only check stays bounded even when older hardware needs several
    /// minutes to analyse the saved video. Accuracy/export remain manual gates.
    @MainActor
    func testThirtySecondCapturePreservesVideoUnderSlowAnalysis() async throws {
        try requireCamera()
        let camera = CameraSession()
        let tests = FinalTestCoordinator.shared
        defer { camera.stop() }
        camera.start()
        try await waitFor { camera.canRecord }
        tests.arm(30)
        camera.startRecording()
        try await waitFor { camera.isRecording }
        try await waitFor({ !camera.isRecording && !camera.isFinishingRecording }, timeout: 60)
        XCTAssertNil(camera.recordingError)
        let capture = camera.capturePerformance
        XCTAssertGreaterThanOrEqual(capture.duration, 30)
        XCTAssertLessThan(capture.duration, 32)
        XCTAssertGreaterThan(camera.processedFrames, 0)
        let savedFPS = Double(max(0, capture.writtenFrames - 1)) / capture.duration
        XCTAssertGreaterThanOrEqual(savedFPS, Double(capture.selectedFPS) * 0.9,
                                    "Slow analysis must not throttle original video writing")
        try await waitFor { tests.report?.stages["video"]?.status != "running" }
        XCTAssertEqual(tests.report?.stages["recording"]?.status, "completed")
        XCTAssertEqual(tests.report?.stages["video"]?.status, "completed")
        XCTAssertNotNil(tests.retainedVideo)
        tests.saveNotes("Automated 30-second capture-only performance check. No human juggling accuracy, fresh analysis, replay or export review has been performed.", expected: "")
    }

    @MainActor
    func testFinalValidationThirtySecondCaptureAndFreshAnalysis() async throws {
        try requireCamera()
        let camera = CameraSession()
        let tests = FinalTestCoordinator.shared
        defer { camera.stop() }
        camera.start()
        try await waitFor { camera.canRecord }
        tests.arm(30)
        camera.startRecording()
        try await waitFor { camera.isRecording }
        try await waitFor({ !camera.isRecording && !camera.isFinishingRecording }, timeout: 55)
        XCTAssertNil(camera.recordingError)
        XCTAssertGreaterThanOrEqual(camera.capturePerformance.duration, 30)
        XCTAssertLessThan(camera.capturePerformance.duration, 32)
        try await waitFor { tests.report?.stages["video"]?.status != "running" }
        XCTAssertEqual(tests.report?.stages["recording"]?.status, "completed")
        XCTAssertEqual(tests.report?.stages["video"]?.status, "completed")
        let source = try XCTUnwrap(tests.retainedVideo)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        tests.analyzeSavedVideo()
        try await waitFor({ !tests.analysisRunning }, timeout: 240)
        XCTAssertEqual(tests.report?.stages["analysis"]?.status, "completed")
        XCTAssertGreaterThan(tests.report?.stages["analysis"]?.metrics["frames_read"] ?? 0, 300)
        XCTAssertEqual(tests.report?.verdict, "pending validation")
        tests.saveNotes("Automated 30-second camera/report smoke check. No human juggling accuracy, replay or export review has been performed.", expected: "")
        let folder = try XCTUnwrap(tests.folder)
        let samples = try String(contentsOf: folder.appendingPathComponent("samples.jsonl"), encoding: .utf8)
        XCTAssertGreaterThan(samples.split(separator: "\n").count, 25)
        XCTAssertTrue(samples.contains("thermal"))
        XCTAssertTrue(samples.contains("capture"))
        // Keep this run's original, contact evidence and report for inspection.
    }
    @MainActor
    func testFinalValidationExportsRetainedSmokeCapture() async throws {
        try requireCamera()
        let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        try XCTSkipUnless(authorization == .authorized || authorization == .limited, "Photos access was not granted; export/save validation remains pending")
        let tests = FinalTestCoordinator.shared
        tests.reloadHistory()
        let smoke = try XCTUnwrap(tests.history.first { $0.notes.hasPrefix("Automated 30-second camera/report smoke check") },
                                 "Run the 30-second capture smoke test first")
        tests.select(smoke)
        let source = try XCTUnwrap(tests.retainedVideo)
        let duration = try await AVURLAsset(url: source).load(.duration).seconds
        let data = try Data(contentsOf: try XCTUnwrap(tests.folder).appendingPathComponent("live-touches.json"))
        let rows = try JSONDecoder().decode([[Double]].self, from: data)
        let touches = rows.map { RecordedTouch(index: Int($0[1]), time: $0[0], x: $0[2], y: $0[3]) }
        let summary = SessionSummary.make(touches: smoke.liveTouches ?? 0, duration: duration,
            bestCombo: smoke.liveTouches ?? 0, personalBest: 0, videoURL: source, touchesMarked: touches, track: [])
        var overlays = ExportOverlaySettings()
        overlays.counter.enabled = true; overlays.showTimer = true; overlays.graph.enabled = false
        let downloader = ReplayDownloader()
        await downloader.download(summary: summary, edit: SessionEditState(style: .none, intensity: 0),
            overlays: overlays, sceneModel: StadiumPreviewModel(), preparation: SessionEffectsPreparation())
        XCTAssertEqual(downloader.phase, .saved)
        XCTAssertEqual(tests.report?.stages["export"]?.status, "completed")
        XCTAssertEqual(tests.report?.verdict, "pending validation")
        XCTAssertNotNil(tests.report?.retainedExportName)
        tests.saveNotes(smoke.notes + " Normal counter/timer export also rendered, saved to Photos and retained. Visual accuracy/replay/export inspection still pending.", expected: "")
    }
    #endif

    @MainActor
    private func requireCamera() throws {
        try XCTSkipUnless(AVCaptureDevice.default(for: .video) != nil, "Requires a physical camera")
        XCTAssertEqual(BallDetector.configuredResourceName, "RFDETRSmallRecovery040FP16")
    }

    @MainActor
    private func waitFor(_ condition: () -> Bool, timeout: TimeInterval = 60) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(condition(), "Timed out waiting for capture state")
        if !condition() { throw NSError(domain: "CameraRecordingLifecycleTests", code: 1) }
    }

    private func benchmarkFiles() -> Set<URL> {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let directory = documents.appendingPathComponent("DetectorBenchmarks")
        return Set((try? FileManager.default.contentsOfDirectory(at: directory,
                                                                includingPropertiesForKeys: nil)) ?? [])
    }
}
