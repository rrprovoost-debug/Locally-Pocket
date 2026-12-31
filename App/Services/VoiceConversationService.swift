import Foundation
import AVFoundation
import Speech

enum VoicePhase: Equatable {
    case idle
    case listening
    case thinking
    case speaking
    case error(String)

    var label: String {
        switch self {
        case .idle: return "Tap mic to talk"
        case .listening: return "Listening…"
        case .thinking: return "Thinking locally…"
        case .speaking: return "Speaking…"
        case .error(let msg): return msg
        }
    }
}

@MainActor
final class VoiceConversationService: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var phase: VoicePhase = .idle
    @Published var liveTranscript: String = ""
    @Published var spokenReplyPreview: String = ""
    @Published var autoListen: Bool = true
    @Published var audioLevel: Float = 0

    var onTurnCompleted: ((String) -> Void)?

    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var recognizer: SFSpeechRecognizer? = nil
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest? = nil
    private var recognitionTask: SFSpeechRecognitionTask? = nil
    private var silenceTimer: Task<Void, Never>? = nil
    private var hasHeardSpeech = false
    private var tapInstalled = false
    private var isEndingTurn = false

    // Streaming TTS sentence tracker
    private var spokenCharCount = 0
    private var queuedUtterances = 0
    private var streamFinished = false
    private var shouldRestartListenAfterSpeech = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func requestPermissionsAndStart() async {
        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else {
            phase = .error("Speech recognition permission denied in Settings.")
            return
        }

        let micGranted = await AVAudioApplication.requestRecordPermission()
        guard micGranted else {
            phase = .error("Microphone permission denied in Settings.")
            return
        }

        startListening()
    }

    func startListening() {
        stopAudioCaptureOnly()
        synthesizer.stopSpeaking(at: .immediate)
        queuedUtterances = 0
        shouldRestartListenAfterSpeech = false
        streamFinished = false
        spokenCharCount = 0
        liveTranscript = ""
        hasHeardSpeech = false
        isEndingTurn = false
        audioLevel = 0

        let activeRecognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        guard let activeRecognizer, activeRecognizer.isAvailable else {
            phase = .error("Speech recognizer unavailable on this device.")
            return
        }
        recognizer = activeRecognizer

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            phase = .error("Audio session error: \(error.localizedDescription)")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if activeRecognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            phase = .error("Microphone input format unavailable.")
            return
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            let level = Self.rmsLevel(buffer: buffer)
            Task { @MainActor [weak self] in
                guard let self, self.phase == .listening else { return }
                self.audioLevel = level
            }
        }
        tapInstalled = true

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            stopAudioCaptureOnly()
            phase = .error("Could not start microphone: \(error.localizedDescription)")
            return
        }

        phase = .listening

        recognitionTask = activeRecognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self, !self.isEndingTurn else { return }
                if let result {
                    let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        self.liveTranscript = text
                        self.hasHeardSpeech = true
                        self.scheduleSilenceCommit()
                    }
                    if result.isFinal {
                        self.commitCurrentTurn()
                        return
                    }
                }
                if error != nil && self.hasHeardSpeech && !self.liveTranscript.isEmpty {
                    self.commitCurrentTurn()
                }
            }
        }
    }

    func commitCurrentTurn() {
        guard !isEndingTurn else { return }
        let text = liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isEndingTurn = true
        stopAudioCaptureOnly()
        spokenCharCount = 0
        queuedUtterances = 0
        streamFinished = false
        shouldRestartListenAfterSpeech = autoListen
        spokenReplyPreview = ""
        phase = .thinking
        onTurnCompleted?(text)
    }

    func beginAssistantTurn() {
        stopAudioCaptureOnly()
        spokenCharCount = 0
        queuedUtterances = 0
        streamFinished = false
        shouldRestartListenAfterSpeech = autoListen
        spokenReplyPreview = ""
        phase = .thinking
    }

    func speakDelta(fullText: String) {
        let speakable = Self.cleanForSpeech(fullText)
        spokenReplyPreview = speakable
        guard speakable.count > spokenCharCount else { return }

        let startIdx = speakable.index(speakable.startIndex, offsetBy: spokenCharCount)
        let unread = String(speakable[startIdx...])

        // Queue completed sentences so speech starts quickly while streaming.
        var consumed = 0
        let chars = Array(unread)
        var segmentStart = 0
        for i in 0..<chars.count {
            let ch = chars[i]
            let isBoundary = ch == "." || ch == "!" || ch == "?" || ch == "\n"
            let nextIsSpaceOrEnd = (i + 1 >= chars.count) || chars[i + 1] == " " || chars[i + 1] == "\n"
            if isBoundary && nextIsSpaceOrEnd && (i - segmentStart >= 10) {
                let sentence = String(chars[segmentStart...i]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !sentence.isEmpty {
                    enqueueSpeech(sentence)
                }
                segmentStart = i + 1
                consumed = i + 1
            }
        }
        spokenCharCount += consumed
    }

    func finishAssistantTurn(fullText: String) {
        streamFinished = true
        let speakable = Self.cleanForSpeech(fullText)
        spokenReplyPreview = speakable

        if speakable.count > spokenCharCount {
            let startIdx = speakable.index(speakable.startIndex, offsetBy: spokenCharCount)
            let remainder = String(speakable[startIdx...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !remainder.isEmpty {
                enqueueSpeech(remainder)
            }
            spokenCharCount = speakable.count
        }

        if queuedUtterances == 0 && !synthesizer.isSpeaking {
            if autoListen {
                startListening()
            } else {
                phase = .idle
            }
        }
    }

    func interrupt() {
        shouldRestartListenAfterSpeech = false
        synthesizer.stopSpeaking(at: .immediate)
        queuedUtterances = 0
        stopAudioCaptureOnly()
        audioLevel = 0
        phase = .idle
    }

    func stopSession() {
        shouldRestartListenAfterSpeech = false
        streamFinished = false
        synthesizer.stopSpeaking(at: .immediate)
        queuedUtterances = 0
        stopAudioCaptureOnly()
        audioLevel = 0
        phase = .idle
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func stopAudioCaptureOnly() {
        silenceTimer?.cancel()
        silenceTimer = nil
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
    }

    private func scheduleSilenceCommit() {
        silenceTimer?.cancel()
        silenceTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1450))
            guard let self, !Task.isCancelled, self.phase == .listening else { return }
            self.commitCurrentTurn()
        }
    }

    private func enqueueSpeech(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = bestVoice()
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.04
        utterance.pitchMultiplier = 1.0
        utterance.preUtteranceDelay = 0.02
        utterance.postUtteranceDelay = 0.04

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
        } catch {}

        queuedUtterances += 1
        phase = .speaking
        synthesizer.speak(utterance)
    }

    private func bestVoice() -> AVSpeechSynthesisVoice? {
        let langPrefix = String((Locale.current.language.languageCode?.identifier ?? "en"))
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix(langPrefix.lowercased())
        }
        if let premium = candidates.first(where: { $0.quality == .premium }) { return premium }
        if let enhanced = candidates.first(where: { $0.quality == .enhanced }) { return enhanced }
        return AVSpeechSynthesisVoice(language: Locale.current.identifier)
            ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.queuedUtterances = max(0, self.queuedUtterances - 1)
            if self.queuedUtterances == 0 && self.streamFinished {
                if self.shouldRestartListenAfterSpeech && self.autoListen {
                    try? await Task.sleep(for: .milliseconds(250))
                    if self.phase == .speaking || self.phase == .idle {
                        self.startListening()
                    }
                } else {
                    self.phase = .idle
                }
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.queuedUtterances = 0
        }
    }

    static func cleanForSpeech(_ text: String) -> String {
        var s = text
        // Replace fenced code blocks with a brief spoken note.
        s = s.replacingOccurrences(of: #"```[\s\S]*?```"#, with: " I put a code block on screen. ", options: .regularExpression)
        // Strip markdown links [label](url) -> label
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
        // Strip bold/italic/heading/inline-code markers
        s = s.replacingOccurrences(of: #"[*_`#>~]+"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\n{2,}"#, with: "\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func rmsLevel(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData?[0] else { return 0 }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<frameLength {
            let sample = channelData[i]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(frameLength))
        return min(max(rms * 10.0, 0), 1)
    }
}
