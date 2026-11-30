import SwiftUI

/// A common problem, shown as the mistake next to the fix, then the smaller step that trains it.
struct LearnFix: Identifiable, Equatable {
    let id: String
    let question: String
    let chip: String
    let wrong: String
    let right: String
    /// Filmed on purpose. Until it is, a drawn card stands in.
    let mistake: CoachMove
    let mistakeSymbol: String
    let fix: CoachMove
    let fixSide: Bool
    let fixSymbol: String
    let why: String
    let lessonID: String
    /// Some problems go straight to their lesson.
    var opensLesson = false

    static let all: [LearnFix] = [
        .init(id: "fix-runs-away", question: "It runs away from me", chip: "It runs away", wrong: "Toe pointed down", right: "Toe up, laces flat",
              mistake: .mistakeForward, mistakeSymbol: "arrow.up.right", fix: .touchCatch, fixSide: true, fixSymbol: "arrow.up",
              why: "A pointed toe sends the ball forward, away from you. Lift your toes so your laces face the sky.", lessonID: "keep-close"),
        .init(id: "fix-spins", question: "It spins back at me", chip: "It spins back", wrong: "Toe poke", right: "Flat laces, no spin",
              mistake: .mistakeSpin, mistakeSymbol: "arrow.counterclockwise", fix: .twoTouchCatch, fixSide: true, fixSymbol: "arrow.up",
              why: "Hitting it with your toe puts backspin on the ball. Meet it with the flat top of your foot.", lessonID: "find-laces"),
        .init(id: "fix-too-high", question: "It goes too high", chip: "Too high", wrong: "Too much power", right: "Soft, low lift",
              mistake: .mistakeHigh, mistakeSymbol: "arrow.up.to.line", fix: .lowTouches, fixSide: false, fixSymbol: "arrow.down.to.line",
              why: "The ball only needs to reach your waist. Less leg swing, more ankle.", lessonID: "low-touches"),
        .init(id: "fix-late", question: "I'm always too late", chip: "Always late", wrong: "Stiff legs, flat feet", right: "Soft knees, on your toes",
              mistake: .readyStance, mistakeSymbol: "figure.stand", fix: .readyStance, fixSide: false, fixSymbol: "figure.run",
              why: "Straight legs and flat feet make you late for the next touch. Stay light and bounce a little on your toes.",
              lessonID: "bounce-touch-catch"),
        .init(id: "fix-weak-foot", question: "My other foot is weak", chip: "Weak foot", wrong: "", right: "",
              mistake: .otherFootCatch, mistakeSymbol: "", fix: .otherFootCatch, fixSide: false, fixSymbol: "",
              why: "", lessonID: "other-foot-catch", opensLesson: true)
    ]
}

/// "What went wrong?" Pick a problem, see the mistake next to the fix, then try the smaller step.
struct LearnFixSheet: View {
    @State var selected: LearnFix
    let onLesson: (LearnLesson) -> Void
    @ObservedObject private var progress = LearnProgress.shared
    @Environment(\.dismiss) private var dismiss

    /// The lesson to send the player to, or the nearest earlier one this device can show.
    private var lesson: LearnLesson {
        var candidate = LearnLesson.lesson(selected.lessonID)
        var seen: Set<String> = []
        while !progress.isReady(candidate), !seen.contains(candidate.id) {
            seen.insert(candidate.id)
            candidate = .lesson(candidate.easierID)
        }
        return candidate
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("What went wrong?").font(TrainingHomeStyle.display(36, relativeTo: .largeTitle)).padding(.top, 8)
                VStack(spacing: 8) {
                    ForEach(progress.readyFixes) { fix in
                        Button {
                            if fix.opensLesson { open(.lesson(fix.lessonID)) } else { withAnimation(.snappy) { selected = fix } }
                        } label: {
                            HStack {
                                Text(fix.question).font(.system(size: 16, weight: .semibold))
                                Spacer()
                                Image(systemName: fix.opensLesson ? "arrow.right" : (fix == selected ? "checkmark.circle.fill" : "circle"))
                                    .foregroundStyle(fix == selected && !fix.opensLesson ? TrainingHomeStyle.lime : .white.opacity(0.5))
                            }
                            .padding(.horizontal, 16).frame(minHeight: 50)
                            .background(fix == selected && !fix.opensLesson ? TrainingHomeStyle.lime.opacity(0.14) : .white.opacity(0.06),
                                        in: .rect(cornerRadius: 14))
                        }.buttonStyle(.plain).accessibilityIdentifier("learn-fix-\(fix.id)")
                            .accessibilityAddTraits(fix == selected ? .isSelected : [])
                    }
                }
                HStack(spacing: 10) {
                    figure(title: "WRONG", caption: selected.wrong, move: selected.mistake, side: false,
                           symbol: selected.mistakeSymbol, tint: Color(red: 1, green: 0.42, blue: 0.36))
                    figure(title: "RIGHT", caption: selected.right, move: selected.fix, side: selected.fixSide,
                           symbol: selected.fixSymbol, tint: TrainingHomeStyle.lime)
                }
                Text(selected.why).font(.system(size: 16)).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                Button { open(lesson) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("TRY THE SMALLER STEP").font(.system(size: 10, weight: .heavy, design: .monospaced)).tracking(1.3).opacity(0.7)
                            Text(lesson.title).font(.system(size: 17, weight: .bold))
                        }
                        Spacer()
                        Image(systemName: "arrow.right").font(.system(size: 17, weight: .bold))
                    }
                    .padding(.horizontal, 18).frame(minHeight: 62)
                    .foregroundStyle(TrainingHomeStyle.buttonInk).background(TrainingHomeStyle.lime, in: .rect(cornerRadius: 18))
                }.buttonStyle(.plain).accessibilityIdentifier("learn-fix-open")
            }
            .padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .background(TrainingHomeStyle.background(.dark))
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.visible)
        .accessibilityIdentifier("learn-fix-sheet")
    }

    private func open(_ lesson: LearnLesson) {
        dismiss()
        onLesson(lesson)
    }

    /// The clip when there is one; a drawn card until the move is filmed.
    @ViewBuilder
    private func figure(title: String, caption: String, move: CoachMove, side: Bool, symbol: String, tint: Color) -> some View {
        let hasClip = CoachDemoMedia.localPreview(for: move)?.move == move
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                if hasClip || (title == "RIGHT" && move.motion != nil) {
                    CoachStageView(move: move, playing: true, side: side)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: symbol).font(.system(size: 38, weight: .semibold)).foregroundStyle(tint)
                        Text(caption.uppercased()).font(.system(size: 10, weight: .heavy, design: .monospaced)).tracking(1.1)
                            .multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 10)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(red: 0.08, green: 0.10, blue: 0.11))
                }
            }
            .frame(height: 200).clipShape(.rect(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(tint.opacity(0.7), lineWidth: 2))
            HStack(spacing: 6) {
                Text(title).font(.system(size: 10, weight: .heavy, design: .monospaced)).tracking(1.2)
                    .padding(.horizontal, 7).padding(.vertical, 3).background(tint, in: .capsule)
                    .foregroundStyle(TrainingHomeStyle.buttonInk)
                Text(caption).font(.system(size: 13, weight: .semibold)).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
