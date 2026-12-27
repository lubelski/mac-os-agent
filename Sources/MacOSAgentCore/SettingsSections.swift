import Foundation

/// The sections of the Settings window, in the order the section list shows them.
///
/// It is in the core library so the search over Settings (`SettingsSearch`) can be tested
/// against the sections that exist. Debugging is always last, Experiments just above it, and
/// Behaviors above Experiments. A new section goes above them, with its view in the app's
/// `SettingsSectionContent` and its entries in `SettingsSearchEntry`.
public enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
    case general
    case inference
    case coreTools = "core-tools"
    case appearance
    case agents
    /// Skills and quick actions in one list. The names of the two sections it replaced,
    /// `skills` and `actions`, still open it (`named(_:)`).
    case skillsAndQuickActions = "skills-and-quick-actions"
    case tools
    case mcpServers = "mcp-servers"
    case history
    case behaviors
    case experiments
    case debugging

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .general: "General"
        case .inference: "Inference"
        // The owner suggested "Basic Tools" and was not sure of it. This is the one place the
        // name is written.
        case .coreTools: "Core Tools"
        case .appearance: "Appearance"
        case .agents: "Agents"
        // The one place the name is written.
        case .skillsAndQuickActions: "Skills and Quick Actions"
        case .tools: "Tools"
        case .mcpServers: "MCP Servers"
        case .history: "History"
        case .behaviors: "Behaviors"
        case .experiments: "Experiments"
        case .debugging: "Debugging"
        }
    }

    /// The SF Symbol beside the section's name in the list.
    public var symbolName: String {
        switch self {
        case .general: "gearshape"
        case .inference: "cpu"
        case .coreTools: "globe"
        case .appearance: "paintpalette"
        case .agents: "person.2"
        case .skillsAndQuickActions: "puzzlepiece.extension"
        case .tools: "wrench.and.screwdriver"
        case .mcpServers: "server.rack"
        case .history: "clock.arrow.circlepath"
        case .behaviors: "keyboard"
        case .experiments: "flask"
        case .debugging: "ladybug"
        }
    }
}

extension SettingsSection {
    /// The sections that were merged into another, by the name they were kept under in the
    /// preferences and given to `--preview-settings`, so an old name still opens its place.
    public static let formerNames: [String: SettingsSection] = [
        "skills": .skillsAndQuickActions,
        "actions": .skillsAndQuickActions,
    ]

    /// The section a name opens: its own raw value or a former name.
    public static func named(_ name: String) -> SettingsSection? {
        SettingsSection(rawValue: name) ?? formerNames[name]
    }
}

extension SkillsAndQuickActionsFilter {
    /// The filter a former section's name stands for: Skills for `skills`, Quick Actions for
    /// `actions`, and nil for any other name.
    public init?(formerSectionName name: String) {
        switch name {
        case "skills": self = .skills
        case "actions": self = .quickActions
        default: return nil
        }
    }
}
