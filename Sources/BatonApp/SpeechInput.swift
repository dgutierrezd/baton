@preconcurrency import AVFoundation
import Foundation
import Speech

/// Speech to text for Ask Baton, entirely on this Mac: SpeechAnalyzer + SpeechTranscriber on macOS 26+,
/// else SFSpeechRecognizer with `requiresOnDeviceRecognition`. Audio never leaves the Mac.
/// Stops by itself after a pause; `stop()` finishes early and submits what was heard.
@MainActor
final class SpeechInput {
    private var onText: ((String) -> Void)?
    private var onEnd: ((String?, String?) -> Void)?
    private var engine: AVAudioEngine?
    private var finishWork: (() async -> Void)?
    private var silenceTimer: Task<Void, Never>?
    private var latest = ""
    private var ended = false
    /// Silence after speech that ends listening.
    static let pause: Duration = .seconds(1.6)

    /// `onText`: the transcript so far. `onEnd`: the final text, or a user-facing error.
    func start(onText: @escaping (String) -> Void, onEnd: @escaping (String?, String?) -> Void) {
        self.onText = onText
        self.onEnd = onEnd
        Task {
            guard await Self.microphoneAllowed() else {
                return end(error: "Baton needs the microphone for voice input. Allow it in System Settings → Privacy & Security → Microphone.")
            }
            if #available(macOS 26, *), SpeechTranscriber.isAvailable {
                do { try await startAnalyzer(); return } catch { /* fall back below */ }
            }
            do { try await startRecognizer() } catch {
                end(error: (error as? SpeechError)?.message ?? "Couldn't start on-device speech recognition: \(error.localizedDescription)")
            }
        }
    }

    func stop() {
        guard !ended else { return }
        Task { await finishWork?(); end(text: latest) }
    }

    func cancel() {
        ended = true
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        silenceTimer?.cancel()
    }

    private func heard(_ text: String) {
        guard !ended else { return }
        latest = text
        onText?(text)
        silenceTimer?.cancel()
        silenceTimer = Task { [weak self] in
            try? await Task.sleep(for: Self.pause)
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    private func end(text: String? = nil, error: String? = nil) {
        guard !ended else { return }
        ended = true
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        silenceTimer?.cancel()
        onEnd?(text, error)
        onEnd = nil
    }

    struct SpeechError: Error { let message: String }

    static func microphoneAllowed() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    // MARK: SpeechAnalyzer (macOS 26+)

    @available(macOS 26, *)
    private func startAnalyzer() async throws {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else {
            throw SpeechError(message: "Speech isn't available for your language on this Mac.")
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()   // one-time, on-device model for this language
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechError(message: "No audio format for on-device speech.")
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        let engine = AVAudioEngine()
        let pump = AudioPump(from: engine.inputNode.outputFormat(forBus: 0), to: format) { input.yield(AnalyzerInput(buffer: $0)) }
        engine.inputNode.installTap(onBus: 0, bufferSize: 4_096, format: engine.inputNode.outputFormat(forBus: 0)) { buffer, _ in
            pump.push(buffer)
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
        try await analyzer.start(inputSequence: stream)

        let results = Task { [weak self] in
            var final = ""
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    if result.isFinal { final += text; self?.heard(final) } else { self?.heard(final + text) }
                }
            } catch {}
        }
        finishWork = {
            input.finish()
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
            _ = await results.value
        }
    }

    // MARK: SFSpeechRecognizer (on-device only)

    private func startRecognizer() async throws {
        let status = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard status == .authorized else {
            throw SpeechError(message: "Allow Speech Recognition for Baton in System Settings → Privacy & Security.")
        }
        guard let recognizer = SFSpeechRecognizer(locale: .current) ?? SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition else {
            throw SpeechError(message: "On-device speech recognition isn't available for your language, so voice input is off.")
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true      // never sent to a server
        request.shouldReportPartialResults = true
        let engine = AVAudioEngine()
        engine.inputNode.installTap(onBus: 0, bufferSize: 1_024, format: engine.inputNode.outputFormat(forBus: 0)) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
        let task = recognizer.recognitionTask(with: request) { [weak self] result, _ in
            guard let text = result?.bestTranscription.formattedString else { return }
            Task { @MainActor in self?.heard(text) }
        }
        finishWork = {
            request.endAudio()
            try? await Task.sleep(for: .milliseconds(300))
            task.finish()
        }
    }
}

/// Converts microphone buffers to the analyzer's format on the audio thread.
private final class AudioPump: @unchecked Sendable {
    let converter: AVAudioConverter?
    let target: AVAudioFormat
    let emit: (AVAudioPCMBuffer) -> Void

    init(from source: AVAudioFormat, to target: AVAudioFormat, emit: @escaping (AVAudioPCMBuffer) -> Void) {
        self.target = target
        self.emit = emit
        converter = source == target ? nil : AVAudioConverter(from: source, to: target)
    }

    func push(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return emit(buffer) }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, out.frameLength > 0 { emit(out) }
    }
}
