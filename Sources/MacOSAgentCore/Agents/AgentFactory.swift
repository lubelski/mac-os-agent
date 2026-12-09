import Foundation

/// What one agent runs on, built once at launch from its `AgentFolder` and the parts every
/// agent shares. See `AgentFactory.make(_:)`.
public struct AgentParts: Sendable {
    public let definition: AgentDefinition
    public let folder: AgentFolder
    /// The agent's instructions, from its own instructions file and memory, with the shared
    /// skills.
    public let prompt: AgentPrompt
    /// The agent's thread. Nil when it could not be opened, and then `threadError` says why
    /// and there is no loop.
    public let thread: ThreadStore?
    public let threadError: (any Error)?
    /// Where `set_links` writes and the links row reads, the same store for both.
    public let taskLinks: TaskLinkStore
    /// The agent's tool list, fixed for the run: the built-in tools over the agent's own
    /// thread, memory, and task links, then the shared tools after them.
    public let tools: ToolRegistry
    /// The key its provider sends with every request, so its requests are a cached prefix of
    /// their own.
    public let promptCacheKey: String
    /// Nil when the thread could not be opened.
    public let loop: AgentLoop?
}

/// Builds one agent's parts from the parts every agent shares. The app makes one at launch,
/// with everything that is read once for the run, and calls `make(_:)` for each agent.
///
/// What is the agent's own comes from its `AgentFolder`: the thread and its index, the
/// instructions, memory, and task links. Everything here is shared, so two agents built by
/// one factory have the same tool list and differ only in what those tools read and write.
public struct AgentFactory: Sendable {
    /// How requests reach the models, from the account.
    public var providerAccess: OpenAIResponsesProvider.Access
    /// Part of each agent's prompt cache key. See `AgentDefinition.promptCacheKey`.
    public var installationID: UUID
    /// Read at the start of each reply. The same model for every agent, for now.
    public var model: @Sendable () -> String
    /// The data folder that agents' folders are in.
    public var dataFolder: URL
    /// The skills every agent can load and invoke.
    public var skills: SkillLibrary
    /// Where every agent's token counts go.
    public var usageLog: UsageLog?
    /// The images attached to messages, one folder for every agent.
    public var images: any ImageStorage
    public var episodeTimeout: @Sendable () -> TimeInterval
    /// `search_web`, when Brave Search was chosen at launch.
    public var searchWeb: SearchWebTool?
    /// Whether requests offer the provider's hosted web search, as chosen at launch.
    public var hostedWebSearch: Bool
    /// Tools kept in groups behind `find_tools` and `use_tool`, such as the settings group.
    public var onDemandGroups: [OnDemandToolGroup]
    /// The MCP servers' tools, after the built-in ones.
    public var additionalTools: [any AgentTool]
    /// The `run_script` helper. Nil leaves `run_script` unable to run, as in tests.
    public var runScriptHelper: URL?

    public init(
        providerAccess: OpenAIResponsesProvider.Access,
        installationID: UUID,
        model: @escaping @Sendable () -> String = { ModelSetting.current() },
        dataFolder: URL = AgentPaths.applicationSupport,
        skills: SkillLibrary = SkillLibrary(),
        usageLog: UsageLog?,
        images: any ImageStorage = ImageFolder(),
        episodeTimeout: @escaping @Sendable () -> TimeInterval = { EpisodeTimeoutSetting.current() },
        searchWeb: SearchWebTool? = nil,
        hostedWebSearch: Bool = false,
        onDemandGroups: [OnDemandToolGroup] = [],
        additionalTools: [any AgentTool] = [],
        runScriptHelper: URL? = ScriptRunner.bundledHelper
    ) {
        self.providerAccess = providerAccess
        self.installationID = installationID
        self.model = model
        self.dataFolder = dataFolder
        self.skills = skills
        self.usageLog = usageLog
        self.images = images
        self.episodeTimeout = episodeTimeout
        self.searchWeb = searchWeb
        self.hostedWebSearch = hostedWebSearch
        self.onDemandGroups = onDemandGroups
        self.additionalTools = additionalTools
        self.runScriptHelper = runScriptHelper
    }

    /// The folder this factory keeps an agent's files in.
    public func folder(for agent: AgentDefinition) -> AgentFolder {
        AgentFolder(agent, dataFolder: dataFolder)
    }

    /// Builds the agent's prompt, thread, tools, provider, and loop. Opens the thread, which
    /// is the one step that can fail. Nothing is written until the agent's first message.
    public func make(_ agent: AgentDefinition) -> AgentParts {
        let folder = folder(for: agent)
        let memories = MemoryLibrary(folder: folder.memoryFolder)
        let taskLinks = TaskLinkStore(fileURL: folder.taskLinksFile)
        // The tool list has `set_links`, so the instructions say what the links row is for, and
        // the groups are behind `find_tools` and `use_tool`, so the instructions list them.
        let prompt = AgentPrompt(
            instructions: InstructionsStore(fileURL: folder.instructionsFile),
            skills: skills,
            memories: memories,
            taskLinks: true,
            toolGroups: onDemandGroups.map { AgentInstructions.ToolGroupSummary(name: $0.name, summary: $0.summary) })
        var thread: ThreadStore?
        var threadError: (any Error)?
        do {
            thread = try ThreadStore(fileURL: folder.threadFile, searchIndexURL: folder.historyIndexFile)
        } catch {
            threadError = error
        }
        // Built once, so the tool list stays the same for the whole run.
        let tools = ToolRegistry(
            builtIn: BuiltInTools.make(
                skills: skills, history: thread, memories: memories,
                webSearch: searchWeb,
                taskLinks: SetLinksTool(store: taskLinks),
                onDemandGroups: onDemandGroups),
            additional: additionalTools
        ).addingRunScript(helper: runScriptHelper)
        let promptCacheKey = agent.promptCacheKey(installationID: installationID)
        var loop: AgentLoop?
        if let thread {
            let provider = OpenAIResponsesProvider(access: providerAccess, model: model, promptCacheKey: promptCacheKey)
            loop = AgentLoop(
                provider: provider, thread: thread,
                tools: tools.tools,
                instructionsForEpisode: { episodeID in prompt.current(episodeID: episodeID) },
                usageLog: usageLog,
                episodeTimeout: episodeTimeout,
                webSearch: hostedWebSearch,
                instructionsForNewEpisode: { prompt.forNewEpisode() },
                images: images)
        }
        return AgentParts(
            definition: agent, folder: folder, prompt: prompt, thread: thread, threadError: threadError,
            taskLinks: taskLinks, tools: tools, promptCacheKey: promptCacheKey, loop: loop)
    }
}
