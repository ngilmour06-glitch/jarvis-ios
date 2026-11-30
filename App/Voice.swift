import AVFoundation
import Speech
import SwiftUI

/// Push-to-talk speech recognition. Prefers on-device recognition when available.
@MainActor
final class VoiceInput: ObservableObject {
    @Published private(set) var listening = false
    @Published private(set) var transcript = ""
    /// Microphone loudness 0...1, for the orb.
    @Published private(set) var level: Float = 0
    @Published var problem = ""

    private let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func toggle() async {
        if listening { stop() } else { await start() }
    }

    func start() async {
        problem = ""
        guard await Self.speechAllowed() else {
            problem = "Allow Speech Recognition for JARVIS in Settings."
            return
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            problem = "Allow the microphone for JARVIS in Settings."
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            problem = "Speech recognition isn't available right now."
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            // Prefer on-device, but let Apple's servers help if the on-device model isn't ready.
            request.requiresOnDeviceRecognition = false
            request.addsPunctuation = true
            request.taskHint = .dictation
            self.request = request
            transcript = ""

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.channelCount > 0 else {
                problem = "No microphone is available."
                return
            }
            input.removeTap(onBus: 0)
            Self.feed(input, into: request, format: format) { [weak self] value in
                Task { @MainActor in self?.level = value }
            }
            engine.prepare()
            try engine.start()
            listening = true

            let started = Date()
            task = Self.recognize(with: recognizer, request: request) { [weak self] text, done in
                guard let self else { return }
                if let text { self.transcript = text }
                if done {
                    // Failing straight away (not after silence) means the mic or recognizer isn't working.
                    if self.transcript.isEmpty && Date().timeIntervalSince(started) < 1.5 {
                        self.problem = "I couldn't hear you. Check that the microphone isn't in use by another app, then tap me again."
                    }
                    self.stop()
                }
            }
        } catch {
            problem = "Couldn't start listening: \(error.localizedDescription)"
            stop()
        }
    }

    func stop() {
        guard listening || request != nil else { return }
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        request = nil
        task = nil
        listening = false
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Audio arrives on a real-time thread, so this closure must not be main-actor isolated.
    nonisolated private static func feed(_ input: AVAudioInputNode,
                                         into request: SFSpeechAudioBufferRecognitionRequest,
                                         format: AVAudioFormat,
                                         level: @escaping @Sendable (Float) -> Void) {
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
            let rms = (sum / Float(buffer.frameLength)).squareRoot()
            level(min(1, rms * 12))
        }
    }

    nonisolated private static func recognize(with recognizer: SFSpeechRecognizer,
                                              request: SFSpeechAudioBufferRecognitionRequest,
                                              update: @escaping @MainActor (String?, Bool) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString
            let done = error != nil || (result?.isFinal ?? false)
            Task { @MainActor in update(text, done) }
        }
    }

    nonisolated private static func speechAllowed() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { done in
                SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0 == .authorized) }
            }
        default: return false
        }
    }
}

/// Reads JARVIS replies aloud in the best British male voice on the device.
@MainActor
final class VoiceOutput: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    @Published private(set) var speaking = false
    /// Loudness 0...1 of the natural voice while it plays, for the orb.
    @Published private(set) var level: Float = 0
    private var player: AVAudioPlayer?
    private var meter: Timer?
    private var fetch: Task<Void, Never>?
    /// Bumps on every spoken word, so the orb can pulse with speech.
    @Published private(set) var beat = 0
    /// How much of the current line has been spoken, 0...1 (drives the word-by-word transcript).
    @Published private(set) var progress: Double = 0
    private let synthesizer = AVSpeechSynthesizer()
    private var finished: (() -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Speaks with the natural (OpenAI) voice when a client is given and the setting is on,
    /// otherwise, or if that fails, with the best British system voice.
    func speak(_ text: String, using client: JarvisClient? = nil, then: (() -> Void)? = nil) {
        let clean = Self.plain(text)
        halt()
        guard !clean.isEmpty else { then?(); return }
        finished = then
        speaking = true
        progress = 0
        let natural = UserDefaults.standard.object(forKey: "jarvis.naturalVoice") as? Bool ?? true
        guard natural, let client else { system(clean); return }
        fetch = Task { @MainActor in
            do {
                let audio = try await client.speech(clean)
                guard !Task.isCancelled, speaking else { return }
                try play(audio)
            } catch {
                guard !Task.isCancelled, speaking else { return }
                system(clean)
            }
        }
    }

    /// "Hello, sir." in the natural voice, saved on the phone after the first time so it plays instantly.
    func greet(using client: JarvisClient?, then: (() -> Void)? = nil) {
        let line = "Hello, sir."
        halt()
        finished = then
        speaking = true
        progress = 0
        let natural = UserDefaults.standard.object(forKey: "jarvis.naturalVoice") as? Bool ?? true
        let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("jarvis-greeting-v1.mp3")
        if natural, let saved = try? Data(contentsOf: file), (try? play(saved)) != nil { return }
        guard natural, let client else { system(line); return }
        fetch = Task { @MainActor in
            do {
                let audio = try await client.speech(line)
                try? audio.write(to: file, options: .atomic)
                guard !Task.isCancelled, speaking else { return }
                try play(audio)
            } catch {
                guard !Task.isCancelled, speaking else { return }
                system(line)
            }
        }
    }

    private func system(_ clean: String) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        let utterance = AVSpeechUtterance(string: clean)
        utterance.voice = Self.preferredVoice()
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.96
        utterance.pitchMultiplier = 0.92
        utterance.postUtteranceDelay = 0.05
        synthesizer.speak(utterance)
    }

    private func play(_ audio: Data) throws {
        try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try AVAudioSession.sharedInstance().setActive(true)
        let player = try AVAudioPlayer(data: audio)
        player.delegate = self
        player.isMeteringEnabled = true
        self.player = player
        guard player.play() else { throw JarvisError.invalidResponse }
        meter = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateMeter() }
        }
    }

    private func updateMeter() {
        guard let player, player.isPlaying else { level = 0; return }
        if player.duration > 0 { progress = min(1, player.currentTime / player.duration + 0.04) }
        player.updateMeters()
        let power = player.averagePower(forChannel: 0)      // -160...0 dB
        level = max(0, min(1, (power + 45) / 40))
    }

    /// Stops any audio without clearing what happens next.
    private func halt() {
        fetch?.cancel(); fetch = nil
        meter?.invalidate(); meter = nil
        player?.stop(); player = nil
        synthesizer.stopSpeaking(at: .immediate)
        level = 0
    }

    private func done() {
        progress = 1
        meter?.invalidate(); meter = nil
        player = nil
        level = 0
        speaking = false
        let next = finished
        finished = nil
        next?()
    }

    func stop() {
        finished = nil
        halt()
        speaking = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.done() }
    }

    /// Daniel (en-GB) at the best installed quality, else any British male voice.
    nonisolated static func preferredVoice() -> AVSpeechSynthesisVoice? {
        let british = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-GB" }
        func rank(_ voice: AVSpeechSynthesisVoice) -> Int {
            switch voice.quality {
            case .premium: return 3
            case .enhanced: return 2
            default: return 1
            }
        }
        let best = { (voices: [AVSpeechSynthesisVoice]) in voices.max { rank($0) < rank($1) } }
        return best(british.filter { $0.name.contains("Daniel") })
            ?? best(british.filter { $0.gender == .male })
            ?? best(british)
            ?? AVSpeechSynthesisVoice(language: "en-GB")
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
                                       utterance: AVSpeechUtterance) {
        let total = max(1, (utterance.speechString as NSString).length)
        let reached = Double(characterRange.location + characterRange.length) / Double(total)
        Task { @MainActor in
            self.beat &+= 1
            self.progress = reached
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.done() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {}

    /// Strips Markdown symbols so they aren't read out.
    nonisolated static func plain(_ text: String) -> String {
        var value = text
        for mark in ["**", "__", "`", "#", "> "] { value = value.replacingOccurrences(of: mark, with: "") }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
