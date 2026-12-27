import AppKit
import Foundation
import MacOSAgentCore
@testable import mac_os_agent

/// Agents' chats in a chat surface that never goes on screen: it has no menu bar icon to hang
/// from, so no popover opens, and it reads and writes no preferences, so its shape is always
/// docked. What the surface would show is read from its model. Placeholder agents only.
@MainActor
struct AgentChatsHarness {
    let chats: AgentChats
    let surface: ChatSurfaceController
    let roster: AgentRoster
    let runtimes: [AgentRuntime]
    let data: URL
    /// Makes and adds a chat for an agent added to the roster after the start.
    let add: (AgentEntry) -> AgentRuntime

    static let mac = AgentEntry(.first, model: "gpt-6-luna")
    static let bob = AgentEntry(id: "bob", name: "Bob", subtitle: "Files and folders", model: "gpt-6.2-sol")

    init(agents: [AgentEntry] = [Self.mac, Self.bob], defaultAgentID: String? = nil) {
        let data = FileManager.default.temporaryDirectory
            .appending(path: "mac-os-agent-chats-\(UUID().uuidString)", directoryHint: .isDirectory)
        let roster = AgentRoster.inMemory(agents, defaultAgentID: defaultAgentID)
        let factory = AgentFactory(
            providerAccess: .gateway(URL(string: "http://127.0.0.1:9")!), installationID: UUID(), dataFolder: data,
            skills: SkillLibrary(folder: data.appending(path: "skills"), settingsFile: data.appending(path: "skill-settings.json")),
            usageLog: nil, images: ImageFolder(folder: data.appending(path: "images", directoryHint: .isDirectory)),
            runScriptHelper: nil)
        let shared = AgentSession.Shared(toolSources: [:], instantActions: InstantActions(), skillCommands: nil)
        let account = ModelAccount(signedIn: true)
        let surface = ChatSurfaceController(memory: ChatSurfaceMemory(defaults: nil), remembersFrame: false)
        let chats = AgentChats(roster: roster, usageLog: nil, surface: surface)
        let add: (AgentEntry) -> AgentRuntime = { entry in
            let runtime = AgentRuntime(
                entry, factory: factory, roster: roster, account: account, problems: ProblemLog(), mcpSettings: nil,
                shared: shared)
            chats.add(runtime)
            return runtime
        }
        self.chats = chats
        self.surface = surface
        self.roster = roster
        self.data = data
        self.add = add
        runtimes = roster.agents.map(add)
    }

    /// The agent whose chat the surface holds, shown or not.
    var shownID: String? { surface.model.agentID }

    func tearDown() {
        for entry in roster.agents { chats.remove(agentID: entry.id) }
        try? FileManager.default.removeItem(at: data)
    }
}
