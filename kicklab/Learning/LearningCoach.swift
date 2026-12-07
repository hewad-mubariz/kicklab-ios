import AVFoundation
import Combine

/// Output-only prompts. The coach never claims to have observed a touch.
@MainActor
final class LearningCoach: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    enum Mode { case demonstration, practice, reflection }
    @Published private(set) var mode: Mode = .demonstration
    @Published private(set) var caption = "Let's try together. One little step at a time."
    @Published private(set) var speaking = false
    @Published private(set) var round = 0
    @Published var voiceEnabled = true { didSet { if !voiceEnabled { stopSpeech() } } }
    @Published private(set) var voiceUnavailable = false
    private let speech = AVSpeechSynthesizer()
    private var lastCue: (text: String, arguments: [CVarArg])?
    private var practice: Task<Void, Never>?
    private var oldAudio: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    private var interruption: NSObjectProtocol?

    override init() {
        super.init()
        speech.delegate = self
        interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                               object: nil, queue: .main) { [weak self] note in
            guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  type == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor [weak self] in self?.pause() }
        }
    }
    deinit {
        practice?.cancel()
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
    }
    func start(_ lesson: LearnLesson) {
        practice?.cancel()
        mode = .practice; round = 0
        say("Let's try together. Have your ball ready. Three tries, at your pace.")
        practice = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(7))
                for (index, cue) in lesson.practiceCues.enumerated() {
                    try Task.checkCancellation()
                    guard let self else { return }
                    self.round = index + 1; self.say(cue)
                    try await Task.sleep(for: .seconds(10))
                }
                try Task.checkCancellation()
                guard let self else { return }
                self.mode = .reflection
                self.say("Take a breath. How did that feel? We can try again or make it a little easier.")
                self.practice = nil
            } catch { /* Pausing, leaving and restarting cancel all pending cues. */ }
        }
    }
    func finish() {
        practice?.cancel(); practice = nil; mode = .reflection
        say("How did that feel? Choose what works for you.")
    }
    func pause() {
        practice?.cancel(); practice = nil
        if mode == .practice {
            mode = .demonstration
            caption = "Take your time. Start a fresh round when you're ready."
        }
        stopSpeech()
    }
    func reset() { pause(); mode = .demonstration; round = 0 }
    func say(_ text: String, _ arguments: CVarArg...) {
        lastCue = (text, arguments)
        speak(text, arguments: arguments)
    }
    func repeatLastCue() {
        if let lastCue { speak(lastCue.text, arguments: lastCue.arguments) }
    }
    /// An explicit replay speaks once, even when automatic cues are muted.
    func replayCue(_ text: String) {
        speak(text, arguments: [], requestedByPlayer: true)
    }
    private func speak(_ text: String, arguments: [CVarArg], requestedByPlayer: Bool = false) {
        stopSpeech()
        caption = CoachSpeech.text(text, arguments: arguments)
        guard voiceEnabled || requestedByPlayer else { return }
        guard let utterance = Self.utterance(text, arguments: arguments) else {
            voiceUnavailable = true; return
        }
        voiceUnavailable = false
        let audio = AVAudioSession.sharedInstance()
        // While the camera records for the touch counter it owns the session (play and record,
        // to the speaker). Speak through it rather than switching it to playback.
        if audio.category != .playAndRecord {
            oldAudio = (audio.category, audio.mode, audio.categoryOptions)
            do {
                try audio.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
                try audio.setActive(true)
            } catch { restoreAudio(); voiceUnavailable = true; return }
        }
        speaking = true; speech.speak(utterance)
    }
    static func utterance(_ text: String, arguments: [CVarArg] = [], language: String = AppLanguage.current,
                          voices: [AVSpeechSynthesisVoice]? = nil) -> AVSpeechUtterance? {
        let translated = CoachSpeech.translation(text, arguments: arguments, language: language)
        let requested = translated == nil ? "en" : language
        let accents = requested == "en" ? ["en-GB", "en-US"] : [requested, "en-GB", "en-US"]
        let system = accents.compactMap { AVSpeechSynthesisVoice(language: $0) }
        let preferred = Set(system.map(\.identifier))
        let available = (voices ?? AVSpeechSynthesisVoice.speechVoices()).filter {
            $0.voiceTraits.intersection([.isNoveltyVoice, .isPersonalVoice]).isEmpty
        }
        func best(_ code: String) -> AVSpeechSynthesisVoice? {
            let base = Locale(identifier: code).language.languageCode
            let matching = available.filter { Locale(identifier: $0.language).language.languageCode == base }
            func rank(_ voice: AVSpeechSynthesisVoice) -> (Int, Int, Int, String) {
                (-voice.quality.rawValue, accents.firstIndex(of: voice.language) ?? accents.count,
                 preferred.contains(voice.identifier) ? 0 : 1, voice.identifier)
            }
            return matching.min { rank($0) < rank($1) }
        }
        let voice: AVSpeechSynthesisVoice
        let line: String
        if let translated, let local = best(requested) {
            voice = local
            line = translated
        } else if let english = best("en") {
            voice = english
            line = CoachSpeech.text(text, arguments: arguments, language: "en")
        } else { return nil }
        let utterance = AVSpeechUtterance(string: line)
        utterance.voice = voice
        return utterance
    }
    private func stopSpeech() {
        speech.stopSpeaking(at: .immediate); speaking = false; restoreAudio()
    }
    private func restoreAudio() {
        guard let oldAudio else { return }; self.oldAudio = nil
        let audio = AVAudioSession.sharedInstance()
        try? audio.setActive(false, options: .notifyOthersOnDeactivation)
        try? audio.setCategory(oldAudio.0, mode: oldAudio.1, options: oldAudio.2)
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, !self.speech.isSpeaking else { return }
            self.speaking = false; self.restoreAudio()
        }
    }
}

/// Keep the words and the speaking voice in the same language, including nested lesson cues.
enum CoachSpeech {
    static func text(_ key: String, arguments: [CVarArg] = [], language: String = AppLanguage.current) -> String {
        translation(key, arguments: arguments, language: language)
            ?? translation(key, arguments: arguments, language: "en") ?? key
    }

    static func translation(_ key: String, arguments: [CVarArg], language: String) -> String? {
        func pattern(_ source: String) -> String? {
            if language == "en" { return source }
            let missing = "__missing_coach_line__"
            let value = AppLanguage.bundle(for: language)?.localizedString(forKey: source, value: missing, table: "CoachSpeech")
            return value == missing ? nil : value
        }
        guard let format = pattern(key) else { return nil }
        if arguments.isEmpty { return format }
        var values: [CVarArg] = []
        for argument in arguments {
            if let source = argument as? String {
                guard let value = pattern(source) else { return nil }
                values.append(value)
            } else { values.append(argument) }
        }
        return String(format: format, locale: Locale(identifier: language), arguments: values)
    }
}
