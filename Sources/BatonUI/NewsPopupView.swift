import BatonCore
import SwiftUI

/// The card that drops from the menu-bar icon when something new arrives: up to three items, "and N more",
/// and a click opens Baton. A value, so previews render it.
public struct NewsPopupView: View {
    let news: [PlanNews]
    let open: () -> Void
    let dismiss: () -> Void
    @State private var hovering = false

    public static let width: CGFloat = 340

    public init(news: [PlanNews], open: @escaping () -> Void = {}, dismiss: @escaping () -> Void = {}) {
        self.news = news; self.open = open; self.dismiss = dismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                BatonLogo(size: 18)
                Text(news.count == 1 ? "New in Baton" : "\(news.count) new in Baton")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button(action: dismiss) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color.batonWell))
                }
                .buttonStyle(.plain)
                .opacity(hovering ? 1 : 0)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
            }
            .padding(.horizontal, 12)
            .padding(.top, 9)
            .padding(.bottom, 4)

            ForEach(news.prefix(PlanNewsDetector.maxShown)) { item in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: item.symbol)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(tint(item.kind))
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.headline)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(item.kind == .needsFix || item.kind == .readyToMerge || item.kind == .promiseDue ? tint(item.kind) : .primary)
                            .lineLimit(1)
                        Text(item.detail)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .accessibilityElement(children: .combine)
            }

            let more = news.count - PlanNewsDetector.maxShown
            Text(more > 0 ? "and \(more) more · click to open Baton" : "Click to open Baton")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 12)
                .padding(.top, 3)
                .padding(.bottom, 10)
        }
        .frame(width: Self.width, alignment: .leading)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture(perform: open)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens Baton")
    }

    private func tint(_ kind: PlanNews.Kind) -> Color {
        switch kind {
        case .readyToMerge: .batonPositive
        case .needsFix: .batonDanger
        case .promiseDue: .batonAccent
        case .review, .reReview, .assigned, .slack: .secondary
        }
    }
}
