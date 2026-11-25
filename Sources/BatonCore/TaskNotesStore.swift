import Foundation

/// What you keep locally for one ticket: checklist ticks and notes. Never sent anywhere.
public struct TaskNotes: Codable, Sendable, Equatable {
    /// Checklist item id → ticked. Only items you changed are stored; the rest follow the description.
    public var checked: [String: Bool]
    public var notes: String
    public var updated: Date?

    public init(checked: [String: Bool] = [:], notes: String = "", updated: Date? = nil) {
        self.checked = checked; self.notes = notes; self.updated = updated
    }

    public var isEmpty: Bool { checked.isEmpty && notes.isEmpty }

    /// Ticked locally if you changed it, else as the description says.
    public func isChecked(_ item: ChecklistItem) -> Bool { checked[item.id] ?? item.checkedInJira }
}

/// One small JSON file per ticket key in Application Support (`~/Library/Application Support/Baton/Tasks/QL-2043.json`),
/// plus `recent.json` (key → last opened/started) for "where was I?". Writes are atomic; keys are validated so a
/// key can never become a path.
public struct TaskNotesStore: Sendable {
    public let directory: URL
    /// How many keys "recent" remembers.
    public static let recentLimit = 50

    public init(directory: URL) { self.directory = directory }

    public static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Baton/Tasks", isDirectory: true)
    }

    private func file(_ key: String) -> URL? {
        JiraKeys.isKey(key) ? directory.appendingPathComponent("\(key).json") : nil
    }
    private var recentFile: URL { directory.appendingPathComponent("recent.json") }

    public func load(_ key: String) -> TaskNotes {
        guard let url = file(key), let data = try? Data(contentsOf: url),
              let notes = try? Self.decoder.decode(TaskNotes.self, from: data) else { return TaskNotes() }
        return notes
    }

    /// Saves (or removes the file when there's nothing left to keep).
    public func save(_ notes: TaskNotes, for key: String) throws {
        guard let url = file(key) else { throw CocoaError(.fileWriteInvalidFileName) }
        if notes.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try write(Self.encoder.encode(notes), to: url)
    }

    /// Key → when you last opened (or started) it.
    public func recent() -> [String: Date] {
        guard let data = try? Data(contentsOf: recentFile),
              let list = try? Self.decoder.decode([String: Date].self, from: data) else { return [:] }
        return list.filter { JiraKeys.isKey($0.key) }
    }

    public func markOpened(_ key: String, at date: Date = Date()) throws {
        guard JiraKeys.isKey(key) else { return }
        var list = recent()
        list[key] = date
        if list.count > Self.recentLimit {
            list = Dictionary(uniqueKeysWithValues: list.sorted { $0.value > $1.value }.prefix(Self.recentLimit).map { ($0.key, $0.value) })
        }
        try write(Self.encoder.encode(list), to: recentFile)
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .prettyPrinted]
        return e
    }()
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
