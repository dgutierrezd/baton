import Foundation
import Testing
@testable import BatonCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

private let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = .gmt
    return c
}()

/// Drives the detector through (minute, event) pairs and collects every change.
private struct Run {
    var state = FlowState()
    var config = FlowConfig()
    var changes: [FlowChange] = []

    mutating func send(_ event: FlowEvent, _ minute: Double) {
        let (next, change) = FlowDetector.reduce(state, event, now: at(minute), config: config)
        state = next
        if let change { changes.append(change) }
    }
    /// Ticks every 15 s (like the app) from `from` to `to`, with the given idle seconds.
    mutating func work(_ from: Double, _ to: Double, idle: TimeInterval = 5) {
        var m = from
        while m <= to + 0.0001 { send(.tick(idle: idle), m); m += 0.25 }
    }
    var started: ActiveFlow? {
        for c in changes { if case .started(let f) = c { return f } }
        return nil
    }
    var ended: (FlowSession, FlowEndReason)? {
        for c in changes { if case .ended(let s, let r) = c { return (s, r) } }
        return nil
    }
}

struct FlowDetectorTests {
    @Test func startsAfterTenFocusedMinutesInOneApp() {
        var run = Run()
        run.send(.appActivated("com.apple.dt.Xcode"), 0)
        run.work(0, 9.75)
        #expect(run.started == nil)
        run.work(10, 10)
        #expect(run.started == ActiveFlow(start: at(0), app: "com.apple.dt.Xcode", manual: false))
        #expect(run.state.inFlow)
    }

    @Test func briefSwitchesDontBreakTheStreak() {
        var run = Run()
        run.send(.appActivated("editor"), 0)
        run.work(0, 4)
        run.send(.appActivated("slack"), 4.1)
        run.send(.appActivated("editor"), 4.1 + 15.0 / 60)   // 15 s in Slack
        run.work(4.5, 10)
        #expect(run.started?.start == at(0))
    }

    @Test func aLongerTripMovesTheStreakToTheNewApp() {
        var run = Run()
        run.send(.appActivated("editor"), 0)
        run.work(0, 5)
        run.send(.appActivated("browser"), 5.1)
        run.work(5.25, 14.9)   // 30 s later the browser owns the streak, from 5.1
        #expect(run.started == nil)
        run.work(15, 15.25)
        #expect(run.started?.app == "browser")
        #expect(run.started?.start == at(5.1))
    }

    @Test func idleDuringWarmupResetsIt() {
        var run = Run()
        run.send(.appActivated("editor"), 0)
        run.work(0, 5)
        run.work(5.25, 6, idle: 150)
        run.work(6.25, 16)
        #expect(run.started == nil)
        run.work(16.25, 16.5)
        #expect(run.started?.start == at(6.25))
    }

    @Test func tooManySwitchesPreventStart() {
        var run = Run()
        run.send(.appActivated("editor"), 0)
        for i in 0..<7 {   // 7 quick trips in 10 minutes
            run.send(.appActivated("slack"), 1 + Double(i))
            run.send(.appActivated("editor"), 1 + Double(i) + 0.1)
        }
        run.work(8, 10.5)
        #expect(run.started == nil)
    }

    @Test func idleEndsFlowWhereTheIdleBegan() {
        var run = Run()
        run.send(.appActivated("editor"), 0)
        run.work(0, 30)
        run.work(30.25, 34.75, idle: 0)
        run.send(.tick(idle: 300), 40)   // nothing since 35
        let (session, reason) = run.ended!
        #expect(reason == .idle)
        #expect(session.start == at(0))
        #expect(session.end == at(35))
        #expect(session.minutes == 35)
        #expect(!run.state.inFlow)
    }

    @Test func switchingStormEndsAutoFlow() {
        var run = Run()
        run.send(.appActivated("editor"), 0)
        run.work(0, 12)
        #expect(run.state.inFlow)
        for i in 0..<7 {
            run.send(.appActivated("slack"), 12.1 + Double(i) * 0.2)
            run.send(.appActivated("editor"), 12.15 + Double(i) * 0.2)
        }
        #expect(run.ended?.1 == .switching)
        #expect(!run.state.inFlow)
    }

    @Test func leavingTheWorkAppForLongEndsAutoFlow() {
        var run = Run()
        run.send(.appActivated("editor"), 0)
        run.work(0, 12)
        run.send(.appActivated("youtube"), 20)
        run.work(20.25, 25.5)
        #expect(run.ended?.1 == .leftWorkApps)
        #expect(run.ended?.0.end == at(20))
    }

    @Test func sleepOrLockEndsFlowAndPausesDetection() {
        var run = Run()
        run.send(.appActivated("editor"), 0)
        run.work(0, 15)
        run.send(.suspend, 15.1)
        #expect(run.ended?.1 == .away)
        run.work(16, 40)   // ticks while locked are ignored
        #expect(run.changes.count == 2)
        run.send(.resume, 41)
        run.work(41, 51)
        #expect(run.changes.count == 3)   // a fresh streak from the resume
    }

    @Test func manualStartAndStop() {
        var run = Run()
        run.config.mode = .manual
        run.send(.appActivated("editor"), 0)
        run.work(0, 20)
        #expect(run.started == nil)   // manual mode never auto-starts
        run.send(.manualStart(duration: nil), 20)
        #expect(run.started == ActiveFlow(start: at(20), app: "editor", plannedEnd: nil, manual: true))
        // Manual sessions ride out switching storms.
        for i in 0..<8 { run.send(.appActivated(i % 2 == 0 ? "slack" : "editor"), 21 + Double(i) * 0.1) }
        #expect(run.state.inFlow)
        run.send(.manualStop, 50)
        #expect(run.ended?.1 == .stopped)
        #expect(run.ended?.0.minutes == 30)
    }

    @Test(arguments: [25.0, 50.0])
    func timerSessionsEndOnTime(minutes: Double) {
        var run = Run()
        run.send(.appActivated("editor"), 0)
        run.send(.manualStart(duration: minutes * 60), 1)
        #expect(run.state.active?.plannedEnd == at(1 + minutes))
        run.work(1, minutes + 0.75)
        #expect(run.ended == nil)
        run.work(minutes + 1, minutes + 1.5)
        #expect(run.ended?.1 == .timerDone)
        #expect(run.ended?.0.end == at(1 + minutes))
        #expect(run.ended?.0.minutes == Int(minutes))
    }

    @Test func stoppingStartsACooldownBeforeAutoDetectsAgain() {
        var run = Run()
        run.send(.appActivated("editor"), 0)
        run.work(0, 11)
        run.send(.manualStop, 11)
        run.work(11, 40)
        #expect(run.changes.count == 2)
        run.work(40.25, 42)
        #expect(run.changes.count == 3)
    }

    @Test func callsNeverAnchorFlow() {
        var run = Run()
        run.send(.appActivated("us.zoom.xos"), 0)
        run.work(0, 30)
        #expect(run.started == nil)
    }

    @Test func wholeComputerStartsAfterFiveActiveMinutesAcrossApps() {
        var run = Run()
        run.config = FlowSettings.standard.detectorConfig
        run.send(.appActivated("editor"), 0)
        for i in 0..<8 {   // hopping between apps every 30 s, more than a switching storm
            run.send(.appActivated(i.isMultiple(of: 2) ? "browser" : "terminal"), 0.5 + Double(i) * 0.5)
        }
        run.work(0, 4.75)
        #expect(run.started == nil)
        run.work(5, 5)
        #expect(run.started?.start == at(0))
        run.send(.appActivated("slack"), 6)
        run.work(6, 20)
        #expect(run.state.inFlow)
    }

    @Test func wholeComputerStillEndsOnIdleAndCalls() {
        var run = Run()
        run.config = FlowSettings.standard.detectorConfig
        run.send(.appActivated("editor"), 0)
        run.work(0, 6)
        #expect(run.state.inFlow)
        run.send(.appActivated("us.zoom.xos"), 6.1)
        run.work(6.25, 11.5)
        #expect(run.ended?.1 == .leftWorkApps)

        var idle = Run()
        idle.config = FlowSettings.standard.detectorConfig
        idle.send(.appActivated("editor"), 0)
        idle.work(0, 6)
        idle.send(.tick(idle: 300), 11)
        #expect(idle.ended?.1 == .idle)
    }

    @Test func offModeOnlyStartsWhenAsked() {
        var run = Run()
        run.config.mode = .off
        run.send(.appActivated("editor"), 0)
        run.work(0, 30)
        #expect(run.started == nil)
    }
}

struct FlowStatsTests {
    private func session(_ day: Int, _ h: Int, _ m: Int, minutes: Int) -> FlowSession {
        var c = DateComponents(); c.year = 2026; c.month = 11; c.day = day; c.hour = h; c.minute = m
        let start = utc.date(from: c)!
        return FlowSession(start: start, end: start.addingTimeInterval(Double(minutes) * 60), app: "editor")
    }
    private var now: Date { session(25, 17, 0, minutes: 0).start }

    @Test func todayCountsOnlyToday() {
        let s = [session(25, 9, 0, minutes: 52), session(25, 14, 0, minutes: 50), session(24, 10, 0, minutes: 90),
                 session(24, 23, 30, minutes: 60)]   // 30 min of this one is today
        #expect(FlowStats.todayMinutes(s, now: now, calendar: utc) == 132)
        #expect(FlowStats.duration(minutes: 132) == "2h 12m")
        #expect(FlowStats.duration(minutes: 52) == "52 min")
        #expect(FlowStats.duration(minutes: 120) == "2h")
    }

    @Test func summaryLine() {
        let earlier = [session(25, 9, 0, minutes: 30)]
        #expect(FlowStats.summary(session(25, 14, 0, minutes: 52), others: earlier, now: now, calendar: utc)
                == "52 min in flow — your longest today")
        #expect(FlowStats.summary(session(25, 14, 0, minutes: 20), others: earlier, now: now, calendar: utc)
                == "20 min in flow · 50 min today")
        #expect(FlowStats.summary(session(25, 14, 0, minutes: 25), others: [], now: now, calendar: utc)
                == "25 min in flow — your first today")
    }

    @Test func bestHoursOverTheLastTwoWeeks() {
        var s: [FlowSession] = []
        for day in 12...24 { s.append(session(day, 9, 10, minutes: 100)) }   // 9:10–10:50 most days
        s.append(session(20, 15, 0, minutes: 120))
        s.append(session(1, 13, 0, minutes: 600))   // older than 14 days: ignored
        let best = FlowStats.bestHours(s, now: now, calendar: utc)
        #expect(best == 9...11)
        #expect(FlowStats.hoursLabel(best!) == "9–11am")
        #expect(FlowStats.hoursLabel(11...13) == "11am–1pm")
        #expect(FlowStats.hoursLabel(14...16) == "2–4pm")
        #expect(FlowStats.bestHours([session(24, 9, 0, minutes: 30)], now: now, calendar: utc) == nil)
    }

    @Test func clock() {
        #expect(FlowStats.clock(from: at(0), to: at(12.5)) == "0:12")
        #expect(FlowStats.clock(from: at(0), to: at(75)) == "1:15")
    }

    @Test func storeRoundTripsAndPrunes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flow-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = FlowSessionStore(directory: dir)
        #expect(store.load().isEmpty)
        store.append(session(24, 9, 0, minutes: 40), now: now)
        store.append(session(25, 9, 0, minutes: 0), now: now)   // too short: dropped
        let all = store.append(session(25, 10, 0, minutes: 52), now: now)
        #expect(all.map(\.minutes) == [40, 52])
        #expect(store.load() == all)
        let farLater = now.addingTimeInterval(61 * 86_400)
        let later = store.append(FlowSession(start: farLater, end: farLater.addingTimeInterval(600), app: nil),
                                 now: farLater)
        #expect(later.map(\.minutes) == [10])   // the old ones are pruned
        let json = try String(contentsOf: store.url, encoding: .utf8)
        #expect(json.contains("\"minutes\""))
    }
}

struct FlowSettingsTests {
    private func defaults() -> UserDefaults {
        let name = "flow.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func unsetKeysReadAsTheDefaultsTheUIShows() {
        let s = FlowSettings.read(defaults())
        #expect(s == FlowSettings.standard)
        #expect(s.mode == .auto && s.startAfterMinutes == 5 && s.musicOn && s.musicSource == .builtIn)
        #expect(s.volume == 0.35 && s.radioURL == "https://stream.zeno.fm/0r0xa792kwzuv" && s.notifyOnEnd)
        #expect(s.detectorConfig.startAfter == 300 && s.detectorConfig.wholeComputer)
    }

    @Test func storedValuesAreReadAndCleaned() {
        let d = defaults()
        d.set("manual", forKey: FlowSettings.Key.mode)
        d.set(99, forKey: FlowSettings.Key.startAfterMinutes)
        d.set(false, forKey: FlowSettings.Key.musicOn)
        d.set("radio", forKey: FlowSettings.Key.musicSource)
        d.set(" https://example.com/lofi.mp3 ", forKey: FlowSettings.Key.radioURL)
        d.set(1.7, forKey: FlowSettings.Key.volume)
        d.set("  Focus on ", forKey: FlowSettings.Key.startShortcut)
        let s = FlowSettings.read(d)
        #expect(s.mode == .manual && s.startAfterMinutes == 45 && !s.musicOn && s.musicSource == .radio)
        #expect(s.radioURL == "https://example.com/lofi.mp3" && s.volume == 1)
        #expect(s.startShortcut == "Focus on" && s.endShortcut == "")
        #expect(FlowSettings.shortcutArguments(s.startShortcut) == ["run", "Focus on"])
        #expect(FlowSettings.shortcutArguments("  ") == nil)
    }

    @Test func badValuesFallBack() {
        let d = defaults()
        d.set("turbo", forKey: FlowSettings.Key.mode)
        d.set("not a url", forKey: FlowSettings.Key.radioURL)
        d.set("vinyl", forKey: FlowSettings.Key.musicSource)
        let s = FlowSettings.read(d)
        #expect(s.mode == .auto && s.radioURL == FlowSettings.defaultRadioURL && s.musicSource == .builtIn)
        #expect(FlowSettings.validRadioURL("ftp://x.com/a") == nil)
    }
}

struct LofiSynthTests {
    static let seconds = 8.0
    static let rate = 44_100.0

    private func stats(_ x: [Float]) -> (peak: Float, rms: Float) {
        var peak: Float = 0, sum: Double = 0
        for v in x { peak = max(peak, abs(v)); sum += Double(v * v) }
        return (peak, Float((sum / Double(max(1, x.count))).squareRoot()))
    }

    @Test func rendersPleasantNonClippingAudio() throws {
        let gen = LofiGenerator(seed: 42, sampleRate: Self.rate)
        let (l, r) = gen.render(frames: Int(Self.seconds * Self.rate))
        let left = stats(l), right = stats(r)
        print("lofi seed 42 @\(Int(gen.bpm)) BPM: peak L \(left.peak) R \(right.peak), RMS L \(left.rms) R \(right.rms)")
        #expect(left.rms > 0.02 && right.rms > 0.02)       // not silent
        #expect(left.rms < 0.3 && right.rms < 0.3)         // not blaring
        #expect(left.peak < 0.95 && right.peak < 0.95)     // no clipping
        #expect(!l.contains { !$0.isFinite })
        #expect((75...85).contains(gen.bpm))

        // Every second has sound (no dropouts once it's going).
        for s in 1..<Int(Self.seconds) {
            let slice = Array(l[(s * Int(Self.rate))..<((s + 1) * Int(Self.rate))])
            #expect(stats(slice).rms > 0.01, "second \(s) is silent")
        }

        if let path = ProcessInfo.processInfo.environment["BATON_LOFI_WAV"] {
            let url = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try WAV.pcm16(left: l, right: r, sampleRate: Int(Self.rate)).write(to: url)
            print("wrote \(url.path)")
        }
    }

    @Test func seedsDifferAndAreReproducible() {
        let frames = Int(4 * Self.rate)
        let a = LofiGenerator(seed: 1).render(frames: frames).left
        let b = LofiGenerator(seed: 2).render(frames: frames).left
        let a2 = LofiGenerator(seed: 1).render(frames: frames).left
        #expect(a == a2)
        let diff = zip(a, b).reduce(0.0) { $0 + Double(abs($1.0 - $1.1)) } / Double(frames)
        #expect(diff > 0.005)
    }

    @Test func voicingsAreJazzyAndInRange() {
        let dm9 = LofiGenerator.voicing(root: 50, .m9)   // D minor 9, rootless: F A C E
        #expect(dm9.map { $0 % 12 }.sorted() == [0, 4, 5, 9])
        #expect(dm9.allSatisfy { (52...74).contains($0) })
    }

    @Test func wavHeaderIs16BitStereoPCM() {
        let data = WAV.pcm16(left: [0, 1, -1], right: [0.5, -0.5, 0], sampleRate: 44_100)
        #expect(data.count == 44 + 12)
        #expect(String(decoding: data[0..<4], as: UTF8.self) == "RIFF")
        #expect(data[22] == 2 && data[34] == 16)
    }
}
