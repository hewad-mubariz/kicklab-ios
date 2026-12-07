import AVFoundation
import Foundation
import os

/// A watchdog independent of the UI, capture and inference queues. Only counters and session
/// transitions reach disk. In particular a frozen capture queue cannot suppress its own stall report.
nonisolated final class LessonCameraLog: @unchecked Sendable {
    private struct Samples {
        var received = 0
        var dropped = 0
        var analysed = 0
        var pendingUIPing: TimeInterval?
        var lastFrame: TimeInterval?
        var expectingSince: TimeInterval?
        var maxGap: TimeInterval = 0
    }

    private let samples = OSAllocatedUnfairLock(initialState: Samples())
    private let queue = DispatchQueue(label: "kicklab.lesson.camera-diagnostics", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var file: FileHandle?
    private var observers: [NSObjectProtocol] = []

    func start(session: AVCaptureSession, context: String, onStall: @escaping @MainActor @Sendable (Bool) -> Void) {
        samples.withLock { $0 = Samples() }
        queue.async { [self] in
            let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("CaptureDiagnostics/LessonCamera", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let previous = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                    .filter { $0.pathExtension == "log" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
                for old in previous.dropFirst(5) { try? FileManager.default.removeItem(at: old) }
                let name = "\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).log"
                let url = directory.appendingPathComponent(name)
                try Data().write(to: url)
                file = try FileHandle(forWritingTo: url)
            } catch {
                Logger().error("Could not open lesson camera log: \(error.localizedDescription)")
            }
            write("open context=\(context) build=\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") ?? "?")")
            var wasStalled = false
            let monitor = DispatchSource.makeTimerSource(queue: queue)
            monitor.schedule(deadline: .now() + 2, repeating: 2)
            monitor.setEventHandler { [weak self] in
                guard let self else { return }
                let now = ProcessInfo.processInfo.systemUptime
                let snapshot = samples.withLock { state in
                    let snapshot = state
                    state.maxGap = 0
                    if state.pendingUIPing == nil { state.pendingUIPing = now }
                    return snapshot
                }
                if snapshot.pendingUIPing == nil {
                    DispatchQueue.main.async { [weak self] in self?.samples.withLock { $0.pendingUIPing = nil } }
                }
                let mainWait = snapshot.pendingUIPing.map { now - $0 } ?? 0
                let age = snapshot.expectingSince.map { now - max($0, snapshot.lastFrame ?? $0) } ?? 0
                let stalled = age > 4
                write("frames=\(snapshot.received) drops=\(snapshot.dropped) analysed=\(snapshot.analysed) frameAgeMs=\(Int(age * 1000)) maxGapMs=\(Int(snapshot.maxGap * 1000)) mainWaitMs=\(Int(mainWait * 1000)) stalled=\(stalled) thermal=\(ProcessInfo.processInfo.thermalState.rawValue)")
                if stalled != wasStalled {
                    wasStalled = stalled
                    Task { @MainActor in onStall(stalled) }
                }
            }
            timer = monitor
            monitor.resume()
        }
        let names = [AVCaptureSession.didStartRunningNotification, AVCaptureSession.didStopRunningNotification,
                     AVCaptureSession.wasInterruptedNotification, AVCaptureSession.interruptionEndedNotification,
                     AVCaptureSession.runtimeErrorNotification]
        for name in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) { [weak self] note in
                let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
                let reason = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber
                self?.event("\(name.rawValue) reason=\(reason?.stringValue ?? "-") error=\(error.map { "\($0.domain)/\($0.code)" } ?? "-")")
            })
        }
    }

    func expectingFrames(_ enabled: Bool) {
        samples.withLock { $0.expectingSince = enabled ? ProcessInfo.processInfo.systemUptime : nil }
    }

    func frame() {
        let now = ProcessInfo.processInfo.systemUptime
        samples.withLock { state in
            state.received += 1
            if let last = state.lastFrame { state.maxGap = max(state.maxGap, now - last) }
            state.lastFrame = now
        }
    }

    func drop() { samples.withLock { $0.dropped += 1 } }
    func analysed(_ count: Int) { samples.withLock { $0.analysed = count } }
    func event(_ message: String) { queue.async { [self] in write(message) } }

    func stop() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        queue.async { [self] in
            write("closed")
            timer?.cancel()
            timer = nil
            try? file?.close()
            file = nil
        }
    }

    private func write(_ message: String) {
        let time = Date.now.ISO8601Format(.init(includingFractionalSeconds: true))
        try? file?.write(contentsOf: Data("\(time) \(message)\n".utf8))
    }
}
