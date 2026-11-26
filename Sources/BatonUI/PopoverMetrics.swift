import AppKit
import Foundation
import SwiftUI

/// Sizing rules for the menu-bar popover: as tall as its content, with the list capped so the whole
/// popover stays within a share of the screen (then the list scrolls).
public enum PopoverMetrics {
    public static let width: CGFloat = 460
    /// The whole popover (header + list + footer) may use this much of the screen's visible height.
    public static let screenFraction: CGFloat = 0.75
    /// Never cap the list below this, even on tiny screens.
    public static let minListCap: CGFloat = 220
    /// Used when no screen is available (headless rendering).
    public static let fallbackScreenHeight: CGFloat = 900

    public static var visibleScreenHeight: CGFloat {
        NSScreen.main?.visibleFrame.height ?? fallbackScreenHeight
    }

    /// The tallest the list may be, given the height of everything around it.
    public static func listCap(visibleScreenHeight: CGFloat, chrome: CGFloat) -> CGFloat {
        max(minListCap, visibleScreenHeight * screenFraction - max(0, chrome))
    }

    /// As tall as the content, scrolling only beyond the cap.
    public static func listHeight(content: CGFloat, cap: CGFloat) -> CGFloat {
        min(max(0, content), cap)
    }
}

/// Stacks header, list and footer vertically and sizes the popover in a single layout pass.
///
/// The list's height is `min(its ideal height, cap)`, where the cap leaves room for the chrome. The
/// stack reports that size for *every* proposal, so the `MenuBarExtra` window always gets the exact
/// content height. Nothing is measured into `@State` and fed back through `.frame(height:)` (that
/// two-pass loop is what left a stale band under collapsed sections). Height changes made inside
/// `withAnimation` (rows coming and going, sections opening and closing) are followed by `TopAnchor`
/// frame by frame; changes outside one land in a single step with the window.
struct PopoverStack: Layout {
    /// Visible height of the screen the popover opens on.
    var screenHeight: CGFloat

    /// Marks the subview that scrolls (gets capped); everything else is chrome at its ideal height.
    struct Scrolls: LayoutValueKey { static let defaultValue = false }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? PopoverMetrics.width
        return CGSize(width: width, height: heights(width: width, subviews: subviews).reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for (subview, height) in zip(subviews, heights(width: bounds.width, subviews: subviews)) {
            subview.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
        }
    }

    func heights(width: CGFloat, subviews: Subviews) -> [CGFloat] {
        let ideal = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        let chrome = zip(subviews, ideal).filter { !$0.0[Scrolls.self] }.map(\.1).reduce(0, +)
        let cap = PopoverMetrics.listCap(visibleScreenHeight: screenHeight, chrome: chrome)
        return zip(subviews, ideal).map { $0.0[Scrolls.self] ? PopoverMetrics.listHeight(content: $0.1, cap: cap) : $0.1 }
    }
}

/// "now", "12m", "5h", "3d", "2w": short enough for a metadata line.
public enum RelativeAge {
    public static func compact(from date: Date, to now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(date)))
        switch s {
        case ..<60: return "now"
        case ..<3_600: return "\(s / 60)m"
        case ..<86_400: return "\(s / 3_600)h"
        case ..<(86_400 * 14): return "\(s / 86_400)d"
        default: return "\(s / (86_400 * 7))w"
        }
    }

    /// Spoken form for VoiceOver ("3 days").
    public static func spoken(from date: Date, to now: Date) -> String {
        let f = DateComponentsFormatter()
        f.unitsStyle = .full
        f.maximumUnitCount = 1
        f.allowedUnits = [.weekOfMonth, .day, .hour, .minute]
        return f.string(from: max(60, now.timeIntervalSince(date))) ?? ""
    }
}
