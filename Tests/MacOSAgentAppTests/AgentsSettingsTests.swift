import Foundation
import MacOSAgentCore
import Testing
@testable import mac_os_agent

/// The section list follows the "Named agents" experiment: Agents with it on, in place of
/// Instructions and Memory, and the list as before with it off.
@MainActor
@Suite struct AgentsSectionListTests {
    private func defaults() throws -> (UserDefaults, String) {
        let suite = "mac-os-agent-agents-section-tests-\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: suite)), suite)
    }

    @Test func withTheSwitchOffTheListIsAsBefore() throws {
        let (defaults, suite) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let navigation = SettingsNavigation(defaults: defaults)
        #expect(!navigation.sections.contains(.agents))
        #expect(navigation.sections.contains(.instructions))
        #expect(navigation.sections.contains(.memory))
        #expect(navigation.sections.last == .debugging)
    }

    @Test func withTheSwitchOnAgentsFollowsAppearanceAndInstructionsAndMemoryGo() throws {
        let (defaults, suite) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        Experiment.namedAgents.set(true, defaults)
        let sections = SettingsNavigation(defaults: defaults).sections
        let appearance = try #require(sections.firstIndex(of: .appearance))
        #expect(sections[appearance + 1] == .agents)
        #expect(!sections.contains(.instructions))
        #expect(!sections.contains(.memory))
        #expect(sections.contains(.history))
        #expect(sections.last == .debugging)
    }

    /// A remembered section the switch hides opens where it went.
    @Test func aHiddenRememberedSectionOpensWhereItWent() throws {
        let (defaults, suite) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(SettingsSection.memory.rawValue, forKey: SettingsNavigation.key)
        Experiment.namedAgents.set(true, defaults)
        #expect(SettingsNavigation(defaults: defaults).section == .agents)
        defaults.set(SettingsSection.agents.rawValue, forKey: SettingsNavigation.key)
        Experiment.namedAgents.set(false, defaults)
        #expect(SettingsNavigation(defaults: defaults).section == .general)
    }

    /// The switch is read when the window is made, at launch. Flipping it later changes
    /// nothing until the next launch, since the main panel and the launcher are bound to the
    /// session they had at launch.
    @Test func theSectionsFollowTheSwitchAsItWasAtLaunch() throws {
        let (defaults, suite) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let navigation = SettingsNavigation(defaults: defaults)
        Experiment.namedAgents.set(true, defaults)
        #expect(!navigation.namedAgents)
        #expect(!navigation.sections.contains(.agents))
        #expect(navigation.sections.contains(.instructions))
        // The next launch reads it.
        #expect(SettingsNavigation(defaults: defaults).sections.contains(.agents))
    }
}

/// The agents while the app runs, over a temporary data folder: adding, deleting, and the memory
/// switch apply at once.
@MainActor
@Suite(.serialized) struct AgentsControllerTests {
    private let data = FileManager.default.temporaryDirectory
        .appending(path: "mac-os-agent-agents-controller-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private var trashFolder: URL { data.appending(path: "stand-in-trash", directoryHint: .isDirectory) }

    private var factory: AgentFactory {
        AgentFactory(
            // Nothing listens on port 9, so a request fails at once and reaches nothing.
            providerAccess: .gateway(URL(string: "http://127.0.0.1:9")!),
            installationID: UUID(),
            dataFolder: data,
            skills: SkillLibrary(folder: data.appending(path: "skills"), settingsFile: data.appending(path: "skill-settings.json")),
            usageLog: nil,
            images: ImageFolder(folder: data.appending(path: "images", directoryHint: .isDirectory)),
            runScriptHelper: nil,
            appliesAgentSettings: true)
    }

    private let shared = AgentSession.Shared(
        toolSources: [:], instantActions: InstantActions(), skillCommands: SkillCommandsModel(menu: .builtInOnly))

    private func controller(_ agents: [AgentEntry], problems: ProblemLog = ProblemLog()) -> AgentsController {
        let roster = AgentRoster.inMemory(agents)
        let factory = factory
        let account = ModelAccount(signedIn: true)
        let trash = trashFolder
        return AgentsController(
            roster: roster, factory: factory, problems: problems,
            trash: { item in
                try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: item, to: trash.appending(path: item.lastPathComponent))
            }
        ) { [shared] agent in
            AgentRuntime(agent, factory: factory, roster: roster, account: account, problems: problems, mcpSettings: nil, shared: shared)
        }
    }

    private let mac = AgentEntry(.first, model: "gpt-6-luna")
    private let bob = AgentEntry(id: "bob", name: "Bob", subtitle: "Files and folders", model: "gpt-6.2-sol", thinking: .medium)

    @Test func oneRuntimePerAgentInOrder() {
        defer { try? FileManager.default.removeItem(at: data) }
        let agents = controller([mac, bob])
        #expect(agents.runtimes.map(\.definition.id) == ["first", "bob"])
        #expect(agents.defaultRuntime === agents.runtimes.first)
        #expect(agents.defaultThread === agents.runtimes.first?.thread)
    }

    @Test func addingAnAgentBuildsItsRuntime() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let agents = controller([mac])
        var added: [AgentRuntime] = []
        agents.didAdd = { added.append($0) }
        let entry = try #require(agents.addAgent())
        #expect(entry.name == "New Agent")
        #expect(entry.model == "gpt-6-luna")
        #expect(entry.thinking == .low)
        #expect(agents.runtimes.map(\.definition.id) == ["first", entry.id])
        #expect(added.map(\.definition.id) == [entry.id])
        #expect(agents.runtime(entry.id)?.thread?.fileURL == data.appending(path: "agents/\(entry.id)/thread.jsonl"))
        #expect(agents.runtime(entry.id)?.session.modelID == "gpt-6-luna")
        // Up to three.
        #expect(agents.addAgent()?.name == "New Agent 2")
        #expect(agents.addAgent() == nil)
        #expect(agents.runtimes.count == 3)
    }

    @Test func deletingAnAgentTakesItDownAndMovesItsFilesToTheTrash() async throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let agents = controller([mac, bob])
        let runtime = try #require(agents.runtime("bob"))
        let session = runtime.session
        // A thread on disk, as after a message.
        try await #require(runtime.thread).append(.userMessage(text: "tidy my desktop"), date: Date())
        var removing: [String] = []
        agents.willRemove = { removing.append($0.definition.id) }
        var removed = 0
        agents.didRemove = { removed += 1 }
        await agents.deleteAgent("bob")
        #expect(removing == ["bob"])
        #expect(removed == 1)
        #expect(agents.runtimes.map(\.definition.id) == ["first"])
        #expect(agents.roster.agents.map(\.id) == ["first"])
        #expect(!FileManager.default.fileExists(atPath: data.appending(path: "agents/bob").path))
        let trashed = trashFolder.appending(path: "Bob (deleted agent)", directoryHint: .isDirectory)
        #expect(FileManager.default.fileExists(atPath: trashed.appending(path: "thread.jsonl").path))
        // The first agent's files stay.
        #expect(FileManager.default.fileExists(atPath: data.appending(path: "thread.jsonl").path)
            || agents.runtime("first")?.thread != nil)
        // A window still showing the session says why a message goes nowhere.
        session.draft = "hello"
        session.submit()
        #expect(session.transcript.rows.last?.kind == .error("Bob was deleted, so there is no agent here to send this to."))
        #expect(session.taskLinkStore == nil)
    }

    @Test func deletingTheDefaultAgentMakesTheNextOneTheDefault() async throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let agents = controller([mac, bob])
        let first = try #require(agents.runtime("first"))
        try await #require(first.thread).append(.userMessage(text: "hello"), date: Date())
        try Data("Be brief.".utf8).write(to: first.folder.instructionsFile)
        try FileManager.default.createDirectory(at: data.appending(path: "skills"), withIntermediateDirectories: true)
        await agents.deleteAgent("first")
        #expect(agents.roster.defaultAgent?.id == "bob")
        #expect(agents.defaultRuntime?.definition.id == "bob")
        #expect(agents.defaultThread === agents.runtime("bob")?.thread)
        // The first agent's own files went, together. The shared ones and Bob's stayed.
        let trashed = trashFolder.appending(path: "Mac (deleted agent)", directoryHint: .isDirectory)
        #expect(FileManager.default.fileExists(atPath: trashed.appending(path: "thread.jsonl").path))
        #expect(FileManager.default.fileExists(atPath: trashed.appending(path: "instructions.md").path))
        #expect(!FileManager.default.fileExists(atPath: data.appending(path: "thread.jsonl").path))
        #expect(FileManager.default.fileExists(atPath: data.appending(path: "skills").path))
        #expect(FileManager.default.fileExists(atPath: data.appending(path: "agents/bob").path))
    }

    @Test func deletingTheLastAgentLeavesNone() async throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let agents = controller([mac])
        let session = try #require(agents.runtime("first")).session
        await agents.deleteAgent("first")
        #expect(agents.runtimes.isEmpty)
        #expect(agents.roster.defaultAgent == nil)
        #expect(agents.defaultThread == nil)
        #expect(session.noAgentMessage == AgentsController.noAgentsMessage)
    }

    /// Memory off builds the agent again with no memory library and no memory tools, over the
    /// same thread and under the same session.
    @Test func turningMemoryOffWhileIdleRebuildsTheAgentAtOnce() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let agents = controller([mac, bob])
        let runtime = try #require(agents.runtime("bob"))
        let session = runtime.session
        let thread = runtime.thread
        #expect(runtime.prompt.memories != nil)
        agents.setMemory(false, for: "bob")
        #expect(agents.roster.agent("bob")?.memory == false)
        #expect(runtime.prompt.memories == nil)
        #expect(session.memories == nil)
        #expect(!runtime.tools.tools.map(\.definition.name).contains(ReadMemoryTool.name))
        #expect(runtime.thread === thread)
        #expect(runtime.session === session)
        #expect(session.taskLinkStore?.fileURL == runtime.folder.taskLinksFile)
        agents.setMemory(true, for: "bob")
        #expect(runtime.prompt.memories?.folder == runtime.folder.memoryFolder)
        #expect(runtime.tools.tools.map(\.definition.name).contains(ReadMemoryTool.name))
        // The other agent is untouched.
        #expect(agents.runtime("first")?.prompt.memories != nil)
    }

    /// A change made while a task runs waits for it to end.
    @Test func aMemoryChangeWhileBusyAppliesWhenTheTaskEnds() async throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let agents = controller([mac])
        let runtime = try #require(agents.runtime("first"))
        runtime.session.draft = "hello"
        runtime.session.submit()
        #expect(runtime.session.isRunning)
        agents.setMemory(false, for: "first")
        #expect(agents.isWaitingToApplyBuildSettings("first"))
        #expect(runtime.prompt.memories != nil, "not while the task runs")
        // The request fails at once, since nothing listens on its port.
        for _ in 0..<100 where agents.isWaitingToApplyBuildSettings("first") {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!runtime.session.isRunning)
        #expect(!agents.isWaitingToApplyBuildSettings("first"))
        #expect(runtime.prompt.memories == nil)
    }

    /// A bundle switched off rebuilds the agent without its tools, under the same session.
    @Test func aBundleChangeRebuildsTheAgent() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let agents = controller([mac, bob])
        let runtime = try #require(agents.runtime("bob"))
        let session = runtime.session
        #expect(agents.bundleCatalog.contains { $0.id == "app:reminders" })
        #expect(runtime.tools.tools.map(\.definition.name).contains(ReadRemindersTool.name))
        agents.setBundle(.off, "app:reminders", for: "bob")
        #expect(agents.roster.agent("bob")?.bundles["app:reminders"] == .off)
        #expect(!runtime.tools.tools.map(\.definition.name).contains(ReadRemindersTool.name))
        #expect(runtime.session === session)
        #expect(runtime.bundlesText.hasPrefix("\(agents.bundleCatalog.count - 1) bundles"))
        agents.setBundle(.narrowed([ReadRemindersTool.name]), "app:reminders", for: "bob")
        #expect(runtime.tools.tools.map(\.definition.name).contains(ReadRemindersTool.name))
        #expect(!runtime.tools.tools.map(\.definition.name).contains(ChangeRemindersTool.name))
        // The other agent keeps every tool.
        #expect(agents.runtime("first")?.tools.tools.map(\.definition.name).contains(ChangeRemindersTool.name) == true)
    }

    /// Shared memory rebuilds the agent with the shared folder beside its own.
    @Test func sharedMemoryRebuildsTheAgent() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let agents = controller([mac])
        let runtime = try #require(agents.runtime("first"))
        #expect(runtime.prompt.sharedMemories == nil)
        agents.setSharedMemory(true, for: "first")
        #expect(runtime.prompt.sharedMemories?.folder == data.appending(path: "memory-shared", directoryHint: .isDirectory))
        #expect(AgentAboutModel.memoryText(runtime.parts.settings) == "On, with shared memory")
        // Memory off takes shared memory with it.
        agents.setMemory(false, for: "first")
        #expect(runtime.prompt.sharedMemories == nil)
        #expect(AgentAboutModel.memoryText(runtime.parts.settings) == "Off")
    }
}

/// Settings, Agents' own model: adding opens the new agent with its name to type, and deleting
/// asks first, then goes back to the list.
@MainActor
@Suite struct AgentsSettingsModelTests {
    private let mac = AgentEntry(.first, model: "gpt-6-luna")
    private let bob = AgentEntry(id: "bob", name: "Bob", subtitle: "", model: "gpt-6-luna")

    private func model(_ agents: [AgentEntry]) -> AgentsSettingsModel {
        AgentsSettingsModel(
            control: RosterOnlyAgents(roster: .inMemory(agents), dataFolder: FileManager.default.temporaryDirectory),
            account: ModelAccount(signedIn: true))
    }

    @Test func addingOpensTheNewAgentWithItsNameFocused() throws {
        let model = model([mac])
        model.add()
        let added = try #require(model.agents.last)
        #expect(added.name == "New Agent")
        #expect(model.stack.path == PaneStackPath([added.id]))
        #expect(model.focusesNameOf == added.id)
    }

    @Test func deletingAsksFirstWithTheRightSheet() async throws {
        let model = model([mac, bob])
        var asked: [AgentDeletion] = []
        var confirm: (() -> Void)?
        model.confirmDeletion = { deletion, delete in
            asked.append(deletion)
            confirm = delete
        }
        model.stack.path = PaneStackPath(["first"])
        model.requestDelete("first")
        #expect(asked.map(\.title) == ["Delete Mac?"])
        #expect(asked.first?.kind == .defaultAgent(next: bob))
        #expect(model.agents.count == 2, "nothing is deleted until Delete")
        confirm?()
        #expect(model.stack.path == PaneStackPath())
        for _ in 0..<20 where model.agents.count == 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.agents.map(\.id) == ["bob"])
        #expect(model.roster.defaultAgent?.id == "bob")
    }

    @Test func aDeletedAgentsPanesFallBackToTheList() {
        let model = model([mac, bob])
        model.stack.path = PaneStackPath(["bob", AgentsPaneStack.memory])
        model.roster.remove("bob")
        model.fallBack()
        #expect(model.stack.path == PaneStackPath())
    }

    /// An agent's instructions row shows the first line of its instructions.
    @Test func theInstructionsRowShowsTheFirstLine() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "mac-os-agent-agents-settings-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = AgentsSettingsModel(
            control: RosterOnlyAgents(roster: .inMemory([mac, bob]), dataFolder: folder), account: ModelAccount(signedIn: true))
        let file = AgentFolder(agentID: "bob", dataFolder: folder).instructionsFile
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("\n# Tidy files\nAsk before deleting.".utf8).write(to: file)
        #expect(model.instructionsSummary(for: bob) == "Tidy files")
        // An agent with memory off still shows its memory folder.
        model.roster.setMemory(false, for: "bob")
        let bobNow = try #require(model.roster.agent("bob"))
        let memory = try #require(model.memory(for: bobNow))
        #expect(memory.library?.folder == AgentFolder(agentID: "bob", dataFolder: folder).memoryFolder)
    }
}

/// History shows the default agent's thread, and follows it when the default changes.
@MainActor
@Suite struct HistoryFollowsTheDefaultAgentTests {
    @Test func historyReadsItsSourceEachTime() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "mac-os-agent-history-source-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let one = try ThreadStore(fileURL: folder.appending(path: "one.jsonl"))
        let two = try ThreadStore(fileURL: folder.appending(path: "two.jsonl"))
        var current: ThreadStore? = one
        let history = HistorySettingsModel(history: nil, source: { current })
        #expect(history.history === one)
        history.stack.path = PaneStackPath(["1"])
        current = two
        history.reload()
        #expect(history.history === two)
        #expect(history.stack.path == PaneStackPath())
        current = nil
        history.reload()
        #expect(history.history == nil)
    }
}

/// Settings, Agents' bundles: on, off, a tool ticked or not, removed and added back.
@MainActor
@Suite struct AgentBundlesSettingsTests {
    private let linear = ToolBundle(
        id: "mcp:linear", title: "Linear", kind: .mcpServer, symbolName: "server.rack",
        tools: ["a", "b", "c"].map { (name: String) in ToolBundle.Tool(name: "linear__" + name, title: name) })
    private let files = ToolBundle(
        id: "app:files", title: "Files and Folders", kind: .app, symbolName: "folder", tools: [ToolBundle.Tool(name: "find_files")])

    private func model() -> AgentsSettingsModel {
        AgentsSettingsModel(
            control: RosterOnlyAgents(
                roster: .inMemory([AgentEntry(id: "bob", name: "Bob", subtitle: "", model: "m")]),
                dataFolder: FileManager.default.temporaryDirectory, bundleCatalog: [files, linear]),
            account: ModelAccount(signedIn: true))
    }

    private func setting(_ model: AgentsSettingsModel, _ id: String) -> AgentBundleSetting? {
        model.roster.agent("bob")?.bundles[id]
    }

    @Test func tickingNarrowsAndTickingAllIsOn() {
        let model = model()
        model.setTool("linear__b", kept: false, in: linear, for: "bob")
        #expect(setting(model, "mcp:linear") == .narrowed(["linear__a", "linear__c"]))
        #expect(linear.detail(setting(model, "mcp:linear")!) == "MCP server · 2 of 3 tools")
        model.setTool("linear__b", kept: true, in: linear, for: "bob")
        #expect(setting(model, "mcp:linear") == .on)
        for name in ["linear__a", "linear__b", "linear__c"] { model.setTool(name, kept: false, in: linear, for: "bob") }
        #expect(setting(model, "mcp:linear") == .off)
        model.setTool("linear__a", kept: true, in: linear, for: "bob")
        #expect(setting(model, "mcp:linear") == .narrowed(["linear__a"]))
    }

    @Test func aSwitchOffKeepsTheBundleListed() throws {
        let model = model()
        model.setBundle(false, files, for: "bob")
        let bob = try #require(model.roster.agent("bob"))
        #expect(bob.bundles.listed(in: model.catalog).map(\.id) == ["app:files", "mcp:linear"])
        #expect(model.bundlesToAdd(for: bob).isEmpty)
        #expect(bob.bundles.describe(in: model.catalog) == "1 bundle · 3 tools")
    }

    @Test func removedBundlesAreOfferedToAddBack() throws {
        let model = model()
        model.stack.path = PaneStackPath(["bob", AgentsPaneStack.bundles, "mcp:linear"])
        model.removeBundle(linear, for: "bob")
        #expect(model.stack.path == PaneStackPath(["bob", AgentsPaneStack.bundles]))
        let bob = try #require(model.roster.agent("bob"))
        #expect(bob.bundles.listed(in: model.catalog).map(\.id) == ["app:files"])
        #expect(model.bundlesToAdd(for: bob).map(\.id) == ["mcp:linear"])
        model.addBundle(linear, for: "bob")
        #expect(setting(model, "mcp:linear") == .on)
    }
}
