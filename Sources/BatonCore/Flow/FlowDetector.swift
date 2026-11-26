import Foundation

/// Flow guard: Auto watches for focused work, Manual only starts when you ask, Off does nothing on its own.
public enum FlowMode: String, Codable, CaseIterable, Sendable {
    case auto, manual, off
}

/// Thresholds for detecting flow. Everything is in seconds so tests can drive it with plain numbers.
public struct FlowConfig: Equatable, Sendable {
    public var mode: FlowMode = .auto
    /// Focused this long (same app, active, few switches) before flow starts.
    public var startAfter: TimeInterval = 10 * 60
    /// Idle less than this counts as "active".
    public var activeIdle: TimeInterval = 60
    /// Before flow: idle this long resets the warm-up.
    public var warmupIdleReset: TimeInterval = 2 * 60
    /// In flow: idle this long ends it (the session ends when the idle began).
    public var idleEnd: TimeInterval = 5 * 60
    /// Switching storm: more than `maxSwitches` switches away within `switchWindow`.
    public var maxSwitches: Int = 6
    public var switchWindow: TimeInterval = 10 * 60
    /// A trip to another app shorter than this doesn't break the streak.
    public var briefSwitch: TimeInterval = 20
    /// In auto flow: away from your work apps this long ends it (you've moved on).
    public var awayEnd: TimeInterval = 5 * 60
    /// After you stop flow yourself, auto detection waits this long before it may start again.
    public var cooldownAfterStop: TimeInterval = 30 * 60
    /// Whole computer: every app (except `ignoredApps`) is work, so switching apps never breaks the streak;
    /// only idling, a call or the lock screen does. Off = focus on one app (or `workApps`).
    public var wholeComputer = false
    /// Bundle ids that count as one work context. Empty = the app you were in when the streak began.
    public var workApps: Set<String> = []
    /// Never the anchor of auto flow (calls and meetings aren't flow; the lock screen isn't work).
    public var ignoredApps: Set<String> = FlowConfig.defaultIgnoredApps

    public static let defaultIgnoredApps: Set<String> = [
        "us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2", "com.apple.FaceTime",
        "com.cisco.webexmeetingsapp", "com.webex.meetingmanager", "com.apple.loginwindow", "com.apple.ScreenSaver.Engine",
    ]

    public init() {}
}

/// A flow session in progress.
public struct ActiveFlow: Equatable, Sendable {
    public var start: Date
    /// The app that anchored it (bundle id), for stats.
    public var app: String?
    /// Manual timer sessions (25/50 min) end here; nil = open-ended or auto.
    public var plannedEnd: Date?
    public var manual: Bool

    public init(start: Date, app: String?, plannedEnd: Date? = nil, manual: Bool) {
        self.start = start; self.app = app; self.plannedEnd = plannedEnd; self.manual = manual
    }
}

/// A finished session, as stored in sessions.json.
public struct FlowSession: Codable, Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var app: String?
    public var minutes: Int
    public var manual: Bool

    public init(start: Date, end: Date, app: String?, manual: Bool = false) {
        self.start = start
        self.end = max(start, end)
        self.app = app
        self.minutes = Int((self.end.timeIntervalSince(start) / 60).rounded())
        self.manual = manual
    }
}

public enum FlowEndReason: String, Equatable, Sendable {
    case stopped, timerDone, idle, switching, leftWorkApps, away
}

public enum FlowEvent: Equatable, Sendable {
    /// The periodic poll, with seconds since the last keyboard/mouse input.
    case tick(idle: TimeInterval)
    /// An app came to the front.
    case appActivated(String)
    /// Screen locked, session switched away or the Mac is going to sleep.
    case suspend
    /// Back from lock / sleep.
    case resume
    /// "Start flow": 25 or 50 minutes, or nil for "until I stop".
    case manualStart(duration: TimeInterval?)
    case manualStop
}

public enum FlowChange: Equatable, Sendable {
    case started(ActiveFlow)
    case ended(FlowSession, FlowEndReason)
}

/// Everything the detector remembers between events. Pure value; no clocks inside.
public struct FlowState: Equatable, Sendable {
    public var active: ActiveFlow?
    /// The frontmost app.
    public var front: String?
    /// The app the current warm-up streak is anchored on.
    public var anchor: String?
    /// When the current streak began (nil = no streak).
    public var streakSince: Date?
    /// Since when you've been away from the work apps (a "brief switch" while under `briefSwitch`).
    public var awaySince: Date?
    /// Times you switched away from the work apps (pruned to the switch window).
    public var switches: [Date] = []
    /// Locked / asleep: ticks are ignored.
    public var suspended = false
    /// No auto start before this.
    public var cooldownUntil: Date?

    public init() {}

    public var inFlow: Bool { active != nil }
}

/// The flow state machine: `reduce(state, event, now)` → new state and what changed. Pure and deterministic.
public enum FlowDetector {
    public static func reduce(_ state: FlowState, _ event: FlowEvent, now: Date,
                              config: FlowConfig = FlowConfig()) -> (FlowState, FlowChange?) {
        var s = state
        s.switches.removeAll { now.timeIntervalSince($0) > config.switchWindow }

        switch event {
        case .manualStart(let duration):
            if s.active != nil {
                // Already in flow: a timer choice re-plans the end and makes the session yours.
                s.active?.plannedEnd = duration.map { now.addingTimeInterval($0) }
                s.active?.manual = true
                return (s, nil)
            }
            s.suspended = false
            let flow = ActiveFlow(start: now, app: s.front, plannedEnd: duration.map { now.addingTimeInterval($0) },
                                  manual: true)
            s.active = flow
            s.awaySince = nil
            return (s, .started(flow))

        case .manualStop:
            guard s.active != nil else { return (s, nil) }
            s.cooldownUntil = now.addingTimeInterval(config.cooldownAfterStop)
            return end(&s, at: now, reason: .stopped)

        case .suspend:
            s.suspended = true
            s.streakSince = nil
            s.awaySince = nil
            guard s.active != nil else { return (s, nil) }
            return end(&s, at: now, reason: .away)

        case .resume:
            guard s.suspended else { return (s, nil) }   // e.g. a display wake we never saw sleep
            s.suspended = false
            resetStreak(&s, at: now)
            return (s, nil)

        case .appActivated(let app):
            guard app != s.front else { return (s, nil) }
            if let change = settleAway(&s, now: now, config: config) { return (s, change) }
            let work = isWork(app, s, config)
            s.front = app
            if s.anchor == nil || s.streakSince == nil {
                // No streak yet: this app starts one (unless it's a call or the lock screen).
                if !config.ignoredApps.contains(app) {
                    s.anchor = app
                    s.streakSince = now
                }
                return (s, nil)
            }
            if work {
                s.awaySince = nil   // back within the brief-switch window: streak intact
            } else {
                if s.awaySince == nil { s.awaySince = now }
                s.switches.append(now)
            }
            let change = storm(&s, now: now, config: config)   // mutates `s`: evaluate before building the result
            return (s, change)

        case .tick(let idle):
            if s.suspended { return (s, nil) }
            if let flow = s.active {
                if let planned = flow.plannedEnd, now >= planned {
                    return end(&s, at: planned, reason: .timerDone)
                }
                if idle >= config.idleEnd {
                    return end(&s, at: now.addingTimeInterval(-idle), reason: .idle)
                }
                if let change = settleAway(&s, now: now, config: config) { return (s, change) }
                return (s, nil)
            }
            _ = settleAway(&s, now: now, config: config)
            guard config.mode == .auto else { return (s, nil) }
            if idle >= config.warmupIdleReset {
                s.streakSince = nil
                s.anchor = nil
                return (s, nil)
            }
            if s.streakSince == nil, let front = s.front, !config.ignoredApps.contains(front) {
                // Active again after an idle reset: a new streak starts on the frontmost app.
                s.anchor = front
                s.streakSince = now
            }
            guard idle < config.activeIdle, s.awaySince == nil, let since = s.streakSince,
                  now.timeIntervalSince(since) >= config.startAfter, s.switches.count <= config.maxSwitches,
                  let anchor = s.anchor, !config.ignoredApps.contains(anchor) else { return (s, nil) }
            if let cooldown = s.cooldownUntil, now < cooldown { return (s, nil) }
            let flow = ActiveFlow(start: since, app: anchor, manual: false)
            s.active = flow
            return (s, .started(flow))
        }
    }

    /// Whether `app` keeps you "in the same place": any non-ignored app on the whole computer, else the
    /// configured work apps, else the streak's/flow's anchor.
    static func isWork(_ app: String, _ s: FlowState, _ config: FlowConfig) -> Bool {
        if config.wholeComputer { return !config.ignoredApps.contains(app) }
        if !config.workApps.isEmpty { return config.workApps.contains(app) }
        return app == (s.active?.app ?? s.anchor)
    }

    /// A trip away that outlasted `briefSwitch`: before flow the new app takes over the streak; in auto
    /// flow, staying away past `awayEnd` ends it.
    private static func settleAway(_ s: inout FlowState, now: Date, config: FlowConfig) -> FlowChange? {
        guard let away = s.awaySince else { return nil }
        let gone = now.timeIntervalSince(away)
        if let flow = s.active {
            guard !flow.manual, gone >= config.awayEnd else { return nil }
            return end(&s, at: away, reason: .leftWorkApps).1
        }
        guard gone >= config.briefSwitch else { return nil }
        s.awaySince = nil
        if let front = s.front, !config.ignoredApps.contains(front) {
            s.anchor = front
            s.streakSince = away
        } else {
            s.anchor = nil
            s.streakSince = nil
        }
        return nil
    }

    /// Too many switches: ends auto flow; before flow it just restarts the warm-up.
    private static func storm(_ s: inout FlowState, now: Date, config: FlowConfig) -> FlowChange? {
        guard s.switches.count > config.maxSwitches else { return nil }
        if let flow = s.active {
            guard !flow.manual else { return nil }   // you asked for this session; switching doesn't end it
            return end(&s, at: now, reason: .switching).1
        }
        return nil
    }

    private static func end(_ s: inout FlowState, at end: Date, reason: FlowEndReason) -> (FlowState, FlowChange?) {
        guard let flow = s.active else { return (s, nil) }
        s.active = nil
        resetStreak(&s, at: end)
        if reason == .switching {
            // Start the warm-up from scratch once things calm down.
            s.switches.removeAll()
            s.streakSince = nil
            s.anchor = nil
        }
        return (s, .ended(FlowSession(start: flow.start, end: end, app: flow.app, manual: flow.manual), reason))
    }

    private static func resetStreak(_ s: inout FlowState, at date: Date) {
        s.awaySince = nil
        s.anchor = s.front
        s.streakSince = s.front == nil ? nil : date
    }
}
