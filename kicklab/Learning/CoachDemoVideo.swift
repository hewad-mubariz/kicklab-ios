import AVFoundation
import SwiftUI

/// Captured coach clips are staged in app data (Application Support/LearnPreview), not in the
/// bundle: the current renders come from a trial character. Release builds keep the built-in
/// coach until licensed clips ship.
struct CoachDemoMedia: Equatable {
    let front: URL
    let side: URL
    /// The move whose clip this is. A move can borrow another's clip until it has its own.
    let move: CoachMove

    static func localPreview(for move: CoachMove) -> Self? {
        #if DEBUG
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return resolve(for: move, in: support.appendingPathComponent("LearnPreview", isDirectory: true))
        #else
        return nil
        #endif
    }

    static func resolve(for move: CoachMove, in directory: URL) -> Self? {
        for candidate in [move] + [move.fallback].compactMap({ $0 }) {
            let stems = candidate == .touchCatch ? ["TouchCatchSecondRep", candidate.stem] : [candidate.stem]
            for stem in stems {
                let front = directory.appendingPathComponent("\(stem)Front.mp4")
                let side = directory.appendingPathComponent("\(stem)Side.mp4")
                if FileManager.default.isReadableFile(atPath: front.path), FileManager.default.isReadableFile(atPath: side.path) {
                    return Self(front: front, side: side, move: candidate)
                }
            }
        }
        return nil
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
