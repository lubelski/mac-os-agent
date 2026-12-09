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
    /// What it was built with that only a new build changes: its memory switches and bundles.
    public let settings: AgentBuildSettings
    /// The bundles there were in this run when it was built, for saying what it has.
    public let bundleCatalog: [ToolBundle]
}

/// What an agent is built with that is read once, at the build: its memory, its shared
/// memory, and its bundles, as they apply. A change to any of them builds the agent again.
public struct AgentBuildSettings: Equatable, Sendable {
    public var memory: Bool
    public var sharedMemory: Bool
    public var bundles: AgentToolBundles

    public init(memory: Bool = true, sharedMemory: Bool = false, bundles: AgentToolBundles = AgentToolBundles()) {
        self.memory = memory
        self.sharedMemory = memory && sharedMemory
        self.bundles = bundles
    }
}

/// Builds one agent's parts from the parts every agent shares. The app makes one at launch,
/// with everything that is read once for the run, and calls `make(_:)` for each agent.
///
/// What is the agent's own comes from its `AgentFolder`: the thread and its index, the
/// instructions, memory, and task links. Everything here is shared, so two agents built by
/// one factory have the same tool list and differ only in what those tools read and write. With
/// the Named agents experiment on, an agent's own settings narrow that: its tool bundles leave
/// tools out, memory off leaves out the memory tools, and shared memory adds the shared folder
/// to its memory. With every bundle on and no shared memory, the list is the same as every
/// other agent's.
public struct AgentFactory: Sendable {
    /// How requests reach the models, from the account.
    public var providerAccess: OpenAIResponsesProvider.Access
    /// Part of each agent's prompt cache key. See `AgentDefinition.promptCacheKey`.
    public var installationID: UUID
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
    /// Where providers send their requests. Tests stand in one that answers them.
    public var urlSession: URLSession
    /// The memory every agent with shared memory on reads and adds to: one library for every
    /// agent, in the data folder.
    public var sharedMemory: MemoryLibrary
    /// Whether an agent's bundles and shared memory apply: the Named agents experiment as it
    /// was when the factory was made, at launch, as the rest of the experiment is read. With it
    /// off, every agent has every tool and no shared memory, as before the experiment, whatever
    /// the roster records.
    public var appliesAgentSettings: Bool

    public init(
        providerAccess: OpenAIResponsesProvider.Access,
        installationID: UUID,
        dataFolder: URL = AgentPaths.applicationSupport,
        skills: SkillLibrary = SkillLibrary(),
        usageLog: UsageLog?,
        images: any ImageStorage = ImageFolder(),
        episodeTimeout: @escaping @Sendable () -> TimeInterval = { EpisodeTimeoutSetting.current() },
        searchWeb: SearchWebTool? = nil,
        hostedWebSearch: Bool = false,
        onDemandGroups: [OnDemandToolGroup] = [],
        additionalTools: [any AgentTool] = [],
        runScriptHelper: URL? = ScriptRunner.bundledHelper,
        urlSession: URLSession = .shared,
        appliesAgentSettings: Bool = Experiment.namedAgents.isOn()
    ) {
        self.providerAccess = providerAccess
        self.installationID = installationID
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
        self.urlSession = urlSession
        self.appliesAgentSettings = appliesAgentSettings
        sharedMemory = MemoryLibrary(folder: dataFolder.appending(path: AgentPaths.sharedMemoryFolderName, directoryHint: .isDirectory))
    }

    /// The folder this factory keeps an agent's files in.
    public func folder(for agent: AgentDefinition) -> AgentFolder {
        AgentFolder(agent, dataFolder: dataFolder)
    }

    /// Builds the agent's parts with its model and thinking read from the roster at each
    /// request, so a change there applies from the agent's next reply. Its memory switches and
    /// bundles are read here, once, since they change the tool list and the instructions.
    ///
    /// - Parameter thread: The agent's thread when it is already open, as when the app builds
    ///   an agent again after its memory switch changed, so one store keeps writing the file.
    public func make(_ agent: AgentEntry, roster: AgentRoster, thread: ThreadStore? = nil) -> AgentParts {
        let id = agent.id
        let launchedModel = agent.model
        let settings = settings(for: agent)
        return make(
            agent.definition,
            memory: settings.memory,
            sharedMemory: settings.sharedMemory,
            bundles: settings.bundles,
            thread: thread,
            model: { roster.model(for: id, fallback: launchedModel) },
            reasoningEffort: { roster.thinking(for: id).rawValue })
    }

    /// What an agent's entry builds it with now. With the Named agents experiment off, its
    /// bundles and shared memory do not apply.
    public func settings(for agent: AgentEntry) -> AgentBuildSettings {
        let applies = appliesAgentSettings
        return AgentBuildSettings(
            memory: agent.memory, sharedMemory: applies && agent.sharedMemory,
            bundles: applies ? agent.bundles : AgentToolBundles())
    }

    /// Builds the agent's prompt, thread, tools, provider, and loop. Opens the thread, which
    /// is the one step that can fail. Nothing is written until the agent's first message.
    ///
    /// - Parameters:
    ///   - memory: False for an agent with memory off: no memory library, so no memory block
    ///     in its instructions and no memory tools.
    ///   - sharedMemory: True to add the shared memory to the agent's own, in its block and
    ///     its memory tools. Only with `memory`.
    ///   - bundles: Which tool bundles the agent has. Every bundle on gives the full list.
    ///   - thread: The agent's thread when it is already open. Nil opens it.
    ///   - model: The agent's model, read at the start of each reply.
    ///   - reasoningEffort: How hard it thinks, read with the model.
    public func make(
        _ agent: AgentDefinition,
        memory: Bool = true,
        sharedMemory: Bool = false,
        bundles: AgentToolBundles = AgentToolBundles(),
        thread openThread: ThreadStore? = nil,
        model: @escaping @Sendable () -> String,
        reasoningEffort: @escaping @Sendable () -> String = { OpenAIModel.defaultReasoningEffort }
    ) -> AgentParts {
        let folder = folder(for: agent)
        let prompt = prompt(for: agent, memory: memory, sharedMemory: sharedMemory, bundles: bundles)
        let taskLinks = TaskLinkStore(fileURL: folder.taskLinksFile)
        var thread = openThread
        var threadError: (any Error)?
        if thread == nil {
            do {
                thread = try ThreadStore(fileURL: folder.threadFile, searchIndexURL: folder.historyIndexFile)
            } catch {
                threadError = error
            }
        }
        // Built once, so the tool list stays the same for the whole run.
        let catalog = bundleCatalog()
        let tools = tools(
            history: thread, memories: prompt.memories, sharedMemories: prompt.sharedMemories, taskLinks: taskLinks,
            bundles: bundles, catalog: catalog)
        let promptCacheKey = agent.promptCacheKey(installationID: installationID)
        var loop: AgentLoop?
        if let thread {
            let provider = OpenAIResponsesProvider(
                access: providerAccess, model: model, reasoningEffort: reasoningEffort, promptCacheKey: promptCacheKey,
                session: urlSession)
            loop = AgentLoop(
                provider: provider, thread: thread,
                tools: tools.tools,
                instructionsForEpisode: { episodeID in prompt.current(episodeID: episodeID) },
                usageLog: usageLog,
                episodeTimeout: episodeTimeout,
                webSearch: offersHostedWebSearch(bundles),
                instructionsForNewEpisode: { prompt.forNewEpisode() },
                images: images,
                agentID: agent.id)
        }
        return AgentParts(
            definition: agent, folder: folder, prompt: prompt, thread: thread, threadError: threadError,
            taskLinks: taskLinks, tools: tools, promptCacheKey: promptCacheKey, loop: loop,
            settings: AgentBuildSettings(memory: memory, sharedMemory: sharedMemory, bundles: bundles), bundleCatalog: catalog)
    }

    /// The agent's instructions, from its own instructions file and memory, with the shared
    /// skills. The tool list has `set_links`, so the instructions say what the links row is
    /// for, and the groups are behind `find_tools` and `use_tool`, so the instructions list them.
    ///
    /// - Parameters:
    ///   - memory: False for an agent with memory off, whose prompt has no memory.
    ///   - sharedMemory: True to add the shared memory's block after the agent's own.
    ///   - bundles: The groups behind `find_tools` and `use_tool` are listed as the agent's
    ///     Settings bundle leaves them.
    public func prompt(
        for agent: AgentDefinition, memory: Bool = true, sharedMemory: Bool = false, bundles: AgentToolBundles = AgentToolBundles()
    ) -> AgentPrompt {
        let folder = folder(for: agent)
        return AgentPrompt(
            instructions: InstructionsStore(fileURL: folder.instructionsFile),
            skills: skills,
            memories: memory ? MemoryLibrary(folder: folder.memoryFolder) : nil,
            taskLinks: true,
            toolGroups: groups(for: bundles).map { AgentInstructions.ToolGroupSummary(name: $0.name, summary: $0.summary) },
            sharedMemories: memory && sharedMemory ? self.sharedMemory : nil)
    }

    /// The bundles there are in this run: the app's, then one per MCP server, from the tools
    /// every agent could have.
    public func bundleCatalog() -> [ToolBundle] {
        let first = AgentFolder(.first, dataFolder: dataFolder)
        let all = BuiltInTools.make(
            skills: skills, memories: MemoryLibrary(folder: first.memoryFolder), webSearch: searchWeb,
            taskLinks: SetLinksTool(store: TaskLinkStore(fileURL: first.taskLinksFile)), onDemandGroups: onDemandGroups)
        return ToolBundleCatalog.make(
            tools: all + additionalTools, onDemandGroups: onDemandGroups, offersHostedWebSearch: hostedWebSearch)
    }

    /// The groups behind `find_tools` and `use_tool` for an agent: the settings group as its
    /// Settings bundle leaves it, and none when the bundle is off.
    func groups(for bundles: AgentToolBundles) -> [OnDemandToolGroup] {
        guard !bundles.isEveryBundleOn else { return onDemandGroups }
        let setting = bundles[ToolBundleCatalog.settingsID]
        return onDemandGroups.compactMap { group in
            guard group.name == SettingsToolGroup.name else { return group }
            let kept = group.tools.filter { setting.includes($0.definition.name) }
            return kept.isEmpty ? nil : OnDemandToolGroup(name: group.name, summary: group.summary, tools: kept)
        }
    }

    /// Whether an agent's requests offer the provider's web search: as chosen at launch, unless
    /// its Web Search bundle leaves it out.
    func offersHostedWebSearch(_ bundles: AgentToolBundles) -> Bool {
        hostedWebSearch && bundles[ToolBundleCatalog.webSearchID].includes(ToolBundleCatalog.hostedWebSearch)
    }

    /// An agent's tool list: the built-in tools over its thread, memory, and task links, then
    /// the shared ones, less what its bundles leave out. With every bundle on, every agent's
    /// list has the same tools in the same order, except that an agent with memory off has no
    /// memory tools.
    private func tools(
        history: ThreadStore?, memories: MemoryLibrary?, sharedMemories: MemoryLibrary? = nil, taskLinks: TaskLinkStore,
        bundles: AgentToolBundles = AgentToolBundles(), catalog: [ToolBundle]? = nil
    ) -> ToolRegistry {
        let excluded = bundles.isEveryBundleOn ? [] : bundles.excludedToolNames(in: catalog ?? bundleCatalog())
        let builtIn = BuiltInTools.make(
            skills: skills, history: history, memories: memories, sharedMemories: sharedMemories,
            webSearch: searchWeb,
            taskLinks: SetLinksTool(store: taskLinks),
            onDemandGroups: groups(for: bundles))
        return ToolRegistry(
            builtIn: builtIn.filter { !excluded.contains($0.definition.name) },
            additional: additionalTools.filter { !excluded.contains($0.definition.name) }
        ).addingRunScript(helper: runScriptHelper)
    }

    /// The tool list every agent has, with no thread behind it, for what reads only the tools'
    /// names, sources, and summaries: the instant actions, the rows, and Settings when there are
    /// no agents. Its memory and task link tools point at the first agent's files, and nothing
    /// runs them.
    public func sharedTools() -> ToolRegistry {
        let first = AgentFolder(.first, dataFolder: dataFolder)
        return tools(
            history: nil, memories: MemoryLibrary(folder: first.memoryFolder),
            taskLinks: TaskLinkStore(fileURL: first.taskLinksFile))
    }
}
