import BatonCore
import Foundation

/// Which on-device AI features show, as one value (the app maps Settings + model availability into it).
public struct AIFeatures: Equatable, Sendable {
    public var available: Bool
    public var reply: Bool
    public var nudge: Bool
    public var ask: Bool
    public var polish: Bool
    public var why: Bool
    public var ticketCheck: Bool
    public var voice: Bool

    public init(available: Bool, reply: Bool = true, nudge: Bool = true, ask: Bool = true, polish: Bool = true,
                why: Bool = true, ticketCheck: Bool = true, voice: Bool = true) {
        self.available = available; self.reply = reply; self.nudge = nudge; self.ask = ask; self.polish = polish
        self.why = why; self.ticketCheck = ticketCheck; self.voice = voice
    }

    /// Apple Intelligence off (or older macOS): AI buttons are hidden.
    public static let off = AIFeatures(available: false)
    public static let on = AIFeatures(available: true)

    var canReply: Bool { available && reply }
    var canNudge: Bool { available && nudge }
    var canPolish: Bool { available && polish }
    var canExplain: Bool { available && why }
}

/// Where an on-device generation is.
public enum AIPhase: Equatable, Sendable {
    /// Fetching inputs ("Reading the thread…").
    case gathering(String)
    case streaming
    case done
    case failed(String)

    public var isWorking: Bool {
        switch self {
        case .gathering, .streaming: true
        case .done, .failed: false
        }
    }
}

/// "Reply…" on an unanswered Slack message.
public struct ReplyPanelState: Equatable {
    public var item: SlackItem
    /// "thread", "QL-2049", "platform#674".
    public var basedOn: [String]
    /// The draft so far (streams in).
    public var text: String
    public var phase: AIPhase
    /// The rewrite running (or last run), for its button's spinner.
    public var revision: ReplyRevision?
    /// The Slack token has chat:write, so "Send in thread…" is offered.
    public var canSend: Bool
    public var sending: Bool
    /// Bumped each time the model writes a new draft, so the editor takes it over your edits.
    public var generation: Int
    public var now: Date

    public init(item: SlackItem, basedOn: [String] = [], text: String = "", phase: AIPhase = .gathering("Reading the thread…"),
                revision: ReplyRevision? = nil, canSend: Bool = false, sending: Bool = false, generation: Int = 0, now: Date = Date()) {
        self.item = item; self.basedOn = basedOn; self.text = text; self.phase = phase; self.revision = revision
        self.canSend = canSend; self.sending = sending; self.generation = generation; self.now = now
    }
}

/// "Nudge…" on one of your PRs waiting for review.
public struct NudgePanelState: Equatable {
    public var pr: PullRequest
    public var facts: NudgeFacts
    public var text: String
    public var phase: AIPhase
    /// You already nudged this PR today (Post is off; Copy still works).
    public var alreadyNudged: Bool
    public var posting: Bool
    public var generation: Int

    public init(pr: PullRequest, facts: NudgeFacts, text: String = "", phase: AIPhase = .streaming, alreadyNudged: Bool = false,
                posting: Bool = false, generation: Int = 0) {
        self.pr = pr; self.facts = facts; self.text = text; self.phase = phase; self.alreadyNudged = alreadyNudged
        self.posting = posting; self.generation = generation
    }
}

/// "Why?" on a PR with failing checks.
public struct WhyPanelState: Equatable {
    public var pr: PullRequest
    public var phase: AIPhase
    public var diagnosis: FailureDiagnosis?
    public var run: FailedRun?
    /// How many log lines the model read.
    public var lines: Int

    public init(pr: PullRequest, phase: AIPhase = .gathering("Finding the failed run…"), diagnosis: FailureDiagnosis? = nil,
                run: FailedRun? = nil, lines: Int = 0) {
        self.pr = pr; self.phase = phase; self.diagnosis = diagnosis; self.run = run; self.lines = lines
    }
}

/// The Ask Baton command bar.
public struct AskState: Equatable {
    public var query: String
    public var listening: Bool
    /// Nil until something is asked.
    public var phase: AIPhase?
    public var answer: String
    /// "your plan", "QL-2049" — what the tools looked at.
    public var lookedAt: [String]
    public var proposals: ProposalList
    /// A reply being drafted from a proposal (same panel as the popover's).
    public var reply: ReplyPanelState?
    public var availability: AIAvailability
    public var voiceEnabled: Bool
    /// The Slack token can post, so replies with text offer Send.
    public var canSendSlack: Bool
    /// "⌃⌥Space".
    public var hotKey: String
    public var micError: String?

    public init(query: String = "", listening: Bool = false, phase: AIPhase? = nil, answer: String = "", lookedAt: [String] = [],
                proposals: ProposalList = ProposalList(), reply: ReplyPanelState? = nil, availability: AIAvailability = .available,
                voiceEnabled: Bool = true, canSendSlack: Bool = false, hotKey: String = "", micError: String? = nil) {
        self.query = query; self.listening = listening; self.phase = phase; self.answer = answer; self.lookedAt = lookedAt
        self.proposals = proposals; self.reply = reply; self.availability = availability; self.voiceEnabled = voiceEnabled
        self.canSendSlack = canSendSlack; self.hotKey = hotKey; self.micError = micError
    }

    public static let suggestions = ["What should I do next?", "What's blocking me?", "Draft my standup", "Nudge my waiting PRs"]
}

/// What the Ask panel can ask the app to do. Proposals only run from `confirm` / `confirmAll` (explicit clicks).
@MainActor
public struct AskActions {
    public var submit: (String) -> Void
    public var setQuery: (String) -> Void
    public var toggleMic: () -> Void
    public var confirm: (String) -> Void
    /// Sends a reply proposal's text (only offered when the token can post).
    public var send: (String) -> Void
    public var confirmAll: () -> Void
    public var dismiss: (String) -> Void
    public var copy: (String) -> Void
    public var close: () -> Void
    public var openSettings: () -> Void

    public init(submit: @escaping (String) -> Void = { _ in }, setQuery: @escaping (String) -> Void = { _ in },
                toggleMic: @escaping () -> Void = {}, confirm: @escaping (String) -> Void = { _ in },
                send: @escaping (String) -> Void = { _ in }, confirmAll: @escaping () -> Void = {},
                dismiss: @escaping (String) -> Void = { _ in }, copy: @escaping (String) -> Void = { _ in },
                close: @escaping () -> Void = {}, openSettings: @escaping () -> Void = {}) {
        self.submit = submit; self.setQuery = setQuery; self.toggleMic = toggleMic; self.confirm = confirm; self.send = send
        self.confirmAll = confirmAll; self.dismiss = dismiss; self.copy = copy; self.close = close; self.openSettings = openSettings
    }

    public static var inert: AskActions { AskActions() }
}
