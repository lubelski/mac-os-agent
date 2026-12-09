import Foundation
import Testing
@testable import MacOSAgentCore

private func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory
        .appending(path: "mac-os-agent-agents-\(UUID().uuidString)", directoryHint: .isDirectory)
}

@Suite struct AgentDefinitionTests {
    @Test func theFirstAgentIsMac() {
        #expect(AgentDefinition.first.id == AgentDefinition.firstID)
        #expect(AgentDefinition.first.name == "Mac")
        #expect(AgentDefinition.first.subtitle == "Anything on this Mac")
        #expect(AgentDefinition.first.isFirst)
        #expect(!AgentDefinition(id: "helper", name: "Helper", subtitle: "").isFirst)
    }

    @Test(arguments: ["first", "helper", "a", "agent-2", "0f3c9e"])
    func idsThatCanNameAFolder(_ id: String) {
        #expect(AgentDefinition.isValidID(id))
    }

    @Test(arguments: ["", "-helper", "Helper", "help er", "../memory", "a/b", ".", "..", "agent_2", "é", String(repeating: "a", count: 65)])
    func idsThatCannotNameAFolder(_ id: String) {
        #expect(!AgentDefinition.isValidID(id))
    }

    /// The first agent keeps the key the app sent before it had agents, so its cached prefix
    /// at the provider carries over the update.
    @Test func theFirstAgentKeepsTheCacheKeyFromBeforeAgents() throws {
        let installation = try #require(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
        #expect(AgentDefinition.first.promptCacheKey(installationID: installation)
            == "mac-os-agent-6f9619ff-8b86-d011-b42d-00c04fc964ff")
    }

    @Test func eachOtherAgentHasACacheKeyOfItsOwn() {
        let installation = UUID()
        let first = AgentDefinition.first.promptCacheKey(installationID: installation)
        let helper = AgentDefinition(id: "helper", name: "Helper", subtitle: "").promptCacheKey(installationID: installation)
        let writer = AgentDefinition(id: "writer", name: "Writer", subtitle: "").promptCacheKey(installationID: installation)
        #expect(Set([first, helper, writer]).count == 3)
        #expect(helper.hasSuffix(installation.uuidString.lowercased()))
        // Never the incognito window's key either.
        #expect(helper != "mac-os-agent-incognito-\(installation.uuidString.lowercased())")
    }
}

@Suite struct AgentFolderTests {
    /// The first agent's files are where the app kept them before it had agents, so nothing
    /// moves on disk.
    @Test func theFirstAgentsFilesAreAtTheTopOfTheDataFolder() {
        let data = URL(filePath: "/tmp/mac-os-agent-data", directoryHint: .isDirectory)
        let folder = AgentFolder(.first, dataFolder: data)
        #expect(folder.folder == data)
        #expect(folder.threadFile == data.appending(path: "thread.jsonl"))
        #expect(folder.historyIndexFile == data.appending(path: "history-index.sqlite"))
        #expect(folder.instructionsFile == data.appending(path: "instructions.md"))
        #expect(folder.memoryFolder == data.appending(path: "memory", directoryHint: .isDirectory))
        #expect(folder.taskLinksFile == data.appending(path: "task-links.json"))
    }

    @Test func anyOtherAgentsFilesAreInAFolderOfItsOwn() {
        let data = URL(filePath: "/tmp/mac-os-agent-data", directoryHint: .isDirectory)
        let folder = AgentFolder(AgentDefinition(id: "helper", name: "Helper", subtitle: ""), dataFolder: data)
        let own = data.appending(path: "agents/helper", directoryHint: .isDirectory)
        #expect(folder.folder == own)
        #expect(folder.threadFile == own.appending(path: "thread.jsonl"))
        #expect(folder.historyIndexFile == own.appending(path: "history-index.sqlite"))
        #expect(folder.instructionsFile == own.appending(path: "instructions.md"))
        #expect(folder.memoryFolder == own.appending(path: "memory", directoryHint: .isDirectory))
        #expect(folder.taskLinksFile == own.appending(path: "task-links.json"))
    }

    /// The first agent's own files sit beside the shared ones, so each is listed. Nothing shared
    /// is among them.
    @Test func theFirstAgentOwnsItsFilesAtTheTopButNotTheSharedOnes() {
        let data = URL(filePath: "/tmp/mac-os-agent-data", directoryHint: .isDirectory)
        let folder = AgentFolder(.first, dataFolder: data)
        #expect(folder.isDataFolder)
        #expect(folder.ownedItems.map(\.lastPathComponent) == [
            "thread.jsonl", "history-index.sqlite", "history-index.sqlite-journal", "history-index.sqlite-wal",
            "history-index.sqlite-shm", "instructions.md", "memory", "task-links.json",
        ])
        #expect(folder.ownedItems.allSatisfy { $0.deletingLastPathComponent().standardizedFileURL == data.standardizedFileURL })
        for shared in ["agents.json", "images", "skills", "quick-actions", "usage.jsonl", "mcp-servers.json", "installation-id", "agents"] {
            #expect(!folder.ownedItems.map(\.lastPathComponent).contains(shared))
        }
    }

    @Test func anyOtherAgentOwnsItsWholeFolder() {
        let data = URL(filePath: "/tmp/mac-os-agent-data", directoryHint: .isDirectory)
        let folder = AgentFolder(agentID: "helper", dataFolder: data)
        #expect(!folder.isDataFolder)
        #expect(folder.ownedItems == [data.appending(path: "agents/helper", directoryHint: .isDirectory)])
    }

    /// The paths the rest of the app reads for "the thread" and the like are the first agent's.
    @Test func theAppsOwnPathsAreTheFirstAgents() {
        let first = AgentFolder.first
        #expect(first.folder == AgentPaths.applicationSupport)
        #expect(AgentPaths.threadFile == first.threadFile)
        #expect(AgentPaths.historyIndexFile == first.historyIndexFile)
        #expect(AgentPaths.instructionsFile == first.instructionsFile)
        #expect(AgentPaths.memoryFolder == first.memoryFolder)
        #expect(AgentPaths.taskLinksFile == first.taskLinksFile)
        // What stores make by default is the first agent's too.
        #expect(InstructionsStore().fileURL == first.instructionsFile)
        #expect(MemoryLibrary().folder == first.memoryFolder)
        #expect(TaskLinkStore().fileURL == first.taskLinksFile)
        #expect(SetLinksTool().store.fileURL == first.taskLinksFile)
    }
}

@Suite struct AgentFactoryTests {
    let data = temporaryFolder()
    let installation = UUID()

    private func factory(images: URL? = nil) -> AgentFactory {
        AgentFactory(
            providerAccess: .gateway(URL(string: "http://127.0.0.1:9")!),
            installationID: installation,
            dataFolder: data,
            skills: SkillLibrary(folder: data.appending(path: "skills"), settingsFile: data.appending(path: "skill-settings.json")),
            usageLog: nil,
            images: ImageFolder(folder: images ?? data.appending(path: "images", directoryHint: .isDirectory)),
            onDemandGroups: [SettingsToolGroup.make(access: .summariesOnly)],
            runScriptHelper: nil)
    }

    private static func setLinks(_ parts: AgentParts) -> SetLinksTool? {
        parts.tools.tools.compactMap { $0 as? SetLinksTool }.first
    }

    @Test func theFirstAgentRunsOnTheFilesAtTheTopOfTheDataFolder() async throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let parts = factory().make(.first, model: { "gpt-test" })
        #expect(parts.threadError == nil)
        let thread = try #require(parts.thread)
        #expect(thread.fileURL == data.appending(path: "thread.jsonl"))
        #expect(parts.prompt.instructions.fileURL == data.appending(path: "instructions.md"))
        #expect(parts.prompt.memories?.folder == data.appending(path: "memory", directoryHint: .isDirectory))
        #expect(parts.taskLinks.fileURL == data.appending(path: "task-links.json"))
        #expect(parts.promptCacheKey == "mac-os-agent-\(installation.uuidString.lowercased())")
        let loop = try #require(parts.loop)
        #expect(loop.thread as? ThreadStore === thread)
        #expect(loop.tools.map(\.definition.name) == parts.tools.tools.map(\.definition.name))
    }

    /// `set_links` writes where the links row reads, so the two never disagree.
    @Test func setLinksWritesToTheStoreTheRowReads() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        for agent in [AgentDefinition.first, AgentDefinition(id: "helper", name: "Helper", subtitle: "")] {
            let parts = factory().make(agent, model: { "gpt-test" })
            let tool = try #require(Self.setLinks(parts))
            #expect(tool.store.fileURL == parts.taskLinks.fileURL)
            #expect(parts.taskLinks.fileURL == parts.folder.taskLinksFile)
        }
    }

    /// The tool list is the one the app built before agents, in the same order, so the start of
    /// every request is unchanged.
    @Test func theToolListIsTheSameAsBeforeAgents() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let parts = factory().make(.first, model: { "gpt-test" })
        #expect(parts.tools.tools.map(\.definition.name)
            == BuiltInTools.names + [SetLinksTool.name, FindToolsTool.name, UseToolTool.name, RunScriptTool.name])
        #expect(parts.prompt.taskLinks)
        #expect(parts.prompt.toolGroups == [SettingsToolGroup.listing])
    }

    @Test func anotherAgentKeepsItsOwnFilesAndSharesTheRest() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let factory = factory()
        let first = factory.make(.first, model: { "gpt-test" })
        let helper = factory.make(AgentDefinition(id: "helper", name: "Helper", subtitle: "Helps"), model: { "gpt-test" })
        let own = data.appending(path: "agents/helper", directoryHint: .isDirectory)
        #expect(helper.folder.folder == own)
        #expect(helper.thread?.fileURL == own.appending(path: "thread.jsonl"))
        #expect(helper.prompt.instructions.fileURL == own.appending(path: "instructions.md"))
        #expect(helper.prompt.memories?.folder == own.appending(path: "memory", directoryHint: .isDirectory))
        #expect(helper.taskLinks.fileURL == own.appending(path: "task-links.json"))
        #expect(helper.promptCacheKey != first.promptCacheKey)
        // Shared: the tool list, the skills, and the images folder.
        #expect(helper.tools.tools.map(\.definition.name) == first.tools.tools.map(\.definition.name))
        #expect(helper.prompt.skills.folder == first.prompt.skills.folder)
        let firstImages = try #require(first.loop?.images as? ImageFolder)
        let helperImages = try #require(helper.loop?.images as? ImageFolder)
        #expect(firstImages.folder == helperImages.folder)
        #expect(firstImages.folder == data.appending(path: "images", directoryHint: .isDirectory))
    }

    /// An agent with memory off has no memory library, so no memory block in its instructions
    /// and no memory tools. Its other tools keep their order.
    @Test func anAgentWithMemoryOffHasNoMemory() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let roster = AgentRoster.inMemory([AgentEntry(id: "helper", name: "Helper", subtitle: "", model: "gpt-test", memory: false)])
        let parts = factory().make(try #require(roster.agent("helper")), roster: roster)
        #expect(parts.prompt.memories == nil)
        let names = parts.tools.tools.map(\.definition.name)
        #expect(!names.contains(ReadMemoryTool.name))
        #expect(!names.contains(ChangeMemoryTool.name))
        #expect(names == BuiltInTools.names(webSearch: false, taskLinks: true, onDemand: true, memory: false) + [RunScriptTool.name])
        #expect(parts.loop?.tools.map(\.definition.name) == names)
        #expect(!parts.prompt.current(episodeID: UUID()).contains(MemoryBlock.opening))
        // Memory on, for the same agent, has both.
        roster.setMemory(true, for: "helper")
        let on = factory().make(try #require(roster.agent("helper")), roster: roster)
        #expect(on.prompt.memories != nil)
        #expect(on.tools.tools.map(\.definition.name).contains(ReadMemoryTool.name))
    }

    /// Built again over the thread it already has, an agent keeps writing through one store.
    @Test func anAgentBuiltAgainKeepsItsThread() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let roster = AgentRoster.inMemory([AgentEntry(.first, model: "gpt-test")])
        let entry = try #require(roster.agent("first"))
        let parts = factory().make(entry, roster: roster)
        let again = factory().make(entry, roster: roster, thread: parts.thread)
        #expect(again.thread === parts.thread)
        #expect(again.loop?.thread as? ThreadStore === parts.thread)
    }

    @Test func aThreadThatCannotBeOpenedLeavesTheAgentWithoutALoop() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        // A folder where the thread file should be cannot be read as a thread.
        try FileManager.default.createDirectory(at: data.appending(path: "thread.jsonl"), withIntermediateDirectories: true)
        let parts = factory().make(.first, model: { "gpt-test" })
        #expect(parts.thread == nil)
        #expect(parts.loop == nil)
        #expect(parts.threadError != nil)
        // The tools are still built, so Settings can show them.
        #expect(!parts.tools.tools.isEmpty)
    }
}

/// An agent's provider, built by the factory, reads its model and thinking from the roster at
/// each request, against a stand-in for the Responses API.
@Suite struct AgentProviderReadsTheRosterTests {
    let data = temporaryFolder()

    @Test func eachRequestSendsTheAgentsModelAndThinkingAsTheyAreNow() async throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let server = StubResponsesServer(replies: [[.message("One.")], [.message("Two.")]], minimumTokens: 1_000_000)
        let installation = UUID()
        let usageLog = UsageLog(fileURL: data.appending(path: "usage.jsonl"))
        let factory = AgentFactory(
            providerAccess: .gateway(URL(string: "http://127.0.0.1:47811")!),
            installationID: installation,
            dataFolder: data,
            skills: SkillLibrary(folder: data.appending(path: "skills"), settingsFile: data.appending(path: "skill-settings.json")),
            usageLog: usageLog,
            images: ImageFolder(folder: data.appending(path: "images", directoryHint: .isDirectory)),
            runScriptHelper: nil,
            urlSession: server.session())
        let roster = AgentRoster.inMemory([AgentEntry(.first, model: "gpt-6-luna")])
        let agent = try #require(roster.defaultAgent)
        let loop = try #require(factory.make(agent, roster: roster).loop)

        try await loop.run("hello", skill: nil, now: Date(), onEvent: { _ in }, confirm: { _ in true })
        roster.setModel("gpt-6.2-sol", for: "first")
        roster.setThinking(.high, for: "first")
        try await loop.run("again", skill: nil, now: Date(), onEvent: { _ in }, confirm: { _ in true })

        let sent = server.received.map(\.body)
        #expect(sent.count == 2)
        #expect(sent[0]["model"]?.stringValue == "gpt-6-luna")
        #expect(sent[0]["reasoning"]?["effort"]?.stringValue == "low")
        #expect(sent[1]["model"]?.stringValue == "gpt-6.2-sol")
        #expect(sent[1]["reasoning"]?["effort"]?.stringValue == "high")
        // The first agent keeps the key it had before agents.
        #expect(sent.allSatisfy { $0["prompt_cache_key"]?.stringValue == "mac-os-agent-\(installation.uuidString.lowercased())" })
        // Each line of the usage log names the agent.
        #expect(usageLog.records().map(\.agent) == ["first", "first"])
    }
}

/// Deleting an agent moves its own files to the Trash as one folder named for it, and leaves
/// everything shared. A stand-in Trash is a folder.
@Suite struct AgentFolderTrashTests {
    let data = temporaryFolder()
    var trashFolder: URL { data.deletingLastPathComponent().appending(path: data.lastPathComponent + "-trash", directoryHint: .isDirectory) }

    private func trash(_ item: URL) throws {
        try FileManager.default.createDirectory(at: trashFolder, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: item, to: trashFolder.appending(path: item.lastPathComponent))
    }

    private func write(_ file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: file)
    }

    private func names(_ folder: URL) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
    }

    @Test func theFirstAgentsOwnFilesGoTogetherAndTheSharedOnesStay() throws {
        defer {
            try? FileManager.default.removeItem(at: data)
            try? FileManager.default.removeItem(at: trashFolder)
        }
        let first = AgentFolder(.first, dataFolder: data)
        for file in [first.threadFile, first.historyIndexFile, first.instructionsFile, first.taskLinksFile,
                     first.memoryFolder.appending(path: "core.md"),
                     data.appending(path: "agents.json"), data.appending(path: "skills/rename/SKILL.md"),
                     data.appending(path: "images/abc.png"), data.appending(path: "usage.jsonl"),
                     data.appending(path: "agents/bob/thread.jsonl")] {
            try write(file)
        }
        let moved = try first.moveToTrash(agentName: "Mac", trash: trash)
        #expect(moved?.lastPathComponent == "Mac (deleted agent)")
        #expect(try names(data) == ["agents.json", "skills", "images", "usage.jsonl", "agents"])
        let trashed = trashFolder.appending(path: "Mac (deleted agent)", directoryHint: .isDirectory)
        #expect(try names(trashed) == ["thread.jsonl", "history-index.sqlite", "instructions.md", "task-links.json", "memory"])
        #expect(FileManager.default.fileExists(atPath: trashed.appending(path: "memory/core.md").path))
    }

    @Test func anotherAgentsFolderGoesWhole() throws {
        defer {
            try? FileManager.default.removeItem(at: data)
            try? FileManager.default.removeItem(at: trashFolder)
        }
        let bob = AgentFolder(agentID: "bob", dataFolder: data)
        try write(bob.threadFile)
        try write(bob.memoryFolder.appending(path: "core.md"))
        try write(AgentFolder(agentID: "jane", dataFolder: data).threadFile)
        try write(AgentFolder.init(.first, dataFolder: data).threadFile)
        try bob.moveToTrash(agentName: "Bob/Files: and folders", trash: trash)
        #expect(try names(data.appending(path: "agents")) == ["jane"])
        #expect(FileManager.default.fileExists(atPath: data.appending(path: "thread.jsonl").path))
        let trashed = trashFolder.appending(path: "Bob-Files- and folders (deleted agent)", directoryHint: .isDirectory)
        #expect(try names(trashed) == ["thread.jsonl", "memory"])
    }

    @Test func anAgentWithNoFilesMovesNothing() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let bob = AgentFolder(agentID: "bob", dataFolder: data)
        #expect(try bob.moveToTrash(agentName: "Bob", trash: { _ in Issue.record("Nothing should be trashed") }) == nil)
    }
}
