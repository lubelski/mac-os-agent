import MacOSAgentCore

/// One agent while the app runs: its parts from `AgentFactory` and the session over them.
///
/// The app keeps a list of these, one per roster entry, and builds each once at launch. The
/// main panel and the launcher show the default agent's session. App-wide code (the status
/// icon, the Stop items, what a relaunch into an update would cut off) goes over every runtime
/// in the list.
@MainActor
final class AgentRuntime {
    let parts: AgentParts
    let session: AgentSession

    var definition: AgentDefinition { parts.definition }
    var folder: AgentFolder { parts.folder }
    var prompt: AgentPrompt { parts.prompt }
    var tools: ToolRegistry { parts.tools }
    var thread: ThreadStore? { parts.thread }

    /// Builds the agent's parts and a session over them that reads the shared account, and
    /// its model from the roster.
    ///
    /// - Parameters:
    ///   - problems: The app's problem log, which Settings > Debugging shows. Shared by every
    ///     agent.
    ///   - mcpSettings: Where the owner's MCP display names are kept, so the rows read by them.
    ///   - shared: What every agent's session uses the one copy of.
    init(
        _ agent: AgentEntry, factory: AgentFactory, roster: AgentRoster, account: ModelAccount, problems: ProblemLog,
        mcpSettings: MCPSettingsStore?, shared: AgentSession.Shared
    ) {
        let parts = factory.make(agent, roster: roster)
        self.parts = parts
        let session = AgentSession(loop: parts.loop, account: account, problems: problems)
        session.mcpSettings = mcpSettings
        session.use(shared)
        let id = agent.id
        let launchedModel = agent.model
        session.currentModel = { roster.model(for: id, fallback: launchedModel) }
        session.memories = parts.prompt.memories
        // The links row reads what this agent's `set_links` keeps, from the same store.
        session.taskLinkStore = parts.taskLinks
        self.session = session
    }
}

extension AgentSession {
    /// What every agent's session shares, made once at launch: the tools' sources by name,
    /// what Return does without the model, and the skills offered as slash commands. Each of
    /// the last two watches a folder, so one copy keeps one watcher.
    struct Shared {
        var toolSources: [String: String]
        var instantActions: InstantActions
        var skillCommands: SkillCommandsModel?
    }

    func use(_ shared: Shared) {
        toolSources = shared.toolSources
        instantActions = shared.instantActions
        skillCommands = shared.skillCommands
    }
}
