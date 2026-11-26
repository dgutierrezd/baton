import Foundation

/// Which Jira statuses belong in "My tickets".
///
/// By default: only statuses named "To Do" or "In Progress". "Ready for Dev Review", backlog, review, QA and
/// other statuses are left out.
/// A user-chosen set of status names (case-insensitive) replaces the default rule.
public struct JiraStatusFilter: Sendable, Equatable {
    /// Lower-cased status names, or nil for the default rule.
    public let names: Set<String>?

    public static let `default` = JiraStatusFilter(names: nil)
    public static let inProgressName = "in progress"
    public static let toDoName = "to do"

    public static func only(_ names: some Sequence<String>) -> JiraStatusFilter {
        JiraStatusFilter(names: Set(names.map(normalize)))
    }

    private init(names: Set<String>?) { self.names = names }

    public var isDefault: Bool { names == nil }

    public func includes(status: String, category: JiraIssue.Category) -> Bool {
        if let names { return names.contains(Self.normalize(status)) }
        return Self.includedByDefault(status: status, category: category)
    }

    public func includes(_ issue: JiraIssue) -> Bool { includes(status: issue.status, category: issue.category) }

    public static func includedByDefault(status: String, category: JiraIssue.Category) -> Bool {
        [toDoName, inProgressName].contains(normalize(status))
    }

    static func normalize(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
}

/// A status seen on your open issues, for the Settings picker.
public struct JiraStatusOption: Identifiable, Sendable, Equatable {
    public var id: String { JiraStatusFilter.normalize(name) }
    public let name: String
    public let category: JiraIssue.Category
    public let count: Int

    public init(name: String, category: JiraIssue.Category, count: Int) {
        self.name = name; self.category = category; self.count = count
    }

    /// Distinct statuses in workflow order (To Do, then In Progress, then the rest), most used first.
    public static func collect(from issues: [JiraIssue]) -> [JiraStatusOption] {
        var byName: [String: JiraStatusOption] = [:]
        for issue in issues where !issue.status.isEmpty {
            let key = JiraStatusFilter.normalize(issue.status)
            let count = (byName[key]?.count ?? 0) + 1
            byName[key] = JiraStatusOption(name: byName[key]?.name ?? issue.status, category: issue.category, count: count)
        }
        func order(_ o: JiraStatusOption) -> Int {
            switch o.category { case .todo: 0; case .inProgress: o.id == JiraStatusFilter.inProgressName ? 1 : 2; case .done: 3 }
        }
        return byName.values.sorted {
            order($0) != order($1) ? order($0) < order($1) : $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name
        }
    }
}
