import AppKit
import BatonCore
import SwiftUI

/// The sheets open inside the popover, in place of the list: the MenuBarExtra window resizes to them like
/// any other content, and nothing happens until their confirm button is clicked.

/// "Start QL-2043": shows exactly what will be created and changed, then does it on "Create branch".
struct StartWorkPanel: View {
    let draft: StartWorkDraft
    let actions: PlanActions
    @State private var branch: String
    @State private var move: Bool
    @Environment(\.planViewStaticList) private var staticList

    init(draft: StartWorkDraft, actions: PlanActions) {
        self.draft = draft
        self.actions = actions
        _branch = State(initialValue: draft.branch)
        _move = State(initialValue: draft.offerMove)
    }

    private var trimmed: String { branch.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var problem: String? { StartWork.branchNameProblem(trimmed) }
    private var canConfirm: Bool { problem == nil && draft.base != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelTitle(symbol: "arrow.triangle.branch", tint: .indigo, title: "Start \(draft.issue.key)",
                       subtitle: draft.issue.summary)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    FieldLabel("Branch")
                    VStack(alignment: .leading, spacing: 4) {
                        if staticList {
                            Text(branch).font(.body.monospaced()).padding(.horizontal, 6).padding(.vertical, 3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.2)))
                        } else {
                            TextField("Branch name", text: $branch)
                                .textFieldStyle(.roundedBorder)
                                .font(.body.monospaced())
                                .accessibilityLabel("Branch name")
                        }
                        if let problem {
                            Text(problem).font(.caption).foregroundStyle(.red)
                        }
                    }
                }
                GridRow {
                    FieldLabel("Repository")
                    Text(draft.repo).font(.body.monospaced()).textSelection(.enabled)
                }
                GridRow {
                    FieldLabel("From")
                    base
                }
            }

            if draft.offerMove {
                Toggle("Move \(draft.issue.key) to In Progress", isOn: $move)
                    .toggleStyle(.checkbox)
            }

            Text("Creates the branch on GitHub from \(draft.base ?? "the default branch"), then copies \(Text("git fetch origin && git switch …").font(.caption.monospaced())) for Terminal. Nothing happens until you click Create branch.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("Repository settings…", action: actions.openSettings)
                    .buttonStyle(.link)
                    .font(.caption)
                Spacer()
                Button("Cancel", action: actions.closePanel)
                    .keyboardShortcut(.cancelAction)
                Button("Create branch") {
                    guard let base = draft.base, problem == nil else { return }
                    actions.startWork(StartWorkRequest(issue: draft.issue, branch: trimmed, repo: draft.repo, base: base,
                                                       moveToInProgress: draft.offerMove && move))
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .keyboardShortcut(.defaultAction)
                .disabled(!canConfirm)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var base: some View {
        if let base = draft.base {
            Text("\(Text(base).font(.body.monospaced()))\(Text(verbatim: "  ·  default branch").foregroundStyle(.secondary))")
        } else if let error = draft.baseError {
            Text(error).font(.subheadline).foregroundStyle(.red).lineLimit(2).textSelection(.enabled)
        } else {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Looking up the default branch…").foregroundStyle(.secondary)
            }
            .font(.subheadline)
        }
    }
}

/// The standup, as editable plain text, with Copy (and Post to Slack… when a channel is set).
struct StandupPanel: View {
    let draft: StandupDraft
    let actions: PlanActions
    @State private var text: String
    @State private var confirmingPost = false
    @AppStorage("standupStyle") private var styleRaw = Standup.Style.paragraph.rawValue
    @Environment(\.planViewStaticList) private var staticList

    private var style: Standup.Style { Standup.Style(rawValue: styleRaw) ?? .paragraph }

    init(draft: StandupDraft, actions: PlanActions) {
        self.draft = draft
        self.actions = actions
        let saved = Standup.Style(rawValue: UserDefaults.standard.string(forKey: "standupStyle") ?? "") ?? .paragraph
        _text = State(initialValue: draft.text(saved) ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                PanelTitle(symbol: "text.bubble.fill", tint: .teal, title: "Standup", subtitle: draft.heading)
                Spacer()
                Picker("Style", selection: $styleRaw) {
                    Text("Paragraph").tag(Standup.Style.paragraph.rawValue)
                    Text("List").tag(Standup.Style.list.rawValue)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Write it as a paragraph or as a list (replaces your edits)")
            }

            Group {
                if draft.text == nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Gathering what you did…").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 120)
                } else if staticList {
                    Text(text).frame(maxWidth: .infinity, alignment: .topLeading).padding(10)
                } else {
                    TextEditor(text: $text)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(height: 300)
                        .accessibilityLabel("Standup text")
                }
            }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))

            Text("Written from your GitHub and Jira activity. Edit anything before you copy or post it.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Button("Close", action: actions.closePanel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if let channel = draft.slackChannel {
                    Button(draft.posting ? "Posting…" : "Post to Slack…") { confirmingPost = true }
                        .disabled(draft.text == nil || draft.posting || text.isEmpty)
                        .help("Post to \(channel) after confirming")
                }
                Button("Copy") { actions.copyStandup(text) }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.text == nil || text.isEmpty)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: styleRaw) { text = draft.text(style) ?? text }
        .onChange(of: draft.text) { text = draft.text(style) ?? "" }
        .confirmationDialog("Post your standup to \(draft.slackChannel ?? "Slack")?", isPresented: $confirmingPost) {
            Button("Post") { actions.postStandup(text) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(Self.preview(text))
        }
    }

    /// The first lines, as the confirmation's preview.
    static func preview(_ text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.prefix(12).joined(separator: "\n") + (lines.count > 12 ? "\n…" : "")
    }
}

private struct PanelTitle: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(Circle().fill(tint.opacity(0.14)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct FieldLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
    }
}
