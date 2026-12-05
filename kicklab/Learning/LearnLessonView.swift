import SwiftUI

/// One lesson: watch the coach, Try with me on camera, get stars, and Fix it when
/// something goes wrong. While watching, the screen is the coach, one spoken line, the
/// lesson title and one button; the details sit behind How it works.
struct LearnLessonView: View {
    @State var lesson: LearnLesson
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var progress = LearnProgress.shared
    @StateObject private var coach = LearningCoach()
    @State private var clock = CoachClock()
    @State private var playing = true
    @State private var slow = false
    @State private var side = false
    @State private var step: Step = .watch
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The first lesson shows itself once: a full rep, the slow laces replay (when staged),
    /// then a close-up that holds on the touch, before the controls are the player's.
    @State private var detailURL: URL?
    @State private var demoPass: DemoPass = .manual
    private enum DemoPass { case fullRep, detailClip, approach, hold, followThrough, manual }
    private var isFirstTouch: Bool { lesson.id == "touch-catch" }
    private var closeUp: Bool { [.approach, .hold, .followThrough].contains(demoPass) }
    private var showingSide: Bool { side || closeUp || demoPass == .detailClip }
    private var showingSlow: Bool { slow || closeUp || demoPass == .detailClip }
    private var speedLabel: String {
        if demoPass == .detailClip { return "Quarter speed" }
        return showingSlow ? "Half speed" : "Normal speed"
    }
    private var guidingDemo: Bool {
        isFirstTouch && step == .watch && demoPass != .manual && playing && !reduceMotion &&
        scenePhase == .active && !trying && !showsSteps && fix == nil
    }
    @State private var showsSteps = false
    /// A fix chosen inside How it works, shown once that sheet has gone.
    @State private var pendingFix: LearnFix?
    @State private var fix: LearnFix?
    private var readyFix: LearnFix? {
        let fixes = progress.readyFixes.filter { !$0.opensLesson }
        return fixes.first { $0.lessonID == lesson.id } ?? fixes.first
    }
    @State private var trying = false
    @State private var starsShown = 0
    @AppStorage("juggledude.learn.voice.v1") private var voice = true

    enum Step: Equatable {
        case watch
        /// The coach talks the player through three tries with the camera off.
        case practice
        /// The player says how many tries worked; after a camera try, how many came back to the hands.
        case ask(LearnTryResult?)
        case result(LearnTryResult, unlocked: String?)
    }

    private var result: LearnTryResult? { if case .result(let result, _) = step { result } else { nil } }
    private var muted: Color { .white.opacity(0.62) }
    /// Watching and practising give the coach most of the screen; counting and results need more room below.
    private var coachShare: CGFloat { step == .watch || step == .practice ? 0.6 : 0.5 }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                stage(top: proxy.safeAreaInsets.top).frame(height: max(300, proxy.size.height * coachShare + proxy.safeAreaInsets.top))
                    .animation(.smooth(duration: 0.35), value: coachShare)
                ScrollView {
                    panel.padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 24)
                        .frame(maxWidth: 560).frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .ignoresSafeArea(edges: .top)
        }
        .background(TrainingHomeStyle.background(.dark))
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("learn-lesson-screen")
        .onAppear { coach.voiceEnabled = voice; applyMove() }
        .onDisappear { coach.pause(); playing = false }
        .onChange(of: scenePhase) { _, phase in if phase != .active { coach.pause() } }
        .onChange(of: lesson) { _, _ in
            coach.reset(); step = .watch; playing = true; applyMove()
        }
        .onChange(of: coach.mode) { _, mode in if mode == .reflection, step == .practice { step = .ask(nil) } }
        .task(id: guidingDemo) {
            if guidingDemo { await guideFirstTouch() }
        }
        .sheet(isPresented: $showsSteps, onDismiss: {
            if let pendingFix { fix = pendingFix; self.pendingFix = nil }
        }) { steps }
        .sheet(item: $fix) { fix in
            LearnFixSheet(selected: fix) { lesson = $0 }
        }
        .fullScreenCover(isPresented: $trying) { cameraTry }
    }

    private var cameraTry: some View {
        let onEasier: (() -> Void)? = easierLesson == nil ? nil : { easier() }
        return LearnTryView(lesson: lesson, onEasier: onEasier, onFinish: { result in
            trying = false
            if let result {
                if isFirstTouch && result.touches > 0 {
                    step = .ask(result)
                    coach.say("Did the ball come back to your hands?")
                } else { finish(result) }
            }
        }, onNoCamera: {
            trying = false
            startPractice()
        })
    }

    private func applyMove() {
        #if DEBUG
        if isFirstTouch, let pair = CoachDemoMedia.localPreview(for: .touchCatch) {
            let url = pair.side.deletingLastPathComponent().appendingPathComponent("LacesSlowClose.mp4")
            detailURL = FileManager.default.isReadableFile(atPath: url.path) ? url : nil
        } else { detailURL = nil }
        #endif
        demoPass = isFirstTouch ? .fullRep : .manual
        side = lesson.move.opensSideSlow
        slow = lesson.move.opensSideSlow
    }

    /// Follow the displayed performance's own beats, including the staged capture's different timing.
    @MainActor private func guideFirstTouch() async {
        while !Task.isCancelled {
            if demoPass == .hold {
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                demoPass = .followThrough
            } else if demoPass == .detailClip {
                if clock.rate > 0, clock.time(at: Date()) >= clock.duration - 0.1 {
                    demoPass = .manual
                    clock = CoachClock()
                    return
                }
            } else if clock.rate > 0, let sheet = clock.sheet {
                let time = clock.time(at: Date())
                let catchTime = sheet.beats.first { sheet.chips[$0.chip] == "CATCH" }?.time
                let touchTime = sheet.beats.first { sheet.chips[$0.chip] == "TOUCH" }?.time
                switch demoPass {
                case .fullRep where time >= (catchTime ?? .infinity) + 0.2:
                    clock = CoachClock()
                    demoPass = detailURL == nil ? .approach : .detailClip
                case .approach where time >= (touchTime ?? .infinity):
                    demoPass = .hold
                case .followThrough where time >= (touchTime ?? .infinity) + 0.28:
                    demoPass = .manual
                    clock = CoachClock()
                    return
                default: break
                }
            }
            do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
        }
    }

    // MARK: Stage

    private func stage(top: CGFloat) -> some View {
        ZStack(alignment: .top) {
            CoachStageBackdrop.studio
            // The clip starts below the top bar, so the lesson tag never covers the coach's head.
            Group {
                if demoPass == .detailClip, let detailURL {
                    CoachDemoVideo(url: detailURL, playing: playing, slow: false, clock: clock) {
                        self.detailURL = nil
                        clock = CoachClock()
                        demoPass = .approach
                    }
                    .accessibilityLabel("Slow side replay of the ball meeting the laces")
                } else {
                    CoachStageView(move: celebrating ? .celebrate : lesson.move, playing: playing && demoPass != .hold,
                                   slow: slow || closeUp, side: side || closeUp, clock: clock, showsRing: true, footCloseUp: closeUp)
                        .id(closeUp)
                }
            }
            .id(lesson.id)
            .padding(.top, top + 40)
            LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: top + 70).allowsHitTesting(false)
            // Nothing but the touch ring sits on the coach; his words are under the title.
            VStack(spacing: 12) {
                toolbar
                Spacer(minLength: 0)
                if let result { stars(result.stars) }
            }
            .padding(.horizontal, 16).padding(.top, top + 6).padding(.bottom, 18)
        }
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture { playing.toggle() }
        .overlay(alignment: .center) {
            if !playing {
                Image(systemName: "play.fill").font(.system(size: 26, weight: .bold))
                    .frame(width: 64, height: 64).background(.black.opacity(0.5), in: .circle).allowsHitTesting(false)
            }
        }
    }

    /// The celebrate reaction plays after a good try, once it has been filmed.
    private var celebrating: Bool {
        (result?.stars ?? 0) > 0 && CoachDemoMedia.localPreview(for: .celebrate) != nil
    }

    /// Back on the left; speed, angle and voice as small plain buttons on the right.
    /// A view setting that is on turns white; nothing here is lime.
    private var toolbar: some View {
        HStack(spacing: 8) {
            roundButton(label: "Back to lessons", identifier: "learn-close") {
                coach.pause(); dismiss()
            } icon: { Image(systemName: "arrow.left") }
            Spacer()
            roundButton(label: speedLabel, identifier: "learn-speed", selected: showingSlow) {
                side = showingSide; slow = !showingSlow; demoPass = .manual
            } icon: { Text(demoPass == .detailClip ? "¼×" : "½×").font(.system(size: 15, weight: .bold)) }
            roundButton(label: showingSide ? "Side view" : "Front view", identifier: "learn-angle", selected: showingSide) {
                side = !showingSide; demoPass = .manual
            } icon: { Image(systemName: "rotate.3d") }
            roundButton(label: voice ? "Mute coach" : "Enable coach voice", identifier: "learn-voice") {
                voice.toggle(); coach.voiceEnabled = voice
                if voice { coach.say(lesson.cue) }
            } icon: { Image(systemName: voice ? "speaker.wave.2.fill" : "speaker.slash.fill") }
        }
    }

    private func roundButton(label: String, identifier: String, selected: Bool = false, action: @escaping () -> Void,
                             @ViewBuilder icon: () -> some View) -> some View {
        Button(action: action) {
            icon().font(.system(size: 16, weight: .semibold))
                .frame(width: 42, height: 42)
                .background(selected ? Color.white : Color.black.opacity(0.4), in: .circle)
                .foregroundStyle(selected ? TrainingHomeStyle.buttonInk : .white)
                .frame(width: 44, height: 44).contentShape(.circle)
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(identifier)
    }

    private func stars(_ count: Int) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(0..<3, id: \.self) { index in
                Image(systemName: index < count ? "star.fill" : "star")
                    .font(.system(size: index == 1 ? 54 : 42, weight: .bold))
                    .foregroundStyle(index < count ? TrainingHomeStyle.lime : .white.opacity(0.35))
                    .shadow(color: index < count ? TrainingHomeStyle.lime.opacity(0.5) : .clear, radius: 12)
                    .scaleEffect(index < starsShown ? 1 : 0.3).opacity(index < starsShown ? 1 : 0)
                    .offset(y: index == 1 ? -10 : 0)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count) of 3 stars")
        .accessibilityIdentifier("learn-stars")
        .onAppear {
            starsShown = 0
            for index in 1...3 {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.55).delay(0.15 * Double(index))) { starsShown = index }
            }
        }
    }

    // MARK: Panel

    @ViewBuilder
    private var panel: some View {
        switch step {
        case .watch: watch
        case .practice: practice
        case .ask(let measured): ask(measured)
        case .result(let result, let unlocked): resultPanel(result, unlocked: unlocked.map { LearnLesson.lesson($0) })
        }
    }

    private var watch: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(lesson.title).font(TrainingHomeStyle.display(36, relativeTo: .largeTitle))
                    .accessibilityIdentifier("learn-lesson-title")
                CoachCaption(clock: clock, playing: playing,
                             override: closeUp || demoPass == .detailClip ? "Lift it straight back to your hands." : nil)
            }
            primaryButton(lesson.touchesPerTry == nil ? "Practise with me" : "Try with me",
                          icon: lesson.touchesPerTry == nil ? "figure.soccer" : "camera.fill",
                          identifier: "learn-practice") {
                demoPass = .manual
                if lesson.touchesPerTry == nil { startPractice() } else { coach.pause(); trying = true }
            }
            Button { showsSteps = true } label: {
                HStack(spacing: 5) {
                    Text("How it works")
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                }
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(muted)
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
            }.buttonStyle(.plain).accessibilityIdentifier("learn-steps")
        }
    }

    private var practice: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(coach.round == 0 ? "GET READY" : "TRY \(coach.round) OF 3")
                .font(.system(size: 12, weight: .heavy, design: .monospaced)).tracking(1.5).foregroundStyle(muted)
                .accessibilityIdentifier("learn-round")
            Text(coach.caption).font(TrainingHomeStyle.display(32, relativeTo: .title))
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity).animation(.easeOut(duration: 0.2), value: coach.caption)
                .accessibilityIdentifier("learn-caption")
            Text("Camera off. Count your own tries.").font(.subheadline).foregroundStyle(muted)
            primaryButton("Done", icon: "checkmark", identifier: "learn-practice-done") {
                coach.finish(); step = .ask(nil)
            }
        }
    }

    /// The camera counts touches but cannot see a catch, so the first lesson asks the player.
    private func ask(_ measured: LearnTryResult?) -> some View {
        let tries = measured?.tries.count ?? 3
        return VStack(alignment: .leading, spacing: 16) {
            Text(isFirstTouch ? "Did it come back to your hands?" : "How many worked?").font(TrainingHomeStyle.display(36, relativeTo: .largeTitle))
            (Text(measured.map { "\($0.touches) \($0.touches == 1 ? "touch" : "touches") counted. " } ?? "")
                + Text(isFirstTouch ? "Count each try where you touched it once and caught it." : "Count a try if you did the whole move: \(lesson.cue.lowercased())"))
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                ForEach(0...tries, id: \.self) { value in
                    Button { finish(measured?.confirmingCatches(value) ?? .selfCheck(caught: value)) } label: {
                        VStack(spacing: 2) {
                            Text("\(value)").font(TrainingHomeStyle.display(36, relativeTo: .title))
                            Text("OF \(tries)").font(.system(size: 9, weight: .heavy, design: .monospaced)).opacity(0.6)
                        }
                        .frame(maxWidth: .infinity, minHeight: 74)
                        .background(value == tries ? TrainingHomeStyle.lime : .white.opacity(0.08), in: .rect(cornerRadius: 16))
                        .foregroundStyle(value == tries ? TrainingHomeStyle.buttonInk : .white)
                    }.buttonStyle(.plain).accessibilityIdentifier("learn-caught-\(value)")
                }
            }
        }
    }

    private func resultPanel(_ result: LearnTryResult, unlocked: LearnLesson?) -> some View {
        let next = progress.lesson(after: lesson)
        let sawNothing = !result.selfReported && result.touches == 0
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(result.stars > 0 ? "LESSON DONE" : "NOT QUITE YET").font(.system(size: 12, weight: .heavy, design: .monospaced))
                    .tracking(1.5).foregroundStyle(TrainingHomeStyle.lime)
                Text(lesson.title).font(TrainingHomeStyle.display(36, relativeTo: .largeTitle))
                    .accessibilityIdentifier("learn-lesson-title")
            }
            if sawNothing {
                Text("The camera didn't count any touches. Check that your feet and the ball are in the picture, or count your tries yourself.")
                    .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                secondary("Count them myself", icon: "hand.raised", identifier: "learn-count-myself") { step = .ask(nil) }
            } else {
                HStack(spacing: 0) {
                    stat("\(result.stars)/\(isFirstTouch ? result.tries.count : 3)", isFirstTouch ? "CAUGHT BY YOU" : (result.selfReported ? "WORKED" : "TRIES AT GOAL"))
                    if !result.selfReported {
                        stat("\(result.touches)", "TOUCHES")
                        stat("\(result.bestInARow)", "BEST TRY")
                    }
                }
                .padding(.vertical, 12).background(.white.opacity(0.06), in: .rect(cornerRadius: 16))
                .accessibilityIdentifier("learn-result")
            }
            if let shown = unlocked ?? (result.stars > 0 ? next : nil), progress.isUnlocked(shown) {
                Button { lesson = shown } label: {
                    HStack(spacing: 12) {
                        CoachStageView(move: shown.move, playing: true, thumbnail: true)
                            .frame(width: 54, height: 70).clipShape(.rect(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(unlocked == nil ? "UP NEXT" : "UNLOCKED").font(.system(size: 10, weight: .heavy, design: .monospaced))
                                .tracking(1.3).foregroundStyle(TrainingHomeStyle.lime)
                            Text(shown.title).font(.system(size: 17, weight: .bold))
                        }
                        Spacer()
                        Image(systemName: "arrow.right").font(.system(size: 16, weight: .bold))
                    }
                    .padding(12).background(.white.opacity(0.06), in: .rect(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(TrainingHomeStyle.lime.opacity(0.4)))
                }.buttonStyle(.plain).accessibilityIdentifier("learn-next")
            }
            HStack(spacing: 10) {
                secondary("Again", icon: "arrow.counterclockwise", identifier: "learn-again") {
                    step = .watch; playing = true; applyMove()
                }
                if result.stars == 0, let readyFix {
                    secondary("What went wrong?", icon: "wrench.adjustable", identifier: "learn-fix") {
                        fix = readyFix
                    }
                }
            }
            if result.stars == 0, easierLesson != nil {
                secondary("Make it easier", icon: "arrow.down.right", identifier: "learn-easier", action: easier)
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(TrainingHomeStyle.display(30, relativeTo: .title))
            Text(label).font(.system(size: 9, weight: .heavy, design: .monospaced)).tracking(1).foregroundStyle(muted)
        }.frame(maxWidth: .infinity)
    }

    /// Everything the watch screen leaves out: the steps, the goal, how tries are counted,
    /// and the ways out when it isn't working.
    private var steps: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("How it works").font(TrainingHomeStyle.display(32, relativeTo: .title)).padding(.top, 24)
            ForEach(Array(lesson.steps.enumerated()), id: \.offset) { index, text in
                HStack(alignment: .top, spacing: 12) {
                    Text("\(index + 1)").font(.system(size: 12, weight: .heavy, design: .monospaced))
                        .frame(width: 28, height: 28).background(.white.opacity(0.12), in: .circle)
                    Text(text).font(.system(size: 16)).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Label(lesson.target, systemImage: "scope").font(.subheadline.weight(.semibold))
                Text(lesson.touchesPerTry == nil ? "3 tries. You count them yourself." : "3 tries. The camera counts your touches.")
                    .font(.footnote).foregroundStyle(muted)
            }
            .padding(.top, 4)
            if readyFix != nil || easierLesson != nil {
                HStack(spacing: 10) {
                    if let readyFix {
                        secondary("Something went wrong?", icon: "wrench.adjustable", identifier: "learn-fix") {
                            pendingFix = readyFix; showsSteps = false
                        }
                    }
                    if easierLesson != nil {
                        secondary("Make it easier", icon: "arrow.down.right", identifier: "learn-easier") {
                            showsSteps = false; easier()
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22).frame(maxWidth: .infinity, alignment: .leading)
        .background(TrainingHomeStyle.background(.dark)).foregroundStyle(.white)
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("learn-steps-sheet")
    }

    // MARK: Controls

    /// The one lime thing on the screen.
    private func primaryButton(_ title: String, icon: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 16, weight: .bold))
                Text(title).font(.system(size: 18, weight: .bold))
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .foregroundStyle(TrainingHomeStyle.buttonInk).background(TrainingHomeStyle.lime, in: .rect(cornerRadius: 18))
        }.buttonStyle(.plain).accessibilityIdentifier(identifier)
    }

    private func secondary(_ title: String, icon: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 48).background(.white.opacity(0.07), in: .rect(cornerRadius: 14))
        }.buttonStyle(.plain).accessibilityIdentifier(identifier)
    }

    // MARK: Flow

    /// The nearest easier lesson this device can show.
    private var easierLesson: LearnLesson? {
        var candidate = LearnLesson.lesson(lesson.easierID)
        var seen: Set<String> = [lesson.id]
        while !progress.isReady(candidate) || candidate.level == .fix {
            guard !seen.contains(candidate.id) else { return nil }
            seen.insert(candidate.id)
            candidate = .lesson(candidate.easierID)
        }
        return candidate.id == lesson.id ? nil : candidate
    }

    private func easier() {
        guard let easierLesson else { return }
        lesson = easierLesson
        coach.say("Let's take a smaller step. \(easierLesson.cue)")
    }

    private func startPractice() {
        playing = true
        step = .practice
        coach.start(lesson)
    }

    private func finish(_ result: LearnTryResult) {
        let unlocked = progress.record(lesson, stars: result.stars)
        step = .result(result, unlocked: unlocked?.id)
        playing = true
        switch result.stars {
        case 3: coach.say("Three stars. Brilliant.")
        case 1, 2: coach.say("\(result.stars) \(result.stars == 1 ? "star" : "stars"). Nice work.")
        default: coach.say("Not quite yet. Try again, or make it a little easier.")
        }
    }
}
