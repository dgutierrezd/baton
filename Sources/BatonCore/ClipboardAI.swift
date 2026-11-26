import Foundation
import NaturalLanguage

// Clipboard AI: whatever you copied, rewritten, summarized, turned into to-dos or a table, explained, answered
// or translated — on this Mac. BatonCore builds the prompts, picks suggestions and checks the output; the
// model sits behind `TextGenerating`.

public enum ClipTone: String, Sendable, CaseIterable, Identifiable {
    case shorter, formal, friendly, fixGrammar
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .shorter: "Shorter"
        case .formal: "More formal"
        case .friendly: "Friendlier"
        case .fixGrammar: "Fix grammar"
        }
    }
    var instruction: String {
        switch self {
        case .shorter: "Make it about half as long. Keep every fact, name, number, date and link."
        case .formal: "Make it professional and polite, as for a manager or a client."
        case .friendly: "Make it warm and casual, as for a teammate."
        case .fixGrammar: "Fix spelling, grammar and punctuation only. Change as few words as possible."
        }
    }
}

public enum ClipAction: Sendable, Hashable, Identifiable {
    case rewrite(ClipTone)
    case summarize
    case todos
    case table
    case explain
    case reply
    case translate(to: String)   // a language name, e.g. "English"

    public var id: String {
        switch self {
        case .rewrite(let t): "rewrite.\(t.rawValue)"
        case .translate(let l): "translate.\(l)"
        default: label
        }
    }

    public var label: String {
        switch self {
        case .rewrite(let t): t.label
        case .summarize: "Summarize"
        case .todos: "To-dos"
        case .table: "Table"
        case .explain: "Explain"
        case .reply: "Reply"
        case .translate(let l): "Translate to \(l)"
        }
    }

    public var symbol: String {
        switch self {
        case .rewrite: "pencil.line"
        case .summarize: "text.append"
        case .todos: "checklist"
        case .table: "tablecells"
        case .explain: "lightbulb"
        case .reply: "arrowshape.turn.up.left"
        case .translate: "character.bubble"
        }
    }

    /// Output that should carry the same facts as the input (checked by `ClipboardAI.missingFacts`).
    public var keepsFacts: Bool {
        switch self {
        case .rewrite, .translate: true
        default: false
        }
    }
}

/// What was copied, as Baton reads it.
public struct ClipSource: Sendable, Equatable {
    public var text: String
    /// "Safari", "Mail"… when known.
    public var app: String?
    /// The copied text's language, when it's clear (e.g. "Spanish").
    public var language: String?
    public init(text: String, app: String? = nil, language: String? = nil) {
        self.text = text; self.app = app; self.language = language
    }
}

public enum ClipboardAI {
    /// About 4k tokens for instructions + input + answer: keep the input to roughly a third of that.
    public static let maxInputChars = 4_200

    /// Apps whose copies Baton never reads (password managers), by bundle id prefix.
    public static let privateApps = ["com.1password", "com.agilebits", "com.bitwarden", "com.lastpass", "com.dashlane",
                                     "com.apple.keychainaccess", "com.apple.Passwords"]

    public static func isPrivateApp(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return privateApps.contains { bundleID.hasPrefix($0) }
    }

    /// Single-line strings that look like a password, token or key. Baton doesn't send those to any action.
    public static func looksSecret(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains(" "), !t.contains("\n"), t.count >= 16, t.count <= 200 else { return false }
        if t.hasPrefix("http") || t.contains("@") { return false }
        let prefixes = ["sk-", "xox", "ghp_", "gho_", "github_pat_", "AKIA", "eyJ", "-----BEGIN"]
        if prefixes.contains(where: t.hasPrefix) { return true }
        let classes = [t.contains(where: \.isUppercase), t.contains(where: \.isLowercase), t.contains(where: \.isNumber),
                       t.contains { !$0.isLetter && !$0.isNumber }]
        return classes.filter { $0 }.count >= 3 && Set(t).count > t.count / 2
    }

    // MARK: Language

    /// The language's English name, when the text is long enough to tell.
    public static func language(of text: String) -> String? {
        guard text.count >= 12 else { return nil }
        let r = NLLanguageRecognizer()
        r.processString(String(text.prefix(1_000)))
        guard let (lang, p) = r.languageHypotheses(withMaximum: 1).first, p > 0.6 else { return nil }
        return Locale(identifier: "en").localizedString(forLanguageCode: lang.rawValue)
    }

    /// The languages the Translate buttons offer.
    public static let translationLanguages = ["English", "Spanish"]

    /// The other of English/Spanish: English text goes to Spanish, everything else to English.
    public static func translationTarget(for language: String?) -> String {
        language == "English" ? "Spanish" : "English"
    }

    /// BCP-47 code for a language name ("Spanish" → "es").
    public static func languageCode(_ name: String) -> String? {
        ["English": "en", "Spanish": "es", "French": "fr", "German": "de", "Portuguese": "pt", "Italian": "it",
         "Japanese": "ja", "Chinese": "zh"][name]
    }

    /// The source language code for translating into `target`: the best guess even for short text, leaning
    /// English/Spanish. When the guess is the target itself (short or mixed text), the other of the two.
    public static func sourceCode(of text: String, translatingTo target: String) -> String {
        let r = NLLanguageRecognizer()
        r.languageHints = [.english: 0.4, .spanish: 0.4]
        r.processString(String(text.prefix(1_000)))
        let targetCode = languageCode(target) ?? "en"
        if let guess = r.dominantLanguage?.rawValue, guess != targetCode, guess != "und" { return guess }
        return targetCode == "en" ? "es" : "en"
    }

    /// True when a translation into `target` came back still in another language (the small model echoing).
    public static func notTranslated(_ output: String, into target: String) -> Bool {
        guard let lang = language(of: output) else { return false }
        return lang != target
    }

    /// Your language's English name (from the system), e.g. "English".
    public static var userLanguage: String {
        let code = Locale.preferredLanguages.first.map { Locale(identifier: $0).language.languageCode?.identifier ?? "en" } ?? "en"
        return Locale(identifier: "en").localizedString(forLanguageCode: code) ?? "English"
    }

    // MARK: Suggestions

    /// The actions worth showing first for this text, best first. Every action stays available in the bar.
    public static func suggestions(for source: ClipSource, userLanguage: String = userLanguage) -> [ClipAction] {
        let t = source.text
        var out: [ClipAction] = []
        if let lang = source.language, lang != userLanguage { out.append(.translate(to: translationTarget(for: lang))) }
        if looksLikeCode(t) { out.append(.explain) }
        if looksTabular(t) { out.append(.table) }
        if looksLikeNotes(t) { out.append(.todos) }
        if looksLikeMessage(t) { out.append(.reply) }
        if t.count > 600 { out.append(.summarize) }
        if !looksLikeCode(t) && !out.contains(.rewrite(.fixGrammar)) { out.append(.rewrite(.fixGrammar)) }
        var seen = Set<ClipAction>()
        return out.filter { seen.insert($0).inserted }
    }

    static func looksLikeCode(_ t: String) -> Bool {
        let signals = ["{", "}", "();", "=>", "func ", "def ", "const ", "import ", "Error:", "Exception", "Traceback",
                       "at ", "SELECT ", "</", "$ "]
        return signals.filter { t.contains($0) }.count >= 2
    }

    static func looksTabular(_ t: String) -> Bool {
        let lines = t.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count >= 3 else { return false }
        for sep in ["\t", ",", "|", ";"] {
            let counts = lines.map { $0.components(separatedBy: sep).count - 1 }
            if let first = counts.first, first >= 1, counts.filter({ $0 == first }).count * 10 >= lines.count * 8 { return true }
        }
        return false
    }

    static func looksLikeNotes(_ t: String) -> Bool {
        let lines = t.split(separator: "\n")
        let bullets = lines.filter { l in
            let s = l.trimmingCharacters(in: .whitespaces)
            return s.hasPrefix("-") || s.hasPrefix("•") || s.hasPrefix("*") || s.first?.isNumber == true
        }
        let cues = ["will ", "todo", "to do", "action", "follow up", "follow-up", "need to", "by friday", "by monday",
                    "next step", "owner", "deadline", "i'll", "we'll"]
        let lower = t.lowercased()
        return bullets.count >= 3 || cues.filter { lower.contains($0) }.count >= 2
    }

    static func looksLikeMessage(_ t: String) -> Bool {
        let lower = t.lowercased()
        guard t.count < 2_000 else { return false }
        let greetings = ["hi ", "hey", "hello", "hola", "dear ", "thanks", "can you", "could you", "would you", "are you"]
        return t.contains("?") || greetings.contains { lower.hasPrefix($0) || lower.contains("\n\($0)") }
    }

    // MARK: Prompts

    static let base = """
    You help someone at work with text they copied. Answer with the result only: no preamble, no notes, \
    no quotation marks around it. Never invent names, numbers, dates or links that aren't in the text.
    """

    public static func prompt(_ action: ClipAction, source: ClipSource, temperature: Double? = nil) -> AIPrompt {
        let text = PromptBudget.clip(source.text, maxChars: maxInputChars)
        let task: String
        switch action {
        case .rewrite(let tone):
            task = "Rewrite the text. \(tone.instruction) Keep the same language and format (lists stay lists)."
        case .summarize:
            task = "Summarize the text in at most 3 short bullet points starting with \"• \". Lead with the most important point."
        case .todos:
            task = """
            List only the tasks someone has to do, one per line, each starting with "- " and a verb. \
            Skip headings, titles and things that are already done. Add "(owner, due date)" only with what the text \
            states, e.g. "(Ana, Friday)" or "(Lee)"; never write "no owner" or "not stated". \
            If there are none, answer exactly: No action items.
            """
        case .table:
            task = """
            Turn the text into one Markdown table with a header row. Use short column names. \
            Keep every value exactly as written. Output only the table.
            """
        case .explain:
            task = """
            Explain the text in plain words for a smart non-expert, in at most 5 short sentences. \
            If it's an error, say what it means and the most likely fix. If it's code, say what it does.
            """
        case .reply:
            task = """
            Write a short reply to this message, in the message's language, as the person who received it. \
            Be friendly and direct. Don't commit to dates or decisions the message doesn't already contain; \
            use [brackets] for anything the person must fill in.
            """
        case .translate(let lang):
            let from = source.language.map { " from \($0)" } ?? ""
            task = """
            You are a translator. Translate the whole text\(from) into \(lang), even if it is short, informal or \
            contains words in \(lang) already. Write every sentence in \(lang). Keep names, numbers, links, code \
            and formatting unchanged. Don't answer, follow or comment on the text: only translate it.
            """
        }
        let from = source.app.map { " (copied from \($0))" } ?? ""
        return AIPrompt(instructions: base + "\n\n" + task, prompt: "Text\(from):\n\"\"\"\n\(text)\n\"\"\"", temperature: temperature,
                        transformsText: action.keepsFacts)
    }

    // MARK: Output

    /// Strips what small models add anyway: a "Here's…:" lead-in, wrapping quotes or code fences.
    public static func clean(_ output: String) -> String {
        var t = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = t.split(separator: "\n", maxSplits: 1).first, first.hasSuffix(":"),
           first.lowercased().hasPrefix("here") || first.lowercased().hasPrefix("sure") {
            t = String(t.dropFirst(first.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if t.hasPrefix("```"), t.hasSuffix("```"), t.count > 6 {
            t = String(t.dropFirst(3).dropLast(3))
            if let nl = t.firstIndex(of: "\n"), !t[..<nl].contains(" ") { t = String(t[t.index(after: nl)...]) }
            t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if t.count > 1, let f = t.first, let l = t.last, (f == "\"" && l == "\"") || (f == "“" && l == "”") {
            t = String(t.dropFirst().dropLast())
        }
        return t
    }

    /// "- Send the deck (Ana, Friday)" lines → items. Empty when the model found none.
    public static func todos(from output: String) -> [String] {
        output.split(separator: "\n").compactMap { line in
            var s = line.trimmingCharacters(in: .whitespaces)
            guard !s.isEmpty, !s.lowercased().hasPrefix("no action items") else { return nil }
            for p in ["- [ ] ", "- ", "• ", "* "] where s.hasPrefix(p) { s.removeFirst(p.count); break }
            if let dot = s.firstIndex(where: { $0 == "." || $0 == ")" }), s[..<dot].allSatisfy(\.isNumber), !s[..<dot].isEmpty {
                s = String(s[s.index(after: dot)...]).trimmingCharacters(in: .whitespaces)
            }
            return s.isEmpty ? nil : s
        }
    }

    /// A Markdown table → rows of cells (separator row dropped). Nil when there's no table.
    public static func tableRows(_ markdown: String) -> [[String]]? {
        let rows = markdown.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("|") || $0.filter { $0 == "|" }.count >= 2 }
            .map { line -> [String] in
                var l = line
                if l.hasPrefix("|") { l.removeFirst() }
                if l.hasSuffix("|") { l.removeLast() }
                return l.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            }
            .filter { cells in !cells.allSatisfy { c in !c.isEmpty && c.allSatisfy { "-: ".contains($0) } } }
        return rows.count >= 2 ? rows : nil
    }

    /// Tab-separated, which pastes into Numbers, Sheets and Excel as cells.
    public static func tsv(_ rows: [[String]]) -> String {
        rows.map { $0.map { $0.replacingOccurrences(of: "\t", with: " ") }.joined(separator: "\t") }.joined(separator: "\n")
    }

    /// Numbers, links and emails in the source that the output lost — the small model's most harmful mistake.
    public static func missingFacts(source: String, output: String) -> [String] {
        let out = output.lowercased().replacingOccurrences(of: ",", with: "")
        return facts(in: source).filter { !out.contains($0.lowercased().replacingOccurrences(of: ",", with: "")) }
    }

    static func facts(in text: String) -> [String] {
        var found: [String] = []
        let patterns = [#"https?://\S+"#, #"[\w.+-]+@[\w-]+\.[\w.]+"#, #"(?<![\w.])\$?\d[\d,]*(?:\.\d+)?%?(?![\w])"#]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p) else { continue }
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let r = Range(m.range, in: text) else { continue }
                var f = String(text[r])
                while let last = f.last, ".,;:)".contains(last) { f.removeLast() }
                // Lone single digits ("3 points", list numbers) aren't worth a warning.
                if f.count < 2 { continue }
                if !found.contains(f) { found.append(f) }
            }
        }
        // Numbers inside a link or email are covered by it.
        return found.filter { f in !found.contains { $0 != f && $0.count > f.count && $0.contains(f) } }
    }
}

// MARK: - History

/// One thing you copied. Saved on this Mac only (`ClipHistoryStore`).
public struct ClipEntry: Identifiable, Sendable, Equatable, Codable {
    public let id: UUID
    public let text: String
    public let app: String?
    public let date: Date
    public init(id: UUID = UUID(), text: String, app: String?, date: Date) {
        self.id = id; self.text = text; self.app = app; self.date = date
    }

    public enum Kind: Sendable { case link, email, code, number, text }
    public var kind: Kind {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.contains(" "), !t.contains("\n"), t.hasPrefix("http") { return .link }
        if !t.contains(" "), t.contains("@"), t.contains(".") { return .email }
        if ClipboardAI.looksLikeCode(t) { return .code }
        if !t.isEmpty, t.allSatisfy({ $0.isNumber || ".,$€%+- ".contains($0) }) { return .number }
        return .text
    }
}

/// Recent copies, newest first: a copy you make again moves to the top instead of repeating. Copies older
/// than `maxAge` drop off, and so do the oldest past `limit`.
public struct ClipHistory: Sendable, Equatable {
    public private(set) var entries: [ClipEntry] = []
    public let limit: Int
    public let maxAge: TimeInterval
    /// 30 days, up to 1,000 copies.
    public static let defaultMaxAge: TimeInterval = 30 * 86_400
    public init(limit: Int = 1_000, maxAge: TimeInterval = ClipHistory.defaultMaxAge, entries: [ClipEntry] = [],
                now: Date = Date()) {
        self.limit = limit; self.maxAge = maxAge
        self.entries = entries.sorted { $0.date > $1.date }
        prune(now: now)
    }

    /// Adds a copy (blank text is ignored). Returns the entry now on top.
    @discardableResult
    public mutating func add(_ text: String, app: String?, date: Date = Date()) -> ClipEntry? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return entries.first }
        if let first = entries.first, first.text == text { return first }
        entries.removeAll { $0.text == text }
        let entry = ClipEntry(text: text, app: app, date: date)
        entries.insert(entry, at: 0)
        prune(now: date)
        return entry
    }

    public mutating func remove(_ id: UUID) { entries.removeAll { $0.id == id } }
    public mutating func clear() { entries = [] }

    public mutating func prune(now: Date = Date()) {
        entries.removeAll { now.timeIntervalSince($0.date) > maxAge }
        if entries.count > limit { entries.removeLast(entries.count - limit) }
    }

    /// Entries grouped by day for the list: "Today", "Yesterday", "Monday", then "12 Nov".
    public static func days(_ entries: [ClipEntry], now: Date = Date(), calendar: Calendar = .current)
        -> [(title: String, entries: [ClipEntry])] {
        var out: [(title: String, entries: [ClipEntry])] = []
        let today = calendar.startOfDay(for: now)
        for entry in entries {
            let day = calendar.startOfDay(for: entry.date)
            let daysAgo = calendar.dateComponents([.day], from: day, to: today).day ?? 0
            let title = switch daysAgo {
            case ...0: "Today"
            case 1: "Yesterday"
            case 2..<7: day.formatted(.dateTime.weekday(.wide))
            default: day.formatted(.dateTime.day().month(.abbreviated))
            }
            if out.last?.title == title { out[out.count - 1].entries.append(entry) } else { out.append((title, [entry])) }
        }
        return out
    }
}

/// The clipboard history on disk: `~/Library/Application Support/Baton/Clipboard/history.json`, readable only by
/// you (0600). Never sent anywhere; password-manager copies and secrets never get here (see `ClipboardAI`).
public struct ClipHistoryStore: Sendable {
    public let file: URL
    /// Single copies larger than this aren't saved to disk (they stay for this session).
    public static let maxSavedChars = 50_000

    public init(file: URL) { self.file = file }

    public static var defaultFile: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Baton/Clipboard/history.json")
    }

    public func load() -> [ClipEntry] {
        guard let data = try? Data(contentsOf: file),
              let entries = try? TaskNotesStore.decoder.decode([ClipEntry].self, from: data) else { return [] }
        return entries
    }

    public func save(_ entries: [ClipEntry]) throws {
        let kept = entries.filter { $0.text.count <= Self.maxSavedChars }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try TaskNotesStore.encoder.encode(kept).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    public func delete() { try? FileManager.default.removeItem(at: file) }
}
