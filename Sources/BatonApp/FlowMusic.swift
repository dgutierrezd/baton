import AVFoundation
import BatonCore
import Foundation

/// Plays flow music: the built-in generative lo-fi (AVAudioEngine + `LofiGenerator`) or an internet
/// radio stream (AVPlayer), with fades. A radio that fails falls back to the built-in engine.
@MainActor
final class FlowMusic {
    private var engine: AVAudioEngine?
    private var player: AVPlayer?
    private var fade: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var configObserver: NSObjectProtocol?
    private var level: Float = 0
    private(set) var target: Float = 0.35
    private(set) var playing = false
    /// Tells the controller when the radio failed and we switched to built-in.
    var onNote: ((String?) -> Void)?

    static let fadeIn: Duration = .seconds(4)
    static let fadeOut: Duration = .seconds(3)

    func play(_ source: FlowMusicSource, radioURL: URL?, volume: Double) {
        target = Float(volume)
        if !playing {
            playing = true
            // Still fading out from the last session? Just fade the same music back in.
            if engine == nil && player == nil {
                onNote?(nil)
                if source == .radio, let radioURL { startRadio(radioURL) } else { startBuiltIn() }
            }
        }
        fadeTo(target, over: Self.fadeIn)
    }

    func stop() {
        guard playing else { return }
        playing = false
        watchdog?.cancel()
        fadeTo(0, over: Self.fadeOut) { [weak self] in self?.teardown() }
    }

    func setVolume(_ volume: Double) {
        target = Float(volume)
        guard playing, fade == nil else { return }
        apply(target)
    }

    // MARK: Built-in

    private func startBuiltIn() {
        let engine = AVAudioEngine()
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let generator = LofiGenerator(seed: UInt64.random(in: 1...UInt64.max), sampleRate: rate > 0 ? rate : 44_100)
        let node = Self.sourceNode(generator)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode,
                       format: AVAudioFormat(standardFormatWithSampleRate: generator.sampleRate, channels: 2))
        engine.mainMixerNode.outputVolume = 0
        do { try engine.start() } catch { print("Flow music: engine failed: \(error)"); return }
        self.engine = engine
        // Output device changed (headphones in/out): the engine stops; start it again.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.playing, let engine = self.engine, !engine.isRunning else { return }
                try? engine.start()
            }
        }
    }

    /// Built outside the main actor: the render block runs on the audio thread.
    private nonisolated static func sourceNode(_ generator: LofiGenerator) -> AVAudioSourceNode {
        AVAudioSourceNode { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count >= 2, let l = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let r = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            generator.render(left: l, right: r, frames: Int(frameCount))
            return noErr
        }
    }

    // MARK: Radio

    private func startRadio(_ url: URL) {
        let player = AVPlayer(url: url)
        player.volume = 0
        player.play()
        self.player = player
        // Not playing after 12 s (bad URL, offline, stream down): switch to built-in.
        watchdog = Task { [weak self] in
            for _ in 0..<24 {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !Task.isCancelled, self.playing, let player = self.player else { return }
                if player.currentItem?.status == .failed { break }
                if player.timeControlStatus == .playing { return }
            }
            guard let self, !Task.isCancelled, self.playing else { return }
            self.player?.pause()
            self.player = nil
            self.onNote?("Radio unavailable — playing built-in lo-fi")
            self.startBuiltIn()
            self.fadeTo(self.target, over: Self.fadeIn)
        }
    }

    // MARK: Fades

    private func apply(_ value: Float) {
        level = value
        engine?.mainMixerNode.outputVolume = value
        player?.volume = value
    }

    private func fadeTo(_ value: Float, over duration: Duration, then done: (() -> Void)? = nil) {
        fade?.cancel()
        let from = level
        let steps = 40
        fade = Task { [weak self] in
            for i in 1...steps {
                try? await Task.sleep(for: duration / steps)
                guard let self, !Task.isCancelled else { return }
                // Ease in-out so the start and end are soft.
                let x = Float(i) / Float(steps)
                let eased = x * x * (3 - 2 * x)
                self.apply(from + (value - from) * eased)
            }
            self?.fade = nil
            done?()
        }
    }

    private func teardown() {
        guard !playing else { return }   // started again during the fade-out
        engine?.stop()
        engine = nil
        player?.pause()
        player = nil
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
    }
}
