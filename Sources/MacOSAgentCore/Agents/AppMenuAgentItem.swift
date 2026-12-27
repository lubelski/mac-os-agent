import Foundation

/// The agents in the app's menu: each one's name, its subtitle under it, what shows at its
/// right, and its own global shortcut, which works from any app, as its key equivalent.
public struct AppMenuAgentItem: Equatable, Sendable {
    /// What an agent's item shows at its right: its unread count, else a dot while it works,
    /// else nothing.
    public enum Mark: Equatable, Sendable {
        case none
        case working
        case unread(Int)
    }

    public var id: String
    public var title: String
    public var subtitle: String
    public var mark: Mark
    /// The agent's own shortcut. Nil for an agent with none.
    public var shortcut: KeyChord?

    /// - Parameter shortcuts: Each agent's shortcut in effect, by id.
    public static func items(_ agents: [LauncherAgent], shortcuts: [String: KeyChord] = [:]) -> [AppMenuAgentItem] {
        agents.map { agent in
            AppMenuAgentItem(
                id: agent.id, title: agent.name, subtitle: agent.subtitle,
                mark: agent.unread > 0 ? .unread(agent.unread) : agent.isWorking ? .working : .none,
                shortcut: shortcuts[agent.id])
        }
    }
}
