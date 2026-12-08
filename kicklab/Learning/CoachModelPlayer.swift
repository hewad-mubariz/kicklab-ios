import Combine
import RealityKit
import SwiftUI

/// The same live model drives the lesson stage, home preview and camera coach.
struct CoachModelPlayer: View {
    let move: CoachMove
    let url: URL
    let sheet: CoachBeatSheet?
    let playing: Bool
    let slow: Bool
    let side: Bool
    let clock: CoachClock?
    let showsRing: Bool
    /// Shown in place of a spinner until the model has loaded, then faded out.
    var poster: UIImage? = nil
    let onToggle: (() -> Void)?
    let onFailure: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var studio = CoachModelStudio()
    @State private var scrubbing = false
    @State private var onScreen = false
    /// The scene is detached while off screen, so a hidden or paused cover costs little to draw.
    /// (RealityKit keeps ticking while its view exists; hiding the view stops it for good, so it stays visible.)
    @State private var away = false

    private var running: Bool { playing && !scrubbing && scenePhase == .active }
    /// A plain cover (no lesson clock, no controls) only needs its scene while it plays. The lesson
    /// stage keeps drawing while paused so it can be scrubbed and turned.
    private var wantsScene: Bool { onScreen && (running || clock != nil || onToggle != nil) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                CoachModelSurface(studio: studio)
                    .accessibilityLabel("3D football demonstration")
                    .accessibilityHint(onToggle == nil ? "" : "Drag to rotate. Pinch to zoom.")
                    .allowsHitTesting(onToggle != nil)
                if showsRing, let clock, studio.duration > 0 {
                    CoachTouchRing(clock: clock, playing: running, project: { studio.view.project($0) })
                }
                if studio.duration == 0 || away {
                    if let poster {
                        CoachPoster(still: poster).allowsHitTesting(false).transition(.opacity)
                    } else {
                        ProgressView().accessibilityLabel("Loading demonstration")
                    }
                }
            }
            .animation(.easeOut(duration: 0.3), value: studio.duration == 0 || away)
            if let onToggle {
                HStack(spacing: 12) {
                    Button(action: onToggle) {
                        Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(playing ? "Pause animation" : "Play animation")
                    .accessibilityIdentifier("learn-model-play")
                    scrubber
                }
                .padding(.horizontal, 16)
                .foregroundStyle(.white).tint(.white)
                .background(Color(red: 0.09, green: 0.12, blue: 0.13))
            }
        }
        // A new move loads into the same 3D view (the still covers the swap) instead of building another view.
        .task(id: url) {
            do {
                try await studio.load(url: url)
                studio.resetFraming(move: move, side: side)
                clock?.sheet = sheet
                synchronize()
                clock?.objectWillChange.send()
                if !wantsScene { studio.suspend(); away = true }
            } catch {
                if !Task.isCancelled { onFailure() }
            }
        }
        .task(id: wantsScene) {
            if wantsScene {
                guard away else { return }
                // Wait for the tab or sheet to finish arriving; the still covers the scene meanwhile.
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                studio.resume()
                away = false
                synchronize()
            } else if studio.duration > 0 {
                studio.suspend()
                away = true
            }
        }
        .onAppear {
            onScreen = true
            studio.onTap = onToggle
        }
        .onChange(of: onToggle != nil) { _, _ in studio.onTap = onToggle }
        .onChange(of: clock.map(ObjectIdentifier.init)) { _, _ in
            studio.seek(0)
            studio.resetFraming(move: move, side: side)
            clock?.sheet = sheet
            synchronize()
        }
        .onChange(of: studio.duration) { _, _ in synchronize() }
        .onChange(of: side) { _, side in studio.setAngle(move: move, side: side) }
        .onChange(of: running) { _, _ in synchronize() }
        .onChange(of: slow) { _, _ in synchronize() }
        .task(id: running && clock != nil) {
            guard running, clock != nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                if !Task.isCancelled { reportTime() }
            }
        }
        .onDisappear {
            onScreen = false
            studio.update(playing: false, slow: slow)
            studio.onTap = nil
        }
    }

    private var scrubber: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 15)) { _ in
            Slider(value: playhead, in: 0...max(studio.duration, 0.001), onEditingChanged: editTime)
                .disabled(studio.duration == 0)
                .accessibilityLabel("Animation time")
                .accessibilityIdentifier("learn-model-time")
        }
    }

    private var playhead: Binding<Double> {
        Binding(get: { studio.time }, set: { seconds in
            studio.seek(seconds)
            reportTime()
            clock?.objectWillChange.send()
        })
    }

    private func editTime(_ editing: Bool) {
        scrubbing = editing
    }

    private func reportTime() {
        guard studio.duration > 0 else { return }
        clock?.anchor(media: studio.time, rate: running ? (slow ? 0.5 : 1) : 0, duration: studio.duration)
    }

    private func synchronize() {
        studio.update(playing: running, slow: slow)
        reportTime()
    }
}

private struct CoachModelSurface: UIViewRepresentable {
    let studio: CoachModelStudio
    func makeUIView(context: Context) -> ARView { studio.view }
    func updateUIView(_ uiView: ARView, context: Context) {}
}

@MainActor
private final class CoachModelStudio: NSObject, ObservableObject {
    let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
    @Published private(set) var duration: TimeInterval = 0
    private let anchor = AnchorEntity(world: .zero)
    private let camera = PerspectiveCamera()
    var onTap: (() -> Void)?
    private var playback: AnimationPlaybackController?
    private var model: Entity?
    private var clip: AnimationResource?
    private var suspendedAt: TimeInterval?
    private var loadedURL: URL?
    private var focus = SIMD3<Float>(0, 0.82, 0.17)
    private var yaw: Float = 0
    private var pitch: Float = 0.09
    private var distance: Float = 2.75
    var time: TimeInterval {
        guard let playback, duration > 0 else { return 0 }
        return max(0, playback.time.truncatingRemainder(dividingBy: duration))
    }

    override init() {
        super.init()
        view.renderOptions.insert(.disableGroundingShadows)
        view.environment.background = .color(UIColor(red: 0.48, green: 0.56, blue: 0.58, alpha: 1))
        view.scene.addAnchor(anchor)
        camera.camera.fieldOfViewInDegrees = 43
        anchor.addChild(camera)
        let floor = ModelEntity(mesh: .generatePlane(width: 16, depth: 16),
                                materials: [SimpleMaterial(color: .init(white: 0.63, alpha: 1), roughness: 1, isMetallic: false)])
        floor.position.y = -0.003
        anchor.addChild(floor)
        let light = DirectionalLight()
        light.light.intensity = 1600
        anchor.addChild(light)
        light.look(at: .zero, from: [2, 4, 3], relativeTo: anchor)
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
        view.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(orbit(_:))))
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(zoom(_:))))
    }

    func load(url: URL) async throws {
        guard url != loadedURL else { return }
        // Swapping moves: zero duration brings the still back over the old move while the new one loads.
        if loadedURL != nil { duration = 0 }
        let model = try await Entity(contentsOf: url)
        try Task.checkCancellation()
        guard let animation = model.availableAnimations.first, animation.definition.duration > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        playback?.stop()
        self.model?.removeFromParent()
        anchor.addChild(model)
        let clip = animation.repeat()
        self.model = model
        self.clip = clip
        playback = model.playAnimation(clip, transitionDuration: 0, startsPaused: true)
        if suspendedAt != nil { suspendedAt = 0 }
        loadedURL = url
        duration = animation.definition.duration
    }

    /// Takes everything out of the scene so RealityKit has almost nothing to animate or draw.
    func suspend() {
        guard suspendedAt == nil else { return }
        suspendedAt = time
        playback?.pause()
        view.scene.removeAnchor(anchor)
    }

    /// Puts the scene back and picks the animation up where it stopped (paused until synchronised).
    func resume() {
        guard let at = suspendedAt else { return }
        suspendedAt = nil
        view.scene.addAnchor(anchor)
        if let model, let clip {
            playback?.stop()
            playback = model.playAnimation(clip, transitionDuration: 0, startsPaused: true)
            seek(at)
        }
    }

    func resetFraming(move: CoachMove, side: Bool) {
        let detail = move == .aroundWorldLift || move == .lacesSlow
        focus = detail ? [0, 0.48, 0.37] : [0, 0.82, 0.17]
        distance = detail ? 1.55 : 2.75
        pitch = 0.09
        setAngle(move: move, side: side)
    }

    func setAngle(move: CoachMove, side: Bool) {
        let mirrored: Float = [.otherFoot, .otherFootCatch].contains(move) ? -1 : 1
        let circle = [.aroundTheWorld, .aroundWorldLift, .bounceAroundWorld].contains(move)
        let degrees: Float = side ? (circle ? -62 : -90) : (circle ? 16 : 55)
        yaw = degrees * mirrored * .pi / 180
        positionCamera()
    }

    func update(playing: Bool, slow: Bool) {
        guard let playback else { return }
        playback.speed = slow ? 0.5 : 1
        if playing { playback.resume() } else { playback.pause() }
    }

    func seek(_ seconds: TimeInterval) {
        playback?.time = min(seconds, max(0, duration - 0.0001))
    }

    @objc private func tap() { onTap?() }

    @objc private func orbit(_ gesture: UIPanGestureRecognizer) {
        let delta = gesture.translation(in: view)
        gesture.setTranslation(.zero, in: view)
        yaw -= Float(delta.x) * 0.009
        pitch = min(1.25, max(0.02, pitch + Float(delta.y) * 0.007))
        positionCamera()
    }

    @objc private func zoom(_ gesture: UIPinchGestureRecognizer) {
        let next = min(6, max(0.55, distance / Float(gesture.scale)))
        // Keep the point between the fingers in place while zooming into a boot or the ball.
        if let ray = view.ray(through: gesture.location(in: view)) {
            let axis = simd_normalize(focus - camera.position)
            let depth = simd_dot(focus - ray.origin, axis) / simd_dot(ray.direction, axis)
            let target = ray.origin + depth * ray.direction
            focus = target + (focus - target) * (next / distance)
        }
        distance = next
        gesture.scale = 1
        positionCamera()
    }

    private func positionCamera() {
        let direction = SIMD3<Float>(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
        camera.look(at: focus, from: focus + distance * direction, relativeTo: anchor)
    }
}
