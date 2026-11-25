import Foundation

/// A node of Atlassian Document Format — Jira's rich text — as parsed from JSON.
/// Scalar attributes are kept as strings; unknown node types keep their children so they fall back to plain text.
public struct ADFNode: Sendable, Equatable {
    public struct Mark: Sendable, Equatable {
        public let type: String
        public let attrs: [String: String]
        public init(type: String, attrs: [String: String] = [:]) { self.type = type; self.attrs = attrs }
    }

    public let type: String
    public let text: String?
    public let attrs: [String: String]
    public let marks: [Mark]
    public let content: [ADFNode]

    public init(type: String, text: String? = nil, attrs: [String: String] = [:], marks: [Mark] = [], content: [ADFNode] = []) {
        self.type = type; self.text = text; self.attrs = attrs; self.marks = marks; self.content = content
    }

    /// From a decoded JSON object (`fields.description`). Nil when it isn't an ADF node.
    public init?(json: Any) {
        guard let obj = json as? [String: Any], let type = obj["type"] as? String else { return nil }
        self.type = type
        self.text = obj["text"] as? String
        self.attrs = Self.strings(obj["attrs"])
        self.marks = (obj["marks"] as? [[String: Any]] ?? []).compactMap { m in
            (m["type"] as? String).map { Mark(type: $0, attrs: Self.strings(m["attrs"])) }
        }
        self.content = (obj["content"] as? [Any] ?? []).compactMap(ADFNode.init(json:))
    }

    public static func parse(_ data: Data) throws -> ADFNode {
        guard let node = ADFNode(json: try JSONSerialization.jsonObject(with: data)) else { throw JiraClient.Failure.malformed }
        return node
    }

    private static func strings(_ value: Any?) -> [String: String] {
        guard let dict = value as? [String: Any] else { return [:] }
        return dict.compactMapValues { v in
            switch v {
            case let s as String: s
            case let n as NSNumber: n.stringValue
            default: nil
            }
        }
    }

    /// Readable text of the node and everything under it (blocks on separate lines).
    public var plainText: String {
        switch type {
        case "text": return text ?? ""
        case "hardBreak": return "\n"
        case "mention": return ADFRenderer.mentionText(attrs)
        case "emoji": return attrs["text"] ?? attrs["shortName"] ?? ""
        case "inlineCard", "blockCard", "embedCard": return attrs["url"] ?? ""
        case "status": return attrs["text"] ?? ""
        case "date": return ADFRenderer.dateText(attrs["timestamp"])
        default:
            let isBlockContainer = content.contains { ADFRenderer.blockTypes.contains($0.type) }
            return content.map(\.plainText).filter { !isBlockContainer || !$0.isEmpty }
                .joined(separator: isBlockContainer ? "\n" : "")
        }
    }

    /// The document is empty or only blank paragraphs.
    public var isBlank: Bool { plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// One block of a rendered description, ready for the UI. Inline formatting (bold, italic, code, links)
/// lives in the `AttributedString`s as Foundation presentation intents and `link`s.
public enum ADFBlock: Sendable, Equatable {
    case paragraph(AttributedString)
    case heading(level: Int, AttributedString)
    case bulletList([ADFListItem])
    case orderedList(start: Int, [ADFListItem])
    case code(language: String?, String)
    case quote([ADFBlock])
    /// Jira's info / note / warning / error / success panels.
    case panel(kind: String, [ADFBlock])
    case rule
}

public struct ADFListItem: Sendable, Equatable {
    public let blocks: [ADFBlock]
    public init(blocks: [ADFBlock]) { self.blocks = blocks }
}

/// ADF → blocks of `AttributedString`. Checklist items (task lists and `[ ]` lines) are left out: the
/// Task window shows them, tickable, in its Checklist section (see `Checklist`).
public enum ADFRenderer {
    static let blockTypes: Set<String> = ["paragraph", "heading", "bulletList", "orderedList", "listItem", "taskList",
                                          "taskItem", "decisionList", "decisionItem", "codeBlock", "blockquote", "panel",
                                          "rule", "mediaSingle", "mediaGroup", "table", "tableRow", "tableCell",
                                          "tableHeader", "expand", "nestedExpand", "layoutSection", "layoutColumn"]

    public static func blocks(_ doc: ADFNode) -> [ADFBlock] {
        doc.type == "doc" ? doc.content.flatMap(block) : block(doc)
    }

    static func block(_ n: ADFNode) -> [ADFBlock] {
        switch n.type {
        case "paragraph":
            let lines = split(n.content).filter { Checklist.parseLine(plain($0)) == nil }
            // A paragraph that was only checklist lines (or blank) disappears.
            guard lines.contains(where: { !plain($0).trimmingCharacters(in: .whitespaces).isEmpty }) else { return [] }
            return [.paragraph(join(lines.map(inline)))]
        case "heading":
            let text = inline(n.content)
            guard !text.characters.isEmpty else { return [] }
            return [.heading(level: min(max(Int(n.attrs["level"] ?? "") ?? 1, 1), 6), text)]
        case "bulletList", "decisionList":
            let items = listItems(n)
            return items.isEmpty ? [] : [.bulletList(items)]
        case "orderedList":
            let items = listItems(n)
            return items.isEmpty ? [] : [.orderedList(start: Int(n.attrs["order"] ?? "") ?? 1, items)]
        case "taskList", "taskItem":
            return []   // → Checklist
        case "codeBlock":
            return [.code(language: n.attrs["language"].flatMap { $0.isEmpty ? nil : $0 }, n.plainText)]
        case "blockquote":
            let inner = n.content.flatMap(block)
            return inner.isEmpty ? [] : [.quote(inner)]
        case "panel":
            let inner = n.content.flatMap(block)
            return inner.isEmpty ? [] : [.panel(kind: n.attrs["panelType"] ?? "info", inner)]
        case "rule":
            return [.rule]
        case "mediaSingle", "mediaGroup", "media", "mediaInline":
            var s = AttributedString("Attachment — open in Jira to view")
            s.inlinePresentationIntent = .emphasized
            return [.paragraph(s)]
        case "expand", "nestedExpand", "layoutSection", "layoutColumn", "doc":
            var out: [ADFBlock] = []
            if let title = n.attrs["title"], !title.isEmpty {
                var s = AttributedString(title)
                s.inlinePresentationIntent = .stronglyEmphasized
                out.append(.paragraph(s))
            }
            return out + n.content.flatMap(block)
        default:
            // Unknown or unsupported (tables, cards…): its text, so nothing is silently lost.
            let text = n.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? [] : [.paragraph(AttributedString(text))]
        }
    }

    private static func listItems(_ list: ADFNode) -> [ADFListItem] {
        list.content.compactMap { item in
            let blocks = item.content.flatMap(block)
            return blocks.isEmpty ? nil : ADFListItem(blocks: blocks)
        }
    }

    /// Inline nodes split into lines at each `hardBreak`.
    static func split(_ nodes: [ADFNode]) -> [[ADFNode]] {
        var lines: [[ADFNode]] = [[]]
        for n in nodes {
            if n.type == "hardBreak" { lines.append([]) } else { lines[lines.count - 1].append(n) }
        }
        return lines
    }

    static func plain(_ nodes: [ADFNode]) -> String { nodes.map(\.plainText).joined() }

    private static func join(_ lines: [AttributedString]) -> AttributedString {
        var out = AttributedString()
        for (i, line) in lines.enumerated() {
            if i > 0 { out += AttributedString("\n") }
            out += line
        }
        return out
    }

    /// Text, mentions, emoji, smart links, dates and status lozenges, with their marks.
    public static func inline(_ nodes: [ADFNode]) -> AttributedString {
        var out = AttributedString()
        for n in nodes {
            switch n.type {
            case "text":
                out += marked(n.text ?? "", n.marks)
            case "hardBreak":
                out += AttributedString("\n")
            case "mention":
                var s = AttributedString(mentionText(n.attrs))
                s.inlinePresentationIntent = .stronglyEmphasized
                out += s
            case "inlineCard", "blockCard", "embedCard":
                let url = n.attrs["url"] ?? ""
                var s = AttributedString(url)
                s.link = safeURL(url)
                out += s
            case "status":
                var s = AttributedString((n.attrs["text"] ?? "").uppercased())
                s.inlinePresentationIntent = .stronglyEmphasized
                out += s
            default:
                out += AttributedString(n.plainText)
            }
        }
        return out
    }

    private static func marked(_ text: String, _ marks: [ADFNode.Mark]) -> AttributedString {
        var s = AttributedString(text)
        var intent = InlinePresentationIntent()
        for mark in marks {
            switch mark.type {
            case "strong": intent.insert(.stronglyEmphasized)
            case "em": intent.insert(.emphasized)
            case "code": intent.insert(.code)
            case "strike": intent.insert(.strikethrough)
            case "link": s.link = mark.attrs["href"].flatMap(safeURL)
            default: break
            }
        }
        if !intent.isEmpty { s.inlinePresentationIntent = intent }
        return s
    }

    /// Only web and mail links are clickable.
    static func safeURL(_ string: String) -> URL? {
        guard let url = URL(string: string), let scheme = url.scheme?.lowercased(),
              ["http", "https", "mailto"].contains(scheme) else { return nil }
        return url
    }

    static func mentionText(_ attrs: [String: String]) -> String {
        let name = attrs["text"] ?? ""
        if name.isEmpty { return "@someone" }
        return name.hasPrefix("@") ? name : "@" + name
    }

    /// ADF dates are UTC midnight in milliseconds.
    static func dateText(_ timestamp: String?) -> String {
        guard let ms = timestamp.flatMap(Double.init) else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "MMM d, yyyy"
        return f.string(from: Date(timeIntervalSince1970: ms / 1_000))
    }
}

/// A to-do from a ticket's description: a Jira action item (taskItem) or a line like "- [ ] Write tests".
public struct ChecklistItem: Identifiable, Sendable, Equatable {
    /// Stable per ticket: the action item's localId, else its text (so ticks survive re-fetches).
    public let id: String
    public let text: String
    /// What the description says (Jira's DONE state or "[x]"); a local tick overrides it.
    public let checkedInJira: Bool
    public init(id: String, text: String, checkedInJira: Bool) {
        self.id = id; self.text = text; self.checkedInJira = checkedInJira
    }
}

public enum Checklist {
    static let linePattern = try! NSRegularExpression(pattern: #"^\s*(?:[-*•]\s*)?\[([ xX])\]\s+(\S.*)$"#)

    /// "- [ ] Write tests" / "[x] Done thing" / "* [ ] …" → (checked, text). Nil for anything else.
    public static func parseLine(_ line: String) -> (checked: Bool, text: String)? {
        let ns = line as NSString
        guard let m = linePattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let text = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
        return (ns.substring(with: m.range(at: 1)) != " ", text)
    }

    /// Every checklist item in document order.
    public static func items(in doc: ADFNode) -> [ChecklistItem] {
        var found: [(id: String?, text: String, checked: Bool)] = []
        func walk(_ n: ADFNode) {
            switch n.type {
            case "taskItem":
                let inline = n.content.filter { !ADFRenderer.blockTypes.contains($0.type) }
                let text = ADFRenderer.plain(inline).replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespaces)
                if !text.isEmpty { found.append((n.attrs["localId"].map { "task:\($0)" }, text, n.attrs["state"] == "DONE")) }
                n.content.filter { ADFRenderer.blockTypes.contains($0.type) }.forEach(walk)   // nested task lists
            case "paragraph":
                for line in ADFRenderer.split(n.content) {
                    if let parsed = parseLine(ADFRenderer.plain(line)) { found.append((nil, parsed.text, parsed.checked)) }
                }
            case "codeBlock":
                break
            default:
                n.content.forEach(walk)
            }
        }
        walk(doc)

        // Text-based ids: "text:write tests", then "text:write tests#2" for a repeat.
        var seen: [String: Int] = [:]
        var ids = Set<String>()
        return found.map { entry in
            var id = entry.id ?? "text:" + entry.text.lowercased()
            if entry.id == nil {
                let n = (seen[id] ?? 0) + 1
                seen[id] = n
                if n > 1 { id += "#\(n)" }
            }
            while ids.contains(id) { id += "'" }
            ids.insert(id)
            return ChecklistItem(id: id, text: entry.text, checkedInJira: entry.checked)
        }
    }
}
