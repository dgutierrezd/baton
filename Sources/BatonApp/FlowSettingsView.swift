import BatonCore
import SwiftUI

/// "Flow guard" in Settings. Every @AppStorage default is `FlowSettings.standard`, the same value
/// `FlowSettings.read` falls back to, so what you see is what the app does.
struct FlowSettingsSection: View {
    private static let d = FlowSettings.standard
    @AppStorage(FlowSettings.Key.mode) private var mode = d.mode.rawValue
    @AppStorage(FlowSettings.Key.startAfterMinutes) private var startAfter = d.startAfterMinutes
    @AppStorage(FlowSettings.Key.musicOn) private var musicOn = d.musicOn
    @AppStorage(FlowSettings.Key.musicSource) private var source = d.musicSource.rawValue
    @AppStorage(FlowSettings.Key.radioURL) private var radioURL = d.radioURL
    @AppStorage(FlowSettings.Key.volume) private var volume = d.volume
    @AppStorage(FlowSettings.Key.startShortcut) private var startShortcut = d.startShortcut
    @AppStorage(FlowSettings.Key.endShortcut) private var endShortcut = d.endShortcut
    @AppStorage(FlowSettings.Key.notifyOnEnd) private var notifyOnEnd = d.notifyOnEnd
    @State private var showShortcutHelp = false

    private var flow: FlowController { .shared }

    var body: some View {
        Section {
            Picker("Mode", selection: $mode) {
                Text("Auto — notice when I'm focused").tag(FlowMode.auto.rawValue)
                Text("Manual — only when I start it").tag(FlowMode.manual.rawValue)
                Text("Off").tag(FlowMode.off.rawValue)
            }
            if mode == FlowMode.auto.rawValue {
                Stepper("Start after \(startAfter) min in one app", value: $startAfter, in: FlowSettings.startAfterRange)
            }
            Toggle("Play music during flow", isOn: $musicOn)
            if musicOn {
                Picker("Music", selection: $source) {
                    Text("Built-in lo-fi (offline)").tag(FlowMusicSource.builtIn.rawValue)
                    Text("Lo-fi radio (internet)").tag(FlowMusicSource.radio.rawValue)
                }
                if source == FlowMusicSource.radio.rawValue {
                    TextField("Stream URL", text: $radioURL, prompt: Text(FlowSettings.defaultRadioURL))
                    if !radioURL.isEmpty, FlowSettings.validRadioURL(radioURL) == nil {
                        Text("Not an http(s) URL — the default station will play.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                LabeledContent("Volume") {
                    Slider(value: $volume, in: 0...1).frame(width: 180)
                }
            }
            TextField("Shortcut when flow starts", text: $startShortcut, prompt: Text("e.g. Focus on"))
            TextField("Shortcut when flow ends", text: $endShortcut, prompt: Text("e.g. Focus off"))
            if let error = flow.shortcutError {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.callout)
            }
            DisclosureGroup("How to make the Focus shortcuts", isExpanded: $showShortcutHelp) {
                Text(Self.shortcutHelp).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Toggle("Notify me when flow ends", isOn: $notifyOnEnd)
            if let best = flow.bestHours {
                LabeledContent("Your best focus hours", value: best)
            }
        } header: {
            Text("Flow guard")
        } footer: {
            Text("While you're in flow Baton holds its own notifications and shows ● and the time in the menu bar. Sessions are kept on this Mac only.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: mode) { flow.settingsChanged() }
        .onChange(of: musicOn) { flow.settingsChanged() }
        .onChange(of: volume) { flow.setVolume(volume) }
        .onChange(of: startAfter) { flow.settingsChanged() }
    }

    static let shortcutHelp = """
    1. Open the Shortcuts app and create a shortcut named “Focus on”.
    2. Add the “Set Focus” action, choose Do Not Disturb (or any Focus) and “Turn On”.
    3. Create a second shortcut, “Focus off”, with “Set Focus” → “Turn Off”.
    4. Type both names above. Baton runs them with /usr/bin/shortcuts when flow starts and ends.
    """
}
