import QuickLook
import SwiftUI

/// One lesson: watch the coach, take three tries, and see what they earned. While watching,
/// the screen is the coach, the move's steps under him, one spoken line and one button.
/// The camera tries need no taps; the result shows each try and why it earned a star.
struct LearnLessonView: View {
    @State var lesson: LearnLesson
    var guidedLessonID: String?
    var watchOnly = false
    @State private var showingIntro = false
    private var guided: Bool { guidedLessonID == lesson.id && !watchOnly }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var progress = LearnProgress.shared
    @StateObject private var coach = LearningCoach()
    @State private var clock = CoachClock()
    @State private var playing = true
    @State private var slow = false
    @State private var side = false
    @State private var step: Step = .watch
    private enum TrickStage: Int, CaseIterable {
        case laces, lift, bounce, juggle

        var move: CoachMove {
            switch self {
            case .laces: .lacesSlow
            case .lift: .aroundWorldLift
            case .bounce: .bounceAroundWorld
            case .juggle: .aroundTheWorld
            }
        }

        var title: String {
            switch self {
            case .laces: "Start on your laces"
            case .lift: "Brush the lower edge"
            case .bounce: "Bounce and circle"
            case .juggle: "Circle from a juggle"
            }
        }

        var cue: String {
            switch self {
            case .laces: "Start with one steady juggle on your laces."
            case .lift: "Brush up just off centre. Let your foot follow inwards."
            case .bounce: "Let it bounce. Brush up under the edge and circle."
            case .juggle: "Go straight from your juggling touch into the circle."
            }
        }
        var next: Self? { Self(rawValue: rawValue + 1) }
        var previous: Self? { Self(rawValue: rawValue - 1) }
    }
    @State private var trickStage: TrickStage?
    @State private var previewURL: URL?
    @State private var exploring = false
    @State private var needsOpeningCue = true
    @State private var didOpen = false
    /// The foot an other-foot lesson practises, picked before the try.
    @State private var foot: BodySide = .left
    private var practiceFoot: BodySide? { lesson.teachesBothSides ? foot : nil }
    private var coachedLesson: LearnLesson { lesson.coaching(practiceFoot) }
    private var displayedMove: CoachMove { step == .watch ? trickStage?.move ?? coachedLesson.move : coachedLesson.move }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var watching: Bool {
        didOpen && step == .watch && scenePhase == .active && !trying && fix == nil && previewURL == nil
    }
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
        /// The player says how many of their own tries worked.
        case ask
        case result(LearnTryResult, unlocked: String?)
    }

    private var result: LearnTryResult? { if case .result(let result, _) = step { result } else { nil } }
    private var muted: Color { .white.opacity(0.62) }
    /// The coach gets most of the screen while watching; results need more room below.
    private var coachShare: CGFloat {
        switch step {
        case .watch: 0.56
        case .practice: 0.6
        case .ask: 0.46
        case .result: 0.4
        }
    }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                stage(top: proxy.safeAreaInsets.top).frame(height: max(280, proxy.size.height * coachShare + proxy.safeAreaInsets.top))
                    .animation(.smooth(duration: 0.35), value: coachShare)
                ScrollView {
                    panel.padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 16)
                        .frame(maxWidth: 560).frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                actions.padding(.horizontal, 20).padding(.bottom, 8)
                    .frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .ignoresSafeArea(edges: .top)
        }
        .background(TrainingHomeStyle.background(.dark))
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("learn-lesson-screen")
        .onAppear {
            coach.voiceEnabled = voice
            if !didOpen {
                didOpen = true
                applyMove()
                if guided {
                    if progress.hasSeenDemo(for: lesson) { enterGuidedPractice() }
                    else { showingIntro = true }
                }
            }
        }
        .task(id: showingIntro && watching && playing) {
            guard showingIntro, watching, playing else { return }
            do {
                if lesson.move == .touchCatch {
                    // One full Maya cycle at normal speed before replaying the contact slowly.
                    try await Task.sleep(for: .seconds(clock.sheet?.duration ?? 1.9))
                    slow = true
                    try await Task.sleep(for: .seconds(5))
                } else {
                    try await Task.sleep(for: .seconds(7))
                }
                enterGuidedPractice()
            } catch { }
        }
        .task(id: watching && needsOpeningCue) {
            guard watching, needsOpeningCue else { return }
            coach.voiceEnabled = voice
            coach.say(openingCue)
            needsOpeningCue = false
        }
        .onDisappear { coach.pause() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { coach.pause() } }
        .onChange(of: lesson) { _, _ in
            showingIntro = false
            coach.reset(); step = .watch; applyMove()
        }
        .onChange(of: coach.mode) { _, mode in if mode == .reflection, step == .practice { step = .ask } }
        .sheet(item: $fix) { fix in
            LearnFixSheet(selected: fix) { lesson = $0 }
        }
        .fullScreenCover(isPresented: $trying) { cameraTry }
        .quickLookPreview($previewURL)
    }

    private var cameraTry: some View {
        let onEasier: (() -> Void)? = easierLesson == nil ? nil : { easier() }
        let replay: (() -> Void)? = guided ? { replayIntro() } : nil
        return LearnTryView(lesson: coachedLesson, onWatchAgain: replay, onEasier: onEasier, onFinish: { result in
            trying = false
            if let result { finish(result) }
        }, onNoCamera: {
            trying = false
            startPractice()
        })
    }

    private func applyMove() {
        trickStage = nil
        exploring = false
        if lesson.teachesBothSides, let drill = lesson.footDrill {
            // Start on the foot the player hasn't practised yet; left if unsure.
            foot = progress.feetTried(in: drill)?.untriedFoot ?? .left
        }
        beginDemonstration()
        side = lesson.move.opensOnSide
        slow = lesson.move.opensAtHalfSpeed
    }

    private var openingCue: String { trickStage?.cue ?? coachedLesson.cue }

    private func beginDemonstration() {
        clock = CoachClock()
        playing = !reduceMotion
        needsOpeningCue = true
    }

    // MARK: Stage

    private func stage(top: CGFloat) -> some View {
        ZStack(alignment: .top) {
            CoachStageBackdrop.studio
            demonstration.padding(.top, top + 44)
            LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: top + 70).allowsHitTesting(false)
            VStack(spacing: 12) {
                toolbar
                Spacer(minLength: 0)
                if reduceMotion && step == .watch && !exploring {
                    Button { playing.toggle() } label: {
                        Label(CoachSpeech.text(playing ? "Pause" : "Play"), systemImage: playing ? "pause.fill" : "play.fill")
                            .padding(12).background(.black.opacity(0.65), in: .capsule)
                    }.buttonStyle(.plain)
                }
                if let result { stars(result.stars) }
            }
            .padding(.horizontal, 16).padding(.top, top + 6).padding(.bottom, 18)
        }
        .clipped()
    }

    @ViewBuilder
    private var demonstration: some View {
        if trying {
            CoachStageView(move: stageMove, playing: false, thumbnail: true)
        } else {
            let active = playing && previewURL == nil && fix == nil && scenePhase == .active
            let toggle: (() -> Void)? = step == .watch && exploring ? { playing.toggle() } : nil
            CoachStageView(move: stageMove, playing: active, slow: slow, side: side,
                           clock: clock, showsRing: true, onToggle: toggle)
                .id(stageMove)
                .id(exploring)
                .id(modelURL == nil ? ObjectIdentifier(clock) : nil)
        }
    }

    private var stageMove: CoachMove {
        if celebrating { return .celebrate }
        return displayedMove
    }

    private var modelURL: URL? { CoachDemoMedia.available(for: stageMove)?.modelURL }

    /// The celebrate reaction plays after a good try, once it has been filmed.
    private var celebrating: Bool {
        (result?.stars ?? 0) > 0 && CoachDemoMedia.available(for: .celebrate) != nil
    }

    /// Back on the left; speed, angle, 3D and voice as small plain buttons on the right.
    /// A view setting that is on turns white; nothing here is lime.
    private var toolbar: some View {
        HStack(spacing: 8) {
            roundButton(label: learnText("Back to lessons"), identifier: "learn-close") {
                coach.pause(); dismiss()
            } icon: { Image(systemName: "arrow.left") }
            Spacer()
            if exploring && step == .watch, let modelURL {
                roundButton(label: CoachSpeech.text("Back to demo"), identifier: "learn-exit-explore") {
                    exploring = false
                    side = displayedMove.opensOnSide
                    slow = displayedMove.opensAtHalfSpeed
                    playing = !reduceMotion
                } icon: { Image(systemName: "arrow.uturn.backward") }
                roundButton(label: learnText("View in your space"), identifier: "learn-model-ar") {
                    previewURL = modelURL
                    coach.pause()
                } icon: { Image(systemName: "arkit") }
            }
            if showingIntro {
                Button(learnText("Skip")) { enterGuidedPractice() }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .background(.black.opacity(0.4), in: .capsule)
                    .accessibilityIdentifier("learn-demo-skip")
            } else if step == .watch {
                roundButton(label: learnText(slow ? "Half speed" : "Normal speed"), identifier: "learn-speed", selected: slow) {
                    slow.toggle()
                } icon: { Text("½×").font(.system(size: 15, weight: .bold)) }
                roundButton(label: learnText(side ? "Side view" : "Front view"), identifier: "learn-angle", selected: side) {
                    side.toggle()
                } icon: { Image(systemName: "rotate.3d") }
                if !exploring, modelURL != nil {
                    roundButton(label: CoachSpeech.text("Explore in 3D"), identifier: "learn-explore") {
                        exploring = true
                        playing = !reduceMotion
                        clock = CoachClock()
                    } icon: { Image(systemName: "view.3d") }
                }
            }
            roundButton(label: CoachSpeech.text(voice ? "Mute coach" : "Enable coach voice"), identifier: "learn-voice") {
                voice.toggle(); coach.voiceEnabled = voice
                if voice { coach.repeatLastCue() }
            } icon: { Image(systemName: voice ? "speaker.wave.2.fill" : "speaker.slash.fill") }
            .accessibilityValue(coach.speaking ? CoachSpeech.text("Speaking") : "")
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
        .accessibilityLabel(learnText("%d of 3 stars", count))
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
        case .ask: ask
        case .result(let result, let unlocked): resultPanel(result, unlocked: unlocked.map { LearnLesson.lesson($0) })
        }
    }

    /// The one or two buttons pinned under the panel, so the next step is always in reach.
    @ViewBuilder
    private var actions: some View {
        switch step {
        case .watch:
            if showingIntro {
                primaryButton(learnText("Try it"), icon: "play.fill", identifier: "learn-practice", action: enterGuidedPractice)
            } else if lesson.move == .aroundTheWorld {
                trickControls
            } else if !watchOnly {
                primaryButton(learnText(lesson.touchesPerTry == nil ? "My turn" : "My turn · 3 tries"),
                              icon: lesson.touchesPerTry == nil ? "figure.soccer" : "camera.fill",
                              identifier: "learn-practice") {
                    if lesson.touchesPerTry == nil { startPractice() } else { coach.pause(); trying = true }
                }
            }
        case .practice:
            if guided {
                secondary(learnText("Watch again"), icon: "arrow.counterclockwise", identifier: "learn-watch-again", action: replayIntro)
            }
            Button {
                coach.finish(); step = .ask
            } label: {
                Label(learnText("I'm done"), systemImage: "checkmark").font(.system(size: 16, weight: .semibold))
                    .padding(.horizontal, 22).frame(minHeight: 48)
                    .background(.white.opacity(0.1), in: .capsule)
            }
            .buttonStyle(.plain).frame(maxWidth: .infinity)
            .accessibilityIdentifier("learn-practice-done")
        case .ask:
            EmptyView()
        case .result(let result, let unlocked):
            resultActions(result, unlocked: unlocked.map { LearnLesson.lesson($0) })
        }
    }

    private var eyebrow: String {
        if let trickStage { return learnText("STEP %d OF %d", trickStage.rawValue + 1, TrickStage.allCases.count) }
        let list = progress.lessons(in: lesson.level)
        let level = learnText(lesson.level.title).uppercased()
        guard let index = list.firstIndex(of: lesson) else { return level }
        return "\(level) · " + learnText("LESSON %d OF %d", index + 1, list.count)
    }

    private var goalLine: String {
        guard let touches = lesson.touchesPerTry else { return learnText("3 tries · you count them yourself") }
        return touches == 1 ? learnText("Goal: 1 touch in each try · 3 tries") : learnText("Goal: %d touches in each try · 3 tries", touches)
    }

    private var watch: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !reduceMotion && !exploring {
                CoachStepStrip(clock: clock, playing: watching && playing)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(eyebrow).font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1.4).foregroundStyle(muted)
                Text(learnText(trickStage?.title ?? lesson.title)).font(TrainingHomeStyle.display(40, relativeTo: .largeTitle))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("learn-lesson-title")
                HStack(alignment: .top, spacing: 10) {
                    Button { coach.replayCue(openingCue) } label: {
                        Image(systemName: "speaker.wave.2.fill").font(.system(size: 13, weight: .bold))
                            .foregroundStyle(TrainingHomeStyle.lime)
                            .frame(width: 30, height: 30).background(TrainingHomeStyle.lime.opacity(0.14), in: .circle)
                            .frame(width: 44, height: 44, alignment: .topLeading).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(learnText("Hear it again"))
                    .accessibilityIdentifier("learn-replay")
                    .padding(.trailing, -14)
                    Text(CoachSpeech.text(openingCue))
                        .font(.system(size: 18, weight: .semibold)).foregroundStyle(.white.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                        .onTapGesture { coach.replayCue(openingCue) }
                        .accessibilityIdentifier("learn-caption")
                }
                if trickStage == nil && lesson.move != .aroundTheWorld {
                    Label(goalLine, systemImage: "scope").font(.subheadline).foregroundStyle(muted)
                        .accessibilityIdentifier("learn-goal")
                }
            }
            if lesson.teachesBothSides { footPicker }
            if watchOnly {
                Label(learnText("Get a star on the lesson before to try this one."), systemImage: "lock.fill")
                    .font(.subheadline).foregroundStyle(muted)
            }
        }
    }

    /// Other-foot lessons pick the foot before the try. The coach switches feet with the player.
    private var footPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach([BodySide.left, .right], id: \.self) { side in
                    let on = foot == side
                    Button {
                        guard foot != side else { return }
                        withAnimation(.smooth(duration: 0.25)) { foot = side }
                        needsOpeningCue = true
                    } label: {
                        Text(CoachSpeech.text(side == .left ? "Left foot" : "Right foot")).font(.system(size: 16, weight: .bold))
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .foregroundStyle(on ? TrainingHomeStyle.buttonInk : .white)
                            .background(on ? TrainingHomeStyle.lime : .clear, in: .rect(cornerRadius: 12))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("learn-use-\(side.rawValue)")
                }
            }
            .padding(4).background(.white.opacity(0.07), in: .rect(cornerRadius: 16))
            Text(learnText("Pick the foot you use less. The coach switches feet with you.")).font(.footnote).foregroundStyle(muted)
        }
    }

    @ViewBuilder
    private var trickControls: some View {
        VStack(spacing: 8) {
            if let trickStage {
                if let next = trickStage.next {
                    primaryButton(learnText("Next · %@", next.title), icon: "arrow.right", identifier: "learn-trick-next") {
                        showTrickStage(next)
                    }
                } else {
                    primaryButton(learnText("Try it"), icon: "figure.soccer", identifier: "learn-practice", action: startPractice)
                }
                secondary(learnText(trickStage.previous == nil ? "Back to choices" : "Previous step"),
                          icon: "arrow.left", identifier: "learn-trick-back") { showTrickStage(trickStage.previous) }
            } else {
                primaryButton(CoachSpeech.text("Teach me"), icon: "play.fill", identifier: "learn-trick-teach") { showTrickStage(.laces) }
                secondary(CoachSpeech.text("I can do it"), icon: "figure.soccer", identifier: "learn-trick-try", action: startPractice)
            }
        }
    }

    private func showTrickStage(_ stage: TrickStage?) {
        trickStage = stage
        side = stage?.move.opensOnSide ?? false
        slow = true
        exploring = false
        beginDemonstration()
    }

    private var practice: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(coach.round == 0 ? learnText("GET READY") : learnText("TRY %d OF 3", coach.round))
                .font(.system(size: 12, weight: .heavy, design: .monospaced)).tracking(1.5).foregroundStyle(muted)
                .accessibilityIdentifier("learn-round")
            Text(coach.caption).font(TrainingHomeStyle.display(32, relativeTo: .title))
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity).animation(.easeOut(duration: 0.2), value: coach.caption)
                .accessibilityIdentifier("learn-caption")
            Text(learnText("Camera off. Count your own tries.")).font(.subheadline).foregroundStyle(muted)
        }
    }

    /// Without the camera the player says how many of the three tries worked.
    private var ask: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(learnText("How many worked?")).font(TrainingHomeStyle.display(36, relativeTo: .largeTitle))
            Text(learnText("Count a try if you did the whole move: %@", coachedLesson.cue))
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                ForEach(0...3, id: \.self) { value in
                    Button { finish(.selfCheck(caught: value)) } label: {
                        VStack(spacing: 2) {
                            Text("\(value)").font(TrainingHomeStyle.display(36, relativeTo: .title))
                            Text(learnText("OF 3")).font(.system(size: 9, weight: .heavy, design: .monospaced)).opacity(0.6)
                        }
                        .frame(maxWidth: .infinity, minHeight: 74)
                        .background(value == 3 ? TrainingHomeStyle.lime : .white.opacity(0.08), in: .rect(cornerRadius: 16))
                        .foregroundStyle(value == 3 ? TrainingHomeStyle.buttonInk : .white)
                    }.buttonStyle(.plain).accessibilityIdentifier("learn-caught-\(value)")
                }
            }
        }
    }

    // MARK: Result

    private func resultPanel(_ result: LearnTryResult, unlocked: LearnLesson?) -> some View {
        let sawNothing = !result.selfReported && result.touches == 0
        let goal = max(1, result.goal)
        return VStack(alignment: .leading, spacing: 12) {
            Text(result.stars == 0 ? learnText("NOT YET · 0 STARS")
                 : (result.stars == 1 ? learnText("LESSON DONE · 1 STAR") : learnText("LESSON DONE · %d STARS", result.stars)))
                .font(.system(size: 12, weight: .heavy, design: .monospaced)).tracking(1.5)
                .foregroundStyle(result.stars > 0 ? TrainingHomeStyle.lime : muted)
            Text(headline(result)).font(TrainingHomeStyle.display(38, relativeTo: .largeTitle))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("learn-result-title")
            if sawNothing {
                Text(learnText("The camera didn't count any touches. Check that your feet and the ball are in the picture."))
                    .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                Button { step = .ask } label: {
                    Text(learnText("Count them myself")).font(.subheadline.weight(.semibold)).underline().foregroundStyle(.white.opacity(0.8))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain).accessibilityIdentifier("learn-count-myself")
            } else {
                HStack(spacing: 8) {
                    ForEach(Array(result.tries.prefix(3).enumerated()), id: \.offset) { index, touches in
                        tryTile(index: index, touches: touches, hit: result.selfReported ? touches > 0 : result.hit(index),
                                miss: result.miss(index), selfReported: result.selfReported)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("learn-result")
                Text(result.selfReported ? learnText("You get a star for every try that worked.")
                     : (goal == 1 ? learnText("You get a star for every try that reaches the goal of 1 touch.")
                        : learnText("You get a star for every try that reaches the goal of %d touches.", goal)))
                    .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            }
            if result.stars == 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text(learnText("TRY THIS")).font(.system(size: 10, weight: .heavy, design: .monospaced)).tracking(1.3)
                        .foregroundStyle(TrainingHomeStyle.lime)
                    Text(CoachSpeech.text(tip)).font(.system(size: 16, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    if readyFix != nil {
                        Button { fix = readyFix } label: {
                            Text(learnText("What went wrong?")).font(.subheadline.weight(.semibold)).underline().foregroundStyle(muted)
                                .frame(minHeight: 36)
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("learn-fix")
                    }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(0.06), in: .rect(cornerRadius: 18))
            }
            if let shown = nextShown(result, unlocked: unlocked) {
                Button { lesson = shown } label: {
                    HStack(spacing: 12) {
                        CoachStageView(move: progress.previewMove(for: shown), playing: false, thumbnail: true)
                            .frame(width: 46, height: 60).clipShape(.rect(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(learnText(unlocked == nil ? "UP NEXT" : "UNLOCKED")).font(.system(size: 10, weight: .heavy, design: .monospaced))
                                .tracking(1.3).foregroundStyle(TrainingHomeStyle.lime)
                            Text(learnText(shown.title)).font(.system(size: 17, weight: .bold))
                        }
                        Spacer()
                        Image(systemName: "arrow.right").font(.system(size: 16, weight: .bold))
                    }
                    .padding(12).background(.white.opacity(0.06), in: .rect(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(TrainingHomeStyle.lime.opacity(0.4)))
                }.buttonStyle(.plain).accessibilityIdentifier("learn-next")
            }
        }
    }

    private func headline(_ result: LearnTryResult) -> String {
        guard result.stars > 0 else { return learnText("Not yet. That's normal.") }
        let tries = max(result.stars, min(3, result.tries.count))
        return learnText(result.selfReported ? "%d of %d tries worked." : "%d of %d tries hit the goal.", result.stars, tries)
    }

    /// The lesson's own tip for a try that didn't work.
    private var tip: String {
        coachedLesson.practiceCues.dropFirst().first ?? coachedLesson.steps.last ?? coachedLesson.cue
    }

    private func tryTile(index: Int, touches: Int, hit: Bool, miss: LearnTryMiss?, selfReported: Bool) -> some View {
        let counted: String = selfReported ? learnText(hit ? "Worked" : "Not yet")
            : "\(touches) " + learnText(touches == 1 ? "touch" : "touches")
        let why: String = miss.map { ", " + learnText($0.label) } ?? ""
        let spoken: String = learnText("TRY %d", index + 1) + ": " + counted + why + (hit ? " ✓" : "")
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(learnText("TRY %d", index + 1)).font(.system(size: 10, weight: .heavy, design: .monospaced)).tracking(1.2).foregroundStyle(muted)
                Spacer()
                Image(systemName: hit ? "checkmark" : "xmark").font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(hit ? TrainingHomeStyle.lime : muted)
            }
            Spacer(minLength: 4)
            if selfReported {
                Text(learnText(hit ? "Worked" : "Not yet")).font(.system(size: 16, weight: .bold)).foregroundStyle(hit ? .white : muted)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(touches)").font(TrainingHomeStyle.display(32, relativeTo: .title)).foregroundStyle(hit ? .white : muted)
                    Text(learnText(touches == 1 ? "touch" : "touches")).font(.caption).foregroundStyle(muted)
                }
                if let miss {
                    Text(learnText(miss.label).uppercased()).font(.system(size: 9, weight: .heavy, design: .monospaced)).tracking(1)
                        .foregroundStyle(.orange).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
        .background(.white.opacity(0.06), in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(hit ? TrainingHomeStyle.lime.opacity(0.55) : .white.opacity(0.1), lineWidth: 1.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func nextShown(_ result: LearnTryResult, unlocked: LearnLesson?) -> LearnLesson? {
        let next = progress.lesson(after: lesson)
        guard let shown = unlocked ?? (result.stars > 0 ? next : nil), progress.isUnlocked(shown) else { return nil }
        return shown
    }

    @ViewBuilder
    private func resultActions(_ result: LearnTryResult, unlocked: LearnLesson?) -> some View {
        if result.stars > 0 {
            HStack(spacing: 10) {
                compact(learnText("Again"), icon: "arrow.counterclockwise", identifier: "learn-again") {
                    step = .watch; applyMove()
                }
                if let shown = nextShown(result, unlocked: unlocked) {
                    primaryButton(learnText("Next lesson"), icon: "arrow.right", identifier: "learn-continue") { lesson = shown }
                } else {
                    primaryButton(learnText("Done"), icon: "checkmark", identifier: "learn-done") { coach.pause(); dismiss() }
                }
            }
        } else {
            HStack(spacing: 10) {
                if easierLesson != nil || lesson.move == .aroundTheWorld {
                    compact(learnText("Make it easier"), icon: nil, identifier: "learn-easier", action: easier)
                }
                primaryButton(learnText("Try again"), icon: "arrow.counterclockwise", identifier: "learn-try-again", action: tryAgain)
            }
        }
    }

    // MARK: Controls

    /// The one lime thing on the screen.
    private func primaryButton(_ title: String, icon: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 16, weight: .bold))
                Text(title).font(.system(size: 18, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .foregroundStyle(TrainingHomeStyle.buttonInk).background(TrainingHomeStyle.lime, in: .rect(cornerRadius: 18))
        }.buttonStyle(SessionPressStyle(scale: 0.98)).accessibilityIdentifier(identifier)
    }

    private func secondary(_ title: String, icon: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 48).background(.white.opacity(0.07), in: .rect(cornerRadius: 14))
        }.buttonStyle(.plain).accessibilityIdentifier(identifier)
    }

    /// A quiet button beside the lime one.
    private func compact(_ title: String, icon: String?, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon).font(.system(size: 14, weight: .bold)) }
                Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 16).frame(minHeight: 58)
            .background(.white.opacity(0.08), in: .rect(cornerRadius: 18))
        }.buttonStyle(SessionPressStyle(scale: 0.98)).fixedSize(horizontal: true, vertical: false).accessibilityIdentifier(identifier)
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
        if lesson.move == .aroundTheWorld {
            step = .watch
            showTrickStage(.laces)
            return
        }
        guard let easierLesson else { return }
        lesson = easierLesson
    }

    /// Straight back to the tries, on the same foot.
    private func tryAgain() {
        step = .watch
        if lesson.touchesPerTry == nil || lesson.move == .aroundTheWorld {
            startPractice()
        } else {
            coach.pause()
            trying = true
        }
    }

    private func replayIntro() {
        trying = false
        coach.pause()
        step = .watch
        beginDemonstration()
        slow = lesson.move.opensAtHalfSpeed
        showingIntro = true
    }

    private func enterGuidedPractice() {
        showingIntro = false
        needsOpeningCue = false
        progress.markDemoSeen(for: lesson)
        slow = lesson.move.opensAtHalfSpeed
        tryAgain()
    }

    private func startPractice() {
        trickStage = nil
        exploring = false
        playing = true
        step = .practice
        coach.start(coachedLesson)
    }

    private func finish(_ result: LearnTryResult) {
        if lesson.teachesBothSides, let drill = lesson.footDrill, let side = practiceFoot,
           let feet = PractisedFeet(rawValue: side.rawValue) {
            progress.setFeetTried(feet.including(progress.feetTried(in: drill)), in: drill)
        }
        let unlocked = progress.record(lesson, stars: result.stars)
        step = .result(result, unlocked: unlocked?.id)
        playing = true
        switch result.stars {
        case 3: coach.say("Three stars. Brilliant.")
        case 1: coach.say("One star. Nice work.")
        case 2: coach.say("Two stars. Nice work.")
        default: coach.say("Not quite yet. Try again, or make it a little easier.")
        }
    }
}

/// The move's moments under the coach, such as Drop · Touch · Catch, with the one he is
/// doing now lit. It replaces the separate How it works page.
struct CoachStepStrip: View {
    @ObservedObject var clock: CoachClock
    let playing: Bool

    private static func label(_ chip: String) -> String {
        if let number = Int(chip) { return learnText("Touch %d", number) }
        // "Touch" would clash with the unit word in the strings catalog; the step is the lift.
        return learnText(chip == "TOUCH" ? "Lift" : chip.capitalized)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15, paused: !playing)) { context in
            let sheet = clock.sheet
            let chips = sheet?.chips ?? []
            let current = sheet.flatMap { sheet in sheet.spokenBeat(at: clock.time(at: context.date)).map { sheet.beats[$0].chip } }
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(chips.enumerated()), id: \.offset) { index, chip in
                    let lit = index == current
                    let done = current.map { index < $0 } ?? false
                    VStack(alignment: .leading, spacing: 6) {
                        Capsule().fill(lit ? TrainingHomeStyle.lime : (done ? Color.white.opacity(0.85) : Color.white.opacity(0.18)))
                            .frame(height: 4)
                        Text(Self.label(chip)).font(.system(size: 13, weight: lit ? .bold : .semibold))
                            .foregroundStyle(lit ? TrainingHomeStyle.lime : (done ? Color.white : Color.white.opacity(0.55)))
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(minHeight: chips.count > 1 ? 26 : 0)
            .opacity(chips.count > 1 ? 1 : 0)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(chips.map(Self.label).joined(separator: ", "))
        }
        .accessibilityIdentifier("learn-steps")
    }
}
