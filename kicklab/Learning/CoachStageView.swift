import AVFoundation
import SwiftUI

/// The coach performing a move: its captured clip when one is installed, otherwise the
/// built-in coach. Lesson cards use a light sketch instead of the 3D coach.
struct CoachStageView: View {
    let move: CoachMove
    var playing = true
    var slow = false
    var side = false
    var clock: CoachClock?
    var thumbnail = false
    var showsRing = false
    var footCloseUp = false
    @State private var failedURL: URL?

    var body: some View {
        let media = CoachDemoMedia.localPreview(for: move)
        Group {
            if let media, failedURL != media.front {
                clip(media)
            } else if let motion = move.motion {
                if thumbnail {
                    CoachMoveSketch(motion: motion, playing: playing)
                } else {
                    JugglingCoachStage(motion: motion, playing: playing, slow: slow, sideView: side, showsPhase: false, clock: clock)
                        .scaleEffect(footCloseUp ? 2.4 : 1, anchor: UnitPoint(x: 0.42, y: 0.80))
                        .clipped()
                        .background(CoachStageBackdrop.built)
                }
            } else {
                CoachMissingMove(compact: thumbnail)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Coach demonstration")
        .accessibilityIdentifier(media.map { "learn-clip-\($0.move.rawValue)" } ?? "learn-coach-\(move.rawValue)")
    }

    private func clip(_ media: CoachDemoMedia) -> some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width, proxy.size.height * 0.75)
            ZStack {
                CoachDemoVideo(url: side ? media.side : media.front, playing: playing, slow: slow, clock: clock) {
                    failedURL = media.front
                }
                if showsRing, !side, let clock { CoachTouchRing(clock: clock, playing: playing) }
            }
            .frame(width: width, height: width / 0.75)
            .scaleEffect(footCloseUp ? 2.4 : 1, anchor: UnitPoint(x: 0.24, y: 0.75))
            .clipped()
            .mask(CoachStageBackdrop.clipEdges)
            .position(x: proxy.size.width / 2, y: proxy.size.height - width / 0.75 / 2)
        }
        .background(CoachStageBackdrop.studio)
        .clipped()
        .onAppear { publish(media) }
        .onChange(of: side) { _, _ in publish(media) }
        .onChange(of: media) { _, media in publish(media) }
    }

    private func publish(_ media: CoachDemoMedia) {
        guard let clock else { return }
        let sheet = media.beatSheet
        clock.sheet = side ? sheet.map { CoachBeatSheet(duration: $0.duration, chips: $0.chips, opening: $0.opening,
                                                         beats: $0.beats.map { CoachBeat(time: $0.time, chip: $0.chip, say: $0.say) }) } : sheet
    }
}

extension CoachDemoMedia {
    var beatSheet: CoachBeatSheet? {
        if front.lastPathComponent == "TouchCatchSecondRepFront.mp4" {
            // The approved take starts at frame 57 of the paired capture (30 fps).
            let offset = 56.0 / 30
            return CoachBeatSheet.clip(.touchCatch).map { full in
                CoachBeatSheet(duration: 57.0 / 30, chips: full.chips, opening: full.opening,
                               beats: full.beats.filter { $0.time >= offset }.map {
                    CoachBeat(time: $0.time - offset, chip: $0.chip, say: $0.say, ring: $0.ring)
                })
            }
        }
        return CoachBeatSheet.clip(move)
    }
}

/// A still from the touch beat keeps both hands clear of the ball on the Learn cover.
struct CoachTouchCover: View {
    @State private var still: CGImage?
    @State private var failed = false

    var body: some View {
        let media = CoachDemoMedia.localPreview(for: .touchCatch)
        ZStack {
            if let still {
                CoachStageBackdrop.studio
                Image(decorative: still, scale: 1)
                    .resizable().scaledToFit()
                    .mask(CoachStageBackdrop.clipEdges)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            } else if media == nil || failed {
                let plan = CoachChoreography(.touchCatch)
                let time = plan.contacts[0].time
                CoachStageBackdrop.built
                CoachSceneSurface(pose: plan.sample(seconds: time), time: Double(time), sideView: false, speaking: false)
            } else {
                CoachStageBackdrop.studio
            }
        }
        .task(id: media?.front) {
            still = nil
            failed = false
            guard let media else { return }
            guard let beat = media.beatSheet?.beats.first(where: { $0.ring != nil }) else {
                failed = true
                return
            }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: media.front))
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let time = CMTime(seconds: beat.time, preferredTimescale: 30)
            let result = try? await generator.image(at: time)
            guard !Task.isCancelled else { return }
            still = result?.image
            failed = result == nil
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Coach lifting the ball with one foot")
        .accessibilityIdentifier("learn-touch-cover")
    }
}

enum CoachStageBackdrop {
    static let clipEdges = LinearGradient(stops: [
        .init(color: .clear, location: 0), .init(color: .black, location: 0.05),
        .init(color: .black, location: 0.95), .init(color: .clear, location: 1)
    ], startPoint: .leading, endPoint: .trailing)

    /// Continues the rendered studio beside a portrait clip: dark wall, lit grey floor.
    static let studio = LinearGradient(stops: [
        .init(color: Color(red: 17 / 255, green: 22 / 255, blue: 26 / 255), location: 0),
        .init(color: Color(red: 25 / 255, green: 30 / 255, blue: 33 / 255), location: 0.5),
        .init(color: Color(red: 46 / 255, green: 55 / 255, blue: 61 / 255), location: 0.65),
        .init(color: Color(red: 98 / 255, green: 117 / 255, blue: 128 / 255), location: 0.75),
        .init(color: Color(red: 140 / 255, green: 154 / 255, blue: 164 / 255), location: 0.85),
        .init(color: Color(red: 161 / 255, green: 168 / 255, blue: 174 / 255), location: 1)
    ], startPoint: .top, endPoint: .bottom)

    static let built = RadialGradient(colors: [Color(red: 0.16, green: 0.26, blue: 0.20), Color(red: 0.04, green: 0.09, blue: 0.075)],
                                      center: .center, startRadius: 10, endRadius: 300)
}

/// A light pictogram of the move from the coach's choreography, for lesson cards
/// when no clip is installed. Cheap enough to run several at once.
struct CoachMoveSketch: View {
    let motion: CoachMotion
    var playing = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing || reduceMotion)) { context in
            let seconds = context.date.timeIntervalSince(start)
            let pose = CoachPose.sample(motion, progress: seconds / motion.duration)
            Canvas { canvas, size in
                let scale = size.height / 2.05
                let floorY = size.height - 10
                func point(_ p: SIMD3<Float>) -> CGPoint {
                    CGPoint(x: size.width / 2 + CGFloat(p.x) * scale, y: floorY - CGFloat(p.y) * scale)
                }
                canvas.fill(Path(ellipseIn: CGRect(x: size.width / 2 - 0.3 * scale, y: floorY - 4, width: 0.6 * scale, height: 8)),
                            with: .color(.black.opacity(0.35)))
                let limb = StrokeStyle(lineWidth: 0.075 * scale, lineCap: .round, lineJoin: .round)
                let body = GraphicsContext.Shading.color(.white.opacity(0.82))
                var figure = Path()
                for side in CoachSide.allCases {
                    figure.move(to: point(pose.hip(side)))
                    figure.addLine(to: point(pose.knee(side)))
                    figure.addLine(to: point(pose.foot(side).position))
                    figure.move(to: point(pose.shoulder(side)))
                    figure.addLine(to: point(pose.hand(side)))
                }
                let neck = (pose.shoulder(.left) + pose.shoulder(.right)) / 2
                figure.move(to: point(pose.shoulder(.left)))
                figure.addLine(to: point(pose.shoulder(.right)))
                figure.move(to: point(neck))
                figure.addLine(to: point((pose.hip(.left) + pose.hip(.right)) / 2))
                canvas.stroke(figure, with: body, style: limb)
                let head = point(neck + SIMD3(0, 0.2, 0))
                let headRadius = 0.11 * scale
                canvas.fill(Path(ellipseIn: CGRect(x: head.x - headRadius, y: head.y - headRadius, width: headRadius * 2, height: headRadius * 2)), with: body)
                let ball = point(pose.ball)
                let ballRadius = CGFloat(CoachPose.ballRadius) * scale
                canvas.fill(Path(ellipseIn: CGRect(x: ball.x - ballRadius, y: ball.y - ballRadius, width: ballRadius * 2, height: ballRadius * 2)),
                            with: .color(TrainingHomeStyle.lime))
            }
        }
        .background(CoachStageBackdrop.built)
        .accessibilityHidden(true)
    }
}

/// A lesson whose move the coach hasn't learned yet.
struct CoachMissingMove: View {
    var compact = false

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "soccerball").font(.system(size: compact ? 20 : 30))
            Text("COMING SOON").font(.system(size: compact ? 8 : 10, weight: .heavy, design: .monospaced)).tracking(1.4)
        }
        .foregroundStyle(.white.opacity(0.45))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.07, green: 0.09, blue: 0.10))
        .overlay(RoundedRectangle(cornerRadius: compact ? 16 : 22).strokeBorder(.white.opacity(0.18), style: StrokeStyle(lineWidth: 1.5, dash: [5, 5])).padding(1))
    }
}
