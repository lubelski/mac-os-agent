import AppKit
import MacOSAgentCore

/// Each agent's chat window, with the named agents experiment on, and the way the rest of the
/// app reaches them: show an agent's chat, send it text, open its About window.
///
/// A chat window is the panel, borderless as the main panel is, over the agent's session, with
/// the agent's name and subtitle in the title bar and ⓘ for its About window. It is only a
/// chat: no instant actions, and no lines for apps opened or quick actions run, which start
/// in the launcher. Each keeps its place under names of its own (`SummonPanel.PlacementKeys`).
/// The first agent's are the main panel's, so Mac's window opens where the panel did, and each
/// other agent's opens cascaded from the one before it the first time.
@MainActor
final class AgentChats {
    /// The chat windows by agent id.
    private(set) var panels: [String: SummonPanel] = [:]
    /// Agent ids in the order their windows were made, for the cascade.
    private(set) var order: [String] = []
    private var runtimes: [String: AgentRuntime] = [:]
    private var aboutWindows: [String: AgentAboutWindowController] = [:]
    private let roster: AgentRoster
    private let usageLog: UsageLog?
    /// Makes a chat's window. Tests stand in one that never goes on screen.
    private let makePanel: (AgentSession, SummonPanel.PlacementKeys) -> SummonPanel
    /// Called with each window as it is made, for what the app adds to every one, such as
    /// Check for Updates in its menu.
    var configure: (SummonPanel) -> Void = { _ in }
    /// Opens Settings, at the agent, or at Agents for nil, as far as Settings can. Set by the app.
    var openSettingsAt: (String?) -> Void = { _ in }

    init(
        roster: AgentRoster, usageLog: UsageLog?,
        makePanel: @escaping (AgentSession, SummonPanel.PlacementKeys) -> SummonPanel = {
            SummonPanel(session: $0, placementKeys: $1)
        }
    ) {
        self.roster = roster
        self.usageLog = usageLog
        self.makePanel = makePanel
    }

    /// Makes the agent's chat window. Call before the session starts, since a chat draws its
    /// history without the lines the main panel has.
    @discardableResult
    func add(_ runtime: AgentRuntime) -> SummonPanel {
        let id = runtime.definition.id
        if let panel = panels[id] { return panel }
        let session = runtime.session
        session.chatTitle = AgentSession.ChatTitle(name: runtime.definition.name, subtitle: runtime.definition.subtitle)
        session.showAbout = { [weak self] in self?.showAbout(agentID: id) }
        let panel = makePanel(session, .agent(id))
        if let previous = order.last.flatMap({ panels[$0] }) {
            panel.cascadesFrom = { [weak previous] in previous?.placedFrame }
        }
        panels[id] = panel
        runtimes[id] = runtime
        order.append(id)
        configure(panel)
        return panel
    }

    /// Takes the agent's chat window away, and its About window.
    func remove(agentID id: String) {
        panels[id]?.inspector.close()
        panels[id]?.dismiss()
        aboutWindows[id]?.window.close()
        panels[id] = nil
        runtimes[id] = nil
        aboutWindows[id] = nil
        order.removeAll { $0 == id }
    }

    func panel(for agentID: String) -> SummonPanel? { panels[agentID] }

    /// Brings the agent's chat window forward with its field ready. False when there is no
    /// such agent.
    @discardableResult
    func showChat(agentID: String) -> Bool {
        guard let panel = panels[agentID] else { return false }
        panel.summon()
        return true
    }

    /// Sends the text to the agent as if typed in its chat, and brings the chat forward, since
    /// sending always does. While its task runs, the text waits in its queue. False when there
    /// is no such agent.
    @discardableResult
    func send(_ text: String, toAgent agentID: String) -> Bool {
        guard let panel = panels[agentID] else { return false }
        if !panel.isPresented { panel.summon() }
        panel.session.sendFromLauncher(text)
        return true
    }

    /// Sends images, with text when there is some, and brings the chat forward. False when
    /// there is no such agent.
    @discardableResult
    func send(images: [ImagePaste.Source], text: String, toAgent agentID: String) -> Bool {
        guard let panel = panels[agentID] else { return false }
        if !panel.isPresented { panel.summon() }
        panel.session.sendFromLauncher(images: images, text: text)
        return true
    }

    /// Opens the agent's About window, or brings it forward.
    func showAbout(agentID: String) {
        guard let runtime = runtimes[agentID] else { return }
        let controller = aboutWindows[agentID] ?? AgentAboutWindowController(
            model: AgentAboutModel(runtime: runtime, roster: roster, usageLog: usageLog))
        aboutWindows[agentID] = controller
        controller.show()
    }
}

extension AgentChats: LauncherAgentActions {
    /// The agents with a chat, in the roster's order, with what each is doing now.
    func launcherAgents() -> [LauncherAgent] {
        let defaultID = roster.defaultAgent?.id
        return roster.agents.compactMap { entry in
            guard let runtime = runtimes[entry.id] else { return nil }
            let session = runtime.session
            return LauncherAgent(
                id: entry.id, name: runtime.definition.name, subtitle: runtime.definition.subtitle,
                isWorking: session.isRunning, unread: session.unreadReplies.count, isDefault: entry.id == defaultID)
        }
    }

    func openSettings(agentID: String?) {
        openSettingsAt(agentID)
    }
}
