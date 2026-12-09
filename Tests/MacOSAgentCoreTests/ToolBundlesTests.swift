import Foundation
import Testing
@testable import MacOSAgentCore

private func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory
        .appending(path: "mac-os-agent-bundles-\(UUID().uuidString)", directoryHint: .isDirectory)
}

/// Stand-in MCP tools for a server, which start nothing.
private func mcpTools(_ server: String, _ names: [String]) -> [any AgentTool] {
    names.map { name in
        MCPTool(
            server: server, info: MCPToolInfo(name: name, description: "Does \(name).", inputSchema: ["type": "object"]),
            name: "\(server)__\(name)", pool: .empty)
    }
}

private func context() -> ToolRunContext {
    ToolRunContext(callID: "call_1", episodeID: nil, confirm: { _ in false })
}

@Suite struct ToolBundleCatalogTests {
    private let groups = [SettingsToolGroup.make(access: .summariesOnly)]

    private func catalog(webSearch: Bool = true, hosted: Bool = false, mcp: [any AgentTool] = []) -> [ToolBundle] {
        let builtIn = BuiltInTools.make(
            webSearch: webSearch ? SearchWebTool(key: nil) : nil, taskLinks: SetLinksTool(), onDemandGroups: groups)
        return ToolBundleCatalog.make(
            tools: builtIn + mcp + [RunScriptTool(tools: [], helper: nil)], onDemandGroups: groups, offersHostedWebSearch: hosted)
    }

    /// Every built-in tool is in exactly one bundle, or is one every agent has, or a memory tool.
    @Test func eachBuiltInToolIsInExactlyOneBundle() {
        let bundles = catalog()
        let inBundles = bundles.filter { $0.kind == .app && $0.id != ToolBundleCatalog.settingsID }.flatMap(\.tools).map(\.name)
        #expect(Set(inBundles).count == inBundles.count, "no tool is in two bundles")
        let memory: Set = [ReadMemoryTool.name, ChangeMemoryTool.name]
        let builtIn = BuiltInTools.names(webSearch: true, taskLinks: true, onDemand: true) + [RunScriptTool.name]
        for name in builtIn {
            let homes = (inBundles.contains(name) ? 1 : 0) + (ToolBundleCatalog.everyAgentHas.contains(name) ? 1 : 0)
                + (memory.contains(name) ? 1 : 0)
            #expect(homes == 1, "\(name) has one place")
        }
        #expect(Set(inBundles).isDisjoint(with: ToolBundleCatalog.everyAgentHas))
    }

    @Test func theBundlesHavePlainNamesInOrder() {
        let bundles = catalog()
        #expect(bundles.map(\.title) == [
            "Apps", "Shell Commands", "Files and Folders", "System", "Reminders", "Calendar", "Themes", "Quick Actions",
            "Web Search", "Settings",
        ])
        #expect(bundles.allSatisfy { $0.kind == .app && $0.kindTitle == "Built into the app" })
        let settings = bundles.first { $0.id == ToolBundleCatalog.settingsID }
        #expect(settings?.tools.map(\.name) == groups[0].tools.map(\.definition.name))
    }

    /// Web Search is there when the run searches, with Brave or the provider's own.
    @Test func webSearchIsThereOnlyWhenTheRunSearches() {
        #expect(!catalog(webSearch: false).contains { $0.id == ToolBundleCatalog.webSearchID })
        #expect(catalog(webSearch: true).first { $0.id == ToolBundleCatalog.webSearchID }?.tools.map(\.name) == [SearchWebTool.name])
        #expect(catalog(webSearch: false, hosted: true).first { $0.id == ToolBundleCatalog.webSearchID }?.tools.map(\.name)
            == [ToolBundleCatalog.hostedWebSearch])
    }

    @Test func eachMCPServerIsOneBundle() throws {
        let bundles = catalog(mcp: mcpTools("linear", ["list_issues", "create_issue"]) + mcpTools("weather", ["forecast"]))
        let linear = try #require(bundles.first { $0.id == "mcp:linear" })
        #expect(linear.kind == .mcpServer)
        #expect(linear.tools.map(\.name) == ["linear__create_issue", "linear__list_issues"])
        #expect(linear.tools.map(\.title) == ["create_issue", "list_issues"])
        #expect(bundles.last?.id == "mcp:weather")
        #expect(linear.detail(.on) == "MCP server · 2 tools")
        #expect(linear.detail(.narrowed(["linear__list_issues"])) == "MCP server · 1 of 2 tools")
    }
}

@Suite struct AgentToolBundlesTests {
    private let bundle = ToolBundle(
        id: "mcp:linear", title: "Linear", kind: .mcpServer, symbolName: "server.rack",
        tools: ["a", "b", "c"].map { ToolBundle.Tool(name: $0) })

    @Test func aBundleWithNoRecordIsOn() {
        let bundles = AgentToolBundles()
        #expect(bundles["mcp:anything"] == .on)
        #expect(bundles.isEveryBundleOn)
        #expect(bundles.excludedToolNames(in: [bundle]).isEmpty)
    }

    @Test func keepingSomeNarrowsAllIsOnAndNoneIsOff() {
        var bundles = AgentToolBundles()
        bundles.keep(["a"], of: bundle)
        #expect(bundles["mcp:linear"] == .narrowed(["a"]))
        #expect(bundles.excludedToolNames(in: [bundle]) == ["b", "c"])
        bundles.keep(["a", "b", "c"], of: bundle)
        #expect(bundles["mcp:linear"] == .on)
        #expect(bundles.isEveryBundleOn)
        bundles.keep([], of: bundle)
        #expect(bundles["mcp:linear"] == .off)
    }

    @Test func offAndRemoved() {
        var bundles = AgentToolBundles()
        bundles["mcp:linear"] = .off
        #expect(bundles.listed(in: [bundle]).map(\.id) == ["mcp:linear"])
        #expect(bundles.describe(in: [bundle]) == "0 bundles · 0 tools")
        bundles["mcp:linear"] = .removed
        #expect(bundles.listed(in: [bundle]).isEmpty)
        bundles["mcp:linear"] = .narrowed(["a", "b"])
        #expect(bundles.describe(in: [bundle]) == "1 bundle · 2 tools")
    }
}

@Suite struct AgentRosterBundleTests {
    let folder = temporaryFolder()
    var file: URL { folder.appending(path: "agents.json") }

    /// A file from before bundles and shared memory: every bundle on, shared memory off.
    @Test func anOldFileHasEveryBundleAndNoSharedMemory() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"format": 1, "agents": [{"id": "first", "name": "Mac", "model": "gpt-6-luna"}]}"#.utf8).write(to: file)
        let agent = try #require(AgentRoster.load(file: file, legacyModel: "unused").defaultAgent)
        #expect(agent.bundles.isEveryBundleOn)
        #expect(!agent.sharedMemory)
    }

    @Test func bundlesAndSharedMemoryAreSavedAndReadBack() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let roster = AgentRoster.load(file: file, legacyModel: "gpt-6-luna")
        // Every bundle on writes no bundles at all.
        #expect(!(try String(contentsOf: file, encoding: .utf8)).contains("bundles"))
        roster.setBundle(.off, "app:reminders", for: "first")
        roster.setBundle(.narrowed(["linear__list_issues", "linear__create_issue"]), "mcp:linear", for: "first")
        roster.setBundle(.removed, "app:themes", for: "first")
        roster.setSharedMemory(true, for: "first")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains(#""app:reminders" : "off""#))
        #expect(text.contains(#""app:themes" : "removed""#))
        let agent = try #require(AgentRoster.load(file: file, legacyModel: "unused").defaultAgent)
        #expect(agent.bundles["app:reminders"] == .off)
        #expect(agent.bundles["app:themes"] == .removed)
        #expect(agent.bundles["mcp:linear"] == .narrowed(["linear__list_issues", "linear__create_issue"]))
        #expect(agent.bundles["app:calendar"] == .on)
        #expect(agent.sharedMemory)
        #expect(agent.usesSharedMemory)
        roster.setMemory(false, for: "first")
        #expect(roster.defaultAgent?.usesSharedMemory == false, "shared memory needs the agent's own")
        roster.setBundle(.on, "app:reminders", for: "first")
        #expect(roster.defaultAgent?.bundles["app:reminders"] == .on)
    }

    @Test func aBundleEntryThatCannotBeReadIsOnWithAProblem() throws {
        let parsed = try AgentRoster.parse(Data(#"""
            {"format": 1, "agents": [{"id": "first", "name": "Mac", "model": "m", "bundles": {"app:shell": 3, "app:files": "off"}}]}
            """#.utf8)).get()
        #expect(parsed.contents.agents.first?.bundles["app:shell"] == .on)
        #expect(parsed.contents.agents.first?.bundles["app:files"] == .off)
        #expect(parsed.problems.count == 1)
    }
}

@Suite struct AgentFactoryBundleTests {
    let data = temporaryFolder()

    private func factory(applies: Bool = true, hosted: Bool = false, mcp: [any AgentTool] = []) -> AgentFactory {
        AgentFactory(
            providerAccess: .gateway(URL(string: "http://127.0.0.1:9")!),
            installationID: UUID(),
            dataFolder: data,
            skills: SkillLibrary(folder: data.appending(path: "skills"), settingsFile: data.appending(path: "skill-settings.json")),
            usageLog: nil,
            images: ImageFolder(folder: data.appending(path: "images", directoryHint: .isDirectory)),
            searchWeb: SearchWebTool(key: nil),
            hostedWebSearch: hosted,
            onDemandGroups: [SettingsToolGroup.make(access: .summariesOnly)],
            additionalTools: mcp,
            runScriptHelper: nil,
            appliesAgentSettings: { applies })
    }

    private func names(_ parts: AgentParts) -> [String] { parts.tools.tools.map(\.definition.name) }

    /// Every bundle on is the list from before bundles, so the cached prefix holds.
    @Test func everyBundleOnIsTheListFromBefore() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let mcp = mcpTools("linear", ["list_issues", "create_issue"])
        let roster = AgentRoster.inMemory([AgentEntry(.first, model: "m")])
        let on = factory(mcp: mcp).make(try #require(roster.defaultAgent), roster: roster)
        let before = factory(applies: false, mcp: mcp).make(.first, model: { "m" })
        #expect(names(on) == names(before))
        #expect(names(on) == BuiltInTools.names(webSearch: true, taskLinks: true, onDemand: true)
            + ["linear__create_issue", "linear__list_issues", RunScriptTool.name])
        #expect(on.prompt.toolGroups == [SettingsToolGroup.listing])
    }

    @Test func aBundleOffLeavesItsToolsOut() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        var bundles = AgentToolBundles()
        bundles["app:reminders"] = .off
        bundles["app:shell"] = .removed
        bundles["mcp:linear"] = .narrowed(["linear__list_issues"])
        let roster = AgentRoster.inMemory([AgentEntry(id: "bob", name: "Bob", subtitle: "", model: "m", bundles: bundles)])
        let parts = factory(mcp: mcpTools("linear", ["list_issues", "create_issue"])).make(try #require(roster.agent("bob")), roster: roster)
        let list = names(parts)
        #expect(!list.contains(ReadRemindersTool.name))
        #expect(!list.contains(ChangeRemindersTool.name))
        #expect(!list.contains(ShellCommandTool.name))
        #expect(list.contains("linear__list_issues"))
        #expect(!list.contains("linear__create_issue"))
        // What every agent has stays, in the same order as before.
        #expect(list.contains(LoadSkillTool.name))
        #expect(list.contains(SetLinksTool.name))
        #expect(list.last == RunScriptTool.name)
        let full = BuiltInTools.names(webSearch: true, taskLinks: true, onDemand: true)
        #expect(list.filter { full.contains($0) } == full.filter { list.contains($0) })
        #expect(parts.loop?.tools.map(\.definition.name) == list)
    }

    /// The Settings bundle off takes the settings group out, and with it find_tools and use_tool,
    /// which would have nothing behind them, and the group's line in the instructions.
    @Test func theSettingsBundleOffTakesTheGroupOut() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        var bundles = AgentToolBundles()
        bundles[ToolBundleCatalog.settingsID] = .off
        let roster = AgentRoster.inMemory([AgentEntry(.first, model: "m", bundles: bundles)])
        let parts = factory().make(try #require(roster.defaultAgent), roster: roster)
        #expect(!names(parts).contains(FindToolsTool.name))
        #expect(parts.prompt.toolGroups.isEmpty)
        // Narrowed, the group keeps only the tools ticked.
        let group = SettingsToolGroup.make(access: .summariesOnly)
        let one = try #require(group.tools.first?.definition.name)
        roster.setBundle(.narrowed([one]), ToolBundleCatalog.settingsID, for: "first")
        let narrowed = factory().make(try #require(roster.defaultAgent), roster: roster)
        let use = try #require(narrowed.tools.tools.compactMap { $0 as? UseToolTool }.first)
        #expect(use.groups.first?.tools.map(\.definition.name) == [one])
    }

    @Test func theWebSearchBundleOffTurnsTheProvidersSearchOff() {
        var bundles = AgentToolBundles()
        #expect(factory(hosted: true).offersHostedWebSearch(bundles))
        bundles[ToolBundleCatalog.webSearchID] = .off
        #expect(!factory(hosted: true).offersHostedWebSearch(bundles))
    }

    /// With the experiment off the roster's bundles and shared memory are not read.
    @Test func withTheExperimentOffEveryAgentHasEveryTool() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        var bundles = AgentToolBundles()
        bundles["app:reminders"] = .off
        let roster = AgentRoster.inMemory([AgentEntry(.first, model: "m", sharedMemory: true, bundles: bundles)])
        let parts = factory(applies: false).make(try #require(roster.defaultAgent), roster: roster)
        #expect(names(parts).contains(ReadRemindersTool.name))
        #expect(parts.prompt.sharedMemories == nil)
    }
}

@Suite struct SharedMemoryTests {
    let data = temporaryFolder()

    private func factory() -> AgentFactory {
        AgentFactory(
            providerAccess: .gateway(URL(string: "http://127.0.0.1:9")!), installationID: UUID(), dataFolder: data,
            skills: SkillLibrary(folder: data.appending(path: "skills"), settingsFile: data.appending(path: "skill-settings.json")),
            usageLog: nil, runScriptHelper: nil, appliesAgentSettings: { true })
    }

    @Test func anAgentWithSharedMemorySeesBothBlocksLabelled() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let roster = AgentRoster.inMemory([AgentEntry(.first, model: "m", sharedMemory: true)])
        let parts = factory().make(try #require(roster.defaultAgent), roster: roster)
        let shared = try #require(parts.prompt.sharedMemories)
        #expect(shared.folder == data.appending(path: "memory-shared", directoryHint: .isDirectory))
        _ = try shared.apply(.append(file: "core", text: "The office printer is on floor 3."), cause: .settings)
        let own = try #require(parts.prompt.memories)
        _ = try own.apply(.append(file: "core", text: "Prefers short replies."), cause: .settings)
        let instructions = parts.prompt.forNewEpisode()
        let ownBlock = try #require(instructions.range(of: MemoryBlock.opening))
        let sharedBlock = try #require(instructions.range(of: MemoryBlock.sharedOpening))
        #expect(ownBlock.lowerBound < sharedBlock.lowerBound)
        #expect(instructions[ownBlock.lowerBound..<sharedBlock.lowerBound].contains("Prefers short replies."))
        #expect(instructions[sharedBlock.lowerBound...].contains("The office printer is on floor 3."))
        #expect(instructions.contains(MemoryBlock.sharedClosing))
    }

    /// Two agents with shared memory read and write the one folder, through the memory tools'
    /// `memory` argument.
    @Test func theToolsReachTheSharedFolder() async throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let roster = AgentRoster.inMemory([
            AgentEntry(.first, model: "m", sharedMemory: true),
            AgentEntry(id: "bob", name: "Bob", subtitle: "", model: "m", sharedMemory: true),
        ])
        let factory = factory()
        let mac = factory.make(try #require(roster.agent("first")), roster: roster)
        let bob = factory.make(try #require(roster.agent("bob")), roster: roster)
        let change = try #require(mac.tools.tools.compactMap { $0 as? ChangeMemoryTool }.first)
        #expect(change.definition.parameters["properties"]?["memory"] != nil)
        let result = await change.run(arguments: [
            "operation": "append", "file": "core", "old_text": nil, "text": "The team standup is at 10.", "description": nil,
            "new_name": nil, "memory": "shared",
        ], context: context())
        #expect(!result.hasPrefix("Error"))
        #expect(factory.sharedMemory.core().text.contains("standup"))
        #expect(!(mac.prompt.memories?.core().text.contains("standup") ?? true))
        let read = try #require(bob.tools.tools.compactMap { $0 as? ReadMemoryTool }.first)
        let shared = await read.run(arguments: ["file": "core", "memory": "shared"], context: context())
        #expect(shared.contains("standup"))
        let own = await read.run(arguments: ["file": "core", "memory": nil], context: context())
        #expect(!own.contains("standup"))
        #expect(change.summary(arguments: ["operation": "append", "file": "core", "memory": "shared"]) == "Remember in core (shared)")
    }

    /// Without shared memory the memory tools are exactly as they were.
    @Test func withoutSharedMemoryTheToolsAreUnchanged() throws {
        let library = MemoryLibrary(folder: data.appending(path: "memory", directoryHint: .isDirectory))
        let roster = AgentRoster.inMemory([AgentEntry(.first, model: "m")])
        let parts = factory().make(try #require(roster.defaultAgent), roster: roster)
        let read = try #require(parts.tools.tools.compactMap { $0 as? ReadMemoryTool }.first)
        let change = try #require(parts.tools.tools.compactMap { $0 as? ChangeMemoryTool }.first)
        #expect(read.definition == ReadMemoryTool(library: library).definition)
        #expect(change.definition == ChangeMemoryTool(library: library).definition)
        #expect(parts.prompt.sharedMemories == nil)
        #expect(!parts.prompt.forNewEpisode().contains(MemoryBlock.sharedOpening))
    }

    @Test func sharedMemoryNeedsTheAgentsOwn() throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let roster = AgentRoster.inMemory([AgentEntry(.first, model: "m", memory: false, sharedMemory: true)])
        let parts = factory().make(try #require(roster.defaultAgent), roster: roster)
        #expect(parts.prompt.sharedMemories == nil)
        #expect(!parts.tools.tools.contains { $0 is ReadMemoryTool })
    }
}
