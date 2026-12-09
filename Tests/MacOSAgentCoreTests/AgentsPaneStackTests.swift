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
        #expect(AgentsPaneStack.rows(of: PaneStackPath(["bob"]), agents: agents) == ["instructions", "memory"])
        #expect(AgentsPaneStack.rows(of: PaneStackPath(["bob", "memory"]), agents: agents) == [])
    }

    @Test func previewWordsOpenAnAgentAndItsItems() {
        #expect(AgentsPaneStack.path(showing: ["bob"], agents: agents) == PaneStackPath(["bob"]))
        #expect(AgentsPaneStack.path(showing: ["bob", "instructions"], agents: agents) == PaneStackPath(["bob", "instructions"]))
        #expect(AgentsPaneStack.path(showing: ["delete", "first"], agents: agents) == PaneStackPath(["first"]))
        #expect(AgentsPaneStack.path(showing: ["memory"], agents: agents) == PaneStackPath())
    }
}
