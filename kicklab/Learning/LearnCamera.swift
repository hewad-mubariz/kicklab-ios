import AVFoundation
import Combine
import SwiftUI

/// The app's live touch counter, for a lesson try or the 30-second level test. The counter
/// only runs while the camera records, so a try records to a temporary file that is deleted after.
@MainActor
final class LearnCounter: ObservableObject {
    enum State: Equatable { case starting, ready, denied, unavailable, counting, stopped }
    /// A new touch within this gap continues the run.
    static let runGap: TimeInterval = 2.5

    @Published private(set) var state: State = .starting
    /// Touches counted since `begin()`.
    @Published private(set) var touches = 0
    @Published private(set) var lastTouch: Date?
    @Published private(set) var run = 0
    @Published private(set) var bestRun = 0
    let camera = CameraSession()
    private let wantsFront: Bool
    private var baseline = 0
    private var bag: Set<AnyCancellable> = []

    /// The front camera lets the player see the coach and the count while they juggle.
    init(front: Bool = true) { wantsFront = front }

    func start() {
        guard bag.isEmpty else { return }
        camera.$status.sink { [weak self] status in
            guard let self else { return }
            if status == "camera permission denied" { state = .denied }
            if status == "camera unavailable" { state = .unavailable }
        }.store(in: &bag)
        camera.$isReady.sink { [weak self] ready in
            guard let self, ready else { return }
            // Let the published value land before reading the session's lens.
            Task { @MainActor in
                if self.wantsFront, self.camera.cameraPosition == .back { self.camera.flipCamera() }
                else { self.camera.prepareTracking() }
            }
        }.store(in: &bag)
        camera.$isTrackingReady.sink { [weak self] ready in
            guard let self, ready, state == .starting else { return }
            state = .ready
        }.store(in: &bag)
        camera.$trackingPreparationError.compactMap { $0 }.sink { [weak self] _ in self?.state = .unavailable }.store(in: &bag)
        camera.$earlyStop.compactMap { $0 }.sink { [weak self] _ in self?.state = .stopped }.store(in: &bag)
        camera.$touchCount.sink { [weak self] count in self?.counted(count) }.store(in: &bag)
        camera.start()
    }

    func begin() {
        guard state == .ready, camera.canRecord else { return }
        camera.startRecording()
        baseline = 0
        touches = 0; run = 0; bestRun = 0; lastTouch = nil
        state = .counting
    }

    private func counted(_ count: Int) {
        guard state == .counting else { return }
        guard count > baseline else { baseline = count; return }
        let delta = count - baseline
        baseline = count
        let now = Date()
        touches += delta
        if let lastTouch, now.timeIntervalSince(lastTouch) <= Self.runGap { run += delta } else { run = delta }
        bestRun = max(bestRun, run)
        lastTouch = now
    }

    /// Stops counting. The recording is only for the counter; it is deleted once written.
    func end() {
        guard state == .counting else { return }
        state = .stopped
        let camera = camera
        camera.stopRecording()
        Task { @MainActor in
            for _ in 0..<60 {
                if let url = camera.recordingURL {
                    camera.clearRecording()
                    try? await Task.sleep(for: .seconds(3))
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    func stop() {
        end()
        camera.stop()
        bag.removeAll()
    }
}

/// Camera, coach in the corner, and the count. Shared by the lesson try and the level test.
private struct LearnCameraScreen<Panel: View>: View {
    @ObservedObject var counter: LearnCounter
    let tag: String
    var pip: CoachMove?
    let onClose: () -> Void
    @ViewBuilder let panel: Panel

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreview(session: counter.camera.captureSession).ignoresSafeArea()
            LinearGradient(colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 14) {
                HStack {
                    round("xmark", label: "Close", identifier: "learn-try-close", action: onClose)
                    Spacer()
                    HStack(spacing: 7) {
                        Circle().fill(counter.state == .counting ? Color.red : TrainingHomeStyle.lime).frame(width: 7, height: 7)
                        Text(tag).font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1.4)
                    }
                    .padding(.horizontal, 13).padding(.vertical, 9).background(.black.opacity(0.5), in: .capsule)
                    Spacer()
                    round("arrow.triangle.2.circlepath.camera", label: "Switch camera", identifier: "learn-try-flip") {
                        counter.camera.flipCamera()
                    }.disabled(counter.state == .counting).opacity(counter.state == .counting ? 0.4 : 1)
                }
                if let pip {
                    HStack {
                        Spacer()
                        CoachStageView(move: pip, playing: true)
                            .frame(width: 112, height: 150).clipShape(.rect(cornerRadius: 18))
                            .overlay(alignment: .bottom) {
                                Text("COACH").font(.system(size: 9, weight: .heavy, design: .monospaced)).tracking(1.4)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(.black.opacity(0.55), in: .capsule).padding(7)
                            }
                            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.25)))
                    }
                }
                Spacer(minLength: 0)
                panel
                    .padding(20)
                    .frame(maxWidth: 560)
                    .background(Color(red: 0.05, green: 0.07, blue: 0.07).opacity(0.86), in: .rect(cornerRadius: 28))
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 10)
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    private func round(_ symbol: String, label: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                .frame(width: 46, height: 46).background(.black.opacity(0.5), in: .circle)
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(identifier)
    }
}

/// What the panel shows while the camera and counter get going, or can't.
private struct LearnCounterStatus: View {
    @ObservedObject var counter: LearnCounter
    let startTitle: String
    let onStart: () -> Void
    let onNoCamera: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch counter.state {
            case .denied:
                Text("The camera is off for Juggle Dude.").font(.system(size: 20, weight: .bold))
                Text("Allow the camera in Settings so the app can count your touches, or practise without it.")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.7))
                limeButton("Open Settings", identifier: "learn-try-settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                ghostButton("Practise without the camera", identifier: "learn-try-no-camera", action: onNoCamera)
            case .unavailable, .stopped:
                Text("The counter isn't available right now.").font(.system(size: 20, weight: .bold))
                Text("You can still practise with the coach and count your own tries.")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.7))
                limeButton("Practise without the camera", identifier: "learn-try-no-camera", action: onNoCamera)
            case .starting, .ready, .counting:
                Label("Phone on the floor or a chair, 2 to 3 metres away. All of you in the picture, feet and ball too.",
                      systemImage: "iphone.gen3")
                    .font(.system(size: 15, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                if counter.state == .ready {
                    limeButton(startTitle, identifier: "learn-try-start", action: onStart)
                } else {
                    HStack(spacing: 10) {
                        ProgressView().tint(TrainingHomeStyle.lime)
                        Text("Getting the counter ready…").font(.subheadline).foregroundStyle(.white.opacity(0.75))
                    }.frame(maxWidth: .infinity, minHeight: 52).accessibilityIdentifier("learn-try-preparing")
                }
            }
        }
    }
}

private func limeButton(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(title).font(.system(size: 17, weight: .bold)).frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(TrainingHomeStyle.buttonInk).background(TrainingHomeStyle.lime, in: .rect(cornerRadius: 17))
    }.buttonStyle(.plain).accessibilityIdentifier(identifier)
}

private func ghostButton(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(title).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 50)
            .background(.white.opacity(0.1), in: .rect(cornerRadius: 16))
    }.buttonStyle(.plain).accessibilityIdentifier(identifier)
}

/// Try with me: three tries, counted by the camera. A try ends when the ball has been still for a moment.
struct LearnTryView: View {
    let lesson: LearnLesson
    let onEasier: (() -> Void)?
    /// `nil` when the player left without finishing a try.
    let onFinish: (LearnTryResult?) -> Void
    let onNoCamera: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var counter = LearnCounter()
    @StateObject private var coach = LearningCoach()
    @AppStorage("juggledude.learn.voice.v1") private var voice = true
    @State private var countIn: Int?
    @State private var tries: [Int] = []
    @State private var tryStart = 0
    @State private var flash: String?
    @State private var finished = false
    private let tick = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()
    private var goal: Int { max(1, lesson.touchesPerTry ?? 1) }
    private var current: Int { max(0, counter.touches - tryStart) }

    var body: some View {
        LearnCameraScreen(counter: counter, tag: "TRY WITH ME", pip: lesson.move, onClose: { leave(nil) }) {
            if counter.state == .counting { live } else if let countIn { countdown(countIn) } else {
                LearnCounterStatus(counter: counter, startTitle: "Start · 3 tries", onStart: begin) {
                    finish(); onNoCamera()
                }
            }
        }
        .accessibilityIdentifier("learn-try-screen")
        .onAppear { coach.voiceEnabled = voice; counter.start() }
        .onDisappear { counter.stop(); coach.pause() }
        // Only leaving the app ends the try. The camera permission prompt, Control Centre and
        // notifications only make the app inactive and must not close the try screen behind them.
        .onChange(of: scenePhase) { _, phase in if phase == .background { leave(tries.isEmpty ? nil : result) } }
        .onChange(of: counter.state) { _, state in if state == .stopped, !finished { leave(tries.isEmpty && current == 0 ? nil : result) } }
        .onReceive(tick) { _ in checkTryEnded() }
    }

    private var result: LearnTryResult { LearnTryResult(tries: tries + (current > 0 ? [current] : []), goal: goal) }

    private func countdown(_ value: Int) -> some View {
        VStack(spacing: 6) {
            Text("STEP BACK").font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1.6).foregroundStyle(TrainingHomeStyle.lime)
            Text("\(value)").font(TrainingHomeStyle.display(96, relativeTo: .largeTitle)).contentTransition(.numericText(countsDown: true))
            Text("Feet and ball in the picture").font(.subheadline).foregroundStyle(.white.opacity(0.7))
        }.frame(maxWidth: .infinity).accessibilityIdentifier("learn-try-countdown")
    }

    private var live: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("TRY \(min(3, tries.count + 1)) OF 3").font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .tracking(1.5).foregroundStyle(TrainingHomeStyle.lime).accessibilityIdentifier("learn-try-round")
                    Text("\(current)").font(TrainingHomeStyle.display(84, relativeTo: .largeTitle))
                        .contentTransition(.numericText()).animation(.snappy, value: current)
                        .accessibilityIdentifier("learn-try-count")
                    Text(goal > 1 ? "TOUCHES THIS TRY · GOAL \(goal)" : "TOUCHES THIS TRY")
                        .font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1.2).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                if let flash {
                    Text(flash).font(.system(size: 15, weight: .bold)).padding(.horizontal, 12).padding(.vertical, 8)
                        .background(TrainingHomeStyle.lime, in: .capsule).foregroundStyle(TrainingHomeStyle.buttonInk)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { index in
                    let done = index < tries.count
                    Capsule().fill(done ? (tries[index] >= goal ? TrainingHomeStyle.lime : .white.opacity(0.5))
                                   : (index == tries.count ? .white.opacity(0.3) : .white.opacity(0.12)))
                        .frame(height: 6)
                }
            }
            HStack(spacing: 10) {
                if let onEasier {
                    Button { leave(nil); onEasier() } label: {
                        Text("Make it easier").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 50)
                            .background(.white.opacity(0.1), in: .rect(cornerRadius: 16))
                    }.buttonStyle(.plain).accessibilityIdentifier("learn-try-easier")
                }
                Button { finish() } label: {
                    Text("Done").font(.system(size: 16, weight: .bold)).frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(TrainingHomeStyle.buttonInk).background(TrainingHomeStyle.lime, in: .rect(cornerRadius: 16))
                }.buttonStyle(.plain).accessibilityIdentifier("learn-try-done")
            }
            Text("The camera counts touches. Catches aren't counted yet.")
                .font(.caption).foregroundStyle(.white.opacity(0.55))
        }
        .animation(.snappy, value: flash)
    }

    private func begin() {
        guard countIn == nil else { return }
        coach.say("Step back so I can see your feet and the ball. Three, two, one.")
        Task { @MainActor in
            for value in [3, 2, 1] {
                withAnimation { countIn = value }
                try? await Task.sleep(for: .seconds(1.2))
            }
            countIn = nil
            guard counter.state == .ready else { return }
            counter.begin()
            tryStart = 0
            coach.say("Try one. \(lesson.cue)")
        }
    }

    private func checkTryEnded() {
        guard counter.state == .counting, current > 0, let last = counter.lastTouch,
              Date().timeIntervalSince(last) >= LearnCounter.runGap else { return }
        let count = current
        tries.append(count)
        tryStart = counter.touches
        withAnimation { flash = count == 1 ? "1 touch" : "\(count) touches" }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation { flash = nil }
        }
        let praise = count >= goal ? "Nice." : "Good try."
        if tries.count >= 3 {
            coach.say("\(count). \(praise) That's three tries.")
            finish()
        } else {
            coach.say("\(count). \(praise) Try \(tries.count + 1), when you're ready.")
        }
    }

    private func finish() {
        guard !finished else { return }
        if lesson.id == "touch-catch" && counter.state == .counting {
            leave(result)
        } else {
            leave(tries.isEmpty && current == 0 ? nil : result)
        }
    }

    private func leave(_ result: LearnTryResult?) {
        guard !finished else { return }
        finished = true
        counter.stop()
        onFinish(result)
    }
}

/// "Not sure?" Juggle for 30 seconds; the longest run the counter sees picks the level.
struct LearnLevelTestView: View {
    let onPlace: (LearnLevel) -> Void
    let onCancel: () -> Void
    @ObservedObject private var progress = LearnProgress.shared
    @StateObject private var counter = LearnCounter()
    @StateObject private var coach = LearningCoach()
    @AppStorage("juggledude.learn.voice.v1") private var voice = true
    @State private var countIn: Int?
    @State private var started: Date?
    @State private var remaining = 30
    @State private var best: Int?
    private let tick = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()

    var body: some View {
        LearnCameraScreen(counter: counter, tag: "30 SECOND TEST", onClose: { counter.stop(); onCancel() }) {
            if let best { outcome(best) }
            else if counter.state == .counting { live }
            else if let countIn {
                VStack(spacing: 6) {
                    Text("GET READY").font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1.6).foregroundStyle(TrainingHomeStyle.lime)
                    Text("\(countIn)").font(TrainingHomeStyle.display(96, relativeTo: .largeTitle))
                }.frame(maxWidth: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Juggle for 30 seconds.").font(.system(size: 22, weight: .bold))
                    Text("Do as many as you can in a row. Drop it and start again as often as you like; your longest run counts.")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
                    LearnCounterStatus(counter: counter, startTitle: "Start the test", onStart: begin) { counter.stop(); onCancel() }
                }
            }
        }
        .accessibilityIdentifier("learn-level-test")
        .onAppear { coach.voiceEnabled = voice; counter.start() }
        .onDisappear { counter.stop(); coach.pause() }
        .onReceive(tick) { _ in
            guard let started, best == nil, counter.state == .counting else { return }
            remaining = max(0, 30 - Int(Date().timeIntervalSince(started)))
            if remaining == 0 { stopTest() }
        }
        .onChange(of: counter.state) { _, state in if state == .stopped, best == nil, started != nil { best = counter.bestRun } }
    }

    /// The run in progress; it drops back to zero once the ball has been still for a moment.
    private var runShowing: Int {
        guard let last = counter.lastTouch, Date().timeIntervalSince(last) <= LearnCounter.runGap else { return 0 }
        return counter.run
    }

    private var live: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("IN A ROW").font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1.5).foregroundStyle(TrainingHomeStyle.lime)
                    Text("\(runShowing)").font(TrainingHomeStyle.display(80, relativeTo: .largeTitle)).contentTransition(.numericText())
                        .accessibilityIdentifier("learn-test-run")
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text("\(remaining)").font(TrainingHomeStyle.display(44, relativeTo: .title)).monospacedDigit()
                    Text("SECONDS").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(.white.opacity(0.6))
                }
            }
            Text("Best so far: \(counter.bestRun)").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
            Button("Stop early") { stopTest() }.font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
        }
    }

    private func outcome(_ best: Int) -> some View {
        let measuredLevel = LearnLevel.placement(bestRun: best)
        let level = progress.visibleLevel(for: measuredLevel)
        return VStack(alignment: .leading, spacing: 12) {
            Text("BEST IN A ROW · \(best)").font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1.5)
                .foregroundStyle(TrainingHomeStyle.lime)
            Text("Start at \(level.title).").font(TrainingHomeStyle.display(40, relativeTo: .largeTitle))
            Text("Build your control, one drill at a time.").font(.subheadline).foregroundStyle(.white.opacity(0.7))
            limeButton("Start at \(level.title)", identifier: "learn-test-place") { onPlace(measuredLevel) }
            ghostButton("Choose my level myself", identifier: "learn-test-choose") { onCancel() }
        }.accessibilityIdentifier("learn-test-result")
    }

    private func begin() {
        guard countIn == nil else { return }
        coach.say("Step back so I can see all of you. Juggle as many as you can. Three, two, one.")
        Task { @MainActor in
            for value in [3, 2, 1] {
                withAnimation { countIn = value }
                try? await Task.sleep(for: .seconds(1.2))
            }
            countIn = nil
            guard counter.state == .ready else { return }
            counter.begin()
            started = Date()
            coach.say("Go.")
        }
    }

    private func stopTest() {
        guard best == nil else { return }
        let value = counter.bestRun
        counter.end()
        best = value
        coach.say(value == 0 ? "Let's start at the beginning." : "Your best was \(value) in a row.")
    }
}
