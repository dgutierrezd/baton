import Foundation

/// Small, fast, seedable PRNG (SplitMix64) so the music is reproducible per seed.
public struct SeededRandom: Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// 0..<1
    public mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    public mutating func chance(_ p: Double) -> Bool { unit() < p }
    public mutating func range(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * unit() }
    public mutating func pick<T>(_ items: [T]) -> T { items[Int(next() % UInt64(items.count))] }
}

/// A generative lo-fi hip-hop engine: swung drums, jazzy 7th/9th chords on a warm electric piano, a soft
/// bass, vinyl crackle, tape wobble, a little room and a gentle low-pass, all synthesized sample by sample.
///
/// Pure DSP with no allocation after `init`, so the same object renders offline (tests, WAV export) or in
/// an `AVAudioSourceNode` render callback. Not thread-safe: render from one thread at a time.
public final class LofiGenerator: @unchecked Sendable {
    public let sampleRate: Double
    public let seed: UInt64
    /// 75–85, chosen by the seed.
    public let bpm: Double

    // MARK: Music theory

    enum Quality { case maj7, maj9, m7, m9, dom9, dom13, maj7s11 }

    static func intervals(_ q: Quality) -> [Int] {
        switch q {   // rootless voicings: the bass has the root
        case .maj7: [4, 7, 11]
        case .maj9: [4, 7, 11, 14]
        case .m7: [3, 7, 10]
        case .m9: [3, 7, 10, 14]
        case .dom9: [4, 10, 14]
        case .dom13: [4, 10, 14, 21]
        case .maj7s11: [4, 11, 14, 18]
        }
    }

    /// (degree in semitones from the key's tonic, quality); each chord lasts two bars.
    static let progressions: [[(Int, Quality)]] = [
        [(2, .m9), (7, .dom13), (0, .maj9), (9, .m9)],        // ii–V–I–vi
        [(0, .maj9), (9, .m9), (2, .m9), (7, .dom9)],         // I–vi–ii–V
        [(5, .maj9), (4, .m7), (2, .m9), (0, .maj9)],         // IV–iii–ii–I
        [(9, .m9), (2, .m9), (7, .dom13), (0, .maj7)],        // vi–ii–V–I
        [(0, .maj9), (5, .maj7s11), (0, .maj9), (5, .maj9)],  // I–IV vamp
    ]
    /// Tonic pitch classes that sit well for a mid-register EP.
    static let keys = [0, 2, 3, 5, 7, 8, 10]   // C D E♭ F G A♭ B♭

    static func frequency(_ midi: Double) -> Float { Float(440 * pow(2, (midi - 69) / 12)) }

    /// Rootless voicing packed between E3 and D5.
    static func voicing(root: Int, _ q: Quality) -> [Int] {
        let notes = intervals(q).map { i -> Int in
            var n = root + i
            while n < 52 { n += 12 }
            while n > 74 { n -= 12 }
            return n
        }
        return Array(Set(notes)).sorted()
    }

    // MARK: Voices

    enum Kind { case keys, lead, bass }

    struct Tone {
        var active = false
        var kind = Kind.keys
        var freq: Float = 0
        var p1: Float = 0, p2: Float = 0, p3: Float = 0
        /// Negative while waiting out a strum/humanize delay.
        var age = 0
        var releaseAge = Int.max
        var velocity: Float = 0
        var pan: Float = 0
    }

    struct Drum {
        var active = false
        var age = 0
        var velocity: Float = 0
        var phase: Float = 0
        var lp1: Float = 0, lp2: Float = 0
    }

    private var tones = [Tone](repeating: Tone(), count: 28)
    private var kick = Drum(), snare = Drum()
    private var hats = [Drum](repeating: Drum(), count: 2)
    private var nextHat = 0

    // MARK: Song state

    private var events: SeededRandom
    private var noise: UInt32
    private var sample = 0
    private var step = 0
    private var nextStepAt = 0.0
    private let eighth: Double
    private let swing: Double
    private var tonic: Int
    private var progression: Int
    private var chord: [Int] = []
    private var chordRoot = 0
    private var kickPattern: [Int] = [0, 5]
    private var compPattern: [Int] = [0]
    private var breakdown = false

    // MARK: Effects state

    private var lowL: (Float, Float) = (0, 0), lowR: (Float, Float) = (0, 0)
    private var lowCoef: Float = 0.3
    private var bedLP: Float = 0
    private var crackleL: Float = 0, crackleR: Float = 0
    private let reverb: Reverb

    public init(seed: UInt64, sampleRate: Double = 44_100) {
        self.seed = seed
        self.sampleRate = sampleRate
        var rng = SeededRandom(seed: seed)
        bpm = rng.range(75, 85).rounded()
        eighth = 60 / bpm / 2 * sampleRate
        swing = rng.range(0.14, 0.2)   // the off-beat 8th lands ~57–60% through the beat
        tonic = rng.pick(Self.keys)
        progression = Int(rng.next() % UInt64(Self.progressions.count))
        noise = UInt32(truncatingIfNeeded: rng.next()) | 1
        events = rng
        reverb = Reverb(sampleRate: sampleRate)
    }

    /// Renders `frames` stereo samples (non-interleaved) into the two buffers.
    public func render(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        let sr = Float(sampleRate)
        for i in 0..<frames {
            while Double(sample) >= nextStepAt { onStep() }
            let t = Float(Double(sample) / sampleRate)
            // Tape: slow wow and faint flutter bend every pitch together.
            let wobble = 1 + 0.0022 * sinf(2 * .pi * 0.43 * t) + 0.0005 * sinf(2 * .pi * 5.1 * t)
            // Tremolo that pans gently, like an old suitcase Rhodes.
            let trem = sinf(2 * .pi * 4.2 * t)
            let tremL = 1 - 0.14 * (0.5 + 0.5 * trem), tremR = 1 - 0.14 * (0.5 - 0.5 * trem)

            var keysL: Float = 0, keysR: Float = 0, low: Float = 0
            for v in tones.indices where tones[v].active {
                let out = toneSample(&tones[v], sr: sr, wobble: wobble)
                switch tones[v].kind {
                case .bass: low += out
                case .keys, .lead:
                    keysL += out * (1 - tones[v].pan) * tremL
                    keysR += out * (1 + tones[v].pan) * tremR
                }
            }
            let k = kickSample(sr: sr)
            let sn = snareSample(sr: sr)
            var hat: Float = 0
            for h in hats.indices where hats[h].active { hat += hatSample(&hats[h], sr: sr) }

            // Room: keys and snare into a small dark reverb.
            let (revL, revR) = reverb.process((keysL + keysR) * 0.5 * 0.28 + sn * 0.25)

            var l = keysL + low + k + sn * 0.95 + hat * 0.8 + revL
            var r = keysR + low + k + sn * 1.05 + hat * 1.2 + revR

            // Gentle 2-pole low-pass, its cutoff breathing slowly between ~2.6 and ~3.8 kHz.
            if i & 63 == 0 {
                let cutoff = 3_200 + 600 * sinf(2 * .pi * 0.05 * t)
                lowCoef = 1 - expf(-2 * .pi * cutoff / sr)
            }
            lowL.0 += lowCoef * (l - lowL.0); lowL.1 += lowCoef * (lowL.0 - lowL.1)
            lowR.0 += lowCoef * (r - lowR.0); lowR.1 += lowCoef * (lowR.0 - lowR.1)
            l = lowL.1; r = lowR.1

            // Vinyl: a soft noise bed and sparse crackle on top.
            bedLP += 0.18 * (white() - bedLP)
            let bed = bedLP * 0.012
            if Float(unitNoise()) < 6 / sr {
                let pop = powf(Float(unitNoise()), 3) * 0.22 * (white() > 0 ? 1 : -1)
                if white() > 0 { crackleL += pop } else { crackleR += pop }
            }
            crackleL *= 0.86; crackleR *= 0.86
            l += bed + crackleL
            r += bed + crackleR

            // Master: fixed headroom, then a soft limiter that can never exceed 0.9.
            left[i] = 0.9 * tanhf(l * 0.8 / 0.9)
            right[i] = 0.9 * tanhf(r * 0.8 / 0.9)
            sample += 1
        }
    }

    /// Convenience for tests and WAV export.
    public func render(frames: Int) -> (left: [Float], right: [Float]) {
        var l = [Float](repeating: 0, count: frames), r = [Float](repeating: 0, count: frames)
        l.withUnsafeMutableBufferPointer { lp in
            r.withUnsafeMutableBufferPointer { rp in render(left: lp.baseAddress!, right: rp.baseAddress!, frames: frames) }
        }
        return (l, r)
    }

    // MARK: Sequencing

    private func stepTime(_ k: Int) -> Double { Double(k) * eighth + (k % 2 == 1 ? swing * eighth : 0) }

    private func onStep() {
        let k = step
        step += 1
        nextStepAt = stepTime(step)
        let inBar = k % 8, bar = k / 8, inSection = bar % 8
        let prog = Self.progressions[progression]

        if inBar == 0 {
            if inSection == 0 && bar > 0 { newSection() }
            if bar % 2 == 0 {
                let (degree, quality) = prog[inSection / 2]
                chordRoot = tonic + degree
                chord = Self.voicing(root: chordRoot + 48, quality)
            }
            compPattern = events.pick([[0], [0, 3], [0, 5], [0, 3, 6], [0, 6], [0, 2, 5]])
        }

        // Keys: a strummed chord on each comp hit (the first hit of a chord a little stronger).
        if compPattern.contains(inBar) {
            releaseAll(.keys)
            let strong = inBar == 0 && bar % 2 == 0
            var delay = events.range(0, 0.02)
            for note in chord {
                trigger(.keys, midi: note, velocity: Float(events.range(strong ? 0.75 : 0.5, strong ? 0.9 : 0.7)),
                        delay: delay, pan: Float((Double(note) - 63) / 30))
                delay += events.range(0.008, 0.02)
            }
        }
        // A sparse melody from the chord's own tones, an octave up.
        if inBar % 2 == 0, inSection > 0 || bar > 0, events.chance(breakdown ? 0.3 : 0.17) {
            let upper = chord.map { $0 + 12 }.filter { $0 <= 86 }
            if !upper.isEmpty {
                trigger(.lead, midi: events.pick(upper), velocity: Float(events.range(0.35, 0.55)),
                        delay: events.range(0, 0.03), pan: Float(events.range(-0.3, 0.3)))
            }
        }

        // Bass: the root on 1, sometimes a fifth or octave later in the bar, an approach note before a change.
        let bassRoot = 36 + ((chordRoot % 12) + 12) % 12 - (((chordRoot % 12) + 12) % 12 > 7 ? 12 : 0)
        if inBar == 0 {
            trigger(.bass, midi: bassRoot, velocity: 0.9, delay: events.range(0, 0.01), pan: 0)
        } else if inBar == 5, events.chance(0.45) {
            trigger(.bass, midi: bassRoot + events.pick([7, 12, 0]), velocity: 0.7, delay: events.range(0, 0.012), pan: 0)
        } else if inBar == 7, bar % 2 == 1, events.chance(0.3) {
            let nextDegree = prog[(inSection / 2 + 1) % prog.count].0
            let target = 36 + (((tonic + nextDegree) % 12) + 12) % 12
            trigger(.bass, midi: target + events.pick([-1, 1, 2]), velocity: 0.55, delay: 0, pan: 0)
        }

        // Drums: nothing for the first bar, hats only during a breakdown.
        guard bar > 0 else { return }
        if !breakdown {
            if kickPattern.contains(inBar) || (inBar == 7 && events.chance(0.12)) {
                hit(&kick, velocity: Float(events.range(0.75, 0.95)), delay: events.range(0, 0.008))
            }
            if inBar == 2 || inBar == 6 {
                hit(&snare, velocity: Float(events.range(0.55, 0.75)), delay: events.range(0.004, 0.018))
            }
        }
        if events.chance(0.92) {
            let downbeat = inBar % 2 == 0
            hit(&hats[nextHat], velocity: Float(events.range(downbeat ? 0.45 : 0.25, downbeat ? 0.7 : 0.5)),
                delay: events.range(0, 0.012))
            nextHat = (nextHat + 1) % hats.count
        }
    }

    private func newSection() {
        if events.chance(0.35) {
            let others = Self.progressions.indices.filter { $0 != progression }
            progression = events.pick(others)
        }
        if events.chance(0.2) { tonic = (tonic + events.pick([5, 7, -2, 2]) + 12) % 12 }
        breakdown = !breakdown && events.chance(0.15)
        kickPattern = events.pick([[0, 5], [0, 3, 5], [0, 5, 7], [0, 4]])
    }

    // MARK: Voices

    private func trigger(_ kind: Kind, midi: Int, velocity: Float, delay: Double, pan: Float) {
        if kind == .bass { releaseAll(.bass) }
        var slot = tones.firstIndex { !$0.active }
        if slot == nil {
            // Steal the oldest note, preferring ones already fading out.
            slot = tones.indices.max { a, b in
                let ra = tones[a].releaseAge != .max, rb = tones[b].releaseAge != .max
                return ra != rb ? !ra : tones[a].age < tones[b].age
            }
        }
        guard let i = slot else { return }
        let cents = kind == .bass ? 0 : events.range(-4, 4)
        tones[i] = Tone(active: true, kind: kind, freq: Self.frequency(Double(midi) + cents / 100),
                        age: -Int(delay * sampleRate), velocity: velocity, pan: max(-0.6, min(0.6, pan)))
    }

    private func releaseAll(_ kind: Kind) {
        for i in tones.indices where tones[i].active && tones[i].kind == kind && tones[i].releaseAge == .max {
            tones[i].releaseAge = max(0, tones[i].age)
        }
    }

    private func toneSample(_ v: inout Tone, sr: Float, wobble: Float) -> Float {
        defer { v.age += 1 }
        guard v.age >= 0 else { return 0 }
        let t = Float(v.age) / sr
        var env: Float
        var out: Float
        let twoPi: Float = 2 * .pi
        switch v.kind {
        case .keys, .lead:
            let attack: Float = v.kind == .lead ? 0.05 : 0.022
            env = sinf(.pi / 2 * min(1, t / attack)) * (0.4 + 0.6 * expf(-t / 1.3))
            // Fundamental, a soft 2nd harmonic that fades, and a faint bell-like "tine" on the attack.
            out = sinf(twoPi * v.p1)
                + (v.kind == .lead ? 0.08 : 0.22) * expf(-t / 0.4) * sinf(twoPi * v.p2)
                + 0.035 * expf(-t / 0.09) * sinf(twoPi * v.p3)
            out *= v.kind == .lead ? 0.05 : 0.055
            v.p3 += v.freq * 7 * wobble / sr
            if v.p3 >= 1 { v.p3 -= floorf(v.p3) }
        case .bass:
            env = min(1, t / 0.008) * (0.55 + 0.45 * expf(-t / 0.25)) * expf(-t / 2.5)
            let s = sinf(twoPi * v.p1) + 0.3 * sinf(twoPi * v.p2)
            out = tanhf(1.4 * s) * 0.2
        }
        v.p1 += v.freq * wobble / sr
        v.p2 += v.freq * 2 * wobble / sr
        if v.p1 >= 1 { v.p1 -= floorf(v.p1) }
        if v.p2 >= 1 { v.p2 -= floorf(v.p2) }
        if v.age >= v.releaseAge {
            let r = Float(v.age - v.releaseAge) / sr
            env *= expf(-r / (v.kind == .bass ? 0.07 : 0.35))
            if env < 0.0001 { v.active = false }
        } else if t > 7 {
            v.releaseAge = v.age
        }
        return out * env * v.velocity
    }

    private func hit(_ d: inout Drum, velocity: Float, delay: Double) {
        d = Drum(active: true, age: -Int(delay * sampleRate), velocity: velocity)
    }

    private func kickSample(sr: Float) -> Float {
        guard kick.active else { return 0 }
        defer { kick.age += 1 }
        guard kick.age >= 0 else { return 0 }
        let t = Float(kick.age) / sr
        let f = 50 + 75 * expf(-t / 0.03)
        kick.phase += f / sr
        if kick.phase >= 1 { kick.phase -= 1 }
        let amp = expf(-t / 0.2)
        if t > 0.8 { kick.active = false }
        return (sinf(2 * .pi * kick.phase) * amp + white() * expf(-t / 0.002) * 0.05) * 0.32 * kick.velocity
    }

    private func snareSample(sr: Float) -> Float {
        guard snare.active else { return 0 }
        defer { snare.age += 1 }
        guard snare.age >= 0 else { return 0 }
        let t = Float(snare.age) / sr
        // Band-limited noise (difference of two low-passes) plus a short tonal body.
        let n = white()
        snare.lp1 += 0.3 * (n - snare.lp1)
        snare.lp2 += 0.06 * (n - snare.lp2)
        let body = sinf(2 * .pi * 185 * t) * expf(-t / 0.045) * 0.5
        if t > 0.6 { snare.active = false }
        return ((snare.lp1 - snare.lp2) * expf(-t / 0.1) * 1.1 + body) * 0.14 * snare.velocity
    }

    private func hatSample(_ d: inout Drum, sr: Float) -> Float {
        defer { d.age += 1 }
        guard d.age >= 0 else { return 0 }
        let t = Float(d.age) / sr
        let n = white()
        d.lp1 += 0.55 * (n - d.lp1)
        if t > 0.2 { d.active = false }
        return (n - d.lp1) * expf(-t / 0.032) * 0.07 * d.velocity
    }

    // MARK: Noise

    private func unitNoise() -> Double {
        noise ^= noise << 13; noise ^= noise >> 17; noise ^= noise << 5
        return Double(noise) / Double(UInt32.max)
    }
    private func white() -> Float { Float(unitNoise()) * 2 - 1 }
}

/// A small, dark Schroeder/Freeverb-style room (4 combs + 2 allpasses per side), preallocated.
final class Reverb {
    private struct Line {
        let buffer: UnsafeMutablePointer<Float>
        let length: Int
        var index = 0
        var store: Float = 0
        init(_ length: Int) {
            self.length = max(1, length)
            buffer = .allocate(capacity: self.length)
            buffer.initialize(repeating: 0, count: self.length)
        }
    }
    private var combsL: [Line], combsR: [Line], allL: [Line], allR: [Line]
    private let feedback: Float = 0.8, damp: Float = 0.45

    init(sampleRate: Double) {
        let scale = sampleRate / 44_100
        let combs = [1116, 1188, 1277, 1356], alls = [556, 441]
        combsL = combs.map { Line(Int(Double($0) * scale)) }
        combsR = combs.map { Line(Int(Double($0 + 23) * scale)) }
        allL = alls.map { Line(Int(Double($0) * scale)) }
        allR = alls.map { Line(Int(Double($0 + 23) * scale)) }
    }

    deinit {
        for line in combsL + combsR + allL + allR { line.buffer.deallocate() }
    }

    func process(_ input: Float) -> (Float, Float) {
        (side(&combsL, &allL, input), side(&combsR, &allR, input))
    }

    private func side(_ combs: inout [Line], _ alls: inout [Line], _ input: Float) -> Float {
        var out: Float = 0
        for c in combs.indices {
            let y = combs[c].buffer[combs[c].index]
            combs[c].store = y * (1 - damp) + combs[c].store * damp
            combs[c].buffer[combs[c].index] = input + combs[c].store * feedback
            combs[c].index = (combs[c].index + 1) % combs[c].length
            out += y
        }
        out *= 0.25
        for a in alls.indices {
            let buffered = alls[a].buffer[alls[a].index]
            alls[a].buffer[alls[a].index] = out + buffered * 0.5
            alls[a].index = (alls[a].index + 1) % alls[a].length
            out = buffered - out
        }
        return out
    }
}

/// 16-bit PCM WAV encoding (for exporting a sample of the built-in music).
public enum WAV {
    public static func pcm16(left: [Float], right: [Float], sampleRate: Int) -> Data {
        let frames = min(left.count, right.count)
        var data = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(frames * 4)
        data.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(2)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 4)); u16(4); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(bytes)
        data.reserveCapacity(data.count + Int(bytes))
        for i in 0..<frames {
            for s in [left[i], right[i]] {
                let clamped = max(-1, min(1, s))
                u16(UInt16(bitPattern: Int16((clamped * 32_767).rounded())))
            }
        }
        return data
    }
}
