import Foundation

/// One row of Settings' list of skills and quick actions: a skill or a quick action.
///
/// The two are stored, read, and used apart, as they always were: a skill is instructions the
/// model follows with its own judgment, and a quick action is data the app runs. Only the list
/// in Settings holds both, so the owner finds either in one place. Every row has the same
/// skeleton, a mark for its kind, the name, and one line under it, and differs only in what it
/// says at its trailing end (`trailing`).
public enum SkillOrQuickAction: Sendable, Equatable, Identifiable {
    case skill(Skill)
    case quickAction(QuickActionEntry)

    public enum Kind: String, Sendable, CaseIterable {
        case skill
        case quickAction = "quick-action"

        /// The SF Symbol in the row's leading slot, the one each kind's own section had.
        public var symbolName: String {
            switch self {
            case .skill: "puzzlepiece.extension"
            case .quickAction: "bolt"
            }
        }

        /// What the mark says to VoiceOver.
        public var title: String {
            switch self {
            case .skill: "Skill"
            case .quickAction: "Quick action"
            }
        }
    }

    /// What a row shows at its trailing end, after the name and its line.
    public enum Trailing: Sendable, Equatable {
        /// Nothing to say: a skill that is on.
        case none
        /// A skill that is part of the app, with a lock.
        case partOfApp
        /// The file has a problem, with a warning mark.
        case problem
        /// Turned off, in words.
        case off
        /// How many steps a quick action has, which says in a word how much it does. The tool
        /// each calls is in its detail: a tool's name, such as `run_shell_command`, would take
        /// the room the name needs in a narrow list.
        case steps(Int)
    }

    /// The kind and the item's own id, so a skill and a quick action that share an id are two rows.
    public var id: String { "\(kind.rawValue):\(itemID)" }

    public var kind: Kind {
        switch self {
        case .skill: .skill
        case .quickAction: .quickAction
        }
    }

    /// The skill's or the quick action's own id, as its own model keeps it.
    public var itemID: String {
        switch self {
        case .skill(let skill): skill.id
        case .quickAction(let entry): entry.id
        }
    }

    public var name: String {
        switch self {
        case .skill(let skill): skill.name
        case .quickAction(let entry): entry.name
        }
    }

    /// The one line under the name: the problem when there is one, else the description.
    public var line: String {
        switch self {
        case .skill(let skill): skill.problem ?? skill.description
        case .quickAction(let entry): entry.problem ?? entry.action?.description ?? ""
        }
    }

    /// True when the name draws in the secondary color: the item is turned off.
    public var isOff: Bool {
        switch self {
        case .skill(let skill): !skill.isEnabled
        case .quickAction(let entry): entry.action?.isEnabled == false
        }
    }

    /// True when the agent or the instant row may use it.
    public var isAvailable: Bool {
        switch self {
        case .skill(let skill): skill.isAvailable
        case .quickAction(let entry): entry.isAvailable
        }
    }

    public var trailing: Trailing {
        switch self {
        case .skill(let skill):
            if skill.isPartOfApp { return .partOfApp }
            if skill.problem != nil { return .problem }
            return skill.isEnabled ? .none : .off
        case .quickAction(let entry):
            guard entry.problem == nil, let action = entry.action else { return .problem }
            guard action.isEnabled else { return .off }
            return .steps(action.steps.count)
        }
    }

    /// True when the filter text is empty or found in the item, as each kind's own filter
    /// found it.
    public func matches(_ text: String) -> Bool {
        switch self {
        case .skill(let skill):
            return skill.matches(text)
        case .quickAction(let entry):
            guard let action = entry.action else {
                let wanted = text.trimmingCharacters(in: .whitespaces)
                return wanted.isEmpty || entry.id.localizedCaseInsensitiveContains(wanted)
                    || entry.name.localizedCaseInsensitiveContains(wanted)
            }
            return action.matches(text)
        }
    }
}

/// Which kinds the list shows. All each time Settings opens.
public enum SkillsAndQuickActionsFilter: String, Sendable, CaseIterable, Identifiable {
    case all
    case skills
    case quickActions = "quick-actions"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "All"
        case .skills: "Skills"
        case .quickActions: "Quick Actions"
        }
    }

    public func includes(_ kind: SkillOrQuickAction.Kind) -> Bool {
        switch self {
        case .all: true
        case .skills: kind == .skill
        case .quickActions: kind == .quickAction
        }
    }
}

/// The rule for Settings' one list of skills and quick actions: which rows it shows, in what
/// order, and the count under it.
public enum SkillsAndQuickActionsList {
    /// Every skill and quick action as a row, sorted by name ignoring case, a skill before a
    /// quick action of the same name, then by id.
    public static func rows(skills: [Skill], quickActions: [QuickActionEntry]) -> [SkillOrQuickAction] {
        (skills.map(SkillOrQuickAction.skill) + quickActions.map(SkillOrQuickAction.quickAction)).sorted { a, b in
            let order = a.name.localizedStandardCompare(b.name)
            if order != .orderedSame { return order == .orderedAscending }
            if a.kind != b.kind { return a.kind == .skill }
            return a.itemID < b.itemID
        }
    }

    /// The rows the list shows for a kind filter and filter text.
    public static func visible(_ rows: [SkillOrQuickAction], filter: SkillsAndQuickActionsFilter, text: String) -> [SkillOrQuickAction] {
        rows.filter { filter.includes($0.kind) && $0.matches(text) }
    }

    /// The count under the list, for what the kind filter shows: "3 skills, 2 on",
    /// "1 quick action, 1 on", or for All "3 skills, 1 quick action".
    public static func countText(_ rows: [SkillOrQuickAction], filter: SkillsAndQuickActionsFilter) -> String {
        let skills = rows.filter { $0.kind == .skill }
        let quickActions = rows.filter { $0.kind == .quickAction }
        func counted(_ count: Int, _ one: String, _ many: String) -> String { "\(count) \(count == 1 ? one : many)" }
        switch filter {
        case .all:
            return counted(skills.count, "skill", "skills") + ", " + counted(quickActions.count, "quick action", "quick actions")
        case .skills:
            return counted(skills.count, "skill", "skills") + ", \(skills.filter(\.isAvailable).count) on"
        case .quickActions:
            return counted(quickActions.count, "quick action", "quick actions") + ", \(quickActions.filter(\.isAvailable).count) on"
        }
    }

    /// The row to show chosen after the kind filter or the rows change: the chosen one while
    /// the filter shows its kind and it still exists, else the first row the list shows.
    public static func selection(
        _ current: SkillOrQuickAction.ID?, in rows: [SkillOrQuickAction], filter: SkillsAndQuickActionsFilter, text: String
    ) -> SkillOrQuickAction.ID? {
        if let current, let row = rows.first(where: { $0.id == current }), filter.includes(row.kind) { return current }
        return visible(rows, filter: filter, text: text).first?.id
    }
}
