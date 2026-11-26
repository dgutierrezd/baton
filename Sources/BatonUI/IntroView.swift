import SwiftUI

/// The launch experience. Every frame is a pure function of `t` (seconds since it appeared), so the motion is
/// deterministic and previews can render any instant with `frozenAt`.
///
/// - `.full` (first launch): the mark's tile springs in, one bar runs in and hands off to a second, the name
///   rises letter by letter, then the hero glides up and the features and "Get started" settle in below.
/// - `.splash` (every later launch): the same handoff and name, about two seconds, then `onFinish` runs by itself.
///
/// Flat on purpose: a paper/ink neutral palette that follows light and dark, and a single blue accent that only
/// the mark uses.
public struct IntroView: View {
    public enum Mode: Sendable { case full, splash }

    let mode: Mode
    let frozenAt: Double?
    let onFinish: () -> Void
    @State private var start = Date()
    @State private var finished = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public static let size = CGSize(width: 720, height: 580)
    public static let splashSize = CGSize(width: 440, height: 300)
    /// When the splash calls `onFinish`.
    public static let splashDuration = 2.2

    /// When everything has settled; reduce motion shows this frame straight away.
    private var restT: Double { mode == .full ? 4.0 : 1.9 }

    public init(mode: Mode, frozenAt: Double? = nil, onFinish: @escaping () -> Void = {}) {
        self.mode = mode
        self.frozenAt = frozenAt
        self.onFinish = onFinish
    }

    public var body: some View {
        let size = mode == .full ? Self.size : Self.splashSize
        let palette = IntroPalette(scheme)
        Group {
            if let frozenAt {
                scene(t: frozenAt, palette)
            } else {
                TimelineView(.animation) { context in
                    scene(t: context.date.timeIntervalSince(start), palette)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .background(palette.paper)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(palette.hairline, lineWidth: 1))
        .task {
            guard frozenAt == nil, mode == .splash else { return }
            try? await Task.sleep(for: .seconds(Self.splashDuration))
            finish()
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onFinish()
    }

    /// Reduce motion: the settled frame, faded in.
    @ViewBuilder private func scene(t: Double, _ palette: IntroPalette) -> some View {
        if reduceMotion {
            frame(t: restT, palette).opacity(Ease.progress(t, 0, 0.35))
        } else {
            frame(t: t, palette)
        }
    }

    // MARK: Frame

    @ViewBuilder private func frame(t: Double, _ palette: IntroPalette) -> some View {
        if mode == .full {
            // The hero opens in the middle of the window, then glides up to make room for the rest.
            let glide = Ease.spring(t - 2.0, response: 0.75, damping: 0.88)
            VStack(spacing: 0) {
                hero(t: t, markSize: 72, wordSize: 40, palette)
                    .scaleEffect(1.14 - 0.14 * glide)
                    .offset(y: (1 - glide) * 150)
                    .padding(.top, 52)
                features(t: t, palette)
                    .padding(.top, 40)
                Spacer(minLength: 0)
                footer(t: t, palette)
            }
        } else {
            hero(t: t, markSize: 76, wordSize: 40, palette)
                .offset(y: -4)
        }
    }

    private func hero(t: Double, markSize: CGFloat, wordSize: CGFloat, _ palette: IntroPalette) -> some View {
        VStack(spacing: 0) {
            BatonMark(t: t, size: markSize, palette: palette)
            Wordmark(text: "Baton", t: t - 1.0, size: wordSize, color: palette.ink)
                .padding(.top, 22)
            Text("Your work partner, in the menu bar.")
                .font(.system(size: 15))
                .foregroundStyle(palette.secondary)
                .padding(.top, 6)
                .rise(Ease.spring(t - 1.4, response: 0.6, damping: 0.9), by: 8)
        }
    }

    // MARK: Features

    private struct Feature: Identifiable {
        let symbol: String
        let title: String
        let keys: String?
        let detail: String
        var id: String { title }
    }

    private static let featureList = [
        Feature(symbol: "checklist", title: "Your day, planned", keys: nil,
                detail: "PR reviews, Jira tickets and the Slack you owe, in one list."),
        Feature(symbol: "moon", title: "Flow guard", keys: nil,
                detail: "Holds interruptions and plays lo-fi while you focus."),
        Feature(symbol: "doc.on.clipboard", title: "Clipboard AI", keys: "⇧⌘V",
                detail: "Everything you copied, rewritten, translated or turned into to-dos."),
        Feature(symbol: "text.bubble", title: "Ask Baton", keys: "⌃⌥A",
                detail: "Type or say what you need. You confirm every change."),
        Feature(symbol: "arrow.triangle.branch", title: "Start, with a plan", keys: nil,
                detail: "Branch, In Progress and a Claude Code plan in one click."),
        Feature(symbol: "text.alignleft", title: "Standup, written", keys: nil,
                detail: "What you did and what's next, ready to paste."),
    ]

    private func features(t: Double, _ palette: IntroPalette) -> some View {
        let columns = [GridItem(.fixed(296), spacing: 32, alignment: .top), GridItem(.fixed(296), alignment: .top)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 22) {
            ForEach(Array(Self.featureList.enumerated()), id: \.element.id) { i, f in
                // Row by row, left then right.
                FeatureRow(symbol: f.symbol, title: f.title, keys: f.keys, detail: f.detail, palette: palette)
                    .rise(Ease.spring(t - 2.35 - Double(i) * 0.06, response: 0.55, damping: 0.86), by: 12)
            }
        }
        .frame(width: 296 * 2 + 32)
    }

    private func footer(t: Double, _ palette: IntroPalette) -> some View {
        let p = Ease.spring(t - 2.85, response: 0.6, damping: 0.9)
        return VStack(spacing: 0) {
            palette.hairline.frame(height: 1)
                .scaleEffect(x: Ease.inOut(Ease.progress(t, 2.7, 0.7)), anchor: .center)
            HStack(spacing: 8) {
                Image(systemName: "lock")
                    .font(.system(size: 12, weight: .medium))
                Text("AI runs on your Mac. Free and private.")
                    .font(.system(size: 12.5))
                Spacer()
                Button(action: finish) {
                    HStack(spacing: 8) {
                        Text("Get started")
                            .font(.system(size: 13.5, weight: .semibold))
                        Image(systemName: "return")
                            .font(.system(size: 11, weight: .semibold))
                            .opacity(0.6)
                    }
                    .foregroundStyle(palette.paper)
                    .padding(.horizontal, 18)
                    .frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.ink))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .keyboardShortcut(.defaultAction)
                .accessibilityLabel("Get started")
                .accessibilityHint("Closes the intro. Baton stays in your menu bar.")
            }
            .foregroundStyle(palette.secondary)
            .padding(.horizontal, 48)  // flush with the feature grid
            .frame(height: 76)
            .rise(p, by: 8)
        }
        .background(palette.well.opacity(Ease.progress(t, 2.7, 0.5)))
    }
}

// MARK: - Palette

/// Paper and ink, plus one accent. Contrast (WCAG): ink on paper ≈ 16:1 light / 15:1 dark; secondary on paper
/// ≈ 5.9:1 light / 7.1:1 dark.
struct IntroPalette {
    let paper: Color
    let ink: Color
    let secondary: Color
    let hairline: Color
    let well: Color
    let accent: Color

    init(_ scheme: ColorScheme) {
        if scheme == .dark {
            paper = Color(hex: 0x161618)
            ink = Color(hex: 0xF2F2F3)
            secondary = Color(hex: 0xA0A0A8)
            hairline = Color.white.opacity(0.09)
            well = Color.white.opacity(0.06)
            accent = Color(hex: 0x4A69F2)
        } else {
            paper = Color(hex: 0xF6F5F2)
            ink = Color(hex: 0x18181B)
            secondary = Color(hex: 0x5F5F66)
            hairline = Color.black.opacity(0.08)
            well = Color.black.opacity(0.045)
            accent = Color(hex: 0x3656E0)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: - Timing

/// Timing helpers: everything is driven by `t`.
enum Ease {
    /// 0…1 over [start, start + duration].
    static func progress(_ t: Double, _ start: Double, _ duration: Double) -> Double {
        min(max((t - start) / duration, 0), 1)
    }
    static func out(_ p: Double) -> Double { 1 - pow(1 - p, 3) }
    static func inOut(_ p: Double) -> Double { p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2 }
    /// A damped spring released at `elapsed = 0`, with SwiftUI's `response`/`dampingFraction` meaning:
    /// 0 before it starts, heads to 1, overshooting a little when `damping < 1`.
    static func spring(_ elapsed: Double, response: Double = 0.55, damping: Double = 0.82) -> Double {
        guard elapsed > 0 else { return 0 }
        let w0 = 2 * Double.pi / response
        if damping >= 1 { return 1 - exp(-w0 * elapsed) * (1 + w0 * elapsed) }
        let wd = w0 * (1 - damping * damping).squareRoot()
        let decay = exp(-damping * w0 * elapsed)
        return 1 - decay * (cos(wd * elapsed) + damping * w0 / wd * sin(wd * elapsed))
    }
}

extension View {
    /// Fades in while rising into place. `p` may overshoot 1 (springs); opacity is clamped.
    func rise(_ p: Double, by distance: CGFloat) -> some View {
        opacity(min(max(p * 1.4, 0), 1)).offset(y: (1 - p) * distance)
    }
}

private struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Pieces

/// The mark: a blue tile with two bars, side by side and staggered, the moment a baton changes hands.
/// In motion: the tile springs in, one solid bar runs in from the corner, then hands off — the bar it brought
/// stays behind as a quieter shape while the solid one steps ahead.
struct BatonMark: View {
    let t: Double
    let size: CGFloat
    let palette: IntroPalette

    /// Geometry, as fractions of the tile.
    static let stagger = 0.13, lane = 0.115, length = 0.56, thickness = 0.18

    var body: some View {
        let s = Double(size)
        let tile = Ease.spring(t, response: 0.6, damping: 0.7)
        let run = Ease.spring(t - 0.2, response: 0.75, damping: 1)
        let velocity = (run - Ease.spring(t - 0.2 - 0.02, response: 0.75, damping: 1)) / 0.02
        let hand = Ease.spring(t - 0.8, response: 0.55, damping: 0.72)
        let stretch = 1 + min(velocity * 0.05, 0.35)
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)

        ZStack {
            shape.fill(palette.accent)
            ZStack {
                // The bar left behind.
                bar(s)
                    .opacity(hand > 0 ? 1 - 0.58 * min(hand, 1) : 0)
                    .offset(x: -Self.stagger * s * hand, y: -Self.lane * s * hand)
                // The bar that runs in and carries on.
                bar(s)
                    .scaleEffect(x: stretch, y: 2 - stretch, anchor: .trailing)
                    .offset(x: -1.0 * s * (1 - run) + Self.stagger * s * hand, y: Self.lane * s * hand)
            }
            .rotationEffect(.degrees(-45))
            .frame(width: size, height: size)
            .clipShape(shape)
        }
        .frame(width: size, height: size)
        .scaleEffect(0.8 + 0.2 * tile)
        .opacity(Ease.progress(t, 0, 0.18))
        .accessibilityElement()
        .accessibilityLabel("Baton logo")
        .accessibilityAddTraits(.isImage)
    }

    private func bar(_ s: Double) -> some View {
        Capsule().fill(.white).frame(width: Self.length * s, height: Self.thickness * s)
    }
}

/// "Baton", letter by letter: each rises into place from behind a mask, like type set by hand.
struct Wordmark: View {
    let text: String
    let t: Double
    let size: CGFloat
    let color: Color

    var body: some View {
        HStack(spacing: -size * 0.02) {
            ForEach(Array(text.enumerated()), id: \.offset) { i, ch in
                let p = Ease.spring(t - Double(i) * 0.05, response: 0.6, damping: 0.8)
                Text(String(ch))
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(color)
                    .offset(y: (1 - p) * size * 0.9)
                    .opacity(min(max(p * 1.6, 0), 1))
                    .padding(.vertical, size * 0.08)
                    .clipped()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isHeader)
    }
}

/// One feature: a quiet symbol well, a title (with its shortcut, if it has one) and a line of detail.
struct FeatureRow: View {
    let symbol: String
    let title: String
    let keys: String?
    let detail: String
    let palette: IntroPalette

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(palette.ink)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.well))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(palette.ink)
                    if let keys {
                        Text(keys)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(palette.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(palette.hairline, lineWidth: 1))
                            .accessibilityLabel(Self.spoken(keys))
                    }
                }
                Text(detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.secondary)
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    static func spoken(_ keys: String) -> String {
        keys.map { ch -> String in
            switch ch {
            case "⇧": "Shift"
            case "⌘": "Command"
            case "⌃": "Control"
            case "⌥": "Option"
            default: String(ch)
            }
        }.joined(separator: " ")
    }
}

/// The mark at rest, for places outside the intro: the app icon, the "something new" card.
public struct BatonLogo: View {
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme
    public init(size: CGFloat) { self.size = size }
    public var body: some View {
        BatonMark(t: 10, size: size, palette: IntroPalette(scheme))
    }
}
