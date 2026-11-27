import Foundation

// Action items (shown as "Action items"; `Promise` in code): things you have to do, found in Slack — what you said
// you'd do ("I'll check after lunch", "tengo que subir el fix") and what teammates asked of you ("can you review…",
// "¿puedes revisar…?") — with the deadline it implies, so it doesn't quietly slip. Read-only and on this Mac.

/// An action item from one of your Slack messages: something you said you'd do, or need to do.
public struct Promise: Codable, Identifiable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable { case open, kept, dropped }

    /// "C123:1795640773.784719": the message it came from.
    public let id: String
    public let channelId: String
    public let ts: String
    public let threadTs: String?
    public let teamId: String
    /// Who it's for: "Harold Sipe", "#product", "group DM".
    public var to: String
    /// Who asked you, when a teammate asked (nil: you said it yourself).
    public var askedBy: String?
    /// The sentence with the promise, as you wrote it (one line, clipped).
    public var text: String
    /// Short version for the list: "Check QL-1937", or the sentence when there's no better one.
    public var title: String
    public let made: Date
    public var due: Date
    /// The words that set the deadline: "after lunch", "mañana". Empty when Baton guessed.
    public var duePhrase: String
    public var status: Status
    /// A "due soon" reminder was shown.
    public var nudged: Bool
    public var permalink: URL?

    public init(channelId: String, ts: String, threadTs: String? = nil, teamId: String, to: String, text: String,
                title: String? = nil, askedBy: String? = nil, made: Date, due: Date, duePhrase: String,
                status: Status = .open, nudged: Bool = false, permalink: URL? = nil) {
        self.askedBy = askedBy
        self.id = "\(channelId):\(ts)"; self.channelId = channelId; self.ts = ts; self.threadTs = threadTs
        self.teamId = teamId; self.to = to; self.text = text; self.title = title ?? text; self.made = made; self.due = due
        self.duePhrase = duePhrase; self.status = status; self.nudged = nudged; self.permalink = permalink
    }

    public func isOverdue(now: Date) -> Bool { status == .open && due < now }
    public func isDueToday(now: Date, calendar: Calendar = .current) -> Bool {
        status == .open && (due < now || calendar.isDate(due, inSameDayAs: now))
    }

    /// "due 5 pm", "due tomorrow 5 pm", "due Mon", "overdue by 3 days".
    public func dueLabel(now: Date, calendar: Calendar = .current) -> String {
        if isOverdue(now: now) { return "overdue by \(Lateness.spoken(due: due, now: now, calendar: calendar))" }
        let time = due.formatted(.dateTime.hour().minute())
        let when: String
        if calendar.isDate(due, inSameDayAs: now) { when = time }
        else if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(due, inSameDayAs: tomorrow) {
            when = "tomorrow \(time)"
        } else if calendar.isDate(due, equalTo: now, toGranularity: .weekOfYear) || due > now {
            when = due.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        } else {
            when = due.formatted(.dateTime.day().month(.abbreviated))
        }
        return "due \(when)"
    }

    /// The row's badge: "3d overdue" or "Today 5:00 PM"; nil when it's due after today (plain text is enough).
    public func dueBadge(now: Date, calendar: Calendar = .current) -> DueBadge? {
        guard status == .open else { return nil }
        if isOverdue(now: now) { return .overdue(due: due, now: now, calendar: calendar) }
        guard calendar.isDate(due, inSameDayAs: now) else { return nil }
        let time = due.formatted(.dateTime.hour().minute())
        return DueBadge(level: .today, text: "Today \(time)", spoken: "due today at \(time)")
    }

    /// "from Harold Sipe" when they asked, "to Harold Sipe" when you said it.
    public var party: String { askedBy.map { "from \($0)" } ?? "to \(to)" }

    /// Opens the Slack app at the message.
    public var deepLink: URL {
        var c = URLComponents()
        c.scheme = "slack"
        c.host = "channel"
        c.queryItems = [URLQueryItem(name: "team", value: teamId), URLQueryItem(name: "id", value: channelId),
                        URLQueryItem(name: "message", value: ts)]
        return c.url!
    }
}

/// A small status capsule next to a row's metadata: "3d overdue" (soft red) or "Today 5:00 PM" (neutral).
public struct DueBadge: Equatable, Sendable {
    public enum Level: Sendable { case overdue, today }
    public let level: Level
    public let text: String
    /// For VoiceOver: "overdue by 3 days", "due today at 5:00 PM".
    public let spoken: String

    public init(level: Level, text: String, spoken: String) { self.level = level; self.text = text; self.spoken = spoken }

    /// "2h overdue" on the day it was due, then "3d overdue" (calendar days), "3w overdue" from two weeks.
    public static func overdue(due: Date, now: Date, calendar: Calendar = .current) -> DueBadge {
        DueBadge(level: .overdue, text: "\(Lateness.compact(due: due, now: now, calendar: calendar)) overdue",
                 spoken: "overdue by \(Lateness.spoken(due: due, now: now, calendar: calendar))")
    }
}

/// How late something is. Same day: minutes or hours; after that, calendar days (due yesterday 6 pm, now 9 am: 1 day).
public enum Lateness {
    enum Amount: Equatable { case minutes(Int), hours(Int), days(Int), weeks(Int) }

    static func amount(due: Date, now: Date, calendar: Calendar) -> Amount {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: due), to: calendar.startOfDay(for: now)).day ?? 0
        if days >= 14 { return .weeks(days / 7) }
        if days >= 1 { return .days(days) }
        let s = max(0, Int(now.timeIntervalSince(due)))
        return s < 3_600 ? .minutes(max(1, s / 60)) : .hours(s / 3_600)
    }

    /// "45m", "2h", "3d", "3w".
    public static func compact(due: Date, now: Date, calendar: Calendar = .current) -> String {
        switch amount(due: due, now: now, calendar: calendar) {
        case .minutes(let n): "\(n)m"
        case .hours(let n): "\(n)h"
        case .days(let n): "\(n)d"
        case .weeks(let n): "\(n)w"
        }
    }

    /// "45 minutes", "1 hour", "3 days", "2 weeks".
    public static func spoken(due: Date, now: Date, calendar: Calendar = .current) -> String {
        func unit(_ n: Int, _ one: String) -> String { "\(n) \(one)\(n == 1 ? "" : "s")" }
        switch amount(due: due, now: now, calendar: calendar) {
        case .minutes(let n): return unit(n, "minute")
        case .hours(let n): return unit(n, "hour")
        case .days(let n): return unit(n, "day")
        case .weeks(let n): return unit(n, "week")
        }
    }
}

public enum PromiseDetector {
    /// A commitment found in one of your messages.
    public struct Found: Equatable, Sendable {
        public let sentence: String
        public let due: Date
        /// The words that set the deadline; empty when it's the default ("soon").
        public let phrase: String
    }

    /// How far back your messages are searched.
    public static let lookBack: TimeInterval = 3 * 86_400
    /// Found already past its deadline (first scan, or Baton was off): listed as overdue, but no reminder card.
    public static func isPastDue(_ found: Found, now: Date) -> Bool { found.due <= now }
    /// When a promise names no time: this long after you wrote it, but not past the end of the workday.
    public static let defaultDelay: TimeInterval = 4 * 3_600
    static let endOfDay = 17, morning = 11, afterLunch = 14, evening = 19

    /// First-person commitments, English and Spanish (lower-cased, curly apostrophes straightened).
    static let cues = [
        // Saying you'll do it.
        "i'll ", "i will ", "i'm going to ", "im going to ", "i am going to ", "let me ", "will do", "on it", "i'll get back",
        "i can do it", "i can take", "gonna ", "i should have it", "you'll have it", "i'll take it", "leave it to me",
        "i'll handle", "i got it", "i've got it", "assign it to me", "i can look", "i can check", "i'll follow up",
        // Saying you need to.
        "i need to ", "i have to ", "i must ", "i should ", "i still need", "i still have to", "need to check", "todo:", "to do:",
        "action item", "follow up", "follow-up", "pending on me", "my side",
        // Spanish.
        "te aviso", "le aviso", "les aviso", "te confirmo", "le confirmo", "te cuento", "voy a ", "lo reviso", "lo miro",
        "lo veo", "lo hago", "lo arreglo", "lo subo", "lo cambio", "lo ajusto", "te mando", "te envío", "te envio", "te paso",
        "me encargo", "déjame ", "dejame ", "ya te digo", "reviso ", "miro ", "te escribo", "tengo que ", "tengo pendiente",
        "debo ", "necesito ", "me toca", "queda de mi parte", "de mi lado", "yo lo", "ahorita lo", "ahora lo",
        "dale, lo", "dale lo", "listo, lo", "pendiente:",
    ]
    /// "I'll be out", "voy a estar": plans about you, not something to do.
    static let notPromises = ["i'll be ", "i will be ", "i'm going to be ", "voy a estar", "voy a ir", "i'll miss",
                              "i should be ", "debo estar", "necesito que ", "i need you to", "tengo que irme", "i have to leave",
                              "i have to go"]

    /// The first sentence of `text` that promises something, with its deadline. Nil for questions, other people's
    /// plans and messages with no first-person commitment.
    public static func find(in text: String, sentAt: Date, calendar: Calendar = .current) -> Found? {
        for raw in sentences(text) {
            let s = normalize(raw)
            guard !s.hasSuffix("?"), cues.contains(where: { s.contains($0) || s.hasPrefix($0.trimmingCharacters(in: .whitespaces)) }),
                  !notPromises.contains(where: { s.contains($0) }) else { continue }
            let (due, phrase) = deadline(in: s, sentAt: sentAt, calendar: calendar)
            return Found(sentence: clip(raw), due: due, phrase: phrase)
        }
        return nil
    }

    /// Asking you to do something, English and Spanish (lower-cased).
    static let requestCues = ["can you ", "could you ", "would you ", "can u ", "could u ", "please ", "pls ", "plz ",
                              "would you mind", "do you mind", "mind ", "i need you to", "need you to", "you need to",
                              "make sure", "don't forget", "dont forget", "remember to", "when you get a chance", "when you can",
                              "can i get you to", "assigned to you", "for you to", "your turn",
                              "puedes ", "podrías", "podrias", "pudieras", "me ayudas", "me puedes", "me podrías", "me podrias",
                              "porfa", "por favor", "necesito que", "fíjate", "fijate", "revisa ", "revisas", "mira si",
                              "acuérdate", "acuerdate", "no olvides", "te encargo", "te toca", "cuando puedas", "échale", "echale",
                              "no se te olvide", "que no se te olvide", "no te olvides", "recuerda ", "recuerda que", "me avisas",
                              "me cuentas", "me confirmas", "me mandas", "me envías", "me envias", "me pasas", "necesitamos que",
                              "tienes que", "debes ", "hay que revisar", "remind me", "let me know", "lmk", "can you also",
                              "i'd like you to", "would be great if you", "please take a look", "ptal"]
    /// "Can you hear me?", "thanks, please ignore": asks that aren't tasks.
    static let notRequests = ["can you hear", "can you see my screen", "can you see me", "please ignore", "never mind",
                              "nevermind", "no worries", "can you believe", "me escuchas", "me oyes", "me ves"]

    /// The first sentence of a teammate's message that asks you to do something, with its deadline.
    public static func findRequest(in text: String, sentAt: Date, calendar: Calendar = .current) -> Found? {
        for raw in sentences(text) {
            let s = normalize(raw)
            guard requestCues.contains(where: { s.contains($0) || s.hasPrefix($0.trimmingCharacters(in: .whitespaces)) }),
                  !notRequests.contains(where: { s.contains($0) }) else { continue }
            let (due, phrase) = deadline(in: s, sentAt: sentAt, calendar: calendar)
            return Found(sentence: clip(raw), due: due, phrase: phrase)
        }
        return nil
    }

    /// A later message of yours that closes it: "done", "listo", "here it is", "ya quedó", "fixed", "sent"…
    public static func looksDone(_ text: String) -> Bool {
        let s = normalize(text)
        let done = ["done", "fixed", "it's fixed", "looks good", "works now", "merged", "deployed", "here it is", "here you go", "sent it", "just sent", "updated it",
                    "listo", "ya quedó", "ya quedo", "ya está", "ya esta", "aquí está", "aqui esta", "te lo mandé", "te lo mande",
                    "ya lo", "ya te", "resuelto", "arreglado", "hecho"]
        return done.contains { cue in
            s.range(of: #"(?<![\p{L}])"# + NSRegularExpression.escapedPattern(for: cue) + #"(?![\p{L}])"#, options: .regularExpression) != nil
        }
    }

    // MARK: Deadlines

    /// The deadline a sentence implies, and the words that set it.
    static func deadline(in s: String, sentAt: Date, calendar: Calendar) -> (Date, String) {
        func at(_ hour: Int, daysAfter: Int = 0) -> Date {
            let day = calendar.date(byAdding: .day, value: daysAfter, to: calendar.startOfDay(for: sentAt)) ?? sentAt
            return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        }
        func has(_ words: [String]) -> String? {
            words.first { w in s.range(of: #"(?<![\p{L}])"# + NSRegularExpression.escapedPattern(for: w) + #"(?![\p{L}])"#,
                                       options: .regularExpression) != nil }
        }

        // A clock time wins: "a las 11", "at 3pm", "11:30", "mañana a las 9".
        if let (date, words) = clockTime(in: s, sentAt: sentAt, calendar: calendar) { return (date, words) }

        // "in 20 minutes", "en 2 horas", "in an hour"
        if let m = s.range(of: #"(?:in|en) (\d+|an?|una?) ?(min(?:ute)?s?|minutos?|h(?:ou)?rs?|hours?|horas?)"#, options: .regularExpression) {
            let match = String(s[m])
            let n = Double(match.split(separator: " ").dropFirst().first.flatMap { Double($0) } ?? 1)
            let minutes = match.contains("h") && !match.contains("min") ? n * 60 : n
            return (sentAt.addingTimeInterval(minutes * 60), match)
        }
        if let w = has(["tomorrow morning", "mañana en la mañana", "mañana temprano", "mañana por la mañana"]) {
            return (at(morning, daysAfter: 1), w)
        }
        if let w = has(["tomorrow", "mañana"]), !s.contains("esta mañana") { return (at(endOfDay, daysAfter: 1), w) }
        if let w = has(["this morning", "esta mañana"]) { return (max(at(12), sentAt.addingTimeInterval(1_800)), w) }
        if let w = has(["after lunch", "después del almuerzo", "despues del almuerzo", "después de almorzar", "despues de almorzar"]) {
            return (max(at(afterLunch), sentAt.addingTimeInterval(1_800)), w)
        }
        if let w = has(["tonight", "esta noche"]) { return (at(evening), w) }
        if let w = has(["today", "hoy", "eod", "end of day", "end of the day", "this afternoon", "esta tarde", "fin del día", "fin del dia"]) {
            return (max(at(endOfDay), sentAt.addingTimeInterval(1_800)), w)
        }
        if let w = has(["next week", "la próxima semana", "la proxima semana", "la otra semana", "la semana que viene"]) {
            let weekday = calendar.component(.weekday, from: sentAt)   // 1 = Sunday
            return (at(endOfDay, daysAfter: (9 - weekday) % 7 == 0 ? 7 : (9 - weekday) % 7), w)
        }
        if let w = has(["this week", "esta semana"]) {
            let weekday = calendar.component(.weekday, from: sentAt)
            return (at(endOfDay, daysAfter: max(0, 6 - weekday)), w)
        }
        let days: [(names: [String], weekday: Int)] = [
            (["monday", "lunes"], 2), (["tuesday", "martes"], 3), (["wednesday", "miércoles", "miercoles"], 4),
            (["thursday", "jueves"], 5), (["friday", "viernes"], 6),
        ]
        for day in days {
            if let w = has(day.names) {
                let today = calendar.component(.weekday, from: sentAt)
                let ahead = (day.weekday - today + 7) % 7
                return (at(endOfDay, daysAfter: ahead == 0 ? 7 : ahead), w)
            }
        }
        if let w = has(["in a bit", "later", "soon", "shortly", "luego", "más tarde", "mas tarde", "en un rato", "ahorita", "ahora"]) {
            return (min(sentAt.addingTimeInterval(2 * 3_600), max(at(endOfDay + 1), sentAt.addingTimeInterval(1_800))), w)
        }
        // No time named: a few hours, within the workday; late in the day it's tomorrow midday.
        let guess = sentAt.addingTimeInterval(defaultDelay)
        return (guess > at(endOfDay + 1) ? at(12, daysAfter: 1) : guess, "")
    }

    /// "a las 11", "para las 3", "at 3pm", "@ 11:30", "11am", "15:00" → that time; on the day named ("mañana",
    /// "tomorrow", a weekday) or else the day it was said (the next day if that time has already passed). Without
    /// am/pm, 1–6 means afternoon (work hours).
    static func clockTime(in s: String, sentAt: Date, calendar: Calendar) -> (Date, String)? {
        let patterns = [#"(?:a las|a la|para las|at|@)\s*(\d{1,2})(?::(\d{2}))?\s*(am|pm|a\.m\.|p\.m\.)?(?![\d%])"#,
                        #"(?<![\d:.,$#-])(\d{1,2})(?::(\d{2}))?\s*(am|pm|a\.m\.|p\.m\.)(?![\p{L}])"#,
                        #"(?<![\d:.,$#-])(\d{1,2}):(\d{2})(?![\d%])"#]
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
                  let whole = Range(m.range, in: s), let hourRange = Range(m.range(at: 1), in: s),
                  var hour = Int(s[hourRange]), hour <= 23 else { continue }
            let minute = Range(m.range(at: 2), in: s).flatMap { Int(s[$0]) } ?? 0
            let meridiem = m.numberOfRanges > 3 ? Range(m.range(at: 3), in: s).map { String(s[$0]) } : nil
            if let mer = meridiem { if mer.hasPrefix("p") && hour < 12 { hour += 12 } else if mer.hasPrefix("a") && hour == 12 { hour = 0 } }
            else if hour >= 1 && hour <= 6 { hour += 12 }
            guard minute < 60 else { continue }
            var dayOffset = 0
            let dayWords: [(String, Int)] = [("tomorrow", 1), ("mañana", 1), ("pasado mañana", 2)]
            for (w, d) in dayWords where s.range(of: #"(?<![\p{L}])"# + w + #"(?![\p{L}])"#, options: .regularExpression) != nil
                && !s.contains("esta mañana") && !s.contains("en la mañana a las") { dayOffset = max(dayOffset, d) }
            let weekdays: [([String], Int)] = [(["monday", "lunes"], 2), (["tuesday", "martes"], 3), (["wednesday", "miércoles", "miercoles"], 4),
                                               (["thursday", "jueves"], 5), (["friday", "viernes"], 6)]
            for (names, wd) in weekdays where names.contains(where: { s.range(of: #"(?<![\p{L}])"# + $0 + #"(?![\p{L}])"#, options: .regularExpression) != nil }) {
                let ahead = (wd - calendar.component(.weekday, from: sentAt) + 7) % 7
                dayOffset = ahead == 0 ? 7 : ahead
            }
            let day = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: sentAt)) ?? sentAt
            guard var date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) else { continue }
            if dayOffset == 0, date < sentAt.addingTimeInterval(-1_800) {
                date = calendar.date(byAdding: .day, value: 1, to: date) ?? date
            }
            return (date, String(s[whole]).trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    // MARK: Conversations

    /// One message in a conversation, for reading agreements in context.
    public struct Line: Sendable, Equatable {
        public let ts: String
        public let user: String
        public let text: String
        public init(ts: String, user: String, text: String) { self.ts = ts; self.user = user; self.text = text }
        public var date: Date { Date(timeIntervalSince1970: Double(ts) ?? 0) }
    }

    /// Something agreed in a back-and-forth: a proposal ("Reunámonos en 30 mins? y lo revisamos") that the other
    /// person accepted ("Listo"), with the time settled anywhere in the exchange ("a las 11").
    public struct Agreement: Sendable, Equatable {
        /// The proposal's first message (the action item's id).
        public let ts: String
        public let proposer: String
        /// The proposal in one line, its follow-up fragments included.
        public let sentence: String
        public let due: Date
        public let phrase: String
        /// The whole exchange, oldest first (for the on-device check).
        public let lines: [Line]
    }

    /// Messages closer than this belong to the same exchange.
    public static let exchangeGap: TimeInterval = 15 * 60

    static let proposalCues = ["let's ", "lets ", "let us ", "shall we", "we'll ", "we will ", "we can ", "how about", "what about",
                               "meet ", "meeting", "call ", "sync ", "catch up", "hop on", "jump on", "review it together",
                               "reunámonos", "reunamonos", "nos reunimos", "nos vemos", "nos conectamos", "conectémonos",
                               "conectemonos", "hablamos", "hablemos", "revisamos", "revisemos", "lo vemos", "lo miramos",
                               "hagamos", "hacemos", "quedamos", "te parece", "le parece", "llamada", "llamamos", "videollamada"]
    static let agreementCues = ["listo", "ok", "okay", "oki", "dale", "sí", "si", "perfecto", "de una", "va", "vale", "claro",
                                "bueno", "hecho", "sure", "sounds good", "works for me", "deal", "perfect", "yes", "yep", "yeah",
                                "great", "cool", "👍", "✅", "👌", ":+1:"]

    /// Agreements in a conversation that involves `me`: a proposal (by anyone) accepted by someone else. Messages
    /// more than `exchangeGap` apart start a new exchange.
    public static func agreements(in lines: [Line], me: String, calendar: Calendar = .current) -> [Agreement] {
        var windows: [[Line]] = []
        for line in lines.sorted(by: { $0.ts < $1.ts }) {
            if let last = windows.last?.last, line.date.timeIntervalSince(last.date) <= exchangeGap {
                windows[windows.count - 1].append(line)
            } else {
                windows.append([line])
            }
        }
        var out: [Agreement] = []
        for window in windows where window.contains(where: { $0.user == me }) {
            guard let i = window.firstIndex(where: { line in
                let t = normalize(line.text)
                return proposalCues.contains { t.contains($0) || t.hasPrefix($0.trimmingCharacters(in: .whitespaces)) }
            }) else { continue }
            let proposer = window[i].user
            guard window[(i + 1)...].contains(where: { $0.user != proposer && isAgreement($0.text) }) else { continue }
            // The proposal plus its author's quick follow-ups ("…si?" then "y lo revisamos").
            var parts = [window[i].text]
            for line in window[(i + 1)...] {
                guard line.user == proposer, line.date.timeIntervalSince(window[i].date) < 180 else { break }
                parts.append(line.text)
            }
            let exchange = window[i...].map { normalize($0.text) }.joined(separator: " · ")
            let (due, phrase) = deadline(in: exchange, sentAt: window[i].date, calendar: calendar)
            out.append(Agreement(ts: window[i].ts, proposer: proposer, sentence: clip(parts.joined(separator: " ")),
                                 due: due, phrase: phrase, lines: Array(window[i...])))
        }
        return out
    }

    /// Messages of a proposal that's still waiting for its yes: the exchange is recent (last message under
    /// `exchangeGap` ago) and has a proposal nobody has accepted yet. Only these wait for a later refresh; plain
    /// requests ("please review the designs") are read right away.
    public static func awaitingAgreement(in lines: [Line], me: String, now: Date, calendar: Calendar = .current) -> Set<String> {
        let recent = lines.filter { now.timeIntervalSince($0.date) < exchangeGap }.sorted { $0.ts < $1.ts }
        guard let first = recent.firstIndex(where: { line in
            let t = normalize(line.text)
            return proposalCues.contains { t.contains($0) || t.hasPrefix($0.trimmingCharacters(in: .whitespaces)) }
        }) else { return [] }
        let proposer = recent[first].user
        let accepted = recent[(first + 1)...].contains { $0.user != proposer && isAgreement($0.text) }
        return accepted ? [] : Set(recent[first...].map(\.ts))
    }

    /// "Listo", "Dale!", "si, a las 11", "sounds good 👍": short, and says yes.
    static func isAgreement(_ text: String) -> Bool {
        let t = normalize(text)
        guard t.split(whereSeparator: \.isWhitespace).count <= 8 else { return false }
        return agreementCues.contains { cue in
            t.range(of: (cue.first!.isLetter ? #"(?<![\p{L}])"# : "") + NSRegularExpression.escapedPattern(for: cue)
                    + (cue.last!.isLetter ? #"(?![\p{L}])"# : ""), options: .regularExpression) != nil
        }
    }

    // MARK: Text

    static func normalize(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func sentences(_ text: String) -> [String] {
        var out: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { s, _, _, _ in
            if let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { out.append(s) }
        }
        return out.isEmpty ? [text] : out
    }

    static func clip(_ s: String, limit: Int = 140) -> String {
        let one = s.split(whereSeparator: \.isNewline).joined(separator: " ")
        return one.count > limit ? String(one.prefix(limit - 1)) + "…" : one
    }
}

/// Open promises, newest knowledge first, saved in `~/Library/Application Support/Baton/Promises.json` (0600):
/// only the promise sentence, who it's for and the deadline, never whole conversations.
public struct PromiseStore: Sendable {
    public let file: URL
    /// Kept and dropped promises (and messages already checked) are forgotten after this.
    public static let keepFor: TimeInterval = 14 * 86_400

    /// Bumped when the detection rules change: messages already checked under older rules are read again.
    public static let rulesVersion = 2

    public struct Contents: Codable, Sendable, Equatable {
        public var promises: [Promise] = []
        /// The rules `checked` was built with (nil: before versions existed).
        public var rules: Int?
        /// Message ids already looked at, so a message is checked (and asked of the model) once.
        public var checked: [String: Date] = [:]
        public init() {}
    }

    public init(file: URL) { self.file = file }

    public static var defaultFile: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Baton/Promises.json")
    }

    /// Loads what's saved. Under newer rules, `checked` starts over (action items are kept; duplicates are skipped
    /// by id), so recent messages get a second look.
    public func load() -> Contents {
        guard let data = try? Data(contentsOf: file),
              var c = try? TaskNotesStore.decoder.decode(Contents.self, from: data) else {
            var fresh = Contents()
            fresh.rules = Self.rulesVersion
            return fresh
        }
        if c.rules != Self.rulesVersion {
            c.checked = [:]
            c.rules = Self.rulesVersion
        }
        return c
    }

    public func save(_ contents: Contents, now: Date = Date()) throws {
        var c = contents
        c.promises.removeAll { $0.status != .open && now.timeIntervalSince($0.due) > Self.keepFor }
        c.checked = c.checked.filter { now.timeIntervalSince($0.value) < Self.keepFor }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try TaskNotesStore.encoder.encode(c).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

/// The on-device double check: is this really a promise to someone, and what's the short version? Optional: without
/// Apple Intelligence the rules alone decide and the sentence is the title.
public enum PromiseAI {
    /// For an exchange that ended in a yes: what did the user agree to do or attend? `transcript` is "Name: text"
    /// lines with the user as "You".
    public static func exchangePrompt(_ transcript: String) -> AIPrompt {
        AIPrompt(instructions: """
            You read a short Slack exchange between the user ("You") and a teammate. If they agreed on something the \
            user has to do or attend (a meeting, a call, a review, sending or checking something), answer with it as a \
            short imperative of at most 7 words, in the exchange's language, built only from words in the exchange, \
            with the person's name. If nothing was agreed, answer exactly NO. Example: "Reunámonos en 30 mins? y lo \
            revisamos / ¿a las 11? / Sí / Listo" → "Reunión con Manuela para revisarlo".
            """, prompt: "Exchange:\n\(transcript)", temperature: 0)
    }

    /// For a teammate's message: are they asking the user to do something?
    public static func requestPrompt(_ sentence: String) -> AIPrompt {
        AIPrompt(instructions: """
            You read one Slack message a teammate sent to the user. Decide if it asks the user to do something \
            (review, check, send, fix, reply, update…). Small talk, thanks, and questions that only want a quick answer \
            in chat are not tasks. Answer with exactly NO, or with the task as a short imperative of at most 6 words, \
            in the message's language, built only from words in the message: keep ticket keys and names, never add \
            details. Examples: "Can you review platform#674?" → "Review platform#674"; "fíjate que los care centers se \
            muestren" → "Revisar care centers".
            """, prompt: "Message: \"\"\"\n\(sentence)\n\"\"\"", temperature: 0)
    }

    public static func prompt(_ sentence: String) -> AIPrompt {
        AIPrompt(instructions: """
            You read one Slack message the user sent. Decide if it leaves the user an action item: something they said \
            they'll do or need to do (send, check, review, fix, reply, confirm, update…). Plans about themselves \
            ("I'll be out"), questions, and things for other people to do are not. \
            Answer with exactly NO, or with the action item as a short imperative of at most 6 words, \
            in the message's language, built only from words in the message: keep ticket keys and names, and never add \
            a detail the message doesn't say (no "fix", "deck" or "PR" unless it's written there). Examples: \
            "I'll check QL-1937 after lunch" → "Check QL-1937"; "ya te aviso" → "Avisarle"; "let me look" → "Take a look".
            """, prompt: "Message: \"\"\"\n\(sentence)\n\"\"\"", temperature: 0)
    }

    /// Not an action item when the model says NO. Otherwise its title, but only when it's grounded in the message:
    /// it must share a real word (4+ letters, or a ticket key) with `sentence`. The small model sometimes answers
    /// with words from its own instructions ("Keep ticket keys and names"); then the sentence itself is the title.
    public static func parse(_ answer: String, sentence: String) -> (isPromise: Bool, title: String?) {
        let t = ClipboardAI.clean(answer).trimmingCharacters(in: CharacterSet(charactersIn: ".\"' \n"))
        if t.uppercased() == "NO" || t.uppercased().hasPrefix("NO.") || t.uppercased().hasPrefix("NO,") { return (false, nil) }
        let words = t.split(separator: " ")
        guard !t.isEmpty, words.count <= 10, !t.contains("\n") else { return (true, nil) }
        func significant(_ s: String) -> Set<String> {
            Set(s.lowercased().components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "#-")).inverted)
                .filter { $0.count >= 4 || $0.contains("-") || $0.contains("#") })
        }
        let instructions = significant("keep ticket keys names never details message language words built only imperative")
        let shared = significant(t).intersection(significant(sentence)).subtracting(instructions)
        guard !shared.isEmpty else { return (true, nil) }
        return (true, t.prefix(1).uppercased() + t.dropFirst())
    }
}
