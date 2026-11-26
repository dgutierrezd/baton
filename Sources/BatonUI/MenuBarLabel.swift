import AppKit
import BatonCore
import SwiftUI

/// The menu-bar item: Baton's mark (two bars mid-handoff) and a count of things that need you. Monochrome;
/// a small dot says something can ship (green) or has gone stale (red). Template images can't carry a
/// coloured dot, so dotted states draw their bars in the bar's ink for the current colour scheme.
public struct MenuBarLabel: View {
    let attention: Plan.Attention
    let loaded: Bool
    /// Flow guard's "● 0:12" while you're in flow (one Text with the count, which menu-bar labels handle best).
    let flow: String?
    @Environment(\.colorScheme) private var scheme

    public init(attention: Plan.Attention, loaded: Bool, flow: String? = nil) {
        self.attention = attention
        self.loaded = loaded
        self.flow = flow
    }

    public var body: some View {
        HStack(spacing: 3) {
            Image(nsImage: Self.icon(attention, loaded: loaded, dark: scheme == .dark))
            let text = [attention.count > 0 ? "\(attention.count)" : nil, flow].compactMap { $0 }.joined(separator: "  ")
            if !text.isEmpty { Text(text).monospacedDigit() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(attention, loaded: loaded) + (flow == nil ? "" : ", in flow"))
    }

    static func icon(_ a: Plan.Attention, loaded: Bool, dark: Bool = false) -> NSImage {
        let dot: NSColor? = switch a.tone {
        case .ready where loaded: NSColor(Color.batonPositive)
        case .overdue where loaded: NSColor(Color.batonDanger)
        default: nil
        }
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { rect in
            drawMark(in: rect, ink: dot == nil || !dark ? .black : .white, loaded: loaded)
            if let dot {
                dot.setFill()
                NSBezierPath(ovalIn: NSRect(x: rect.maxX - 5.5, y: rect.maxY - 5.5, width: 5, height: 5)).fill()
            }
            return true
        }
        image.isTemplate = dot == nil
        image.accessibilityDescription = nil
        return image
    }

    /// The mark without its tile: a faded bar behind, a solid one a step ahead, at 45°. While loading, the
    /// leading bar is faint too (the handoff hasn't happened yet).
    static func drawMark(in rect: NSRect, ink: NSColor, loaded: Bool) {
        let length: CGFloat = 11.5, thickness: CGFloat = 4, lane: CGFloat = 2.5, stagger: CGFloat = 2.6
        func bar(along: CGFloat, across: CGFloat, alpha: CGFloat) {
            var t = AffineTransform(translationByX: rect.midX - 1, byY: rect.midY)
            t.rotate(byDegrees: 45)
            let path = NSBezierPath(roundedRect: NSRect(x: along - length / 2, y: across - thickness / 2,
                                                        width: length, height: thickness),
                                    xRadius: thickness / 2, yRadius: thickness / 2)
            path.transform(using: t)
            ink.withAlphaComponent(alpha).setFill()
            path.fill()
        }
        bar(along: -stagger, across: lane, alpha: 0.45)
        bar(along: stagger, across: -lane, alpha: loaded ? 1 : 0.45)
    }

    static func spoken(_ a: Plan.Attention, loaded: Bool) -> String {
        guard loaded else { return "Baton, loading" }
        var parts = [a.count == 0 ? "Nothing needs you" : "\(a.count) thing\(a.count == 1 ? "" : "s") need you"]
        if !a.groups.isEmpty { parts.append(a.groups.map(\.short).joined(separator: ", ")) }
        if a.tone == .ready { parts.append("a PR is ready to merge") }
        if a.tone == .overdue { parts.append("something is overdue") }
        return "Baton, " + parts.joined(separator: ", ")
    }
}
