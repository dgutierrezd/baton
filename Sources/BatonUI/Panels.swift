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
    @AppStorage("claudePlanOnStart") private var plan = true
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
    private var planning: Bool { plan && draft.claudeFolder != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelTitle(symbol: "arrow.triangle.branch", tint: .primary, title: "Start \(draft.issue.key)",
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
                            Text(problem).font(.caption).foregroundStyle(Color.batonDanger)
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
            if let folder = draft.claudeFolder {
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Plan it with Claude Code", isOn: $plan)
                        .toggleStyle(.checkbox)
                    Text("Opens Terminal in \((folder as NSString).abbreviatingWithTildeInPath) on the new branch. Claude reads the ticket (Jira MCP) and its designs (Figma MCP), then proposes a plan for you to approve.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 20)
                }
            }

            if let check = draft.check {
                TicketCheckView(check: check, copy: actions.copyText)
            }

            Text(planning
                 ? "Creates the branch on GitHub from \(draft.base ?? "the default branch"). Nothing happens until you click Start."
                 : "Creates the branch on GitHub from \(draft.base ?? "the default branch"), then copies \(Text("git fetch origin && git switch …").font(.caption.monospaced())) for Terminal. Nothing happens until you click Create branch.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("Repository settings…", action: actions.openSettings)
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.batonAccent)
                Spacer()
                Button("Cancel", action: actions.closePanel)
                    .keyboardShortcut(.cancelAction)
                Button(planning ? "Start" : "Create branch") {
                    guard let base = draft.base, problem == nil else { return }
                    actions.startWork(StartWorkRequest(issue: draft.issue, branch: trimmed, repo: draft.repo, base: base,
                                                       moveToInProgress: draft.offerMove && move,
                                                       planInFolder: planning ? draft.claudeFolder : nil))
                }
                .buttonStyle(PillButtonStyle(prominent: true, large: true))
                .keyboardShortcut(.defaultAction)
                .disabled(!canConfirm)
            }
        }
        .buttonStyle(PillButtonStyle(large: true))
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var base: some View {
        if let base = draft.base {
            Text("\(Text(base).font(.body.monospaced()))\(Text(verbatim: "  ·  default branch").foregroundStyle(.secondary))")
        } else if let error = draft.baseError {
            Text(error).font(.subheadline).foregroundStyle(Color.batonDanger).lineLimit(2).textSelection(.enabled)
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
    /// On-device Polish is on and available.
    var canPolish = false
    @State private var text: String
    @State private var confirmingPost = false
    @AppStorage("standupStyle") private var styleRaw = Standup.Style.paragraph.rawValue
    @Environment(\.planViewStaticList) private var staticList

    private var style: Standup.Style { Standup.Style(rawValue: styleRaw) ?? .paragraph }

    init(draft: StandupDraft, actions: PlanActions, canPolish: Bool = false) {
        self.draft = draft
        self.actions = actions
        self.canPolish = canPolish
        let saved = Standup.Style(rawValue: UserDefaults.standard.string(forKey: "standupStyle") ?? "") ?? .paragraph
        _text = State(initialValue: draft.polished ?? draft.text(saved) ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                PanelTitle(symbol: "text.bubble", tint: .primary, title: "Standup", subtitle: draft.heading)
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
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.batonWell))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.batonHairline))
            .shimmer(draft.polishing)

            if let note = draft.polishNote {
                Label(note, systemImage: note.hasPrefix("Polished") ? "checkmark.seal.fill" : "arrow.uturn.backward.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Written from your GitHub and Jira activity. Edit anything before you copy or post it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("Close", action: actions.closePanel)
                    .keyboardShortcut(.cancelAction)
                if canPolish {
                    Button { actions.polishStandup(text) } label: { SparkleLabel(title: draft.polishing ? "Polishing…" : "Polish") }
                        .disabled(draft.text == nil || draft.polishing || !StandupPolish.canPolish(text))
                        .help("Rewrite as a friendly paragraph on your Mac — every PR and ticket stays exactly as written")
                }
                Spacer()
                if let channel = draft.slackChannel {
                    Button(draft.posting ? "Posting…" : "Post to Slack…") { confirmingPost = true }
                        .disabled(draft.text == nil || draft.posting || text.isEmpty)
                        .help("Post to \(channel) after confirming")
                }
                Button("Copy") { actions.copyStandup(text) }
                    .buttonStyle(PillButtonStyle(prominent: true, large: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.text == nil || text.isEmpty)
            }
        }
        .buttonStyle(PillButtonStyle(large: true))
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: styleRaw) { text = draft.text(style) ?? text }
        .onChange(of: draft.text) { text = draft.text(style) ?? "" }
        .onChange(of: draft.polished) { if let polished = draft.polished { text = polished } }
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

struct PanelTitle: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String

    var body: some View {
        // `tint` is kept for call sites; the sheets share one neutral look (the accent is for the primary button).
        HStack(alignment: .center, spacing: 12) {
            SymbolWell(symbol: symbol, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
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

/// "Ticket check" in the Start sheet: gaps found without AI, plus on-device questions for the reporter.
struct TicketCheckView: View {
    let check: TicketCheckState
    let copy: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "checklist").foregroundStyle(.secondary)
                Text("Ticket check").font(.subheadline.weight(.semibold))
                Spacer()
                OnDeviceBadge()
            }
            switch check {
            case .checking:
                SkeletonLines(caption: "Reading the ticket on your Mac…")
            case .failed(let message):
                AIErrorLine(message: message)
            case .done(let gaps, let questions):
                if gaps.isEmpty {
                    Label("Looks ready: description, acceptance criteria and links are there.", systemImage: "checkmark.circle.fill")
                        .font(.subheadline).foregroundStyle(Color.batonPositive)
                } else {
                    ChipRow(title: nil, chips: gaps.map(\.label))
                }
                if !questions.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(questions.enumerated()), id: \.offset) { i, q in
                            Text("\(i + 1). \(q)").font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .textSelection(.enabled)
                    HStack {
                        Spacer()
                        Button("Copy questions") {
                            copy(questions.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
                        }
                        .buttonStyle(PillButtonStyle())
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.batonWell))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.batonHairline))
    }
}
