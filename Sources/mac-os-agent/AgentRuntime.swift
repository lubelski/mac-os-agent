import MacOSAgentCore

/// One agent while the app runs: its parts from `AgentFactory` and the session over them.
///
/// The app keeps a list of these, one per agent, and builds each once at launch. Today the
/// list has one, the first agent, and the main panel shows its session. App-wide code (the
/// status icon, the Stop items, what a relaunch into an update would cut off) goes over every
/// runtime in the list.
@MainActor
final class AgentRuntime {
    let parts: AgentParts
    let session: AgentSession

    var definition: AgentDefinition { parts.definition }
    var folder: AgentFolder { parts.folder }
    var prompt: AgentPrompt { parts.prompt }
    var tools: ToolRegistry { parts.tools }
    var thread: ThreadStore? { parts.thread }

    /// Builds the agent's parts and a session over them that reads the shared account.
    ///
    /// - Parameters:
    ///   - problems: The app's problem log, which Settings > Debugging shows. Shared by every
    ///     agent.
    ///   - mcpSettings: Where the owner's MCP display names are kept, so the rows read by them.
    ///   - instantActions: What Return does without the model. Nil makes the live one.
    init(
        _ agent: AgentDefinition, factory: AgentFactory, account: ModelAccount, problems: ProblemLog,
        mcpSettings: MCPSettingsStore?, instantActions: InstantActions? = nil,
        skillCommands: (SkillLibrary) -> SkillCommandsModel? = { SkillCommandsModel(library: $0) }
    ) {
        let parts = factory.make(agent)
        self.parts = parts
        let session = AgentSession(loop: parts.loop, account: account, problems: problems)
        session.mcpSettings = mcpSettings
        session.toolSources = parts.tools.sourceTitles
        session.instantActions = instantActions ?? .live(summaries: parts.tools.summaries)
        // The skills the owner can invoke with a slash, kept live as the folder changes.
        session.skillCommands = skillCommands(parts.prompt.skills)
        session.memories = parts.prompt.memories
        // The links row reads what this agent's `set_links` keeps, from the same store.
        session.taskLinkStore = parts.taskLinks
        self.session = session
    }
}
