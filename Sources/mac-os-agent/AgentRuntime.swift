import MacOSAgentCore

/// One agent while the app runs: its parts from `AgentFactory` and the session over them.
///
/// The app keeps a list of these, one per roster entry, in `AgentsController`. Each is built
/// at launch, or when Settings adds an agent. The main panel and the launcher show the default
/// agent's session. App-wide code (the status icon, the Stop items, what a relaunch into an
/// update would cut off) goes over every runtime in the list.
@MainActor
final class AgentRuntime {
    /// Built again, under the same session, when the agent's memory switch changes.
    private(set) var parts: AgentParts
    let session: AgentSession
    /// Journals a change made to the agent's memory folder outside the app, such as in an
    /// editor. Nil for an agent with memory off, or before `watchMemory()`.
    private var memoryWatcher: FolderWatcher?

    var definition: AgentDefinition { parts.definition }
    var folder: AgentFolder { parts.folder }
    var prompt: AgentPrompt { parts.prompt }
    var tools: ToolRegistry { parts.tools }
    var thread: ThreadStore? { parts.thread }
    /// Its bundles and the tools they give, as "4 bundles · 20 tools", from what it was last
    /// built with.
    var bundlesText: String { parts.settings.bundles.describe(in: parts.bundleCatalog) }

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
        self.session = session
        usePartsInSession()
    }

    /// What the session reads from the parts: its memory, for the notice after a task that
    /// changed it, and the links row, from the store this agent's `set_links` keeps.
    private func usePartsInSession() {
        session.memories = parts.prompt.memories
        session.taskLinkStore = parts.taskLinks
    }

    /// Journals any change made to the memory folder while the app was not running, then
    /// watches it for changes made while it runs, so the history has no holes. Does nothing for
    /// an agent with memory off.
    func watchMemory() {
        memoryWatcher = nil
        guard let memories = prompt.memories else { return }
        memories.reconcile()
        memoryWatcher = FolderWatcher(folder: memories.folder) { memories.reconcile() }
    }

    /// Builds the agent again from the roster as it is now, over the thread it already has,
    /// and puts the session on the new loop. For a change that is read when an agent is built,
    /// such as its memory switch. Only while the session is idle: returns false, changing
    /// nothing, while a task runs.
    @discardableResult
    func rebuild(factory: AgentFactory, roster: AgentRoster) -> Bool {
        guard !session.isRunning, let entry = roster.agent(definition.id) else { return false }
        let rebuilt = factory.make(entry, roster: roster, thread: parts.thread)
        guard session.replaceLoop(rebuilt.loop) else { return false }
        parts = rebuilt
        usePartsInSession()
        watchMemory()
        return true
    }

    /// Lets go of what the agent runs on, once its task has stopped, before its files move: the
    /// session keeps no loop, so nothing can write to them, and says `message` if a message is
    /// sent to it. The memory watcher stops.
    func tearDown(saying message: String) {
        memoryWatcher = nil
        session.replaceLoop(nil)
        session.memories = nil
        session.taskLinkStore = nil
        session.noAgentMessage = message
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
