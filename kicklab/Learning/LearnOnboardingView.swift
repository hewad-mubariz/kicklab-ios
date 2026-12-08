import SwiftUI

/// Learn's words in the app's language, from the CoachSpeech table, falling back to English.
/// Numbers pass through; a String argument is translated too, so pass only strings with their own entry.
func learnText(_ key: String, _ arguments: CVarArg...) -> String {
    CoachSpeech.text(key, arguments: arguments)
}

extension LearnLevel {
    /// The move the coach performs to show what this level looks like.
    var signatureMove: CoachMove {
        switch self {
        case .starter: .touchCatch
        case .builder: .twoTouchCatch
        case .player: .lowTouches
        case .skilled: .aroundTheWorld
        case .freestyle: .footStall
        case .fix: .touchCatch
        }
    }

    /// The line under the coach while he shows the level.
    var looksLike: String {
        switch self {
        case .starter: "Starter looks like this: one touch with your laces, then catch."
        case .builder: "Builder looks like this: two touches, then catch. Then a short run."
        case .player: "Player looks like this: low, steady touches on both feet."
        case .skilled: "Skilled looks like this: walk with the ball, then Around the World."
        case .freestyle: "Freestyle looks like this: stalls, flicks and crossovers."
        case .fix: ""
        }
    }

    /// The step on the welcome screen's journey from first touch to tricks.
    var journeyName: String {
        switch self {
        case .starter: "First touch"
        case .builder: "Two touches"
        case .player: "Low, steady touches"
        case .skilled: "Around the World"
        case .freestyle: "Tricks"
        case .fix: ""
        }
    }

    /// Touches in a row, as the level question shows them. The top level shown is open-ended.
    func range(isTop: Bool) -> String {
        switch self {
        case .starter: "0"
        case .builder: isTop ? "1+" : "1–4"
        case .player: isTop ? "5+" : "5–19"
        case .skilled: isTop ? "20+" : "20–49"
        case .freestyle: "50+"
        case .fix: ""
        }
    }
}

extension LearnProgress {
    /// The level's own move when this device can show it, otherwise its first lesson's.
    func showcaseMove(for level: LearnLevel) -> CoachMove {
        let move = level.signatureMove
        if CoachDemoMedia.available(for: move) != nil || move.motion != nil { return move }
        return lessons(in: level).first.map(previewMove(for:)) ?? .touchCatch
    }
}

/// The coach on a dark stage that fades into the page below it. The same 3D view stays up while
/// the move changes; the coach dips and pops back as the next move loads.
private struct LearnShowcaseStage: View {
    let move: CoachMove
    let playing: Bool
    let height: CGFloat
    let top: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            CoachStageView(move: move, playing: playing)
                .keyframeAnimator(initialValue: CGFloat(0), trigger: move) { content, dip in
                    content.offset(y: reduceMotion ? 0 : dip)
                } keyframes: { _ in
                    CubicKeyframe(14, duration: 0.12)
                    SpringKeyframe(0, duration: 0.5, spring: .bouncy(duration: 0.5, extraBounce: 0.22))
                }
                .padding(.top, top + 30)
            LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: top + 80).allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(CoachStageBackdrop.studio)
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [.clear, TrainingHomeStyle.background(.dark)], startPoint: .top, endPoint: .bottom)
                .frame(height: 120).allowsHitTesting(false)
        }
        .clipped()
    }
}

/// The ball that drops onto the first step of the welcome journey, hops along every step to the
/// last one, then bounces home to the first. Steps are evenly spaced across `width`.
private struct JourneyBall: View {
    let steps: Int
    let width: CGFloat
    let play: Bool
    @State private var image: CGImage?

    private struct Hop {
        /// Which step the ball is over, as a fraction of steps (0 is the first).
        var step: CGFloat = 0
        /// Height above the top of the cards, in points (negative is up).
        var lift: CGFloat = -8
        var squash: CGFloat = 1
        var spin: Double = 0
        var opacity: Double = 1
    }

    var body: some View {
        let last = CGFloat(max(0, steps - 1))
        let slot = width / CGFloat(max(1, steps))
        ball
            .keyframeAnimator(initialValue: Hop(), trigger: play) { content, hop in
                content
                    .rotationEffect(.degrees(hop.spin))
                    .scaleEffect(x: 2 - hop.squash, y: hop.squash, anchor: .bottom)
                    .opacity(play ? hop.opacity : 0)
                    .position(x: (hop.step + 0.5) * slot, y: hop.lift)
            } keyframes: { _ in
                let hopTime = 0.34
                // Three hops reach the last of four steps; with fewer steps the ball hops on the spot.
                KeyframeTrack(\.step) {
                    LinearKeyframe(0, duration: 1.05)
                    LinearKeyframe(min(1, last), duration: hopTime)
                    LinearKeyframe(min(2, last), duration: hopTime)
                    LinearKeyframe(min(3, last), duration: hopTime)
                    LinearKeyframe(last, duration: 0.25)
                    LinearKeyframe(0, duration: 0.6)
                }
                KeyframeTrack(\.lift) {
                    MoveKeyframe(-96)
                    LinearKeyframe(-96, duration: 0.45)
                    CubicKeyframe(-8, duration: 0.32)
                    CubicKeyframe(-24, duration: 0.14)
                    CubicKeyframe(-8, duration: 0.14)
                    CubicKeyframe(-40, duration: hopTime / 2)
                    CubicKeyframe(-8, duration: hopTime / 2)
                    CubicKeyframe(-40, duration: hopTime / 2)
                    CubicKeyframe(-8, duration: hopTime / 2)
                    CubicKeyframe(-40, duration: hopTime / 2)
                    CubicKeyframe(-8, duration: hopTime / 2)
                    LinearKeyframe(-8, duration: 0.25)
                    CubicKeyframe(-74, duration: 0.3)
                    CubicKeyframe(-8, duration: 0.3)
                    CubicKeyframe(-17, duration: 0.12)
                    CubicKeyframe(-8, duration: 0.12)
                }
                KeyframeTrack(\.squash) {
                    LinearKeyframe(1, duration: 0.77)
                    LinearKeyframe(0.7, duration: 0.04)
                    SpringKeyframe(1, duration: 0.24, spring: .bouncy)
                    LinearKeyframe(1, duration: 3 * hopTime + 0.81)
                    LinearKeyframe(0.72, duration: 0.04)
                    SpringKeyframe(1, duration: 0.26, spring: .bouncy)
                }
                KeyframeTrack(\.spin) {
                    MoveKeyframe(-40)
                    LinearKeyframe(-40, duration: 0.45)
                    LinearKeyframe(680, duration: 2.6)
                    SpringKeyframe(720, duration: 0.4)
                }
                KeyframeTrack(\.opacity) {
                    MoveKeyframe(0)
                    LinearKeyframe(0, duration: 0.45)
                    LinearKeyframe(1, duration: 0.12)
                }
            }
            .frame(width: width, height: 1, alignment: .topLeading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task { image = await HomeBallArt.loadClassic().first }
    }

    @ViewBuilder private var ball: some View {
        if let image {
            Image(decorative: image, scale: 1).resizable().frame(width: 18, height: 18)
        } else {
            Circle().fill(.white).frame(width: 18, height: 18)
        }
    }
}

private func learnPrimaryButton(_ title: String, icon: String? = nil, trailingArrow: Bool = false, identifier: String,
                                action: @escaping () -> Void) -> some View {
    Button(action: action) {
        HStack(spacing: 10) {
            if let icon { Image(systemName: icon).font(.system(size: 16, weight: .bold)) }
            Text(title).font(.system(size: 18, weight: .bold))
            if trailingArrow { Image(systemName: "arrow.right").font(.system(size: 16, weight: .bold)) }
        }
        .frame(maxWidth: .infinity, minHeight: 58)
        .foregroundStyle(TrainingHomeStyle.buttonInk)
        .background(TrainingHomeStyle.lime, in: .rect(cornerRadius: 18))
    }
    .buttonStyle(SessionPressStyle(scale: 0.98))
    .accessibilityIdentifier(identifier)
}

private func learnRoundBack(label: String = "Back", identifier: String, icon: String = "arrow.left",
                            action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: icon).font(.system(size: 16, weight: .semibold))
            .frame(width: 44, height: 44)
            .background(.black.opacity(0.4), in: .circle)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
    .accessibilityIdentifier(identifier)
}

private func learnMono(_ text: String, size: CGFloat = 11) -> Text {
    Text(text.uppercased()).font(.system(size: size, weight: .heavy, design: .monospaced)).tracking(1.4)
}

/// First open of Learn, shown in place of the tab: the coach shows where Learn goes, one question
/// picks the level while he acts out each answer, then only that level's lessons appear.
/// The coach stays on stage the whole way; each page arrives with a short, playful choreography.
struct LearnOnboardingView: View {
    /// The level to save, and whether to open its first lesson straight away.
    let onFinish: (LearnLevel, Bool) -> Void
    let onSkip: () -> Void
    @ObservedObject private var progress = LearnProgress.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Page: Int { case welcome, level, path }
    @State private var page: Page = .welcome
    /// Which way the newest page came from, so it slides in from that side.
    @State private var forward = true
    @State private var choice: LearnLevel = .starter
    @State private var picks = 0
    /// What the 30-second test measured, saved as is even when that level has no lessons yet.
    @State private var measured: LearnLevel?
    @State private var testing = false
    /// Pages whose arrival has played. Coming back to a page, or to the tab, shows it as it was.
    @State private var arrived: Set<Page> = []
    @State private var journeyWidth: CGFloat = 340

    private var levels: [LearnLevel] { progress.availableLevels }
    private var muted: Color { TrainingHomeStyle.muted(.dark) }

    private var stageMove: CoachMove {
        switch page {
        case .welcome: progress.showcaseMove(for: levels.last ?? .skilled)
        case .level: progress.showcaseMove(for: choice)
        case .path: progress.lessons(in: choice).first.map(progress.previewMove(for:)) ?? progress.showcaseMove(for: choice)
        }
    }

    private var pageTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(insertion: .offset(x: forward ? 56 : -56).combined(with: .opacity),
                           removal: .opacity.combined(with: .scale(scale: 0.96)))
    }

    var body: some View {
        GeometryReader { proxy in
            let top = proxy.safeAreaInsets.top
            VStack(spacing: 0) {
                LearnShowcaseStage(move: stageMove, playing: !reduceMotion && !testing,
                                   height: proxy.size.height * 0.4 + top, top: top)
                    .overlay(alignment: .topLeading) {
                        cornerButton.padding(.leading, 16).padding(.top, top + 6)
                    }
                    .overlay(alignment: .bottomLeading) {
                        if page == .level { levelCaption.transition(.opacity.combined(with: .offset(y: 10))) }
                    }
                ZStack {
                    switch page {
                    case .welcome: welcome.transition(pageTransition)
                    case .level: levelPage.transition(pageTransition)
                    case .path: pathPage.transition(pageTransition)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .ignoresSafeArea(edges: .top)
        }
        .background(TrainingHomeStyle.background(.dark).ignoresSafeArea())
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .sensoryFeedback(.impact(weight: .light), trigger: page)
        .sensoryFeedback(.selection, trigger: picks)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("learn-placement")
        .fullScreenCover(isPresented: $testing) {
            LearnLevelTestView { level in
                testing = false
                measured = level
                choice = progress.visibleLevel(for: level)
                go(.path)
            } onCancel: {
                testing = false
            }
        }
    }

    private func go(_ next: Page) {
        forward = next.rawValue > page.rawValue
        withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .spring(response: 0.48, dampingFraction: 0.8)) { page = next }
    }

    private func arrive(_ shown: Page) {
        guard !arrived.contains(shown) else { return }
        arrived.insert(shown)
    }

    @ViewBuilder private var cornerButton: some View {
        if page == .welcome {
            learnRoundBack(label: learnText("Not now"), identifier: "learn-onboarding-close", icon: "xmark", action: onSkip)
                .transition(.scale.combined(with: .opacity))
        } else {
            learnRoundBack(identifier: "learn-onboarding-back") { go(page == .path ? .level : .welcome) }
                .transition(.scale.combined(with: .opacity))
        }
    }

    // MARK: Welcome

    private var welcome: some View {
        let shown = arrived.contains(.welcome)
        return VStack(alignment: .leading, spacing: 16) {
            journey(shown: shown)
            Text(learnText("First touch to\nAround the World."))
                .font(TrainingHomeStyle.display(46, relativeTo: .largeTitle))
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .sessionEntrance(shown, order: 6)
            Text(learnText("Your coach shows every move. You try it, and the camera counts your touches."))
                .font(.system(size: 16)).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                .sessionEntrance(shown, order: 8)
            Spacer(minLength: 0)
            learnPrimaryButton(learnText("Let's start"), trailingArrow: true, identifier: "learn-onboarding-start") { go(.level) }
                .sessionEntrance(shown, order: 11, offset: 26, scale: 0.9)
        }
        .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 12)
        .frame(maxWidth: 560).frame(maxWidth: .infinity)
        .onAppear { arrive(.welcome) }
    }

    private func journey(shown: Bool) -> some View {
        let steps = Array(levels.prefix(4))
        return HStack(alignment: .top, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.element) { index, level in
                VStack(spacing: 6) {
                    CoachStageView(move: progress.showcaseMove(for: level), playing: false, thumbnail: true)
                        .frame(width: 66, height: 84).clipShape(.rect(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(index == 0 ? TrainingHomeStyle.lime : .white.opacity(0.14), lineWidth: index == 0 ? 2 : 1))
                    Text(learnText(level.journeyName)).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(index == 0 ? .white : muted)
                        .multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
                }
                .frame(maxWidth: .infinity)
                .sessionEntrance(shown, order: index, offset: 18, scale: 0.6)
            }
        }
        .overlay(alignment: .topLeading) {
            // Chevrons sit on the gaps between the evenly spaced steps.
            ZStack(alignment: .topLeading) {
                ForEach(1..<max(1, steps.count), id: \.self) { gap in
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(muted)
                        .position(x: CGFloat(gap) * journeyWidth / CGFloat(steps.count), y: 42)
                        .sessionEntrance(shown, order: gap + 2)
                }
            }
            .frame(width: journeyWidth, height: 84, alignment: .topLeading)
            .allowsHitTesting(false)
        }
        .overlay(alignment: .topLeading) {
            JourneyBall(steps: steps.count, width: journeyWidth, play: shown && !reduceMotion)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { journeyWidth = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(steps.map { learnText($0.journeyName) }.joined(separator: ", "))
    }

    // MARK: Level

    private var levelCaption: some View {
        VStack(alignment: .leading, spacing: 8) {
            learnMono("LV \(choice.number ?? 1) · \(CoachSpeech.text(choice.title))")
                .padding(.horizontal, 11).padding(.vertical, 6)
                .background(TrainingHomeStyle.lime, in: .capsule).foregroundStyle(TrainingHomeStyle.buttonInk)
                .id(choice)
                .transition(reduceMotion ? .opacity : .push(from: .bottom).combined(with: .opacity))
            Text(learnText(choice.looksLike)).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
                .id("looks-\(choice.id)")
                .transition(.opacity.combined(with: .offset(y: 6)))
        }
        .padding(.horizontal, 24).padding(.bottom, 4)
        .animation(.bouncy(duration: 0.4, extraBounce: 0.12), value: choice)
    }

    private var levelPage: some View {
        let shown = arrived.contains(.level)
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(learnText("How many can you juggle in a row?"))
                        .font(TrainingHomeStyle.display(34, relativeTo: .title))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .sessionEntrance(shown, order: 0)
                    VStack(spacing: 8) {
                        ForEach(Array(levels.enumerated()), id: \.element) { index, level in
                            levelRow(level).sessionEntrance(shown, order: index + 2, offset: 26, scale: 0.94)
                        }
                    }
                }
                .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 8)
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 2) {
                learnPrimaryButton(learnText("That's me · %@", choice.title), identifier: "learn-place-confirm") {
                    measured = nil
                    go(.path)
                }
                .animation(.snappy(duration: 0.25), value: choice)
                Button { testing = true } label: {
                    Label(learnText("Not sure? Juggle for 30 s and the camera picks."), systemImage: "camera.viewfinder")
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(muted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("learn-place-test")
            }
            .padding(.horizontal, 24).padding(.bottom, 6)
            .frame(maxWidth: 560).frame(maxWidth: .infinity)
            .sessionEntrance(shown, order: levels.count + 3, offset: 20)
        }
        .onAppear { arrive(.level) }
    }

    private func levelRow(_ level: LearnLevel) -> some View {
        let on = level == choice
        return Button {
            guard level != choice else { return }
            picks += 1
            withAnimation(.bouncy(duration: 0.35, extraBounce: 0.2)) { choice = level }
        } label: {
            HStack(spacing: 12) {
                Text(level.range(isTop: level == levels.last))
                    .font(TrainingHomeStyle.display(28, relativeTo: .title2))
                    .foregroundStyle(on ? TrainingHomeStyle.lime : .white)
                    .frame(width: 54, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(CoachSpeech.text(level.title)).font(.system(size: 16, weight: .bold))
                    Text(CoachSpeech.text(progress.placementAnswer(for: level)))
                        .font(.system(size: 13)).foregroundStyle(muted)
                }
                Spacer(minLength: 0)
                ZStack {
                    Circle().strokeBorder(on ? TrainingHomeStyle.lime : TrainingHomeStyle.line(.dark), lineWidth: 2)
                    if on {
                        Circle().fill(TrainingHomeStyle.lime).frame(width: 10, height: 10)
                            .transition(.scale(scale: 0.1).combined(with: .opacity))
                    }
                }
                .frame(width: 22, height: 22)
            }
            .padding(.horizontal, 14).frame(minHeight: 56)
            .background(on ? TrainingHomeStyle.lime.opacity(0.08) : TrainingHomeStyle.panel(.dark), in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .strokeBorder(on ? TrainingHomeStyle.lime : TrainingHomeStyle.line(.dark), lineWidth: 1.5))
            .keyframeAnimator(initialValue: CGFloat(1), trigger: on) { content, scale in
                content.scaleEffect(reduceMotion ? 1 : scale)
            } keyframes: { _ in
                // The picked row gives a small happy bounce; the one let go just settles.
                CubicKeyframe(on ? 1.035 : 1, duration: 0.12)
                SpringKeyframe(1, duration: 0.35, spring: .bouncy(duration: 0.35, extraBounce: 0.3))
            }
            .contentShape(.rect)
        }
        .buttonStyle(SessionPressStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("learn-place-\(level.id)")
    }

    // MARK: Path

    private var pathPage: some View {
        let shown = arrived.contains(.path)
        let lessons = progress.lessons(in: choice)
        let rows = Array(lessons.prefix(4))
        let nextLevel = levels.first { ($0.number ?? 0) > (choice.number ?? 0) }
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        learnMono(learnText("Your path · %@", choice.title)).foregroundStyle(TrainingHomeStyle.lime)
                        Text(lessons.count == 1 ? learnText("One lesson to start.") : learnText("%d lessons. One at a time.", lessons.count))
                            .font(TrainingHomeStyle.display(38, relativeTo: .largeTitle))
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("learn-path-title")
                    }
                    .sessionEntrance(shown, order: 0)
                    ZStack(alignment: .topLeading) {
                        if rows.count + (nextLevel == nil ? 0 : 1) > 1 {
                            // The path draws itself down; each lesson pops in as the line reaches it.
                            Rectangle().fill(TrainingHomeStyle.line(.dark)).frame(width: 2)
                                .scaleEffect(x: 1, y: shown || reduceMotion ? 1 : 0, anchor: .top)
                                .animation(.easeOut(duration: 0.7).delay(0.12), value: shown)
                                .padding(.leading, 25).padding(.vertical, 34)
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, lesson in
                                pathRow(lesson, index: index)
                                    .sessionEntrance(shown, order: 2 + index * 3, offset: 14, scale: 0.85)
                            }
                            if lessons.count > rows.count {
                                Text(learnText("+ %d more", lessons.count - rows.count)).font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(muted).padding(.leading, 68)
                                    .sessionEntrance(shown, order: 2 + rows.count * 3)
                            }
                            if let nextLevel, let teaser = progress.lessons(in: nextLevel).first {
                                HStack(spacing: 16) {
                                    CoachStageView(move: progress.previewMove(for: teaser), playing: false, thumbnail: true)
                                        .frame(width: 52, height: 68).clipShape(.rect(cornerRadius: 12)).opacity(0.3)
                                    VStack(alignment: .leading, spacing: 3) {
                                        learnMono(learnText("Then · %@", nextLevel.title), size: 10).foregroundStyle(muted)
                                        Text(learnText(teaser.title)).font(.system(size: 17, weight: .bold)).foregroundStyle(muted)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                                .sessionEntrance(shown, order: 3 + rows.count * 3)
                            }
                        }
                    }
                }
                .padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 12)
                .frame(maxWidth: 560).frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 2) {
                learnPrimaryButton(learnText("Start lesson 1"), icon: "play.fill", identifier: "learn-path-start") {
                    onFinish(measured ?? choice, true)
                }
                Button { onFinish(measured ?? choice, false) } label: {
                    Text(learnText("Look around first")).font(.system(size: 14, weight: .semibold)).foregroundStyle(muted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("learn-path-browse")
            }
            .padding(.horizontal, 24).padding(.bottom, 6)
            .frame(maxWidth: 560).frame(maxWidth: .infinity)
            .sessionEntrance(shown, order: 5 + rows.count * 3, offset: 22, scale: 0.92)
        }
        .onAppear { arrive(.path) }
    }

    private func pathRow(_ lesson: LearnLesson, index: Int) -> some View {
        let open = index == 0 || progress.isUnlocked(lesson)
        return HStack(spacing: 16) {
            ZStack {
                CoachStageView(move: progress.previewMove(for: lesson), playing: false, thumbnail: true)
                    .opacity(open ? 1 : 0.45)
                if !open { Image(systemName: "lock.fill").font(.system(size: 15, weight: .bold)) }
            }
            .frame(width: 52, height: 68).clipShape(.rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(index == 0 ? TrainingHomeStyle.lime : .clear, lineWidth: 2))
            .background {
                // A soft ring keeps breathing around the first lesson: start here.
                if index == 0 && !reduceMotion {
                    RoundedRectangle(cornerRadius: 14).strokeBorder(TrainingHomeStyle.lime, lineWidth: 2)
                        .phaseAnimator([false, true]) { ring, out in
                            ring.scaleEffect(out ? 1.16 : 1).opacity(out ? 0 : 0.7)
                        } animation: { out in out ? .easeOut(duration: 1.3) : .linear(duration: 0.01) }
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                learnMono(index == 0 ? learnText("Lesson 1 · Start here") : learnText("Lesson %d", index + 1), size: 10)
                    .foregroundStyle(index == 0 ? TrainingHomeStyle.lime : muted)
                Text(learnText(lesson.title)).font(.system(size: 17, weight: .bold))
                Text(index == 0 ? learnText(lesson.touchesPerTry == nil ? "3 tries · you count them" : "3 tries · the camera counts")
                     : (open ? learnText("Open") : learnText("Opens after lesson %d", index)))
                    .font(.system(size: 13)).foregroundStyle(muted)
            }
        }
        .frame(minHeight: 72)
        .accessibilityElement(children: .combine)
    }
}

/// Every level as a card, with the coach showing each one, in a sheet over the Learn tab.
struct LearnLevelsView: View {
    let current: LearnLevel
    let onPick: (LearnLevel) -> Void
    /// Plays the first-visit intro again. Stars and the saved level stay until a new level is picked.
    var onIntro: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var progress = LearnProgress.shared
    @State private var testing = false
    private var muted: Color { TrainingHomeStyle.muted(.dark) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(learnText("Levels")).font(TrainingHomeStyle.display(38, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
                        Text(learnText("Switch whenever you like. Your stars stay.")).font(.system(size: 14)).foregroundStyle(muted)
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                            .frame(width: 36, height: 36).background(TrainingHomeStyle.panel(.dark), in: .circle)
                            .frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityLabel(learnText("Close")).accessibilityIdentifier("learn-levels-close")
                }
                .padding(.bottom, 6)
                ForEach(progress.availableLevels) { level in card(level) }
                Button { testing = true } label: {
                    Label(learnText("Not sure? Juggle for 30 s and the camera picks."), systemImage: "camera.viewfinder")
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(muted)
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("learn-check-level")
                if let onIntro {
                    Button(action: onIntro) {
                        Label(learnText("Watch the intro again"), systemImage: "play.circle")
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(muted)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("learn-replay-intro")
                }
            }
            .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 24)
            .frame(maxWidth: 600).frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .presentationDetents([.fraction(0.82), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(30)
        .presentationBackground(TrainingHomeStyle.background(.dark))
        .accessibilityIdentifier("learn-levels")
        .fullScreenCover(isPresented: $testing) {
            LearnLevelTestView { level in
                testing = false
                onPick(level)
            } onCancel: {
                testing = false
            }
        }
    }

    private func card(_ level: LearnLevel) -> some View {
        let here = level == current
        let count = progress.lessons(in: level).count
        let done = progress.doneCount(in: level)
        return Button { onPick(level) } label: {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text("\(level.number ?? 1)").font(TrainingHomeStyle.display(30, relativeTo: .title))
                            .foregroundStyle(here ? TrainingHomeStyle.lime : .white)
                        Text(CoachSpeech.text(level.title)).font(.system(size: 18, weight: .bold))
                            .lineLimit(1).minimumScaleFactor(0.8)
                        if here {
                            learnMono(learnText("You're here"), size: 9).padding(.horizontal, 8).padding(.vertical, 4)
                                .background(TrainingHomeStyle.lime, in: .capsule).foregroundStyle(TrainingHomeStyle.buttonInk)
                                .fixedSize()
                        } else if progress.isComplete(level) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(TrainingHomeStyle.lime)
                        }
                    }
                    Text(CoachSpeech.text(level.who)).font(.system(size: 13)).foregroundStyle(muted)
                        .lineLimit(1).minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                    Spacer(minLength: 2)
                    if done > 0 {
                        HStack(spacing: 8) {
                            GeometryReader { bar in
                                Capsule().fill(TrainingHomeStyle.line(.dark))
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(TrainingHomeStyle.lime)
                                            .frame(width: bar.size.width * CGFloat(done) / CGFloat(max(1, count)))
                                    }
                            }
                            .frame(width: 90, height: 5)
                            learnMono(learnText("%d of %d", done, count), size: 10).foregroundStyle(muted)
                        }
                    } else {
                        learnMono(count == 1 ? learnText("1 lesson") : learnText("%d lessons", count), size: 10).foregroundStyle(muted)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                CoachStageView(move: progress.showcaseMove(for: level), playing: false, thumbnail: true)
                    .frame(width: 88)
                    .clipped()
            }
            .frame(height: 112)
            .background(TrainingHomeStyle.panel(.dark))
            .clipShape(.rect(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20)
                .strokeBorder(here ? TrainingHomeStyle.lime : TrainingHomeStyle.line(.dark), lineWidth: here ? 2 : 1))
            .contentShape(.rect)
        }
        .buttonStyle(SessionPressStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(here ? .isSelected : [])
        .accessibilityIdentifier("learn-level-\(level.id)")
    }
}
