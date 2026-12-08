import AVFoundation
import Combine

@MainActor
final class JugglingVoiceCoach: ObservableObject {
    @Published private(set) var warning: String?
    private let speech = AVSpeechSynthesizer()
    private var previous = 0
    @Published private(set) var offset = 0
    private var endedAt: Int?
    private var best = 0
    private var candidate: String?
    private var since = 0.0
    private var active = false

    func start(best: Int) {
        reset()
        self.best = best
        active = true
    }

    func reset() {
        silence()
        active = false
        previous = 0
        offset = 0
        endedAt = nil
        warning = nil
        candidate = nil
    }

    func silence() {
        speech.stopSpeaking(at: .immediate)
    }

    private func say(_ text: String, enabled: Bool) {
        guard enabled, let utterance = LearningCoach.utterance(text) else { return }
        silence()
        speech.speak(utterance)
    }

    func endStreak(at count: Int, playerMissing: Bool, enabled: Bool) {
        guard active, endedAt == nil, count > offset else { return }
        endedAt = count
        let lastCount = count - offset
        best = max(best, lastCount)
        let prefix = playerMissing ? "Last confirmed count" : "Streak finished"
        say("\(prefix). \(lastCount) \(lastCount == 1 ? "touch" : "touches").", enabled: enabled)
    }

    func count(_ confirmed: Int, target: Int?, enabled: Bool) {
        if let endedAt, confirmed > endedAt {
            offset = endedAt
            previous = 0
            self.endedAt = nil
        }
        let total = confirmed - offset
        guard active, total > previous else { return }
        defer { previous = total }
        let milestone = total / 50 > previous / 50 ||
            [10, 25].contains { previous < $0 && total >= $0 }
        let record = best > 0 && previous <= best && total > best
        let reached = target.map { previous < $0 && total >= $0 } ?? false
        let approaching = target.map { previous < $0 - 5 && total >= $0 - 5 } ?? false
        var parts = [String]()
        if milestone || reached || record { parts.append("\(total)!") }
        if reached { parts.append("Target reached!") }
        if record { parts.append("New personal best!") }
        if approaching, !reached, let target { parts.append("\(target - total) to go!") }
        if !parts.isEmpty { say(parts.joined(separator: " "), enabled: enabled) }
    }

    func observe(box: PersonBox?, time: Double, enabled: Bool) {
        guard active else { return }
        let cue: String?
        if let box {
            cue = box.bottom >= 0.98 ? "Step back so your feet are in view." : nil
        } else {
            cue = "Tracking paused. Step back into view."
        }
        if candidate != cue {
            candidate = cue
            since = time
        }
        guard time - since >= (cue == nil ? 0.5 : 2), warning != cue else { return }
        warning = cue
        if let cue { say(cue, enabled: enabled) }
    }

    func finish(_ confirmed: Int, enabled: Bool) {
        guard active else { return }
        let total = max(0, confirmed - offset)
        reset()
        say("Finished. \(total) \(total == 1 ? "touch" : "touches").", enabled: enabled)
    }
}
