import SwiftUI

/// The Settings window's frame: a quiet sidebar of panes (System Settings–style, the mark on top) and the
/// selected pane on the right with an optional bottom bar. Value-driven so previews can render it.
public struct SettingsPane: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let symbol: String
    public init(id: String, title: String, symbol: String) { self.id = id; self.title = title; self.symbol = symbol }
}

public struct SettingsShell<Content: View, Footer: View>: View {
    let panes: [SettingsPane]
    @Binding var selection: String
    let content: Content
    let footer: Footer
    @Environment(\.colorScheme) private var scheme

    public static var size: CGSize { CGSize(width: 760, height: 640) }

    public init(panes: [SettingsPane], selection: Binding<String>, @ViewBuilder content: () -> Content,
                @ViewBuilder footer: () -> Footer) {
        self.panes = panes
        _selection = selection
        self.content = content()
        self.footer = footer()
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
            Color.batonHairline.frame(width: 1)
            VStack(spacing: 0) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .id(selection)
                    .transition(.opacity)
                footer
            }
            .animation(.easeOut(duration: 0.15), value: selection)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .tint(Color.batonAccent)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                BatonMark(t: 10, size: 26, palette: IntroPalette(scheme))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Baton").font(.system(size: 13, weight: .semibold))
                    Text("Settings").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 16)
            ForEach(panes) { pane in
                SidebarItem(pane: pane, selected: pane.id == selection) { selection = pane.id }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 44)   // clears the traffic lights (hidden title bar)
        .padding(.bottom, 12)
        .frame(width: 196, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.batonWell.opacity(0.6))
    }
}

private struct SidebarItem: View {
    let pane: SettingsPane
    let selected: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 10) {
                Image(systemName: pane.symbol)
                    .font(.system(size: 12.5, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(selected ? Color.batonAccent : .secondary)
                Text(pane.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.batonAccent : .primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? Color.batonAccent.opacity(0.11) : Color.primary.opacity(hovering ? 0.05 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.easeOut(duration: 0.15), value: selected)
        .accessibilityLabel(pane.title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// A pane's title and one line about it, above its form.
public struct SettingsPaneHeader: View {
    let title: String
    let subtitle: String
    public init(_ title: String, subtitle: String) { self.title = title; self.subtitle = subtitle }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 20, weight: .semibold))
            Text(subtitle).font(.system(size: 12.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 28)
        .padding(.top, 30)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Where a connection stands, said plainly.
public enum ConnectionStatus: Equatable, Sendable {
    case connected(String)
    case notConnected(String)
    case problem(String)
    case checking(String)

    var text: String {
        switch self { case .connected(let s), .notConnected(let s), .problem(let s), .checking(let s): s }
    }
}

/// The first row of a connection's section: its symbol, name and status (a coloured dot + one line).
public struct ConnectionStatusRow<Trailing: View>: View {
    let symbol: String
    let title: String
    let status: ConnectionStatus
    let trailing: Trailing

    public init(symbol: String, title: String, status: ConnectionStatus, @ViewBuilder trailing: () -> Trailing) {
        self.symbol = symbol; self.title = title; self.status = status; self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: 12) {
            SymbolWell(symbol: symbol, size: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold))
                HStack(spacing: 6) {
                    indicator
                    Text(status.text)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                        .contentTransition(.opacity)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 2)
        .animation(.easeOut(duration: 0.2), value: status)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var indicator: some View {
        switch status {
        case .checking: ProgressView().controlSize(.mini)
        case .connected: Circle().fill(Color.batonPositive).frame(width: 7, height: 7)
        case .problem: Circle().fill(Color.batonDanger).frame(width: 7, height: 7)
        case .notConnected: Circle().strokeBorder(Color.secondary, lineWidth: 1).frame(width: 7, height: 7)
        }
    }
}

extension ConnectionStatusRow where Trailing == EmptyView {
    public init(symbol: String, title: String, status: ConnectionStatus) {
        self.init(symbol: symbol, title: title, status: status) { EmptyView() }
    }
}

/// A small inline status line under a control: green check or red warning, selectable.
public struct ResultLine: View {
    let ok: Bool
    let message: String
    public init(ok: Bool, message: String) { self.ok = ok; self.message = message }
    public var body: some View {
        Label {
            Text(message).foregroundStyle(.secondary)
        } icon: {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? Color.batonPositive : Color.batonDanger)
        }
        .font(.system(size: 12))
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One step of a "How to connect" guide. `text` is Markdown (**bold** for the exact button names to click).
public struct GuideStep: Identifiable {
    public let id = UUID()
    public var text: String
    public var link: (title: String, url: URL)?
    /// A button that copies `value` (a command, a manifest).
    public var copy: (title: String, value: String)?
    public init(_ text: String, link: (title: String, url: URL)? = nil, copy: (title: String, value: String)? = nil) {
        self.text = text; self.link = link; self.copy = copy
    }
}

/// A collapsible, numbered "How to connect …" guide under an account's fields.
public struct ConnectGuide: View {
    let title: String
    let intro: String?
    let steps: [GuideStep]
    @State private var expanded: Bool
    @State private var copiedID: UUID?

    public init(_ title: String, intro: String? = nil, expanded: Bool = false, steps: [GuideStep]) {
        self.title = title; self.intro = intro; self.steps = steps
        _expanded = State(initialValue: expanded)
    }

    public var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                if let intro {
                    Text(.init(intro)).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(steps.enumerated()), id: \.element.id) { i, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1)")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(.quaternary))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(.init(step.text))
                                .font(.system(size: 12))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            if step.link != nil || step.copy != nil {
                                HStack(spacing: 8) {
                                    if let link = step.link {
                                        Link(destination: link.url) { Label(link.title, systemImage: "arrow.up.right.square") }
                                            .font(.system(size: 11.5))
                                    }
                                    if let copy = step.copy {
                                        Button {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString(copy.value, forType: .string)
                                            copiedID = step.id
                                        } label: {
                                            Label(copiedID == step.id ? "Copied" : copy.title,
                                                  systemImage: copiedID == step.id ? "checkmark" : "doc.on.doc")
                                        }
                                        .buttonStyle(PillButtonStyle())
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 2)
        } label: {
            Label(title, systemImage: "questionmark.circle").font(.system(size: 12, weight: .medium))
        }
    }
}
