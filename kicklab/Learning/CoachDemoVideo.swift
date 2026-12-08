import AVFoundation
import SwiftUI

/// The shipped lesson uses an animated model. Local development studies can also be clip pairs.
struct CoachDemoMedia: Equatable {
    enum Playback: Equatable {
        case model(URL)
        case clips(front: URL, side: URL)
    }

    let playback: Playback
    let move: CoachMove
    var studioBeats: CoachBeatSheet? = nil

    var modelURL: URL? {
        guard case .model(let url) = playback else { return nil }
        return url
    }

    var posterURL: URL? { modelURL?.deletingPathExtension().appendingPathExtension("jpg") }

    private static let packaged: [CoachMove: Self] = {
        guard let directory = Bundle.main.url(forResource: "CoachAssets", withExtension: "bundle")?
            .appendingPathComponent("Studio", isDirectory: true) else { return [:] }
        var media: [CoachMove: Self] = [:]
        for move in CoachMove.allCases { media[move] = studio(move, in: directory) }
        return media
    }()

    static func available(for move: CoachMove) -> Self? {
        if let media = packaged[move] ?? move.fallback.flatMap({ packaged[$0] }) { return media }
        #if DEBUG
        return DebugPreviewLibrary.media(for: move)
        #else
        return nil
        #endif
    }

    private static func studio(_ move: CoachMove, in directory: URL) -> Self? {
        let prefix = move.stem + "Studio"
        let model = directory.appendingPathComponent(prefix + ".usdz")
        guard let timing = try? Data(contentsOf: directory.appendingPathComponent(prefix + ".json")),
              let track = try? JSONDecoder().decode(StudioClipTiming.self, from: timing),
              let sheet = track.sheet(for: move) else { return nil }
        if FileManager.default.isReadableFile(atPath: model.path) {
            return Self(playback: .model(model), move: move, studioBeats: sheet)
        }
        let front = directory.appendingPathComponent(prefix + "Front.mp4")
        let side = directory.appendingPathComponent(prefix + "Side.mp4")
        guard FileManager.default.isReadableFile(atPath: front.path),
              FileManager.default.isReadableFile(atPath: side.path) else { return nil }
        return Self(playback: .clips(front: front, side: side), move: move, studioBeats: sheet)
    }

    static func resolve(for move: CoachMove, in directory: URL) -> Self? {
        for candidate in [move] + [move.fallback].compactMap({ $0 }) {
            if let media = studio(candidate, in: directory) { return media }
            let stems = candidate == .touchCatch ? ["TouchCatchSecondRep", candidate.stem] : [candidate.stem]
            for stem in stems {
                let front = directory.appendingPathComponent("\(stem)Front.mp4")
                let side = directory.appendingPathComponent("\(stem)Side.mp4")
                if FileManager.default.isReadableFile(atPath: front.path), FileManager.default.isReadableFile(atPath: side.path) {
                    return Self(playback: .clips(front: front, side: side), move: candidate)
                }
            }
        }
        return nil
    }
}

#if DEBUG
/// Development clips copied into Application Support/LearnPreview. Lookups are kept until the folder
/// changes, so drawing Learn never reads the disk (it cost about 50 ms each time the tab appeared).
private enum DebugPreviewLibrary {
    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        .first?.appendingPathComponent("LearnPreview", isDirectory: true)
    private static var stamp: Date?
    private static var checked = Date.distantPast
    private static var found: [CoachMove: CoachDemoMedia?] = [:]

    static func media(for move: CoachMove) -> CoachDemoMedia? {
        guard let folder else { return nil }
        // Look at the folder at most once a second; a copied clip shows up on the next check.
        if Date().timeIntervalSince(checked) > 1 {
            checked = Date()
            let modified = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if modified != stamp {
                stamp = modified
                found = [:]
            }
        }
        if let cached = found[move] { return cached }
        let media = CoachDemoMedia.resolve(for: move, in: folder)
        found[move] = media
        return media
    }
}
#endif

/// Contact frames are zero-based. Ring centres use the lesson player's 600 × 800 canvas.
private struct StudioClipTiming: Decodable {
    struct Contact: Decodable {
        let frame: Int
        let x: CGFloat
        let y: CGFloat
        let world: SIMD3<Float>?
    }

    let framesPerSecond: Int
    let frameCount: Int
    let contacts: [Contact]

    func sheet(for move: CoachMove) -> CoachBeatSheet? {
        let chips: [String]
        let opening: String
        let cues: [(chip: Int, say: String, marksContact: Bool)]
        if move == .lacesSlow {
            chips = ["LACES"]
            opening = "Watch the top of the boot."
            cues = [(0, "Meet it on your laces.", true)]
        } else if move == .aroundWorldLift {
            chips = ["LIFT"]
            opening = "Watch the lower edge of the ball."
            cues = [(0, "Brush up and start inwards.", true)]
        } else if move == .bounceAroundWorld {
            chips = ["BOUNCE", "LIFT", "CIRCLE", "TOUCH"]
            opening = "Give it one bounce."
            cues = [(0, "Let it bounce once.", true), (1, "Brush up under the edge.", true),
                    (2, "Bring your foot over the ball.", false), (3, "Meet it again with the same foot.", true)]
        } else if move == .aroundTheWorld {
            chips = ["SET", "LIFT", "CIRCLE", "TOUCH"]
            opening = "Start with a steady juggle."
            cues = [(0, "One steady touch.", true), (1, "Brush up and start inwards.", true),
                    (2, "Over the ball, then down the outside.", false), (3, "Same foot. Juggle on.", true)]
        } else {
            guard let template = CoachBeatSheet.clip(move) else { return nil }
            chips = template.chips
            opening = template.opening
            let beats = move == .touchCatch ? template.beats.prefix(chips.count) : template.beats[...]
            cues = beats.map { ($0.chip, $0.say, $0.ring != nil) }
        }
        guard framesPerSecond > 0, frameCount > 0, contacts.count == cues.count else { return nil }
        var beats: [CoachBeat] = []
        var lastFrame = -1
        for (pose, beat) in zip(contacts, cues) {
            guard pose.frame > lastFrame, pose.frame < frameCount, (0...600).contains(pose.x),
                  (0...800).contains(pose.y) else { return nil }
            beats.append(CoachBeat(time: Double(pose.frame) / Double(framesPerSecond), chip: beat.chip,
                                   say: beat.say, ring: beat.marksContact ? CGPoint(x: pose.x, y: pose.y) : nil,
                                   worldContact: beat.marksContact ? pose.world : nil))
            lastFrame = pose.frame
        }
        return CoachBeatSheet(duration: Double(frameCount) / Double(framesPerSecond), chips: chips,
                              opening: opening, beats: beats)
    }
}

/// A muted, looping coach clip. Reports its playhead to a `CoachClock` for the caption and ring.
struct CoachDemoVideo: UIViewRepresentable {
    let url: URL
    let playing: Bool
    var slow = false
    var clock: CoachClock?
    var onFailure: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.videoLayer.videoGravity = .resizeAspect
        context.coordinator.update(view, url: url, playing: playing, slow: slow, clock: clock, onFailure: onFailure)
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        context.coordinator.update(view, url: url, playing: playing, slow: slow, clock: clock, onFailure: onFailure)
    }

    static func dismantleUIView(_ view: Surface, coordinator: Coordinator) {
        coordinator.stop()
        view.videoLayer.player = nil
    }

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var videoLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    @MainActor
    final class Coordinator {
        private var player: AVQueuePlayer?
        private var looper: AVPlayerLooper?
        private var observations: [NSKeyValueObservation] = []
        private var itemObservation: NSKeyValueObservation?
        private var timeObserver: Any?
        private var currentURL: URL?
        private var wantsPlayback = false
        private var playbackRate: Float = 1
        private var loading = false
        private var pendingSeek = CMTime.zero
        private var seekStarted = false
        private weak var clock: CoachClock?

        func update(_ view: Surface, url: URL, playing: Bool, slow: Bool, clock: CoachClock?, onFailure: @escaping () -> Void) {
            wantsPlayback = playing
            playbackRate = slow ? 0.5 : 1
            self.clock = clock
            if currentURL != url {
                let previousTime = loading ? pendingSeek : (player?.currentTime() ?? .zero)
                stop()
                currentURL = url
                loading = true
                let item = AVPlayerItem(url: url)
                let queue = AVQueuePlayer()
                queue.isMuted = true
                queue.automaticallyWaitsToMinimizeStalling = false
                player = queue
                let loop = AVPlayerLooper(player: queue, templateItem: item)
                looper = loop
                view.videoLayer.player = queue
                observations.append(queue.observe(\.status, options: [.initial, .new]) { [weak self] queue, _ in
                    guard queue.status == .failed else { return }
                    Task { @MainActor [weak self] in
                        guard self?.player === queue else { return }
                        self?.stop()
                        onFailure()
                    }
                })
                observations.append(loop.observe(\.status, options: [.initial, .new]) { [weak self, weak queue] loop, _ in
                    guard loop.status == .failed else { return }
                    Task { @MainActor [weak self, weak queue] in
                        guard let queue, self?.player === queue else { return }
                        self?.stop()
                        onFailure()
                    }
                })
                // Front and side share timing: switching angle keeps the phase of the loop.
                pendingSeek = previousTime
                // The looper fills the queue asynchronously; seeking before its first item is ready is lost.
                observations.append(queue.observe(\.currentItem, options: [.initial, .new]) { [weak self] queue, _ in
                    Task { @MainActor [weak self] in
                        self?.prepareFirstFrame(queue, onFailure: onFailure)
                    }
                })
                timeObserver = queue.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self, weak queue] _ in
                    MainActor.assumeIsolated {
                        guard let queue, self?.player === queue else { return }
                        self?.report()
                    }
                }
            }
            synchronize()
        }

        private func prepareFirstFrame(_ queue: AVQueuePlayer, onFailure: @escaping () -> Void) {
            guard player === queue, loading, !seekStarted, let item = queue.currentItem else { return }
            itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self, weak queue] item, _ in
                Task { @MainActor [weak self, weak queue] in
                    guard let self, let queue, self.player === queue, self.loading, !self.seekStarted else { return }
                    if item.status == .failed {
                        self.stop()
                        onFailure()
                    } else if item.status == .readyToPlay {
                        self.seekStarted = true
                        self.seekFirstFrame(queue)
                    }
                }
            }
        }

        private func seekFirstFrame(_ queue: AVQueuePlayer) {
            let duration = queue.currentItem?.duration.seconds ?? 0
            let seconds = pendingSeek.seconds.isFinite ? max(0, pendingSeek.seconds) : 0
            let phase = duration.isFinite && duration > 0 ? seconds.truncatingRemainder(dividingBy: duration) : seconds
            let target = CMTime(seconds: phase, preferredTimescale: 600)
            queue.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak queue] _ in
                Task { @MainActor [weak self, weak queue] in
                    guard let queue, self?.player === queue else { return }
                    self?.itemObservation?.invalidate()
                    self?.itemObservation = nil
                    self?.loading = false
                    self?.synchronize()
                }
            }
        }

        private func synchronize() {
            guard !loading else { return }
            if wantsPlayback { player?.playImmediately(atRate: playbackRate) } else { player?.pause() }
            report()
        }

        private func report() {
            guard let clock, let player, !loading else { return }
            clock.anchor(media: player.currentTime().seconds, rate: Double(player.rate),
                         duration: player.currentItem?.duration.seconds)
        }

        func stop() {
            observations.forEach { $0.invalidate() }
            observations.removeAll()
            itemObservation?.invalidate()
            itemObservation = nil
            if let timeObserver { player?.removeTimeObserver(timeObserver) }
            timeObserver = nil
            player?.pause()
            looper?.disableLooping()
            looper = nil
            player?.removeAllItems()
            player = nil
            currentURL = nil
            loading = false
            seekStarted = false
        }
    }
}
