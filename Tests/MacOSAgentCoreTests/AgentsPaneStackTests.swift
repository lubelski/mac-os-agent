import Testing
@testable import MacOSAgentCore

@Suite struct AgentsPaneStackTests {
    private let agents = [
        AgentEntry(.first, model: "gpt-6-luna"),
        AgentEntry(id: "bob", name: "Bob", subtitle: "Files and folders", model: "gpt-6-luna"),
    ]

    @Test func eachDepthShowsItsPane() {
        let path = PaneStackPath(["bob", AgentsPaneStack.memory])
        #expect(AgentsPaneStack.pane(at: 0, of: path, agents: agents) == .agents)
        #expect(AgentsPaneStack.pane(at: 1, of: path, agents: agents) == .agent(agents[1]))
        #expect(AgentsPaneStack.pane(at: 2, of: path, agents: agents) == .memory(agents[1]))
        #expect(AgentsPaneStack.pane(at: 2, of: PaneStackPath(["first", "instructions"]), agents: agents) == .instructions(agents[0]))
        #expect(AgentsPaneStack.pane(at: 3, of: path, agents: agents) == nil)
        #expect(AgentsPaneStack.pane(at: 1, of: PaneStackPath(["nobody"]), agents: agents) == nil)
        #expect(AgentsPaneStack.pane(at: 2, of: PaneStackPath(["bob", "tools"]), agents: agents) == nil)
    }

    @Test func titles() {
        #expect(AgentsPane.agents.title == "all agents")
        #expect(AgentsPane.agent(agents[1]).title == "Bob")
        #expect(AgentsPane.instructions(agents[1]).title == "Instructions")
        #expect(AgentsPane.memory(agents[1]).title == "Memory")
    }

    /// A deleted agent's panes close, back to the list.
    @Test func aPathFallsBackToWhatIsThere() {
        #expect(AgentsPaneStack.validPrefix(of: PaneStackPath(["bob", "memory"]), agents: agents) == PaneStackPath(["bob", "memory"]))
        #expect(AgentsPaneStack.validPrefix(of: PaneStackPath(["bob", "memory"]), agents: [agents[0]]) == PaneStackPath())
        #expect(AgentsPaneStack.validPrefix(of: PaneStackPath(["bob", "tools"]), agents: agents) == PaneStackPath(["bob"]))
    }

    @Test func rowsFollowTheRoster() {
        #expect(AgentsPaneStack.rows(of: PaneStackPath(), agents: agents) == ["first", "bob"])
        #expect(AgentsPaneStack.rows(of: PaneStackPath(["bob"]), agents: agents) == ["instructions", "bundles", "memory"])
        #expect(AgentsPaneStack.rows(of: PaneStackPath(["bob", "memory"]), agents: agents) == [])
    }

    @Test func previewWordsOpenAnAgentAndItsItems() {
        #expect(AgentsPaneStack.path(showing: ["bob"], agents: agents) == PaneStackPath(["bob"]))
        #expect(AgentsPaneStack.path(showing: ["bob", "instructions"], agents: agents) == PaneStackPath(["bob", "instructions"]))
        #expect(AgentsPaneStack.path(showing: ["delete", "first"], agents: agents) == PaneStackPath(["first"]))
        #expect(AgentsPaneStack.path(showing: ["memory"], agents: agents) == PaneStackPath())
    }

    private let catalog = [
        ToolBundle(id: "app:files", title: "Files and Folders", kind: .app, symbolName: "folder", tools: [ToolBundle.Tool(name: "find_files")]),
        ToolBundle(id: "mcp:linear", title: "Linear", kind: .mcpServer, symbolName: "server.rack", tools: [ToolBundle.Tool(name: "linear__a")]),
    ]

    /// An agent's bundles, and a bundle's tools over them, while the agent lists the bundle.
    @Test func bundlesAndABundlesTools() {
        var bob = agents[1]
        let path = PaneStackPath(["bob", AgentsPaneStack.bundles, "mcp:linear"])
        #expect(AgentsPaneStack.pane(at: 2, of: path, agents: [bob], catalog: catalog) == .bundles(bob))
        #expect(AgentsPaneStack.pane(at: 3, of: path, agents: [bob], catalog: catalog) == .bundle(catalog[1], of: bob))
        #expect(AgentsPane.bundles(bob).title == "Bob's Tool Bundles")
        #expect(AgentsPaneStack.rows(of: path.prefix(2), agents: [bob], catalog: catalog) == ["app:files", "mcp:linear"])
        // Removed, the bundle's pane closes and its row goes.
        bob.bundles["mcp:linear"] = .removed
        #expect(AgentsPaneStack.validPrefix(of: path, agents: [bob], catalog: catalog) == path.prefix(2))
        #expect(AgentsPaneStack.rows(of: path.prefix(2), agents: [bob], catalog: catalog) == ["app:files"])
        // Off, it stays.
        bob.bundles["mcp:linear"] = .off
        #expect(AgentsPaneStack.validPrefix(of: path, agents: [bob], catalog: catalog) == path)
        #expect(AgentsPaneStack.path(showing: ["bob", "bundles", "mcp:linear"], agents: [bob], catalog: catalog) == path)
    }
}
