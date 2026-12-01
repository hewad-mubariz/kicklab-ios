import SwiftUI

/// One lesson: Watch the coach with the beats lit in time, Try with me on camera,
/// get stars, and Fix it when something goes wrong.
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
    @State private var detailURL: URL?
    @State private var demoPass: DemoPass = .manual
    private enum DemoPass { case fullRep, detailClip, approach, hold, followThrough, manual }
    private var isFirstTouch: Bool { lesson.id == "touch-catch" }
    private var closeUp: Bool { [.approach, .hold, .followThrough].contains(demoPass) }
    private var showingSide: Bool { side || closeUp || demoPass == .detailClip }
    private var showingSlow: Bool { slow || closeUp || demoPass == .detailClip }
    private var speedTitle: String {
        if demoPass == .detailClip { return "¼×" }
        return showingSlow ? "½×" : "1×"
    }
    private var speedLabel: String {
        if demoPass == .detailClip { return "Quarter speed" }
        return showingSlow ? "Half speed" : "Normal speed"
    }
    private var guidingDemo: Bool {
        isFirstTouch && step == .watch && demoPass != .manual && playing && !reduceMotion &&
        scenePhase == .active && !trying && !showsSteps && fix == nil
    }
    @State private var showsSteps = false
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
        /// The player says how many tries worked.
        case ask(LearnTryResult?)
        case result(LearnTryResult, unlocked: String?)
    }

    private var result: LearnTryResult? { if case .result(let result, _) = step { result } else { nil } }
    private var muted: Color { .white.opacity(0.62) }
    private var positionText: String {
        let list = progress.lessons(in: lesson.level)
        let index = (list.firstIndex(of: lesson) ?? 0) + 1
        return "LESSON \(index) OF \(list.count) · \(lesson.level.title.uppercased())"
    }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                stage(top: proxy.safeAreaInsets.top).frame(height: max(300, proxy.size.height * 0.52 + proxy.safeAreaInsets.top))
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
        .sheet(isPresented: $showsSteps) { steps }
        .sheet(item: $fix) { fix in
            LearnFixSheet(selected: fix) { lesson = $0 }
        }
        .fullScreenCover(isPresented: $trying) {
            LearnTryView(lesson: lesson) { result in
                trying = false
                if let result {
                    if isFirstTouch && result.touches > 0 {
                        step = .ask(result)
                        coach.say("Did the ball come back to your hands?")
                    } else { finish(result) }
                }
            } onNoCamera: {
                trying = false
                startPractice()
            } onEasier: {
                trying = false
                easier()
            }
        }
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
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .center)
                .frame(height: 160).allowsHitTesting(false)
            VStack(spacing: 12) {
                toolbar
                HStack {
                    if result == nil {
                        CoachBubble(clock: clock, playing: playing, override: (closeUp || demoPass == .detailClip) ? "Lift the ball straight back toward your hands." : (step == .watch ? nil : coach.caption))
                            .frame(maxWidth: 250, alignment: .leading)
                    }
                    Spacer(minLength: 0)
                }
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

    private var toolbar: some View {
        HStack {
            roundButton(systemImage: "arrow.left", label: "Back to lessons", identifier: "learn-close") {
                coach.pause(); dismiss()
            }
            Spacer()
            Text(positionText).font(.system(size: 10, weight: .heavy, design: .monospaced)).tracking(1.3)
                .padding(.horizontal, 12).padding(.vertical, 8).background(.black.opacity(0.45), in: .capsule)
                .accessibilityIdentifier("learn-lesson-position")
            Spacer()
            roundButton(systemImage: voice ? "speaker.wave.2.fill" : "speaker.slash", label: voice ? "Mute coach" : "Enable coach voice",
                        identifier: "learn-voice", highlighted: voice) {
                voice.toggle(); coach.voiceEnabled = voice
                if voice { coach.say(lesson.cue) }
            }
        }
    }

    private func roundButton(systemImage: String, label: String, identifier: String, highlighted: Bool = false,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage).font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(highlighted ? TrainingHomeStyle.lime : Color.black.opacity(0.45), in: .circle)
                .foregroundStyle(highlighted ? TrainingHomeStyle.buttonInk : .white)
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
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(lesson.title).font(TrainingHomeStyle.display(38, relativeTo: .largeTitle))
                    .accessibilityIdentifier("learn-lesson-title")
                Text(lesson.summary).font(.subheadline).foregroundStyle(muted)
            }
            if demoPass == .detailClip {
                Text("LACES · SLOW REPLAY").font(.caption.weight(.bold)).foregroundStyle(TrainingHomeStyle.lime)
            } else {
                CoachBeatBar(clock: clock, playing: playing)
            }
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    segment("Front", selected: !showingSide) { demoPass = .manual; side = false }
                    segment("Side", selected: showingSide) { demoPass = .manual; side = true }
                }
                .padding(3).background(.white.opacity(0.07), in: .capsule)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(showingSide ? "Side view" : "Front view")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("learn-angle")
                .accessibilityAction { side = !showingSide; demoPass = .manual }
                chip(speedTitle, selected: showingSlow, identifier: "learn-speed", label: speedLabel) {
                    side = showingSide
                    slow = !showingSlow
                    demoPass = .manual
                }
                chip("Steps", selected: false, identifier: "learn-steps", label: "Steps") { showsSteps = true }
                Spacer(minLength: 0)
            }
            primaryButton(lesson.touchesPerTry == nil ? "Practise with me" : "Try with me",
                          icon: lesson.touchesPerTry == nil ? "figure.soccer" : "camera.fill",
                          detail: lesson.touchesPerTry == nil ? "3 TRIES · YOU COUNT" : "3 TRIES · TOUCHES COUNTED",
                          identifier: "learn-practice") {
                demoPass = .manual
                if lesson.touchesPerTry == nil { startPractice() } else { coach.pause(); trying = true }
            }
            HStack(spacing: 10) {
                if let readyFix {
                    secondary("Something went wrong?", icon: "wrench.adjustable", identifier: "learn-fix") {
                        fix = readyFix
                    }
                }
                if easierLesson != nil {
                    secondary("Make it easier", icon: "arrow.down.right", identifier: "learn-easier", action: easier)
                }
            }
            Label(lesson.target, systemImage: "scope").font(.footnote.weight(.medium)).foregroundStyle(TrainingHomeStyle.lime)
        }
    }

    private var practice: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(coach.round == 0 ? "GET READY" : "TRY \(coach.round) OF 3")
                .font(.system(size: 12, weight: .heavy, design: .monospaced)).tracking(1.5).foregroundStyle(TrainingHomeStyle.lime)
                .accessibilityIdentifier("learn-round")
            Text(lesson.target).font(TrainingHomeStyle.display(32, relativeTo: .title))
            Text("Practise at your pace with the coach. The camera is off, so you count your own tries.")
                .font(.subheadline).foregroundStyle(muted)
            primaryButton("Done", icon: "checkmark", detail: nil, identifier: "learn-practice-done") {
                coach.finish(); step = .ask(nil)
            }
        }
    }

    private func ask(_ measured: LearnTryResult?) -> some View {
        let tries = measured?.tries.count ?? 3
        return VStack(alignment: .leading, spacing: 16) {
            Text(isFirstTouch ? "Did it come back to your hands?" : "How many worked?").font(TrainingHomeStyle.display(36, relativeTo: .largeTitle))
            if let measured {
                Text(measured.touches == 1 ? "1 touch counted by the camera." : "\(measured.touches) touches counted by the camera.")
            }
            Text(isFirstTouch ? "Count each try where you touched the ball once and caught it." : "Count a try if you did the whole move: \(lesson.cue.lowercased())")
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

    private var steps: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Three little steps").font(TrainingHomeStyle.display(32, relativeTo: .title)).padding(.top, 24)
            ForEach(Array(lesson.steps.enumerated()), id: \.offset) { index, text in
                HStack(alignment: .top, spacing: 12) {
                    Text("\(index + 1)").font(.system(size: 12, weight: .heavy, design: .monospaced))
                        .frame(width: 28, height: 28).background(TrainingHomeStyle.lime, in: .circle)
                        .foregroundStyle(TrainingHomeStyle.buttonInk)
                    Text(text).font(.system(size: 16)).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                }
            }
            Label(lesson.target, systemImage: "scope").font(.subheadline.weight(.semibold)).foregroundStyle(TrainingHomeStyle.lime)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22).frame(maxWidth: .infinity, alignment: .leading)
        .background(TrainingHomeStyle.background(.dark)).foregroundStyle(.white)
        .presentationDetents([.medium]).presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("learn-steps-sheet")
    }

    // MARK: Controls

    private func segment(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 14, weight: .semibold)).padding(.horizontal, 14).frame(minHeight: 38)
                .background(selected ? Color.white : .clear, in: .capsule)
                .foregroundStyle(selected ? TrainingHomeStyle.buttonInk : .white.opacity(0.75))
        }.buttonStyle(.plain)
    }

    private func chip(_ title: String, selected: Bool, identifier: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 14, weight: .semibold)).padding(.horizontal, 15).frame(minHeight: 44)
                .background(selected ? TrainingHomeStyle.lime : .white.opacity(0.07), in: .capsule)
                .foregroundStyle(selected ? TrainingHomeStyle.buttonInk : .white)
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(identifier)
    }

    private func primaryButton(_ title: String, icon: String, detail: String?, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 15, weight: .bold))
                Text(title).font(.system(size: 18, weight: .bold))
                Spacer()
                if let detail { Text(detail).font(.system(size: 10, weight: .heavy, design: .monospaced)).opacity(0.6) }
            }
            .padding(.horizontal, 20).frame(minHeight: 58)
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
