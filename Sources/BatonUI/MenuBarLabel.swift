import AppKit
import BatonCore
import SwiftUI

/// The menu-bar item: a count of things that need you, monochrome unless something can ship (green)
/// or has gone stale (orange). Uses a non-template image for colour, since template images are tinted
/// by the menu bar.
public struct MenuBarLabel: View {
    let attention: Plan.Attention
    let loaded: Bool
    /// Flow guard's "● 0:12" while you're in flow (one Text with the count, which menu-bar labels handle best).
    let flow: String?

    public init(attention: Plan.Attention, loaded: Bool, flow: String? = nil) {
        self.attention = attention
        self.loaded = loaded
        self.flow = flow
    }

    public var body: some View {
        HStack(spacing: 3) {
            Image(nsImage: Self.icon(attention, loaded: loaded))
            let text = [attention.count > 0 ? "\(attention.count)" : nil, flow].compactMap { $0 }.joined(separator: "  ")
            if !text.isEmpty { Text(text).monospacedDigit() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(attention, loaded: loaded) + (flow == nil ? "" : ", in flow"))
    }

    static func symbolName(_ a: Plan.Attention, loaded: Bool) -> String {
        guard loaded else { return "circle.dotted" }
        switch a.tone {
        case .ready: return "checkmark.seal"
        case .overdue: return "exclamationmark.circle"
        case .calm: return a.count > 0 ? "flag.checkered" : "checkmark.circle"
        }
    }

    static func icon(_ a: Plan.Attention, loaded: Bool) -> NSImage {
        let name = symbolName(a, loaded: loaded)
        let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage()
        let size = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let color: NSColor? = switch a.tone {
        case .ready where loaded: .systemGreen
        case .overdue where loaded: .systemOrange
        default: nil
        }
        guard let color else {
            let image = base.withSymbolConfiguration(size) ?? base
            image.isTemplate = true
            return image
        }
        let image = base.withSymbolConfiguration(size.applying(.init(paletteColors: [color]))) ?? base
        image.isTemplate = false
        return image
    }

    static func spoken(_ a: Plan.Attention, loaded: Bool) -> String {
        guard loaded else { return "Baton, loading" }
        var parts = [a.count == 0 ? "Nothing needs you" : "\(a.count) thing\(a.count == 1 ? "" : "s") need you"]
        if a.tone == .ready { parts.append("a PR is ready to merge") }
        if a.tone == .overdue { parts.append("something is overdue") }
        return "Baton, " + parts.joined(separator: ", ")
    }
}
