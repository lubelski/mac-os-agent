import Foundation

/// Settings, Agents, as a stack of panes: what each depth of a `PaneStackPath` shows.
///
/// The base lists the agents, with the default agent's popup and Add Agent…. The path's first
/// entry is an agent's id, which opens its pane. Its second is `instructions` or `memory`,
/// which opens that agent's instructions editor or its memory. Nothing goes deeper.
public enum AgentsPane: Equatable, Sendable {
    case agents
    case agent(AgentEntry)
    case instructions(AgentEntry)
    case memory(AgentEntry)

    /// The pane's title, as a strip's "Back to" button says it.
    public var title: String {
        switch self {
        case .agents: "all agents"
        case .agent(let agent): agent.name
        case .instructions: "Instructions"
        case .memory: "Memory"
        }
    }
}

public enum AgentsPaneStack {
    /// The item under an agent's pane that opens its instructions.
    public static let instructions = "instructions"
    /// The item under an agent's pane that opens its memory.
    public static let memory = "memory"

    /// The items an agent's pane opens, top to bottom.
    public static let agentItems = [instructions, memory]

    /// What the pane at a depth of the path shows, or nil when the path does not reach that
    /// depth or names an agent or item that is not there.
    public static func pane(at depth: Int, of path: PaneStackPath, agents: [AgentEntry]) -> AgentsPane? {
        guard depth <= path.depth else { return nil }
        switch depth {
        case 0:
            return .agents
        case 1:
            return agents.first { $0.id == path.entry(at: 1) }.map(AgentsPane.agent)
        case 2:
            guard let agent = agents.first(where: { $0.id == path.entry(at: 1) }) else { return nil }
            switch path.entry(at: 2) {
            case instructions: return .instructions(agent)
            case memory: return .memory(agent)
            default: return nil
            }
        default:
            return nil
        }
    }

    /// The longest start of the path that names agents and items that are here, such as after
    /// an agent was deleted.
    public static func validPrefix(of path: PaneStackPath, agents: [AgentEntry]) -> PaneStackPath {
        var depth = 0
        while depth < min(path.depth, 2), pane(at: depth + 1, of: path, agents: agents) != nil { depth += 1 }
        return path.prefix(depth)
    }

    /// The ids the top pane of a path lists, top to bottom, which a swap's direction follows:
    /// the agents in the roster's order, or an agent's two items.
    public static func rows(of path: PaneStackPath, agents: [AgentEntry]) -> [String] {
        switch pane(at: path.depth, of: path, agents: agents) {
        case .agents: agents.map(\.id)
        case .agent: agentItems
        case .instructions, .memory, nil: []
        }
    }

    /// The path a preview's dot-separated words open: an agent's id opens its pane, and
    /// `instructions` or `memory` after it opens that. Words that name nothing are skipped.
    public static func path(showing words: [String], agents: [AgentEntry]) -> PaneStackPath {
        var path = PaneStackPath()
        for word in words {
            if path.depth == 0, agents.contains(where: { $0.id == word }) {
                path.open(word)
            } else if path.depth == 1, agentItems.contains(word) {
                path.open(word)
            }
        }
        return path
    }
}
