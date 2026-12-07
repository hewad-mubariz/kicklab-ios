import AVFoundation
import Combine
import SwiftUI

/// What the camera can see before a lesson's first try: the player, the ball and the player's feet.
struct LearnFrameCheck: Equatable {
    var you = false
    var ball = false
    var feet = false
    var all: Bool { you && ball && feet }
}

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
    @Published private(set) var position: AVCaptureDevice.Position
    @Published private(set) var previewReady = false
    @Published private(set) var stalled = false
    /// Only known while recording: the detector runs on the recorded frames.
    @Published private(set) var frame = LearnFrameCheck()
    /// A box below this line in the picture (0 at the top, 1 at the bottom) has its feet in view.
    static let feetLine: CGFloat = 0.97
    private var lastPerson: Date?
    private var lastBall: Date?
    private var lastFeet: Date?
    let camera: CameraSession
    let log = LessonCameraLog()
    private static let lensKey = "juggledude.learn.camera.position"
    private var baseline = 0
    private var bag: Set<AnyCancellable> = []

    init() {
        position = UserDefaults.standard.string(forKey: Self.lensKey) == "back" ? .back : .front
        camera = CameraSession(recordsAudio: false, lessonLog: log)
    }

    var canSwitch: Bool { previewReady && (state == .starting || state == .ready) }
    var lensName: String { position == .front ? "Front" : "Back" }

    func start(context: String) {
        guard bag.isEmpty else { return }
        state = .starting
        log.start(session: camera.captureSession, context: context) { [weak self] stalled in
            guard let self, !self.bag.isEmpty else { return }
            self.stalled = stalled
        }
        camera.$status.removeDuplicates().sink { [weak self] status in
            guard let self else { return }
            log.event("status=\(status)")
            if status == "camera permission denied" { state = .denied }
            if status == "camera unavailable" {
                log.expectingFrames(false)
                state = .unavailable
            }
        }.store(in: &bag)
        camera.$isReady.removeDuplicates().sink { [weak self] ready in
            guard let self else { return }
            previewReady = ready
            log.expectingFrames(ready)
            if ready {
                position = camera.cameraPosition
                UserDefaults.standard.set(lensName.lowercased(), forKey: Self.lensKey)
                log.event("preview ready lens=\(lensName.lowercased())")
            }
        }.store(in: &bag)
        camera.$isReady.combineLatest(camera.$isTrackingReady).sink { [weak self] ready, tracking in
            guard let self, state == .starting || state == .ready else { return }
            state = ready && tracking ? .ready : .starting
        }.store(in: &bag)
        camera.$isPreparingTracking.removeDuplicates().sink { [log] in log.event("warming=\($0)") }.store(in: &bag)
        camera.$isTrackingReady.removeDuplicates().sink { [log] in log.event("trackingReady=\($0)") }.store(in: &bag)
        camera.$trackingPreparationError.compactMap { $0 }.sink { [weak self] error in
            self?.log.event("warmup error=\(error)")
            self?.state = .unavailable
        }.store(in: &bag)
        camera.$recordingError.compactMap { $0 }.sink { [weak self] error in
            guard let self else { return }
            log.event("recording error=\(error)")
            if state == .counting { end() }
        }.store(in: &bag)
        camera.$earlyStop.compactMap { $0 }.sink { [weak self] reason in
            self?.log.event("earlyStop=\(reason)")
            self?.end()
        }.store(in: &bag)
        camera.$processedFrames.sink { [log] in log.analysed($0) }.store(in: &bag)
        camera.$isRecording.removeDuplicates().sink { [log] in log.event("recording=\($0)") }.store(in: &bag)
        camera.$capturePerformance.sink { [log] stats in
            if stats.selectedFPS > 0 {
                log.event("lens=\(stats.position) format=\(stats.width)x\(stats.height) targetFPS=\(stats.selectedFPS) written=\(stats.writtenFrames) writerDrops=\(stats.writerDrops)")
            }
        }.store(in: &bag)
        camera.$touchCount.sink { [weak self] count in self?.counted(count) }.store(in: &bag)
        camera.$personBox.combineLatest(camera.$ballBox).sink { [weak self] person, ball in
            self?.see(person: person, ball: ball)
        }.store(in: &bag)
        camera.start(position: position)
    }

    func flip() {
        guard canSwitch else { return }
        log.event("switch requested from=\(lensName.lowercased())")
        camera.flipCamera()
    }

    func retry() {
        guard !bag.isEmpty, state == .unavailable || (stalled && state != .counting && state != .stopped) else { return }
        log.event("retry requested")
        camera.stop()
        stalled = false
        state = .starting
        camera.start(position: position)
    }

    @discardableResult
    func begin() -> Bool {
        guard state == .ready, !stalled, camera.canRecord else { return false }
        camera.startRecording()
        baseline = 0
        touches = 0; run = 0; bestRun = 0; lastTouch = nil
        lastPerson = nil; lastBall = nil; lastFeet = nil; frame = LearnFrameCheck()
        state = .counting
        log.event("count began lens=\(lensName.lowercased())")
        return true
    }

    /// Boxes flicker between frames, so each part counts as seen for a moment after it was last found.
    private func see(person: CGRect?, ball: CGRect?) {
        guard state == .counting else { return }
        let now = Date()
        if ball != nil { lastBall = now }
        if let person {
            lastPerson = now
            if person.maxY < Self.feetLine { lastFeet = now }
        }
        func recent(_ date: Date?) -> Bool { date.map { now.timeIntervalSince($0) < 1 } ?? false }
        let next = LearnFrameCheck(you: recent(lastPerson), ball: recent(lastBall), feet: recent(lastFeet))
        if next != frame { frame = next }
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
        log.event("count ended touches=\(touches)")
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
        guard !bag.isEmpty else { return }
        end()
        camera.stop()
        bag.removeAll()
        state = .stopped
        log.stop()
    }
}

/// A small capsule naming what the camera is doing; the dot turns red while it counts.
private struct LearnCameraTag: View {
    let text: String
    let live: Bool

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(live ? Color.red : TrainingHomeStyle.lime).frame(width: 7, height: 7)
            Text(text).font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1.4)
        }
        .padding(.horizontal, 13).padding(.vertical, 9).background(.black.opacity(0.5), in: .capsule)
    }
}

/// Camera, coach in the corner, and whatever the try or test shows. Shared by the lesson try and the level test.
private struct LearnCameraScreen<Center: View, Panel: View>: View {
    @ObservedObject var counter: LearnCounter
    var pip: CoachMove?
    var choosingLens = true
    /// The dark card behind the panel. The live try drops it so the count floats on the picture.
    var panelCard = true
    let onClose: () -> Void
    @ViewBuilder let center: Center
    @ViewBuilder let panel: Panel

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreview(session: counter.camera.captureSession, lessonLog: counter.log).ignoresSafeArea()
            LinearGradient(colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 14) {
                ZStack {
                    HStack {
                        round("xmark", label: "Close", identifier: "learn-try-close", action: onClose)
                        Spacer()
                        Button(action: counter.flip) {
                            Label(CoachSpeech.text(counter.lensName), systemImage: "arrow.triangle.2.circlepath.camera")
                                .font(.subheadline.weight(.semibold)).padding(.horizontal, 12).frame(minHeight: 46)
                                .background(.black.opacity(0.5), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(CoachSpeech.text("Switch camera"))
                        .accessibilityValue(CoachSpeech.text(counter.position == .front ? "Front camera" : "Back camera"))
                        .accessibilityIdentifier("learn-try-flip")
                        .opacity(choosingLens ? 1 : 0)
                        .disabled(!choosingLens || !counter.canSwitch)
                    }
                    center
                }
                if let pip {
                    HStack {
                        Spacer()
                        CoachStageView(move: pip, playing: false, thumbnail: true)
                            .frame(width: 84, height: 112).clipShape(.rect(cornerRadius: 16))
                            .overlay(alignment: .bottom) {
                                Text("COACH").font(.system(size: 9, weight: .heavy, design: .monospaced)).tracking(1.4)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(.black.opacity(0.55), in: .capsule).padding(6)
                            }
                            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.25)))
                    }
                }
                Spacer(minLength: 0)
                if counter.stalled && counter.state == .counting {
                    Text(CoachSpeech.text("Camera frames paused. You can finish this try."))
                        .font(.subheadline.weight(.semibold)).padding(8).background(.black.opacity(0.7), in: .capsule)
                }
                if panelCard {
                    panel
                        .padding(20)
                        .frame(maxWidth: 560)
                        .background(Color(red: 0.05, green: 0.07, blue: 0.07).opacity(0.86), in: .rect(cornerRadius: 28))
                } else {
                    panel.padding(.horizontal, 8)
                }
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
                if counter.state == .unavailable {
                    limeButton(CoachSpeech.text("Retry camera"), identifier: "learn-try-retry", action: counter.retry)
                }
                ghostButton("Practise without the camera", identifier: "learn-try-no-camera", action: onNoCamera)
            case .starting, .ready, .counting:
                Label("Phone on the floor or a chair, 2 to 3 metres away. All of you in the picture, feet and ball too.",
                      systemImage: "iphone.gen3")
                    .font(.system(size: 15, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                if counter.stalled {
                    Text(CoachSpeech.text("Camera frames have stopped.")).font(.subheadline)
                    limeButton(CoachSpeech.text("Retry camera"), identifier: "learn-try-retry", action: counter.retry)
                } else if counter.state == .ready {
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

/// Try with me: three tries counted by the camera, with no taps once the phone is down.
/// After a short get-ready the camera checks it can see the player, the ball and the feet;
/// once it can, the first try counts in by itself. A try ends the moment it reaches its goal,
/// touches while the player resets don't count, and the next try starts once the ball is still.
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
    /// Seconds of get-ready before the camera starts checking; the lens can still be switched.
    @State private var preroll: Int?
    /// The 3, 2, 1 before the first try.
    @State private var countIn: Int?
    /// The player stopped the automatic start and will tap Start instead.
    @State private var held = false
    @State private var countdown: Task<Void, Never>?
    /// When the camera started checking the picture.
    @State private var framingSince: Date?
    /// Since when the player, the ball and the feet have all been in the picture.
    @State private var framedSince: Date?
    @State private var saidFeet = false
    /// The first try has started.
    @State private var armed = false
    @State private var tries: [Int] = []
    @State private var tryStart = 0
    /// When the last try ended. Until the next try starts, touches don't count.
    @State private var endedAt: Date?
    @State private var finished = false
    private let tick = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()
    /// All three must stay in the picture this long before the count-in.
    static let framedTime: TimeInterval = 0.8
    /// If the camera sees the player or the ball but never all three, start anyway after this long,
    /// so nobody has to walk back to the phone.
    static let framingTimeout: TimeInterval = 15
    /// A try below its goal ends once no touch has come for this long.
    static let missGap: TimeInterval = 2.0
    /// The shortest pause between tries: time to catch the ball and reset.
    static let resetTime: TimeInterval = 2.6
    /// The next try also waits until no touch has come for this long.
    static let settleGap: TimeInterval = 1.0
    private var goal: Int { max(1, lesson.touchesPerTry ?? 1) }
    private var current: Int { max(0, counter.touches - tryStart) }
    private var catches: Bool { lesson.move.motion?.endsWithCatch ?? false }
    private var counting: Bool { counter.state == .counting }

    var body: some View {
        ZStack {
            LearnCameraScreen(counter: counter, pip: lesson.move, choosingLens: !counting,
                              panelCard: !(counting && armed), onClose: close) {
                tryPills
            } panel: {
                if counting {
                    if armed { live }
                    else if let countIn { countInPanel(countIn) }
                    else { framingPanel }
                } else if let preroll {
                    prerollPanel(preroll)
                } else {
                    LearnCounterStatus(counter: counter, startTitle: learnText("Start · 3 tries"), onStart: {
                        held = false
                        startFraming()
                    }) {
                        finishTries(); onNoCamera()
                    }
                }
            }
            if counting, armed, let endedAt, let last = tries.last {
                between(number: tries.count, touches: last)
                    .id(endedAt)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: endedAt)
        .animation(.easeOut(duration: 0.2), value: counter.frame)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("learn-try-screen")
        .onAppear { coach.voiceEnabled = voice; counter.start(context: lesson.id) }
        .onDisappear { countdown?.cancel(); counter.stop(); coach.pause() }
        // Only leaving the app ends the try. The camera permission prompt, Control Centre and
        // notifications only make the app inactive and must not close the try screen behind them.
        .onChange(of: scenePhase) { _, phase in if phase == .background { leave(armed && !tries.isEmpty ? result : nil) } }
        .onChange(of: counter.state, initial: true) { _, state in
            switch state {
            case .ready where countdown == nil && !held && framingSince == nil:
                startPreroll()
            case .starting where preroll != nil:
                // The lens is switching; the get-ready starts again once the new camera is ready.
                countdown?.cancel(); countdown = nil
                withAnimation { preroll = nil }
            case .stopped where !finished:
                leave(armed && (!tries.isEmpty || current > 0) ? result : nil)
            default:
                break
            }
        }
        .onChange(of: counter.touches) { _, _ in checkGoal() }
        .onReceive(tick) { _ in checkTry() }
    }

    private var result: LearnTryResult {
        let running = armed && endedAt == nil && current > 0 && tries.count < 3
        return LearnTryResult(tries: tries + (running ? [current] : []), goal: goal)
    }

    // MARK: Views

    private var tryPills: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { index in
                let done = index < tries.count
                let hit = done && tries[index] >= goal
                let now = index == tries.count && armed && endedAt == nil
                HStack(spacing: 4) {
                    if done { Image(systemName: hit ? "checkmark" : "xmark").font(.system(size: 10, weight: .heavy)) }
                    Text("\(index + 1)").font(.system(size: 14, weight: .heavy))
                }
                .frame(width: 50, height: 30)
                .foregroundStyle(hit ? TrainingHomeStyle.buttonInk : .white.opacity(done || now ? 1 : 0.6))
                .background(hit ? TrainingHomeStyle.lime : (done ? Color.white.opacity(0.25) : Color.black.opacity(0.45)), in: .capsule)
                .overlay(Capsule().strokeBorder(now ? Color.white : Color.white.opacity(done ? 0 : 0.25), lineWidth: now ? 2 : 1.5))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(learnText("TRY %d OF 3", min(3, tries.count + 1)))
        .accessibilityIdentifier("learn-try-round")
    }

    private func prerollPanel(_ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(learnText("GET READY")).font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1.6)
                .foregroundStyle(TrainingHomeStyle.lime)
            Text(learnText("Put the phone down and step back.")).font(.system(size: 22, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)
            Text(learnText("2 to 3 metres away, with your feet and the ball in the picture."))
                .font(.subheadline).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                ghostButton(learnText("Wait"), identifier: "learn-try-wait", action: hold)
                Text(learnText("Checking in %d", value)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.75)).frame(maxWidth: .infinity)
                    .contentTransition(.numericText(countsDown: true))
            }
            .padding(.top, 4)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("learn-try-preroll")
    }

    /// You, Ball, Feet turn green as the camera finds them. Nothing to tap.
    private var framingPanel: some View {
        let frame = counter.frame
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                frameChip(learnText("You"), on: frame.you, identifier: "learn-frame-you")
                frameChip(learnText("Ball"), on: frame.ball, identifier: "learn-frame-ball")
                frameChip(learnText("Feet"), on: frame.feet, identifier: "learn-frame-feet")
            }
            Text(framingLine(frame)).font(.system(size: 20, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .accessibilityIdentifier("learn-frame-line")
            Text(learnText("The first try starts by itself when all three are green."))
                .font(.subheadline).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
            Button { startCountIn() } label: {
                Text(learnText("Start now")).font(.subheadline.weight(.semibold)).underline()
                    .foregroundStyle(.white.opacity(0.8)).frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.plain).accessibilityIdentifier("learn-try-now")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("learn-try-framing")
    }

    private func framingLine(_ frame: LearnFrameCheck) -> String {
        if !frame.you { return learnText("Step into the picture.") }
        if !frame.ball { return learnText("Hold the ball where the camera can see it.") }
        if !frame.feet { return learnText("Step back a little. I can't see your feet.") }
        return learnText("All set. Hold still.")
    }

    private func frameChip(_ title: String, on: Bool, identifier: String) -> some View {
        HStack(spacing: 6) {
            if on { Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)) }
            Text(title).font(.system(size: 15, weight: .bold))
        }
        .foregroundStyle(on ? TrainingHomeStyle.lime : .white.opacity(0.75))
        .frame(maxWidth: .infinity, minHeight: 40)
        .background(on ? TrainingHomeStyle.lime.opacity(0.16) : .clear, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .strokeBorder(on ? .clear : .white.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(learnText(on ? "In the picture" : "Not in the picture"))
        .accessibilityIdentifier(identifier)
    }

    private func countInPanel(_ value: Int) -> some View {
        VStack(spacing: 6) {
            Text(learnText("TRY 1 IN")).font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1.6)
                .foregroundStyle(TrainingHomeStyle.lime)
            Text("\(value)").font(TrainingHomeStyle.display(96, relativeTo: .largeTitle)).contentTransition(.numericText(countsDown: true))
            Text(learnText(lesson.cue)).font(.subheadline).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).accessibilityIdentifier("learn-try-countdown")
    }

    /// Big enough to read from where the player stands; nothing to tap.
    private var live: some View {
        let shown = endedAt == nil ? current : (tries.last ?? 0)
        let hit = shown >= goal
        return HStack(alignment: .bottom) {
            if let onEasier, tries.filter({ $0 < goal }).count >= 2 {
                Button { leave(nil); onEasier() } label: {
                    Text(learnText("Make it easier")).font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .background(.black.opacity(0.55), in: .capsule)
                }
                .buttonStyle(.plain).accessibilityIdentifier("learn-try-easier")
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text("\(shown)").font(TrainingHomeStyle.display(170, relativeTo: .largeTitle))
                    .foregroundStyle(hit ? TrainingHomeStyle.lime : .white)
                    .contentTransition(.numericText()).animation(.snappy, value: shown)
                    .shadow(color: .black.opacity(0.45), radius: 12)
                    .accessibilityIdentifier("learn-try-count")
                Text(goal == 1 ? learnText("TOUCH · GOAL 1") : learnText("TOUCHES · GOAL %d", goal))
                    .font(.system(size: 12, weight: .heavy, design: .monospaced)).tracking(1.3)
                    .shadow(color: .black.opacity(0.6), radius: 6)
            }
        }
    }

    private func between(number: Int, touches: Int) -> some View {
        let hit = touches >= goal
        return ZStack {
            Color.black.opacity(0.62).ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: hit ? "checkmark" : "arrow.counterclockwise")
                    .font(.system(size: 36, weight: .heavy))
                    .foregroundStyle(hit ? TrainingHomeStyle.buttonInk : .white)
                    .frame(width: 84, height: 84)
                    .background(hit ? TrainingHomeStyle.lime : Color.white.opacity(0.16), in: .circle)
                Text(hit ? learnText(catches ? "Goal! Now catch it." : "Goal!") : learnText("Try %d done.", number))
                    .font(TrainingHomeStyle.display(52, relativeTo: .largeTitle)).multilineTextAlignment(.center)
                Text(hit ? learnText(touches == 1 ? "Try %d · 1 touch" : "Try %d · %d touches", number, touches)
                         : learnText(touches == 1 ? "1 touch. The goal is %d." : "%d touches. The goal is %d.",
                                     touches == 1 ? goal : touches, goal))
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                Text(number >= 3 ? learnText("That's three tries.") : learnText("Try %d starts when the ball is still in your hands.", number + 1))
                    .font(.subheadline).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center)
                    .padding(.top, 8)
            }
            .padding(.horizontal, 32)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("learn-try-between")
    }

    // MARK: Flow

    /// A short get-ready so the phone can be put down and the lens switched.
    private func startPreroll() {
        countdown?.cancel()
        countdown = Task { @MainActor in
            coach.say("Put the phone down and step back, so I can see your feet and the ball.")
            for value in [3, 2, 1] {
                withAnimation { preroll = value }
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            withAnimation { preroll = nil }
            countdown = nil
            startFraming()
        }
    }

    /// Recording starts so the detector can look for the player, the ball and the feet.
    private func startFraming() {
        guard counter.begin() else { held = true; return }
        framingSince = Date()
        framedSince = nil
    }

    private func hold() {
        countdown?.cancel()
        countdown = nil
        withAnimation { preroll = nil }
        held = true
        coach.pause()
    }

    private func startCountIn() {
        guard counting, !armed, countdown == nil else { return }
        countdown = Task { @MainActor in
            coach.say("Three, two, one.")
            for value in [3, 2, 1] {
                withAnimation { countIn = value }
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            countIn = nil
            countdown = nil
            armed = true
            arm()
        }
    }

    /// Starts the next try from the touches counted so far.
    private func arm() {
        tryStart = counter.touches
        endedAt = nil
        switch tries.count {
        case 0: coach.say("Try one. %@", lesson.cue)
        case 1: coach.say("Try two.")
        default: coach.say("Last try.")
        }
    }

    /// The moment a try reaches its goal it is done.
    private func checkGoal() {
        guard counting, armed, endedAt == nil, current >= goal else { return }
        end(current)
        coach.say(catches ? "Yes! Catch it." : "Yes! That's the goal.")
    }

    private func checkTry() {
        guard counting, !finished else { return }
        let now = Date()
        guard armed else {
            guard countdown == nil, let since = framingSince else { return }
            if now.timeIntervalSince(since) >= Self.framingTimeout, counter.frame.you || counter.frame.ball {
                startCountIn()
                return
            }
            if counter.frame.all {
                let start = framedSince ?? now
                framedSince = start
                if now.timeIntervalSince(start) >= Self.framedTime { startCountIn() }
            } else {
                framedSince = nil
                if !saidFeet, counter.frame.you, counter.frame.ball, !counter.frame.feet, now.timeIntervalSince(since) > 3 {
                    saidFeet = true
                    coach.say("Step back a little. I can't see your feet.")
                }
            }
            return
        }
        if let endedAt {
            let quiet = counter.lastTouch.map { now.timeIntervalSince($0) >= Self.settleGap } ?? true
            guard now.timeIntervalSince(endedAt) >= Self.resetTime, quiet else { return }
            if tries.count >= 3 { finishTries() } else { arm() }
        } else if current > 0, let last = counter.lastTouch, now.timeIntervalSince(last) >= Self.missGap {
            let count = current
            end(count)
            coach.say("%d. Good try.", count)
        }
    }

    private func end(_ count: Int) {
        tries.append(count)
        endedAt = Date()
    }

    private func close() {
        countdown?.cancel()
        leave(armed && !tries.isEmpty ? result : nil)
    }

    private func finishTries() {
        guard !finished else { return }
        leave(armed && (!tries.isEmpty || current > 0) ? result : nil)
    }

    private func leave(_ result: LearnTryResult?) {
        guard !finished else { return }
        finished = true
        countdown?.cancel()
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
        LearnCameraScreen(counter: counter, choosingLens: countIn == nil && best == nil, onClose: { counter.stop(); onCancel() }) {
            LearnCameraTag(text: "30 SECOND TEST", live: counter.state == .counting)
        } panel: {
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("learn-level-test")
        .onAppear { coach.voiceEnabled = voice; counter.start(context: "level-test") }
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
            guard counter.begin() else { return }
            started = Date()
            coach.say("Go.")
        }
    }

    private func stopTest() {
        guard best == nil else { return }
        let value = counter.bestRun
        counter.end()
        best = value
        if value == 0 { coach.say("Let's start at the beginning.") }
        else { coach.say("Your best was %d in a row.", value) }
    }
}
