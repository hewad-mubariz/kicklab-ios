#if WALL_ARCADE
import AVFoundation
import SwiftUI

struct WallArcadeSetupGuide: View {
    @ObservedObject var model: WallTargetsModel
    @ObservedObject var camera: WallTargetsCamera
    var returnsToGame = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @State private var step = WallSetupStep.connect
    @State private var preview = false

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        stepBar
                        if geo.size.width >= 650 && !typeSize.isAccessibilitySize {
                            HStack(alignment: .top, spacing: 24) {
                                visual.frame(width: (geo.size.width - 68) * 0.46)
                                instructions.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } else {
                            visual
                            instructions
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            }
            .background(TrainingHomeStyle.homeBackground(scheme))
            .foregroundStyle(TrainingHomeStyle.ink(scheme))
            .navigationTitle("Set up your wall")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close setup guide", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("arcade-guide-close")
                }
            }
        }
        .tint(TrainingHomeStyle.accent(scheme))
        .onAppear { model.arcadeSetupGuidePresented = true }
        .onChange(of: preview) { _, enabled in camera.setFramingPreview(enabled) }
        .onChange(of: scenePhase) { _, phase in if phase != .active { preview = false } }
        .onChange(of: model.projectorConnected) { _, _ in preview = false }
        .onDisappear { camera.setFramingPreview(false) }
    }

    private var stepBar: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            ForEach(WallSetupStep.allCases, id: \.self) { item in
                let selected = item == step
                Button { select(item) } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: String(item.rawValue + 1)).font(.caption.bold().monospacedDigit())
                        Text(item.label).font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(selected ? TrainingHomeStyle.buttonInk : TrainingHomeStyle.muted(scheme))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(selected ? TrainingHomeStyle.lime : .clear, in: .capsule)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("arcade-setup-step-\(item.rawValue)")
            }
        }
        .padding(4)
        .background(TrainingHomeStyle.background(scheme), in: .rect(cornerRadius: 24))
    }

    private var visual: some View {
        VStack(spacing: 8) {
            if step == .frame && preview {
                WallArcadeCameraView(camera: camera)
                    .aspectRatio(16.0 / 9, contentMode: .fit)
                    .overlay(alignment: .topTrailing) {
                        Button("Hide camera", systemImage: "eye.slash") { preview = false }
                            .labelStyle(.iconOnly).buttonStyle(.borderedProminent).tint(.black.opacity(0.75))
                            .foregroundStyle(.white).padding(10)
                            .accessibilityIdentifier("arcade-hide-camera")
                    }
            } else {
                WallSetupIllustration(step: step)
                    .aspectRatio(2.16, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 20))
            }
            if step == .frame && !preview {
                Button { preview = true } label: {
                    Label("View camera", systemImage: "camera.viewfinder")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(TrainingHomeStyle.background(scheme), in: .rect(cornerRadius: 14))
                        .contentShape(.rect)
                }
                .buttonStyle(SessionPressStyle())
                .foregroundStyle(TrainingHomeStyle.accent(scheme))
                .accessibilityIdentifier("arcade-view-camera")
            }
        }
    }

    private var title: LocalizedStringKey {
        switch step {
        case .connect: "Connect your projector"
        case .frame: "Frame all four corners"
        case .hold: "Hold the ball at the centre"
        }
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(TrainingHomeStyle.display(38, relativeTo: .largeTitle))
                .accessibilityAddTraits(.isHeader)
            switch step {
            case .connect:
                Label(model.projectorConnected ? "Separate display connected" : "No separate display detected",
                      systemImage: model.projectorConnected ? "checkmark.circle.fill" : "rectangle.on.rectangle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TrainingHomeStyle.accent(scheme))
                    .accessibilityIdentifier("arcade-display-status")
                if model.projectorConnected {
                    detail("viewfinder", "Look for four white dots on the wall. Controls and replays stay on your phone.")
                } else {
                    detail("cable.connector", "Plug the projector into your iPhone with HDMI, or select it in Screen Mirroring in Control Centre.")
                    detail("rectangle.on.rectangle", "If the wall shows your phone screen, mirroring is on. Keep the app open.")
                }
            case .frame:
                detail("iphone.landscape", "Mount your phone sideways. Use the rear camera to fit the whole projection, with space around all four corners.")
                detail("sun.max", "Light the ball, leave the corners clear and keep both devices out of the rebound path.")
                if !model.projectorConnected {
                    detail("eye.slash", "When mirroring, hide the camera preview before you play.")
                }
            case .hold:
                detail("viewfinder", returnsToGame ? "Return to the game and stand aside while the camera finds the wall." : "Choose a game and stand aside while the camera finds the wall.")
                detail("soccerball", "Hold the ball against the centre mark until the ring fills. Play with the same ball and keep both devices in place.")
                if model.hasReusableSetup {
                    Button("Reset previous ball hold", systemImage: "arrow.counterclockwise") { model.invalidateCalibration() }
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("arcade-reset-setup")
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func detail(_ icon: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TrainingHomeStyle.accent(scheme))
                .frame(width: 32, height: 32)
                .background(TrainingHomeStyle.background(scheme), in: .circle)
                .accessibilityHidden(true)
            Text(text)
                .font(.body)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        }
    }

    private var nextLabel: LocalizedStringKey {
        switch step {
        case .connect: "Frame the wall"
        case .frame: "Ball hold"
        case .hold: returnsToGame ? "Back to game" : "Back to games"
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if step != .connect {
                Button("Back") { select(step == .hold ? .frame : .connect) }
                    .padding(.horizontal, 12)
            }
            Button {
                switch step {
                case .connect: select(.frame)
                case .frame: select(.hold)
                case .hold: dismiss()
                }
            } label: {
                HStack {
                    Text(nextLabel)
                    Image(systemName: step == .hold ? "checkmark" : "arrow.right")
                }
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(TrainingHomeStyle.buttonInk)
                .background(TrainingHomeStyle.lime, in: .capsule)
            }
            .buttonStyle(SessionPressStyle())
            .accessibilityIdentifier("arcade-setup-next")
        }
        .font(.headline)
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
        .background(TrainingHomeStyle.homeBackground(scheme))
    }

    private func select(_ next: WallSetupStep) {
        preview = false
        step = next
    }
}

/// Native capture-layer preview: aspect fit, no crop/zoom, matching the landscape
/// sensor coordinates used by hit detection. It does not render a second game.
struct WallArcadeCameraView: View {
    @ObservedObject var camera:WallTargetsCamera
    var body:some View {
        ZStack {
            Color.black
            if camera.isReady {
                WallTargetsPreview(session:camera.session)
                VStack { HStack { Label("REAR CAMERA",systemImage:"camera.fill").font(.caption2.bold()).padding(8).background(.black.opacity(0.75),in:.capsule);Spacer() };Spacer() }.padding(10)
            } else {
                VStack(spacing:10) {
                    Image(systemName:"camera").font(.largeTitle).foregroundStyle(WallArcadeStyle.lime)
#if targetEnvironment(simulator)
                    Text("Live camera is available on iPhone").font(.headline)
                    Text("The simulator cannot show your room.").font(.caption).foregroundStyle(.secondary)
#else
                    Text(camera.status).font(.subheadline).multilineTextAlignment(.center)
                    if AVCaptureDevice.authorizationStatus(for:.video) == .denied {
                        Button("Open Settings") {
                            if let url=URL(string:UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }.appGlassButtonStyle().tint(.white)
                    }
#endif
                }.padding(16)
            }
        }.foregroundStyle(.white).clipShape(.rect(cornerRadius:16))
            .overlay(RoundedRectangle(cornerRadius:16).stroke(.white.opacity(0.2)))
            .accessibilityIdentifier("arcade-camera-preview")
    }
}

/// Exact same marker centres as the game. No calibration state is created here.
struct WallArcadeFramingBoard: View {
    var body:some View {
        GeometryReader { geo in
            let rect=WallTargetsBoard.boardRect(in:geo.size)
            let dot=geo.size.height*0.032
            ZStack {
                Color.black
                Rectangle().stroke(.white.opacity(0.15),lineWidth:1)
                    .frame(width:rect.width,height:rect.height).position(x:rect.midX,y:rect.midY)
                VStack(spacing:geo.size.height*0.035) {
                    Text("FRAME YOUR WALL").font(WallArcadeStyle.display(geo.size.height*0.075))
                    Text("Keep all four dots inside the phone camera")
                        .font(.system(size:geo.size.height*0.036,weight:.semibold))
                    Text("Continue setup on your phone").font(.system(size:geo.size.height*0.03)).foregroundStyle(.white.opacity(0.65))
                }.position(x:rect.midX,y:rect.midY)
                ForEach([CGPoint(x:rect.minX,y:rect.minY),CGPoint(x:rect.maxX,y:rect.minY),
                         CGPoint(x:rect.maxX,y:rect.maxY),CGPoint(x:rect.minX,y:rect.maxY)],id:\.debugDescription) { point in
                    Circle().fill(.white).frame(width:dot,height:dot)
                        .padding(dot/2).background(.black,in:.circle).position(point)
                }
            }
        }.background(.black).foregroundStyle(.white).ignoresSafeArea()
            .accessibilityIdentifier("arcade-projector-framing")
    }
}
#endif
