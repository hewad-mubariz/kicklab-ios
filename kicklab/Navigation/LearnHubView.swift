import SwiftUI

/// Learn: the coach plays your next lesson at the top, with one button to start it.
/// Below, every lesson card plays its own move. Lessons arrive as the coach learns their moves.
struct LearnHubView: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var progress = LearnProgress.shared
    /// The level being browsed; nil follows the player's own level.
    @State private var level: LearnLevel?
    /// A card the player tapped; nil plays the next lesson.
    @State private var picked: LearnLesson?
    @State private var opened: LearnLesson?
    @State private var fix: LearnFix?
    @State private var afterFix: LearnLesson?
    @State private var placing = false
    @State private var visible = false
    @State private var heroOnScreen = true
    @State private var shelfOnScreen = true
    @State private var cardsOnScreen: Set<String> = []
    /// The arrival plays once per launch; coming back shows the tab as it was left.
    @State private var arrived = Self.arrivedThisLaunch
    private static var arrivedThisLaunch = false
    private static var askedThisLaunch = false
    private static let panel = Color(red: 0.055, green: 0.075, blue: 0.072)

    private var viewingLevel: LearnLevel { level ?? progress.homeLevel }
    private var lessons: [LearnLesson] { progress.lessons(in: viewingLevel) }
    private var stageLesson: LearnLesson? { picked.flatMap { lessons.contains($0) ? $0 : nil } ?? progress.nextLesson(in: viewingLevel) }
    private var ink: Color { TrainingHomeStyle.ink(scheme) }
    private var muted: Color { TrainingHomeStyle.muted(scheme) }
    private var coachIsBusy: Bool { opened != nil || fix != nil || placing }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        hero(top: proxy.safeAreaInsets.top)
                            .sessionEntrance(arrived, order: 0, offset: 0, scale: 0.98)
                        VStack(alignment: .leading, spacing: 30) {
                            levelProgress.sessionEntrance(arrived, order: 1)
                            shelf.sessionEntrance(arrived, order: 2)
                            stuck.sessionEntrance(arrived, order: 3)
                            allLevels.sessionEntrance(arrived, order: 4)
                            checkLevel
                        }
                        .padding(.top, 24).padding(.bottom, 28)
                        .frame(maxWidth: 600).frame(maxWidth: .infinity)
                    }
                }
                .ignoresSafeArea(edges: .top)
            }
            .background(TrainingHomeStyle.homeBackground(scheme)).foregroundStyle(ink)
            .toolbar(.hidden, for: .navigationBar)
            .accessibilityIdentifier("learn-screen")
            .fullScreenCover(item: $opened) { LearnLessonView(lesson: $0) }
            .sheet(item: $fix, onDismiss: {
                if let afterFix { opened = afterFix; self.afterFix = nil }
            }) { fix in
                LearnFixSheet(selected: fix) { afterFix = $0 }
            }
            .sheet(isPresented: $placing, onDismiss: {
                // Closing without an answer starts at the beginning; the question is one tap away.
                if progress.placedLevel == nil { progress.place(.starter) }
            }) {
                LearnPlacementView { placed in
                    progress.place(placed)
                    level = nil; picked = nil
                    placing = false
                }
            }
            .onAppear {
                visible = true
                progress.refreshLibrary()
                if !arrived {
                    Self.arrivedThisLaunch = true
                    arrived = true
                }
                #if DEBUG
                // Review captures: `--open-lesson two-touch` opens a lesson once.
                let arguments = ProcessInfo.processInfo.arguments
                if !Self.askedThisLaunch, let index = arguments.firstIndex(of: "--open-lesson"), index + 1 < arguments.count {
                    Self.askedThisLaunch = true
                    opened = .lesson(arguments[index + 1])
                }
                #endif
                if progress.placedLevel == nil, !Self.askedThisLaunch {
                    Self.askedThisLaunch = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(600))
                        if visible, progress.placedLevel == nil { placing = true }
                    }
                }
            }
            .onDisappear { visible = false }
        }
    }

    // MARK: Hero

    private func hero(top: CGFloat) -> some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                Group {
                    if let lesson = stageLesson {
                        CoachStageView(move: lesson.move, playing: visible && heroOnScreen && !coachIsBusy,
                                       slow: lesson.move.opensSideSlow, side: lesson.move.opensSideSlow)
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
                Text(eyebrow(lesson)).font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1.4)
                    .foregroundStyle(TrainingHomeStyle.lime).accessibilityIdentifier("learn-stage-eyebrow")
                Text(lesson.title).font(TrainingHomeStyle.display(38, relativeTo: .largeTitle)).foregroundStyle(.white)
                    .accessibilityIdentifier("learn-stage-title")
                Text(meta(lesson)).font(.subheadline).foregroundStyle(.white.opacity(0.65))
                Button { if unlocked { opened = lesson } } label: {
                    HStack(spacing: 10) {
                        Image(systemName: unlocked ? "play.fill" : "lock.fill").font(.system(size: 15, weight: .bold))
                        Text(unlocked ? "Start lesson" : "Locked").font(.system(size: 18, weight: .bold))
                        Spacer()
                        if unlocked, progress.stars(for: lesson) > 0 { starRow(progress.stars(for: lesson), size: 12, ink: true) }
                    }
                    .padding(.horizontal, 20).frame(minHeight: 58)
                    .foregroundStyle(unlocked ? TrainingHomeStyle.buttonInk : .white.opacity(0.6))
                    .background(unlocked ? TrainingHomeStyle.lime : .white.opacity(0.1), in: .rect(cornerRadius: 18))
                }
                .buttonStyle(SessionPressStyle()).padding(.top, 8)
                .disabled(!unlocked)
                .accessibilityIdentifier("learn-start")
            } else {
                Text("COMING SOON").font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1.4)
                    .foregroundStyle(TrainingHomeStyle.lime)
                Text("\(viewingLevel.title) lessons are on the way.").font(TrainingHomeStyle.display(36, relativeTo: .largeTitle))
                    .foregroundStyle(.white)
                Text("\(progress.comingCount(in: viewingLevel)) lessons arrive as soon as the coach learns their moves.")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.65))
                if let fallback = LearnLevel.ladder.last(where: { !progress.lessons(in: $0).isEmpty && $0 != viewingLevel }) {
                    Button { withAnimation(.smooth) { level = fallback; picked = nil } } label: {
                        Text("Go to \(fallback.title)").font(.system(size: 18, weight: .bold)).frame(maxWidth: .infinity, minHeight: 58)
                            .foregroundStyle(TrainingHomeStyle.buttonInk).background(TrainingHomeStyle.lime, in: .rect(cornerRadius: 18))
                    }.buttonStyle(SessionPressStyle()).padding(.top, 8).accessibilityIdentifier("learn-start")
                }
            }
        }
        .frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity)
        .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 22)
    }

    private func eyebrow(_ lesson: LearnLesson) -> String {
        let index = (lessons.firstIndex(of: lesson) ?? 0) + 1
        let place = "LESSON \(index) OF \(lessons.count)"
        if !progress.isUnlocked(lesson) { return place + " · LOCKED" }
        return lesson == progress.nextLesson(in: viewingLevel) && progress.stars(for: lesson) == 0 ? "UP NEXT · " + place : place
    }

    private func meta(_ lesson: LearnLesson) -> String {
        if !progress.isUnlocked(lesson), let index = lessons.firstIndex(of: lesson), index > 0 {
            return "Get a star on \u{201C}\(lessons[index - 1].title)\u{201D} to open it."
        }
        return lesson.touchesPerTry == nil ? "3 tries with the coach · you count them" : "3 tries · the camera counts your touches"
    }

    private var levelMenu: some View {
        Menu {
            ForEach(LearnLevel.ladder) { item in
                Button {
                    withAnimation(.smooth) { level = item; picked = nil }
                } label: {
                    Label("\(item.number ?? 0) · \(item.title)",
                          systemImage: progress.isComplete(item) ? "checkmark.circle.fill" : (item == viewingLevel ? "largecircle.fill.circle" : "circle"))
                }
            }
            Divider()
            Button { placing = true } label: { Label("Check my level", systemImage: "questionmark.circle") }
        } label: {
            HStack(spacing: 6) {
                Text("LV \(viewingLevel.number ?? 1) · \(viewingLevel.title.uppercased())")
                    .font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1.2)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
            }
            .padding(.horizontal, 13).frame(minHeight: 36)
            .foregroundStyle(TrainingHomeStyle.buttonInk).background(TrainingHomeStyle.lime, in: .capsule)
        }
        .accessibilityLabel("Level \(viewingLevel.title)")
        .accessibilityIdentifier("learn-level-menu")
    }

    // MARK: Sections

    private var levelProgress: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(viewingLevel.title) · \(progress.doneCount(in: viewingLevel)) of \(lessons.count) done")
                    .font(.system(size: 19, weight: .bold))
                Spacer()
                Text(viewingLevel.who).font(.caption).foregroundStyle(muted).multilineTextAlignment(.trailing)
            }
            HStack(spacing: 7) {
                ForEach(lessons) { lesson in
                    let stars = progress.stars(for: lesson)
                    let next = lesson == progress.nextLesson(in: viewingLevel) && stars == 0
                    ZStack {
                        Circle().fill(stars > 0 ? TrainingHomeStyle.lime : .clear)
                        Circle().strokeBorder(stars > 0 ? .clear : (next ? TrainingHomeStyle.accent(scheme) : TrainingHomeStyle.line(scheme)),
                                              lineWidth: next ? 3 : 2)
                        if stars > 0 { Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(TrainingHomeStyle.buttonInk) }
                    }.frame(width: 26, height: 26)
                }
                ForEach(0..<min(6, progress.comingCount(in: viewingLevel)), id: \.self) { _ in
                    Circle().strokeBorder(TrainingHomeStyle.line(scheme), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                        .frame(width: 26, height: 26)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(progress.doneCount(in: viewingLevel)) of \(lessons.count) lessons done")
        }
        .padding(.horizontal, 20)
    }

    private var shelf: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("\(viewingLevel.title) lessons").font(.system(size: 19, weight: .bold)).padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(lessons) { lesson in card(lesson) }
                    if progress.comingCount(in: viewingLevel) > 0 { comingCard }
                }
                .padding(.horizontal, 20)
            }
        }
        .onScrollVisibilityChange(threshold: 0.05) { shelfOnScreen = $0 }
    }

    private func card(_ lesson: LearnLesson) -> some View {
        let unlocked = progress.isUnlocked(lesson)
        let selected = lesson == stageLesson
        let stars = progress.stars(for: lesson)
        let next = lesson == progress.nextLesson(in: viewingLevel) && stars == 0
        return Button {
            if selected, unlocked { opened = lesson } else { withAnimation(.smooth) { picked = lesson } }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    CoachStageView(move: lesson.move,
                                   playing: visible && shelfOnScreen && !coachIsBusy && cardsOnScreen.contains(lesson.id),
                                   thumbnail: true)
                    if !unlocked {
                        Color.black.opacity(0.5)
                        Image(systemName: "lock.fill").font(.system(size: 22, weight: .bold)).foregroundStyle(.white.opacity(0.85))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if next {
                        Text("NEXT").font(.system(size: 10, weight: .heavy, design: .monospaced)).tracking(1.2)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(TrainingHomeStyle.lime, in: .capsule).foregroundStyle(TrainingHomeStyle.buttonInk)
                            .padding(9)
                    }
                }
                .frame(width: 138, height: 178)
                .clipShape(.rect(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(selected ? TrainingHomeStyle.accent(scheme) : .clear, lineWidth: 3))
                Text(lesson.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(ink)
                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                if stars > 0 { starRow(stars, size: 11, ink: false) }
                else {
                    Text(unlocked ? (next ? "UP NEXT" : "OPEN") : "LOCKED").font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .tracking(1.1).foregroundStyle(unlocked ? TrainingHomeStyle.accent(scheme) : muted)
                }
            }
            .frame(width: 138, alignment: .leading)
        }
        .buttonStyle(SessionPressStyle(scale: 0.97))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(lesson.title). \(unlocked ? (stars > 0 ? "\(stars) of 3 stars" : "Open") : "Locked")")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("learn-lesson-\(lesson.id)")
        .onScrollVisibilityChange(threshold: 0.2) { shown in
            if shown { cardsOnScreen.insert(lesson.id) } else { cardsOnScreen.remove(lesson.id) }
        }
    }

    private var comingCard: some View {
        let count = progress.comingCount(in: viewingLevel)
        return VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 8) {
                Text("+\(count)").font(TrainingHomeStyle.display(40, relativeTo: .title)).foregroundStyle(ink)
                Text(count == 1 ? "lesson on\nthe way" : "lessons on\nthe way")
                    .font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1).multilineTextAlignment(.center)
                    .foregroundStyle(muted)
            }
            .frame(width: 138, height: 178)
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(TrainingHomeStyle.line(scheme), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
            Text("The coach is learning these moves.").font(.system(size: 13)).foregroundStyle(muted)
                .lineLimit(2, reservesSpace: true)
        }
        .frame(width: 138, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("learn-coming")
    }

    private var stuck: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Stuck on something?").font(.system(size: 19, weight: .bold)).padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LearnFix.all) { item in
                        Button {
                            if item.opensLesson { opened = .lesson(item.lessonID) } else { fix = item }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: item.opensLesson ? "shoeprints.fill" : "wrench.adjustable").font(.system(size: 12, weight: .bold))
                                Text(item.chip).font(.system(size: 14, weight: .semibold))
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

    private var allLevels: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("All levels").font(.system(size: 19, weight: .bold)).padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LearnLevel.ladder) { item in
                        let on = item == viewingLevel
                        let count = progress.lessons(in: item).count
                        Button { withAnimation(.smooth) { level = item; picked = nil } } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("\(item.number ?? 0)").font(TrainingHomeStyle.display(28, relativeTo: .title2))
                                    Spacer()
                                    if progress.isComplete(item) { Image(systemName: "checkmark.circle.fill").font(.system(size: 15)) }
                                }
                                Text(item.title).font(.system(size: 14, weight: .bold))
                                Text(count == 0 ? "Soon" : "\(progress.doneCount(in: item))/\(count)")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced)).opacity(0.7)
                            }
                            .padding(12).frame(width: 104, alignment: .leading)
                            .foregroundStyle(on ? TrainingHomeStyle.buttonInk : ink)
                            .background(on ? TrainingHomeStyle.lime : TrainingHomeStyle.panel(scheme), in: .rect(cornerRadius: 16))
                            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(on ? .clear : TrainingHomeStyle.line(scheme)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .accessibilityIdentifier("learn-level-\(item.id)")
                    }
                }.padding(.horizontal, 20)
            }
        }
    }

    private var checkLevel: some View {
        Button { placing = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "camera.viewfinder")
                Text("Not sure about your level? Juggle for 30 seconds.").font(.footnote.weight(.semibold))
            }
            .foregroundStyle(muted).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.plain).padding(.horizontal, 20)
        .accessibilityIdentifier("learn-check-level")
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

/// First visit: one question picks the level, or 30 seconds on camera does.
struct LearnPlacementView: View {
    let onPlace: (LearnLevel) -> Void
    @State private var testing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .bottom, spacing: 12) {
                    CoachStageView(move: .bounceCatch, playing: !testing, thumbnail: true)
                        .frame(width: 82, height: 106).clipShape(.rect(cornerRadius: 18))
                    Text("How many keepy-ups can you do right now?")
                        .font(.system(size: 18, weight: .bold)).foregroundStyle(TrainingHomeStyle.buttonInk)
                        .padding(14)
                        .background(TrainingHomeStyle.lime, in: .rect(cornerRadii: .init(topLeading: 18, bottomLeading: 4, bottomTrailing: 18, topTrailing: 18)))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 26).padding(.bottom, 10)
                ForEach(LearnLevel.ladder) { level in
                    Button { onPlace(level) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(level.answer).font(.system(size: 18, weight: .bold))
                                Text(level.title.uppercased()).font(.system(size: 10, weight: .heavy, design: .monospaced))
                                    .tracking(1.2).foregroundStyle(TrainingHomeStyle.lime)
                            }
                            Spacer()
                            HStack(spacing: 4) {
                                ForEach(1...5, id: \.self) { dot in
                                    Circle().fill(dot <= (level.number ?? 1) - 1 ? TrainingHomeStyle.lime : .white.opacity(0.15))
                                        .frame(width: 8, height: 8)
                                }
                            }
                        }
                        .padding(.horizontal, 18).frame(minHeight: 64)
                        .background(.white.opacity(0.07), in: .rect(cornerRadius: 18))
                    }.buttonStyle(SessionPressStyle(scale: 0.98)).accessibilityIdentifier("learn-place-\(level.id)")
                }
                Button { testing = true } label: {
                    Label("Not sure? Juggle 30 seconds and we'll pick", systemImage: "camera.viewfinder")
                        .font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 52)
                }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.8)).accessibilityIdentifier("learn-place-test")
                Text("Every level stays open. You can change it any time.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.5)).frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
            .frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .background(TrainingHomeStyle.background(.dark))
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .accessibilityIdentifier("learn-placement")
        .fullScreenCover(isPresented: $testing) {
            LearnLevelTestView { level in
                testing = false
                onPlace(level)
            } onCancel: {
                testing = false
            }
        }
    }
}
