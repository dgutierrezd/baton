import AppKit
import BatonAI
import BatonCore
import BatonUI
import Foundation
import Observation

/// On-device AI: the Reply, Nudge and Why panels, Standup Polish, the Start sheet's ticket check, and Ask Baton.
/// Drafting runs on this Mac with Apple Intelligence. Sending a Slack reply, posting a PR comment, merging,
/// moving or starting only happen from an explicit click plus a confirmation (a dialog, or a proposal's button).
@MainActor
@Observable
final class AIController {
    private(set) var reply: ReplyPanelState?
    private(set) var nudge: NudgePanelState?
    private(set) var why: WhyPanelState?
    private(set) var ask = AskState()
    /// The reply panel is showing inside Ask Baton (vs. the popover).
    private(set) var replyInAsk = false

    @ObservationIgnored let model: any TextGenerating
    /// Apple Translation for installed language pairs; the model translates the rest.
    @ObservationIgnored let translator: (any TextTranslating)?
    @ObservationIgnored private unowned let app: BatonModel
    @ObservationIgnored private var panelTask: Task<Void, Never>?
    @ObservationIgnored private var askTask: Task<Void, Never>?
    @ObservationIgnored private var replyContext: (lines: [ThreadLine], facts: [ReplyFact])?
    @ObservationIgnored private let nudges = NudgeStore(file: NudgeStore.defaultFile)
    /// The Ask Baton window (set by it).
    @ObservationIgnored weak var askPanel: AskPanelController?
    /// The Clipboard AI panel (set by it).
    @ObservationIgnored weak var clipboardPanel: ClipboardPanelController?

    init(app: BatonModel, model: any TextGenerating = OnDeviceAI.make(),
         translator: (any TextTranslating)? = SystemTranslator.make()) {
        self.app = app
        self.model = model
        self.translator = translator
        app.ai = self
    }

    var availability: AIAvailability { model.availability }

    /// What shows, from Settings and whether Apple Intelligence is ready.
    var features: AIFeatures {
        AIFeatures(available: availability.isAvailable, reply: Pref.aiEnabled(Pref.aiReply), nudge: Pref.aiEnabled(Pref.aiNudge),
                   ask: Pref.aiEnabled(Pref.aiAsk), polish: Pref.aiEnabled(Pref.aiPolish), why: Pref.aiEnabled(Pref.aiWhy),
                   ticketCheck: Pref.aiEnabled(Pref.aiTicketCheck), voice: Pref.aiEnabled(Pref.aiVoice))
    }

    /// Adds the AI actions to the popover's (and Task window's) actions.
    func wire(_ actions: inout PlanActions) {
        actions.openReply = { [weak self] in self?.openReply($0) }
        actions.reviseReply = { [weak self] in self?.reviseReply($0, text: $1) }
        actions.sendReply = { [weak self] in self?.sendReply($0, text: $1) }
        actions.copyText = { [weak self] in self?.copy($0) }
        actions.openNudge = { [weak self] in self?.openNudge($0) }
        actions.regenerateNudge = { [weak self] in self?.generateNudge(regenerate: true) }
        actions.postNudge = { [weak self] in self?.postNudge($0, text: $1) }
        actions.openWhy = { [weak self] in self?.openWhy($0) }
        actions.polishStandup = { [weak self] in self?.polishStandup($0) }
    }

    func closePanels() {
        panelTask?.cancel()
        panelTask = nil
        reply = nil
        nudge = nil
        why = nil
        replyInAsk = false
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        app.announce("Copied.")
    }

    /// Opens a panel in the popover: the Start/Standup sheets and other AI panels close first.
    private func openPanel() {
        app.closePanel()
        app.announce(nil)
    }

    // MARK: - Reply…

    func openReply(_ item: SlackItem, inAsk: Bool = false) {
        openPanel()
        replyInAsk = inAsk
        reply = ReplyPanelState(item: item, phase: .gathering("Reading the thread…"))
        panelTask = Task {
            async let canSend = app.slackCanPost()
            var lines: [ThreadLine] = []
            var raw: [String] = []
            do {
                (lines, raw) = try await app.slackThread(item)
            } catch {
                // Missing history scopes or a deleted thread: draft from the message itself.
            }
            if lines.isEmpty { lines = [ThreadLine(author: item.fromName, text: item.text, isMe: false)] }
            let facts = ReplyAssist.facts(in: raw + [item.text], github: app.githubSnapshot,
                                          issues: app.myIssues + Array(app.linkedIssues.values), projects: app.projectKeySet,
                                          recipient: item.fromName)
            replyContext = (lines, facts)
            guard reply?.item.id == item.id else { return }
            reply?.basedOn = ReplyAssist.basedOn(threadCount: lines.count, facts: facts)
            reply?.canSend = await canSend
            await streamReply(ReplyAssist.prompt(thread: lines, replyingTo: item.fromName, facts: facts), revision: nil)
        }
    }

    func reviseReply(_ revision: ReplyRevision, text: String) {
        guard let item = reply?.item, let context = replyContext else { return }
        panelTask?.cancel()
        let prompt = revision == .regenerate
            ? ReplyAssist.prompt(thread: context.lines, replyingTo: item.fromName, facts: context.facts, regenerate: true)
            : ReplyAssist.revisionPrompt(revision, draft: text, facts: context.facts)
        panelTask = Task { await streamReply(prompt, revision: revision) }
    }

    private func streamReply(_ prompt: AIPrompt, revision: ReplyRevision?) async {
        guard let id = reply?.item.id else { return }
        let previous = reply?.text ?? ""
        reply?.revision = revision
        reply?.phase = .streaming
        reply?.text = ""
        do {
            var last = ""
            for try await text in model.stream(prompt) {
                guard !Task.isCancelled, reply?.item.id == id else { return }
                last = text
                reply?.text = ReplyAssist.clean(text)
            }
            guard reply?.item.id == id else { return }
            reply?.text = ReplyAssist.clean(last)
            reply?.phase = .done
        } catch {
            guard !Task.isCancelled, reply?.item.id == id else { return }
            if reply?.text.isEmpty ?? true { reply?.text = previous }   // keep what you had
            reply?.phase = .failed(AIFailure.message(for: error))
        }
        reply?.generation += 1
    }

    func sendReply(_ item: SlackItem, text: String) {
        reply?.sending = true
        Task {
            do {
                try await app.sendSlackReply(item, text: text)
                closePanels()
                if askPanel?.isVisible == true { askPanel?.close() }
                app.announce("Replied to \(item.fromName) in Slack.")
            } catch {
                reply?.sending = false
                app.announce("Couldn't send to Slack: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Nudge…

    func openNudge(_ pr: PullRequest) {
        openPanel()
        let issue = app.plan.waiting.first { $0.pr?.id == pr.id }?.issue
        let facts = NudgeFacts.build(pr: pr, issue: issue, now: Date())
        nudge = NudgePanelState(pr: pr, facts: facts, phase: .streaming, alreadyNudged: !nudges.canNudge(pr.id))
        generateNudge(regenerate: false)
    }

    func generateNudge(regenerate: Bool) {
        guard let facts = nudge?.facts else { return }
        panelTask?.cancel()
        panelTask = Task {
            let id = facts.prId
            nudge?.phase = .streaming
            nudge?.text = ""
            do {
                var last = ""
                for try await text in model.stream(Nudge.prompt(facts, regenerate: regenerate)) {
                    guard !Task.isCancelled, nudge?.pr.id == id else { return }
                    last = text
                    nudge?.text = ReplyAssist.clean(text)
                }
                guard nudge?.pr.id == id else { return }
                nudge?.text = Nudge.finalize(last, facts: facts).text
                nudge?.phase = .done
            } catch {
                guard !Task.isCancelled, nudge?.pr.id == id else { return }
                nudge?.text = facts.fallback      // the facts-only message still works
                nudge?.phase = .failed(AIFailure.message(for: error) + " Baton filled in a plain version instead.")
            }
            nudge?.generation += 1
        }
    }

    func postNudge(_ pr: PullRequest, text: String) {
        guard nudges.canNudge(pr.id) else { nudge?.alreadyNudged = true; return }
        nudge?.posting = true
        Task {
            do {
                try await app.commentOnPR(pr, body: text)
                try? nudges.record(pr.id)
                closePanels()
                app.announce("Nudged the reviewers on \(pr.shortName).")
            } catch {
                nudge?.posting = false
                app.announce("Couldn't comment on \(pr.shortName): \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Why?

    func openWhy(_ pr: PullRequest) {
        openPanel()
        why = WhyPanelState(pr: pr, phase: .gathering("Finding the failed run…"))
        panelTask = Task {
            let id = pr.id
            @MainActor func fail(_ message: String) { if why?.pr.id == id { why?.phase = .failed(message) } }
            guard GitHubCLI.path != nil else {
                return fail("“Why?” reads CI logs with the GitHub CLI. Install it (brew install gh) and run gh auth login.")
            }
            let list = await Task.detached { GitHubCLI.run(FailureLog.runListArguments(repo: pr.repo, branch: pr.branch)) }.value
            guard let list, list.status == 0 else { return fail("The GitHub CLI couldn't list runs for \(pr.shortName). Is gh signed in?") }
            guard let run = FailureLog.parseRunList(list.stdout) else {
                return fail("No failed GitHub Actions run on \(pr.branch) — the failing check may come from another CI. Open the PR to see it.")
            }
            guard why?.pr.id == id else { return }
            why?.run = run
            why?.phase = .gathering("Reading the failed log (gh run view --log-failed)…")
            let log = await Task.detached { GitHubCLI.run(FailureLog.logArguments(repo: pr.repo, runId: run.id)) }.value
            guard let log, log.status == 0, !log.stdout.isEmpty else { return fail("Couldn't read the log of run #\(run.id). Open the run to see it.") }
            let tail = await Task.detached { FailureLog.tail(String(decoding: log.stdout, as: UTF8.self)) }.value
            guard why?.pr.id == id, !Task.isCancelled else { return }
            why?.lines = tail.split(separator: "\n").count
            why?.phase = .streaming
            do {
                let d = try await model.diagnose(FailureLog.prompt(pr: pr.shortName, title: pr.title, workflow: run.name, log: tail))
                guard why?.pr.id == id else { return }
                why?.diagnosis = FailureLog.checked(d, log: tail)
                why?.phase = .done
            } catch {
                fail(AIFailure.message(for: error))
            }
        }
    }

    // MARK: - Standup Polish

    func polishStandup(_ source: String) {
        guard StandupPolish.canPolish(source) else {
            app.updateStandup { $0.polishNote = "Too long to polish on-device — edit it by hand." }
            return
        }
        panelTask?.cancel()
        app.updateStandup { $0.polishing = true; $0.polishNote = nil }
        panelTask = Task {
            var last = ""
            do {
                for try await text in model.stream(StandupPolish.prompt(source)) {
                    guard !Task.isCancelled else { return }
                    last = text
                    app.updateStandup { $0.polished = StandupPolish.strip(ReplyAssist.clean(text)) }
                }
                switch StandupPolish.validate(source: source, polished: last) {
                case .polished(let text):
                    let n = StandupPolish.refs(in: source).count
                    app.updateStandup {
                        $0.polished = text
                        $0.polishNote = "Polished on your Mac\(n > 0 ? " — all \(n) PR and ticket references kept" : "")."
                    }
                case .keptOriginal(let missing, let invented):
                    let why = !missing.isEmpty ? "the rewrite dropped \(missing.joined(separator: ", "))"
                                               : "the rewrite added \(invented.joined(separator: ", "))"
                    app.updateStandup { $0.polished = source; $0.polishNote = "Kept your original: \(why)." }
                }
            } catch {
                app.updateStandup { $0.polished = source; $0.polishNote = AIFailure.message(for: error) }
            }
            app.updateStandup { $0.polishing = false }
        }
    }

    // MARK: - Ticket check (Start…)

    func checkTicket(_ issue: JiraIssue) {
        guard features.available, features.ticketCheck, app.jiraConfigured else { return }
        app.updateStart(for: issue.key) { $0.check = .checking }
        Task {
            guard let detail = try? await app.issueDetail(issue.key) else {
                app.updateStart(for: issue.key) { $0.check = nil }
                return
            }
            let text = detail.description?.plainText ?? ""
            let gaps = TicketCheck.gaps(issue: issue, text: text, links: detail.description.map(TicketCheck.links) ?? [])
            guard !gaps.isEmpty else {
                app.updateStart(for: issue.key) { $0.check = .done(gaps: [], questions: []) }
                return
            }
            let questions = (try? await model.questions(TicketCheck.prompt(issue: issue, text: text, gaps: gaps))) ?? []
            app.updateStart(for: issue.key) { $0.check = .done(gaps: gaps, questions: questions) }
        }
    }

    // MARK: - Ask Baton

    func setAskQuery(_ query: String) { ask.query = query }

    func resetAsk() {
        askTask?.cancel()
        if replyInAsk { closePanels() }
        ask = AskState(availability: availability, voiceEnabled: features.voice, canSendSlack: ask.canSendSlack,
                       hotKey: Pref.askHotKeyValue.label)
        Task { ask.canSendSlack = await app.slackCanPost() }
    }

    func submitAsk(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        askTask?.cancel()
        if replyInAsk { closePanels() }
        ask.query = q
        ask.answer = ""
        ask.lookedAt = []
        ask.proposals = ProposalList()
        ask.micError = nil
        ask.availability = availability
        guard availability.isAvailable else { return }
        ask.phase = .streaming
        let context = app.askContext(nudgedToday: nudges.nudgedToday())
        let recorder = AskRecorder()
        let app = app
        let tools = AskTools.specs(context, recorder: recorder, standup: { await app.standupParagraph() })
        askTask = Task {
            do {
                for try await text in model.stream(AskTools.prompt(q), tools: tools) {
                    guard !Task.isCancelled else { return }
                    ask.answer = text
                    sync(recorder)
                }
                sync(recorder)
                AskRouter.proposals(for: q, context).forEach { ask.proposals.add($0) }
                ask.phase = .done
            } catch {
                guard !Task.isCancelled else { return }
                sync(recorder)
                AskRouter.proposals(for: q, context).forEach { ask.proposals.add($0) }
                ask.phase = .failed(AIFailure.message(for: error))
            }
        }
    }

    private func sync(_ recorder: AskRecorder) {
        ask.lookedAt = recorder.touched
        for p in recorder.proposals { ask.proposals.add(p) }
    }

    func dismissProposal(_ id: String) { ask.proposals.dismiss(id) }

    /// One proposal's button: the click is the confirmation.
    func confirmProposal(_ id: String) {
        guard let action = ask.proposals.confirm(id) else { return }
        execute(action)
    }

    /// "Do all", after its confirmation dialog.
    func confirmAllProposals() {
        for action in ask.proposals.confirmAll() { execute(action) }
    }

    /// "Send" on a reply proposal that already has text.
    func sendProposal(_ id: String) {
        guard let action = ask.proposals.confirm(id), case .reply(let item, let message?) = action else { return }
        run(id) {
            try await self.app.sendSlackReply(item, text: message)
            return "Sent to \(item.fromName)"
        }
    }

    private func execute(_ action: ProposedAction) {
        let id = action.id
        switch action {
        case .finish(let issue): run(id) { try await self.app.finishNow(issue) }
        case .start(let issue): run(id) { try await self.app.startNow(issue) }
        case .merge(let pr): run(id) { try await self.app.mergeNow(pr) }
        case .nudge(let pr, let message):
            guard nudges.canNudge(pr.id) else {
                return ask.proposals.finish(id, .failure(AskActionError("Already nudged today")))
            }
            run(id) {
                try await self.app.commentOnPR(pr, body: message)
                try? self.nudges.record(pr.id)
                return "Commented on \(pr.shortName)"
            }
        case .reply(let item, let message):
            if let message {
                copy(message)
                ask.proposals.finish(id, .success("Copied"))
            } else {
                ask.proposals.finish(id, .success("Drafting below"))
                openReply(item, inAsk: true)
            }
        case .message(let person, let text):
            copy(text)
            ask.proposals.finish(id, .success("Copied — paste it to \(person)"))
        case .copyStandup(let text):
            copy(text)
            ask.proposals.finish(id, .success("Copied"))
        }
    }

    private func run(_ id: String, _ work: @escaping @MainActor () async throws -> String) {
        Task {
            do { ask.proposals.finish(id, .success(try await work())) }
            catch { ask.proposals.finish(id, .failure(AskActionError(error.localizedDescription))) }
        }
    }

    /// The Ask panel's state, with a reply drafted from a proposal.
    var askState: AskState {
        var s = ask
        s.reply = replyInAsk ? reply : nil
        s.availability = availability
        s.voiceEnabled = features.voice
        s.hotKey = Pref.askHotKeyValue.label
        return s
    }

    // MARK: - Voice (on-device transcription)

    @ObservationIgnored private var speech: SpeechInput?

    func toggleMic() {
        if let speech {
            speech.stop()
            return
        }
        ask.micError = nil
        let input = SpeechInput()
        speech = input
        ask.listening = true
        input.start(onText: { [weak self] text in
            self?.ask.query = text
        }, onEnd: { [weak self] final, error in
            guard let self else { return }
            self.speech = nil
            self.ask.listening = false
            if let error { self.ask.micError = error; return }
            if let final, !final.trimmingCharacters(in: .whitespaces).isEmpty { self.submitAsk(final) }
        })
    }

    func stopListening() { speech?.cancel(); speech = nil; ask.listening = false }
}
