import Foundation

public enum FlowMusicSource: String, CaseIterable, Sendable {
    /// The generative lo-fi engine: offline and free.
    case builtIn
    /// An internet radio stream (falls back to built-in if it fails).
    case radio
}

/// Flow guard settings. `read(_:)` is the ONE way to read them: it applies the same defaults the Settings
/// view shows (@AppStorage never writes its defaults, so a raw read would miss them).
public struct FlowSettings: Equatable, Sendable {
    public enum Key {
        public static let mode = "flow.mode"
        public static let startAfterMinutes = "flow.startAfterMinutes"
        public static let musicOn = "flow.musicOn"
        public static let musicSource = "flow.musicSource"
        public static let radioURL = "flow.radioURL"
        public static let volume = "flow.volume"
        public static let startShortcut = "flow.startShortcut"
        public static let endShortcut = "flow.endShortcut"
        public static let notifyOnEnd = "flow.notifyOnEnd"
    }

    public static let defaultRadioURL = "https://stream.zeno.fm/0r0xa792kwzuv"
    public static let startAfterRange = 5...45
    public static let manualDurations: [TimeInterval] = [25 * 60, 50 * 60]

    public var mode: FlowMode = .auto
    public var startAfterMinutes = 5
    public var musicOn = true
    public var musicSource: FlowMusicSource = .builtIn
    public var radioURL = FlowSettings.defaultRadioURL
    /// 0...1.
    public var volume = 0.35
    /// macOS Shortcuts run by name when flow starts / ends (empty = none).
    public var startShortcut = ""
    public var endShortcut = ""
    public var notifyOnEnd = true

    public init() {}

    /// The defaults, as the Settings controls show them.
    public static let standard = FlowSettings()

    public static func read(_ defaults: UserDefaults) -> FlowSettings {
        var s = FlowSettings()
        if let raw = defaults.string(forKey: Key.mode), let mode = FlowMode(rawValue: raw) { s.mode = mode }
        if let minutes = defaults.object(forKey: Key.startAfterMinutes) as? Int {
            s.startAfterMinutes = min(max(minutes, startAfterRange.lowerBound), startAfterRange.upperBound)
        }
        if let on = defaults.object(forKey: Key.musicOn) as? Bool { s.musicOn = on }
        if let raw = defaults.string(forKey: Key.musicSource), let source = FlowMusicSource(rawValue: raw) {
            s.musicSource = source
        }
        if let url = defaults.string(forKey: Key.radioURL)?.trimmingCharacters(in: .whitespacesAndNewlines),
           validRadioURL(url) != nil { s.radioURL = url }
        if let volume = defaults.object(forKey: Key.volume) as? Double, volume.isFinite {
            s.volume = min(max(volume, 0), 1)
        }
        s.startShortcut = defaults.string(forKey: Key.startShortcut)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        s.endShortcut = defaults.string(forKey: Key.endShortcut)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let notify = defaults.object(forKey: Key.notifyOnEnd) as? Bool { s.notifyOnEnd = notify }
        return s
    }

    /// An http(s) URL with a host, else nil (an empty or broken field falls back to the default station).
    public static func validRadioURL(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host?.isEmpty == false else { return nil }
        return url
    }

    /// Detector thresholds from these settings (everything else at its default).
    public var detectorConfig: FlowConfig {
        var c = FlowConfig()
        c.mode = mode
        c.startAfter = TimeInterval(startAfterMinutes * 60)
        c.wholeComputer = true
        return c
    }

    /// Arguments for `/usr/bin/shortcuts`, or nil when no shortcut is set.
    public static func shortcutArguments(_ name: String) -> [String]? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? nil : ["run", n]
    }
}
