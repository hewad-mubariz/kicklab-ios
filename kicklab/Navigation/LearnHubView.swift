import SwiftUI

/// Learn: the coach plays your next lesson at the top, with one button to start it.
/// Below, every lesson card plays its own move. Lessons arrive as the coach learns their moves.
struct LearnHubView: View {
    let isSelected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var progress = LearnProgress.shared
    /// The level being browsed; nil follows the player's own level.
    @State private var level: LearnLevel?
    @AppStorage(LearnProgress.pathStartKey) private var pathStartID = ""
    @State private var guidedEntry = false
    @State private var opened: LearnLesson?
    @State private var practiceShortcut: String?
    @State private var fix: LearnFix?
    @State private var afterFix: LearnLesson?
    /// The first-visit intro is the whole Learn tab (the tab bar stays) until a level is picked,
    /// so the hub never flashes up underneath it.
    @State private var intro = LearnProgress.shared.offersIntro
    @State private var showingLevels = false
    @State private var visible = false
    @State private var heroOnScreen = true
    /// The arrival plays once per launch; coming back shows the tab as it was left.
    @State private var arrived = Self.arrivedThisLaunch
    private static var arrivedThisLaunch = false
    #if DEBUG
    private static var openedReviewLesson = false
    #endif
    private static let panel = Color(red: 0.055, green: 0.075, blue: 0.072)

    private var viewingLevel: LearnLevel { progress.visibleLevel(for: level ?? progress.homeLevel) }
    private var lessons: [LearnLesson] { progress.lessons(in: viewingLevel) }
    private var stageLesson: LearnLesson? { progress.nextLesson(in: viewingLevel) }
    private var ink: Color { TrainingHomeStyle.ink(scheme) }
    private var muted: Color { TrainingHomeStyle.muted(scheme) }
    private var coachIsBusy: Bool { opened != nil || fix != nil || intro || showingLevels }

    var body: some View {
        NavigationStack {
            ZStack {
                if intro {
                    LearnOnboardingView(onFinish: finishIntro)
                        .transition(.opacity.combined(with: .scale(scale: 1.03)))
                } else {
                    hub.transition(.opacity)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .fullScreenCover(item: $opened, onDismiss: { practiceShortcut = nil; guidedEntry = false }) { lesson in
                LearnLessonView(lesson: lesson, guidedLessonID: guidedEntry ? lesson.id : nil, watchOnly: practiceShortcut != lesson.id && !progress.isUnlocked(lesson) && hasStudioDemo(lesson))
            }
            .sheet(item: $fix, onDismiss: {
                if let afterFix { opened = afterFix; self.afterFix = nil }
            }) { fix in
                LearnFixSheet(selected: fix) { afterFix = $0 }
            }
            .sheet(isPresented: $showingLevels) {
                LearnLevelsView(current: viewingLevel, onPick: { picked in
                    withAnimation(.smooth) {
                        progress.place(picked)
                        level = progress.visibleLevel(for: picked)
                        pathStartID = progress.nextLesson(in: progress.visibleLevel(for: picked))?.id ?? ""
                    }
                    showingLevels = false
                }, onIntro: {
                    showingLevels = false
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(0.45))
                        withAnimation(.smooth(duration: 0.45)) { intro = true }
                    }
                })
            }
            .onAppear {
                visible = true
                progress.refreshLibrary()
            }
            .onChange(of: isSelected && visible, initial: true) { _, onLearn in
                guard onLearn else { return }
                #if DEBUG
                // Review captures: `--open-lesson two-touch` opens a lesson once.
                let arguments = ProcessInfo.processInfo.arguments
                if !Self.openedReviewLesson, let index = arguments.firstIndex(of: "--open-lesson"), index + 1 < arguments.count {
                    Self.openedReviewLesson = true
                    opened = .lesson(arguments[index + 1])
                    return
                }
                // Review captures: `--learn-onboarding` shows the first-visit intro once.
                if !Self.openedReviewLesson, arguments.contains("--learn-onboarding") {
                    Self.openedReviewLesson = true
                    intro = true
                }
                #endif
            }
            .onDisappear { visible = false }
        }
    }

    /// The level is saved; either the first lesson opens over the intro, or the hub arrives in its place.
    private func finishIntro(_ placed: LearnLevel, start: Bool) {
        progress.place(placed)
        progress.markIntroOffered()
        level = nil
        let next = progress.nextLesson(in: progress.homeLevel)
        pathStartID = next?.id ?? ""
        if start, let first = next {
            guidedEntry = true
            opened = first
            // Swap to the hub under the lesson once it covers the screen, so it's there on the way back.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(650))
                intro = false
            }
        } else {
            withAnimation(.smooth(duration: 0.45)) { intro = false }
        }
    }

    private var hub: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    hero(top: proxy.safeAreaInsets.top)
                        .sessionEntrance(arrived, order: 0, offset: 0, scale: 0.98)
                    VStack(alignment: .leading, spacing: 30) {
                        path.sessionEntrance(arrived, order: 1)
                        stuck.sessionEntrance(arrived, order: 2)
                    }
                    .padding(.top, 24).padding(.bottom, 28)
                    .frame(maxWidth: 600).frame(maxWidth: .infinity)
                }
            }
            .ignoresSafeArea(edges: .top)
        }
        .background(TrainingHomeStyle.homeBackground(scheme)).foregroundStyle(ink)
        .accessibilityIdentifier("learn-screen")
        .onAppear {
            // The arrival plays once per launch, when the hub first shows (after the intro, if there was one).
            if !arrived {
                Self.arrivedThisLaunch = true
                arrived = true
            }
        }
    }

    // MARK: Hero

    private func hasStudioDemo(_ lesson: LearnLesson) -> Bool {
        CoachDemoMedia.available(for: lesson.move)?.studioBeats != nil
    }

    @ViewBuilder
    private func cover(for lesson: LearnLesson, playing: Bool, thumbnail: Bool = false) -> some View {
        let move = progress.previewMove(for: lesson)
        if thumbnail && move == .touchCatch {
            CoachTouchCover()
        } else {
            CoachStageView(move: move, playing: playing, slow: !thumbnail && move.opensAtHalfSpeed,
                           side: !thumbnail && move.opensOnSide, thumbnail: thumbnail, liveDelay: 0.7)
        }
    }

    private func hero(top: CGFloat) -> some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                Group {
                    if let lesson = stageLesson {
                        cover(for: lesson, playing: isSelected && visible && heroOnScreen && !reduceMotion && !coachIsBusy)
                            .id(lesson.id)
                            .transition(.opacity)
                    } else {
                        CoachMissingMove()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: top + 110).allowsHitTesting(false)
                HStack(alignment: .center) {
                    Text("Learn").font(TrainingHomeStyle.display(44, relativeTo: .largeTitle)).foregroundStyle(.white)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    levelMenu
                }
                .padding(.horizontal, 20).padding(.top, top + 6)
            }
            .frame(height: top + 400)
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, Self.panel], startPoint: .top, endPoint: .bottom).frame(height: 80).allowsHitTesting(false)
            }
            heroPanel
        }
        .background(Self.panel)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 30, bottomTrailingRadius: 30))
        .animation(.smooth(duration: 0.35), value: stageLesson?.id)
        .onScrollVisibilityChange(threshold: 0.05) { heroOnScreen = $0 }
    }

    @ViewBuilder
    private var heroPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let lesson = stageLesson {
                let unlocked = progress.isUnlocked(lesson)
                let canWatch = unlocked || hasStudioDemo(lesson)
                Text(eyebrow(lesson)).font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1.4)
                    .foregroundStyle(TrainingHomeStyle.lime).accessibilityIdentifier("learn-stage-eyebrow")
                Text(learnText(lesson.title)).font(TrainingHomeStyle.display(38, relativeTo: .largeTitle)).foregroundStyle(.white)
                    .accessibilityIdentifier("learn-stage-title")
                Text(meta(lesson)).font(.subheadline).foregroundStyle(.white.opacity(0.65))
                Button {
                    guidedEntry = unlocked && pathStartID == lesson.id
                    opened = lesson
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: canWatch ? "play.fill" : "lock.fill").font(.system(size: 15, weight: .bold))
                        Text(learnText(unlocked ? "Start lesson" : (canWatch ? "Watch demo" : "Locked"))).font(.system(size: 18, weight: .bold))
                        Spacer()
                        if unlocked, progress.stars(for: lesson) > 0 { starRow(progress.stars(for: lesson), size: 12, ink: true) }
                    }
                    .padding(.horizontal, 20).frame(minHeight: 58)
                    .foregroundStyle(canWatch ? TrainingHomeStyle.buttonInk : .white.opacity(0.6))
                    .background(canWatch ? TrainingHomeStyle.lime : .white.opacity(0.1), in: .rect(cornerRadius: 18))
                }
                .buttonStyle(SessionPressStyle()).padding(.top, 8)
                .disabled(!canWatch)
                .accessibilityIdentifier("learn-start")
            }
        }
        .frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity)
        .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 22)
    }

    private func eyebrow(_ lesson: LearnLesson) -> String {
        let index = (lessons.firstIndex(of: lesson) ?? 0) + 1
        if !progress.isUnlocked(lesson) { return learnText("LESSON %d OF %d · LOCKED", index, lessons.count) }
        return lesson == progress.nextLesson(in: viewingLevel) && progress.stars(for: lesson) == 0
            ? learnText("UP NEXT · LESSON %d OF %d", index, lessons.count) : learnText("LESSON %d OF %d", index, lessons.count)
    }

    private func meta(_ lesson: LearnLesson) -> String {
        if !progress.isUnlocked(lesson), let index = lessons.firstIndex(of: lesson), index > 0 {
            return learnText("Get a star on “%@” to open it.", lessons[index - 1].title)
        }
        return learnText(lesson.touchesPerTry == nil ? "3 tries with the coach · you count them" : "3 tries · the camera counts your touches")
    }

    /// Opens the Levels page; the level and how far along it you are.
    private var levelMenu: some View {
        Button { showingLevels = true } label: {
            HStack(spacing: 6) {
                Text("\(CoachSpeech.text(viewingLevel.title).uppercased()) · \(progress.doneCount(in: viewingLevel))/\(lessons.count)")
                    .font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1.2)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
            }
            .padding(.horizontal, 13).frame(minHeight: 36)
            .foregroundStyle(TrainingHomeStyle.buttonInk).background(TrainingHomeStyle.lime, in: .capsule)
        }
        .buttonStyle(SessionPressStyle())
        .accessibilityLabel("Level \(CoachSpeech.text(viewingLevel.title))")
        .accessibilityHint(learnText("Shows every level"))
        .accessibilityIdentifier("learn-level-menu")
    }

    // MARK: Sections

    /// The level's lessons in order: done, up next, locked. A row opens its lesson.
    private var path: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(learnText("Your path")).font(.system(size: 19, weight: .bold))
                Spacer()
                Text(learnText("%d of %d done", progress.doneCount(in: viewingLevel), lessons.count)).font(.footnote).foregroundStyle(muted)
            }
            .padding(.bottom, 6)
            ForEach(lessons) { lesson in pathRow(lesson) }
        }
        .padding(.horizontal, 20)
    }

    private func pathRow(_ lesson: LearnLesson) -> some View {
        let unlocked = progress.isUnlocked(lesson)
        let stars = progress.stars(for: lesson)
        let next = lesson == stageLesson && stars == 0 && unlocked
        let canOpen = unlocked || hasStudioDemo(lesson)
        return Button { opened = lesson } label: {
            HStack(spacing: 14) {
                ZStack {
                    cover(for: lesson, playing: false, thumbnail: true)
                    if !unlocked {
                        Color.black.opacity(0.5)
                        Image(systemName: "lock.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(.white.opacity(0.9))
                    }
                }
                .frame(width: 44, height: 58)
                .clipShape(.rect(cornerRadius: 11))
                .overlay(alignment: .bottomTrailing) {
                    if stars > 0 {
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(TrainingHomeStyle.buttonInk)
                            .frame(width: 18, height: 18).background(TrainingHomeStyle.lime, in: .circle).offset(x: 5, y: 5)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(learnText(lesson.title)).font(.system(size: 16, weight: next ? .bold : .semibold))
                        .foregroundStyle(unlocked ? ink : muted).multilineTextAlignment(.leading)
                    if stars > 0 {
                        starRow(stars, size: 11, ink: false)
                    } else {
                        Text(unlocked ? (next ? learnText("UP NEXT") : learnText("Open").uppercased())
                             : (canOpen ? learnText("LOCKED · WATCH THE DEMO") : learnText("Locked").uppercased()))
                            .font(.system(size: 10, weight: .heavy, design: .monospaced)).tracking(1.1)
                            .foregroundStyle(unlocked ? TrainingHomeStyle.accent(scheme) : muted)
                    }
                }
                Spacer(minLength: 0)
                if canOpen { Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(muted) }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(next ? TrainingHomeStyle.panel(scheme) : .clear, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(next ? TrainingHomeStyle.line(scheme) : .clear))
            .padding(.horizontal, -12)
            .contentShape(.rect)
        }
        .buttonStyle(SessionPressStyle(scale: 0.98))
        .disabled(!canOpen)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(learnText(lesson.title)). \(unlocked ? (stars > 0 ? learnText("%d of 3 stars", stars) : learnText("Open")) : learnText("Locked"))")
        .accessibilityIdentifier("learn-lesson-\(lesson.id)")
    }

    private var stuck: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(learnText("Stuck on something?")).font(.system(size: 19, weight: .bold)).padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(progress.readyFixes) { item in
                        Button {
                            if item.opensLesson {
                                practiceShortcut = item.lessonID
                                opened = .lesson(item.lessonID)
                            } else { fix = item }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: item.opensLesson ? "shoeprints.fill" : "wrench.adjustable").font(.system(size: 12, weight: .bold))
                                Text(learnText(item.chip)).font(.system(size: 14, weight: .semibold))
                            }
                            .padding(.horizontal, 15).frame(minHeight: 44)
                            .background(TrainingHomeStyle.panel(scheme), in: .capsule)
                            .overlay(Capsule().strokeBorder(TrainingHomeStyle.line(scheme)))
                        }.buttonStyle(.plain).accessibilityIdentifier("learn-stuck-\(item.id)")
                    }
                }.padding(.horizontal, 20)
            }
        }
    }

    private func starRow(_ count: Int, size: CGFloat, ink onLime: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                Image(systemName: index < count ? "star.fill" : "star").font(.system(size: size, weight: .bold))
            }
        }
        .foregroundStyle(onLime ? TrainingHomeStyle.buttonInk : TrainingHomeStyle.accent(scheme))
        .accessibilityLabel("\(count) of 3 stars")
    }
}
