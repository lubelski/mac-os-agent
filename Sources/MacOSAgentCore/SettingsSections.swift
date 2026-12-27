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
    case skills
    // The raw value stays "actions": it is the section kept in the preferences, and the
    // name `--preview-settings` takes, from before quick actions were renamed.
    case quickActions = "actions"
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
        case .skills: "Skills"
        case .quickActions: "Quick Actions"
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
        case .skills: "puzzlepiece.extension"
        case .quickActions: "bolt"
        case .tools: "wrench.and.screwdriver"
        case .mcpServers: "server.rack"
        case .history: "clock.arrow.circlepath"
        case .behaviors: "keyboard"
        case .experiments: "flask"
        case .debugging: "ladybug"
        }
    }
}
