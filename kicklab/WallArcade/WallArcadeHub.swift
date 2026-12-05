#if WALL_ARCADE
import AVFoundation
import SwiftUI

struct WallArcadeHomeCard: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Image("home-wall-arcade").resizable().aspectRatio(2,contentMode:.fit)
                    .accessibilityHidden(true)
                HStack {
                    VStack(alignment:.leading,spacing:3) {
                        Text("03 / PLAY TOGETHER").font(.system(size:9,weight:.semibold)).tracking(0.6)
                        Text("WALL ARCADE").font(WallArcadeStyle.display(30)).foregroundStyle(.white)
                        Text("One ball. A whole new playground.").font(.caption).foregroundStyle(.white.opacity(0.75))
                    }
                    Spacer(minLength:0)
                    Image(systemName:"arrow.right").font(.system(size:18,weight:.semibold))
                }.padding(.horizontal,14).padding(.vertical,16)
                    .frame(maxWidth:.infinity,minHeight:78)
                    .foregroundStyle(WallArcadeStyle.lime)
            }
            .background(TrainingHomeStyle.cardFooter)
            .foregroundStyle(.white).clipShape(.rect(cornerRadius:16))
            .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(.white.opacity(0.09)))
        }.buttonStyle(.plain).accessibilityIdentifier("module-wall-arcade")
            .accessibilityLabel("Wall Arcade, Choose a game")
            .accessibilityHint("One ball. A whole new playground.")
    }
}

/// The main tab owns a single camera across the round and its setup guide.
struct WallArcadeTab: View {
    let onClose: () -> Void
    @ObservedObject private var model = WallTargetsModel.shared
    @StateObject private var camera = WallTargetsCamera.forWallGames()
    @Environment(\.scenePhase) private var scenePhase
    @State private var playing = false
    @State private var previousIdleTimerSetting: Bool?

    var body: some View {
        WallArcadeHub(model: model, camera: camera, onPlay: { game in
            model.showGameIntro()
            guard model.selectGame(game, preservingSetup: true) else { return }
            playing = true
            keepDisplayAwake()
            prepareCamera()
        }, onClose: onClose)
        .fullScreenCover(isPresented: $playing, onDismiss: {
            model.showGameIntro()
            camera.stop()
            restoreIdleTimer()
            WallTargetsAppDelegate.lock(.allButUpsideDown)
        }) {
            WallTargetsPlayView(model: model, camera: camera, feedback: .shared)
                .preferredColorScheme(.dark)
        }
        .onAppear {
            model.arcadePresented = true
            if !playing && !model.arcadeSetupGuidePresented {
                model.showGameIntro()
                WallTargetsAppDelegate.lock(.allButUpsideDown)
            }
        }
        .onDisappear {
            guard !playing, !model.arcadeSetupGuidePresented else { return }
            model.arcadePresented = false
            model.invalidateCalibration()
            camera.stop()
            restoreIdleTimer()
            WallTargetsAppDelegate.lock(.allButUpsideDown)
        }
        .onChange(of: model.arcadeSetupGuidePresented) { _, open in
            guard !playing else { return }
            if open { keepDisplayAwake() }
            else {
                camera.stop()
                restoreIdleTimer()
            }
        }
        .onChange(of: camera.frameSize) { _, _ in model.invalidateCalibration() }
        .onChange(of: camera.recordingState, initial: true) { _, state in model.recordingState = state }
        .onChange(of: scenePhase) { _, phase in
            guard playing || model.arcadeSetupGuidePresented else { return }
            if phase == .active {
                if playing { prepareCamera() }
            } else {
                model.invalidateCalibration()
                camera.stop()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.wasInterruptedNotification, object: camera.session)) { _ in
            model.invalidateCalibration()
            camera.stop(message: "Camera interrupted")
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.interruptionEndedNotification, object: camera.session)) { _ in
            if scenePhase == .active && playing { prepareCamera() }
        }
    }

    private func keepDisplayAwake() {
        guard previousIdleTimerSetting == nil else { return }
        previousIdleTimerSetting = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func restoreIdleTimer() {
        if let previousIdleTimerSetting {
            UIApplication.shared.isIdleTimerDisabled = previousIdleTimerSetting
            self.previousIdleTimerSetting = nil
        }
    }

    private func prepareCamera() {
        camera.setCorners(model.corners)
        camera.setCaptureResting(true)
        camera.start()
    }
}

struct WallArcadeHub: View {
    @ObservedObject var model: WallTargetsModel
    @ObservedObject var camera: WallTargetsCamera
    let onPlay: (WallGame) -> Void
    var onTopBins: (() -> Void)? = nil
    let onClose: () -> Void
    @State private var filter = PlayerFilter.all
    @State private var history = false
    @State private var guide = false
    @State private var visible = false
    @State private var arrived = false
    @Namespace private var selection
    @AppStorage("wallTargets.hitSoundsEnabled") private var sounds = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum PlayerFilter: String, CaseIterable {
        case all, solo, pair

        var title: LocalizedStringKey {
            switch self {
            case .all: "All games"
            case .solo: "Solo"
            case .pair: "2 players"
            }
        }

        var icon: String {
            switch self {
            case .all: "square.grid.2x2.fill"
            case .solo: "person.fill"
            case .pair: "person.2.fill"
            }
        }
    }

    private var games: [WallArcadeGame] {
        WallArcadeGame.all.filter { filter == .all || $0.twoPlayers == (filter == .pair) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                setupCard.sessionEntrance(arrived, order: 0, offset: 8)
                filters.sessionEntrance(arrived, order: 1, offset: 8)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
                                         count: typeSize.isAccessibilitySize ? 1 : (verticalSize == .compact ? 3 : 2)),
                          alignment: .leading, spacing: 14) {
                    ForEach(games) { entry in
                        gameCard(entry)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                .sessionEntrance(arrived, order: 2, offset: 10)
                Toggle(isOn: $sounds) {
                    Label("Hit sounds", systemImage: sounds ? "speaker.wave.2" : "speaker.slash")
                }
                .font(.subheadline.weight(.semibold))
                .tint(TrainingHomeStyle.accent(scheme))
                .padding(.vertical, 8)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: verticalSize == .compact ? 960 : 600)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .background(TrainingHomeStyle.homeBackground(scheme))
        .foregroundStyle(TrainingHomeStyle.ink(scheme))
        .onAppear { visible = true; arrived = true }
        .onDisappear { visible = false }
        .sheet(isPresented: $history) { WallArcadeHistory() }
        .fullScreenCover(isPresented: $guide, onDismiss: {
            camera.setFramingPreview(false)
            model.arcadeSetupGuidePresented = false
        }) { WallArcadeSetupGuide(model: model, camera: camera) }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button(action: onClose) {
                Image(systemName: "chevron.left").font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Back to training").accessibilityIdentifier("arcade-back")
            Text("Wall Games")
                .font(TrainingHomeStyle.display(44, relativeTo: .largeTitle))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button { history = true } label: {
                Image(systemName: "play.rectangle.on.rectangle").font(.title3)
                    .frame(width: 44, height: 44)
                    .background(TrainingHomeStyle.background(scheme), in: .circle)
            }
            .accessibilityLabel("Replays").accessibilityIdentifier("arcade-replays")
        }
        .buttonStyle(SessionPressStyle())
    }

    private var setupCard: some View {
        Button {
            model.arcadeSetupGuidePresented = true
            guide = true
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear
                    .aspectRatio(verticalSize == .compact ? 4.8 : 2.35, contentMode: .fit)
                    .overlay(alignment: verticalSize == .compact ? .center : .top) {
                        Image("home-wall-arcade").resizable().scaledToFill()
                    }
                    .clipped()
                    .accessibilityHidden(true)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.hasReusableSetup ? "Check your setup" : "Set up your wall")
                            .font(TrainingHomeStyle.display(29, relativeTo: .title2))
                        Text(model.projectorConnected ? "Display connected · Check your framing" : "Connect a display and frame the wall")
                            .font(.subheadline).foregroundStyle(.white.opacity(0.82))
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.right").font(.body.weight(.bold))
                        .frame(width: 38, height: 38)
                        .foregroundStyle(TrainingHomeStyle.buttonInk)
                        .background(TrainingHomeStyle.lime, in: .circle)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .foregroundStyle(.white)
            .background(TrainingHomeStyle.cardFooter)
            .clipShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(SessionPressStyle(scale: 0.985))
        .accessibilityIdentifier("arcade-setup-guide")
    }

    private var filters: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            ForEach(PlayerFilter.allCases, id: \.self) { item in
                let selected = item == filter
                Button {
                    withAnimation(SessionMotion.animation(SessionMotion.snap, reduceMotion: reduceMotion)) {
                        filter = item
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.icon).imageScale(.small)
                        Text(item.title)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(selected ? TrainingHomeStyle.lime : .white)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background {
                        if selected {
                            Capsule().fill(TrainingHomeStyle.lime.opacity(0.15))
                                .overlay(Capsule().strokeBorder(TrainingHomeStyle.lime, lineWidth: 1.5))
                                .matchedGeometryEffect(id: "player-filter", in: selection)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(item.title))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("arcade-filter-" + item.rawValue)
            }
        }
        .padding(4)
        .background(TrainingHomeStyle.cardFooter, in: .rect(cornerRadius: typeSize.isAccessibilitySize ? 20 : 26))
        .sensoryFeedback(.selection, trigger: filter)
    }

    private func gameCard(_ entry: WallArcadeGame) -> some View {
        Button {
            if let game = entry.game { onPlay(game) } else { onTopBins?() }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                WallArcadeCardPreview(game: entry.game, enabled: visible && !guide && !history)
                    .aspectRatio(1.75, contentMode: .fit)
                    .clipped()
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Label(entry.twoPlayers ? "2 players" : "Solo",
                              systemImage: entry.twoPlayers ? "person.2.fill" : "person.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(TrainingHomeStyle.accent(scheme))
                        Spacer()
                        Image(systemName: "play.fill").font(.caption2.weight(.bold))
                            .foregroundStyle(TrainingHomeStyle.accent(scheme))
                    }
                    Text(entry.title)
                        .font(TrainingHomeStyle.display(28, relativeTo: .title2))
                    Text(entry.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(TrainingHomeStyle.muted(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(TrainingHomeStyle.panel(scheme))
            .clipShape(.rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(TrainingHomeStyle.line(scheme)))
        }
        .buttonStyle(SessionPressStyle(scale: 0.97))
        .accessibilityLabel(entry.title)
        .accessibilityValue(entry.twoPlayers ? "2 players" : "Solo")
        .accessibilityHint(entry.subtitle)
        .accessibilityIdentifier("arcade-game-" + entry.id)
    }
}

/// Browsing and sharing stay on the phone; the projector stays clean.
struct WallArcadeProjectorWelcome: View {
    var body: some View {
        GeometryReader { g in
            VStack(spacing:g.size.height*0.04) {
                Text("WALL ARCADE").font(WallArcadeStyle.display(g.size.height*0.17))
                Text("Choose a game on your phone").font(.system(size:g.size.height*0.045,weight:.semibold))
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }.foregroundStyle(.white).background(.black).ignoresSafeArea()
    }
}
#endif
