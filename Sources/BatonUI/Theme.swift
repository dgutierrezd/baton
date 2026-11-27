import AppKit
import SwiftUI

/// Baton's design language, shared by the intro, the popover and its sheets: flat neutral surfaces, system text,
/// one blue accent (selection and the primary action) and two restrained status colours. No gradients.
extension Color {
    /// Light and dark variants that follow the window's appearance (popover, sheets, previews).
    public static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }

    /// The one accent: the mark, keyboard selection, primary buttons.
    public static let batonAccent = adaptive(light: 0x3656E0, dark: 0x4A69F2)
    /// Failing, blocked, overdue (≥ 4.5:1 on the popover in both appearances).
    public static let batonDanger = adaptive(light: 0xB83A34, dark: 0xEF6B63)
    /// Text on a soft red badge ("3d overdue"): a shade deeper than `batonDanger` so it stays ≥ 4.5:1 on the wash.
    public static let batonDangerOnWash = adaptive(light: 0xA02E29, dark: 0xFF8F87)
    /// Ready to merge / approved: a muted green, not a neon one.
    public static let batonPositive = adaptive(light: 0x2C7A4B, dark: 0x5DBB82)
    /// Quiet fills: wells behind icons, cards, hover.
    public static let batonWell = Color.primary.opacity(0.05)
    public static let batonHairline = Color.primary.opacity(0.09)
}

/// Compact, flat buttons for rows and sheets. `prominent` is the accent-filled primary action.
/// `large` is the sheets' footer size. `selected` is the chosen option in a row of chips (accent text on an accent
/// wash); `suggested` gives a chip an accent outline.
public struct PillButtonStyle: ButtonStyle {
    var prominent = false
    var large = false
    var selected = false
    var suggested = false
    @Environment(\.isEnabled) private var enabled

    public init(prominent: Bool = false, large: Bool = false, selected: Bool = false, suggested: Bool = false) {
        self.prominent = prominent; self.large = large; self.selected = selected; self.suggested = suggested
    }

    public func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, prominent: prominent, large: large, selected: selected, suggested: suggested,
                 enabled: enabled)
    }

    private struct PillBody: View {
        let configuration: Configuration
        let prominent: Bool
        let large: Bool
        let selected: Bool
        let suggested: Bool
        let enabled: Bool
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: large ? 13 : 11.5, weight: prominent || !large ? .semibold : .medium))
                .labelStyle(PillLabelStyle())
                .lineLimit(1)
                .fixedSize()   // a button never truncates; the text beside it gives way
                .foregroundStyle(prominent ? AnyShapeStyle(.white) : selected ? AnyShapeStyle(Color.batonAccent) : AnyShapeStyle(.primary))
                .padding(.horizontal, large ? 14 : 9)
                .frame(height: large ? 28 : 22)
                .background(RoundedRectangle(cornerRadius: large ? 8 : 6, style: .continuous).fill(fill))
                .overlay {
                    if !prominent {
                        RoundedRectangle(cornerRadius: large ? 8 : 6, style: .continuous)
                            .strokeBorder(selected || suggested ? Color.batonAccent.opacity(selected ? 0.35 : 0.55) : Color.batonHairline,
                                          lineWidth: 1)
                    }
                }
                .opacity(enabled ? 1 : 0.45)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(.snappy(duration: 0.15), value: hovering)
                .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
        }

        private var fill: Color {
            if prominent { return Color.batonAccent.opacity(configuration.isPressed ? 0.8 : hovering ? 0.9 : 1) }
            if selected { return Color.batonAccent.opacity(configuration.isPressed ? 0.2 : 0.12) }
            return Color.primary.opacity(configuration.isPressed ? 0.12 : hovering ? 0.09 : 0.05)
        }
    }
}

/// Icon and title close together, the icon a touch smaller.
struct PillLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// A row's or a sheet's leading symbol in a quiet square well (as on the intro's feature list).
public struct SymbolWell: View {
    let symbol: String
    var size: CGFloat = 28
    var tint: Color = .primary

    public init(symbol: String, size: CGFloat = 28, tint: Color = .primary) {
        self.symbol = symbol; self.size = size; self.tint = tint
    }

    public var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(Color.batonWell))
            .accessibilityHidden(true)
    }
}
