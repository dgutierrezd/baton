import AppKit
import BatonCore
import SwiftUI

struct PlanView: View {
    let model: BatonModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if let message = model.actionMessage {
                HStack(alignment: .top) {
                    Text(message).font(.caption).textSelection(.enabled)
                    Spacer()
                    Button { model.clearMessage() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.blue.opacity(0.08))
                Divider()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    for_errors
                    Section(title: "Do now", subtitle: "Others are waiting, or it's ready to ship", items: model.plan.now, model: model)
                    Section(title: "Later today", subtitle: "Your Jira work", items: model.plan.later, model: model)
                    Section(title: "Done — move it", subtitle: "The code moved, the ticket didn't", items: model.plan.move, model: model)
                    Section(title: "Waiting on others", subtitle: "Your PRs pending review", items: model.plan.waiting, model: model)
                    if model.plan == Plan(), model.githubError == nil {
                        Text("Nothing needs you right now. 🎉").font(.callout).foregroundStyle(.secondary).padding(12)
                    }
                }
            }
            .frame(maxHeight: 560)
            Divider()
            footer
        }
        .frame(width: 420)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Today").font(.headline)
                Spacer()
                if model.plan.blockingCount > 0 {
                    Text("\(model.plan.blockingCount) waiting on you")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.orange.opacity(0.2), in: Capsule())
                }
            }
            Text(model.plan.summary).font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
    }

    @ViewBuilder private var for_errors: some View {
        if let e = model.githubError { ErrorLine(text: e) }
        if let e = model.jiraError { ErrorLine(text: e) }
        if !model.jiraConfigured {
            HStack {
                Text("Connect Jira to see your tickets and which ones to move.").font(.caption)
                Spacer()
                Button("Connect…") { openSettings() }.controlSize(.small)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.yellow.opacity(0.08))
        }
    }

    private var footer: some View {
        HStack {
            if let last = model.lastRefresh {
                Text("Updated \(last, style: .relative) ago").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Button { Task { await model.refresh() } } label: {
                if model.refreshing { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
            }
            .help("Refresh")
            Button("Settings…") { openSettings() }
            Button("Quit") { NSApp.terminate(nil) }
        }
        .buttonStyle(.borderless)
        .font(.caption)
        .padding(8)
    }

    private func openSettings() {
        openWindow(id: "settings")
        NSApp.activate()
    }
}

private struct ErrorLine: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.caption).foregroundStyle(.red)
            .padding(.horizontal, 12).padding(.vertical, 6)
    }
}

private struct Section: View {
    let title: String
    let subtitle: String
    let items: [PlanItem]
    let model: BatonModel

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text("\(items.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    Text(subtitle).font(.caption2).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
                ForEach(items) { item in
                    ItemRow(item: item, model: model)
                    Divider().padding(.leading, 12)
                }
            }
        }
    }
}

private struct ItemRow: View {
    let item: PlanItem
    let model: BatonModel
    @State private var confirmMerge = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: icon).foregroundStyle(tint).frame(width: 16)
                Text(item.title).font(.callout).lineLimit(2)
                Spacer(minLength: 4)
                Text(item.since, style: .relative).font(.caption2).foregroundStyle(.secondary).fixedSize()
            }
            HStack(spacing: 6) {
                Spacer().frame(width: 16)
                ForEach(chips, id: \.self) { chip in
                    Text(chip).font(.caption2)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(.quaternary.opacity(0.6), in: Capsule())
                }
                Spacer()
                actions
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .contentShape(Rectangle())
        .confirmationDialog("Merge \(item.pr?.shortName ?? "")?", isPresented: $confirmMerge) {
            if let pr = item.pr {
                Button("\(pr.defaultMergeMethod.capitalized) and merge") { model.merge(pr) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Approved and all checks passed. This merges into the base branch on GitHub.")
        }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 4) {
            if item.kind == .merge {
                Button("Merge…") { confirmMerge = true }.controlSize(.small).buttonStyle(.borderedProminent)
            }
            if case .move(let category) = item.kind, let issue = item.issue {
                MoveMenu(issue: issue, toward: category, model: model)
            }
            if let issue = item.issue, item.pr != nil {
                Button(issue.key) { model.open(issue.url) }.controlSize(.small).help("Open in Jira")
            }
            if let pr = item.pr {
                Button { model.open(pr.url) } label: { Image(systemName: "arrow.up.right.square") }
                    .buttonStyle(.borderless).help("Open \(pr.shortName) on GitHub")
            } else if let issue = item.issue {
                Button { model.open(issue.url) } label: { Image(systemName: "arrow.up.right.square") }
                    .buttonStyle(.borderless).help("Open \(issue.key) in Jira")
            }
        }
    }

    private var chips: [String] {
        var c: [String] = []
        if let pr = item.pr {
            c.append(pr.shortName)
            switch item.kind {
            case .review, .reReview: c.append("by \(pr.author)"); c.append("+\(pr.additions) −\(pr.deletions)")
            case .waiting: c.append(pr.review == .approved ? "approved" : "needs review")
            default: break
            }
        }
        if let issue = item.issue {
            if item.pr == nil, let p = issue.priority { c.append(p) }
            c.append(issue.status)
        }
        if case .fix(let reason) = item.kind { c.append(reason) }
        if item.kind == .reReview { c.append("new commits") }
        return c
    }

    private var icon: String {
        switch item.kind {
        case .merge: "checkmark.seal.fill"
        case .fix: "wrench.adjustable.fill"
        case .review: "eye.fill"
        case .reReview: "arrow.triangle.2.circlepath"
        case .work: item.issue?.category == .inProgress ? "hammer.fill" : "circle"
        case .move: "arrow.right.circle.fill"
        case .waiting: "hourglass"
        }
    }

    private var tint: Color {
        switch item.kind {
        case .merge: .green
        case .fix: .red
        case .review, .reReview: .orange
        case .move: .blue
        case .work, .waiting: .secondary
        }
    }
}

/// Loads the ticket's real transitions and pre-selects the one that matches the code.
private struct MoveMenu: View {
    let issue: JiraIssue
    let toward: JiraIssue.Category
    let model: BatonModel

    var body: some View {
        let transitions = model.transitions[issue.key] ?? []
        let suggested = Planner.suggestedTransition(transitions, toward: toward)
        Menu {
            if transitions.isEmpty {
                Text("Loading…")
            } else {
                if let suggested {
                    Button("\(suggested.toStatus) (suggested)") { model.move(issue, with: suggested) }
                    Divider()
                }
                ForEach(transitions.filter { $0.id != suggested?.id }) { t in
                    Button(t.toStatus) { model.move(issue, with: t) }
                }
            }
        } label: {
            Text("Move \(issue.key)")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .controlSize(.small)
        .onAppear { model.loadTransitions(issue) }
    }
}
