import AppKit
import MacOSAgentCore

/// Each agent's chat, and the way the rest of the app reaches it: show an agent's chat, send it
/// text, open its About window.
///
/// Every chat shows in the chat surface (`ChatSurfaceController`): one agent's chat at a time,
/// in a popover under the menu bar icon or broken out into a window. An agent's chat is only a
/// chat: no instant actions from the panel's row, and no lines for apps opened or quick actions
/// run, which start in the launcher. See `planning/menu-bar-popover.md`.
@MainActor
final class AgentChats {
    /// The agents with a chat, by id.
    private var runtimes: [String: AgentRuntime] = [:]
    private var aboutWindows: [String: AgentAboutWindowController] = [:]
    private let roster: AgentRoster
    private let usageLog: UsageLog?
    /// Where every chat shows.
    let surface: ChatSurfaceController
    /// Opens Settings, at the agent, or at Agents for nil, as far as Settings can. Set by the app.
    var openSettingsAt: (String?) -> Void = { _ in }
    /// An agent's own shortcut as menus show it, for its About window. Set by the app.
    var shortcutName: (String) -> String? = { _ in nil }

    init(roster: AgentRoster, usageLog: UsageLog?, surface: ChatSurfaceController) {
        self.roster = roster
        self.usageLog = usageLog
        self.surface = surface
        surface.session = { [weak self] id in self?.session(for: id) }
        surface.defaultAgentID = { roster.defaultAgent?.id }
        surface.model.agents = { [weak self] in self?.launcherAgents() ?? [] }
    }

    /// Makes the agent's chat. Call before the session starts, since a chat draws its history
    /// without the lines the incognito window has.
    func add(_ runtime: AgentRuntime) {
        let id = runtime.definition.id
        guard runtimes[id] == nil else { return }
        let session = runtime.session
        session.chatTitle = AgentSession.ChatTitle(name: runtime.definition.name, subtitle: runtime.definition.subtitle)
        session.showAbout = { [weak self] in self?.showAbout(agentID: id) }
        // The session's own ways to show, hide, and tell whether it is in front go to the
        // surface, so a request sent from the launcher or a task that needs the chat finds it.
        session.showPanel = { [weak self] in self?.showChat(agentID: id) }
        session.hidePanel = { [weak self] in
            guard let self, surface.model.agentID == id else { return }
            surface.hide()
        }
        session.windowIsAttended = { [weak self] in self?.surface.isAttending(id) ?? false }
        runtimes[id] = runtime
        refreshAgents()
    }

    /// Takes the agent's chat away, and its About window.
    func remove(agentID id: String) {
        surface.agentRemoved(id)
        aboutWindows[id]?.window.close()
        runtimes[id] = nil
        aboutWindows[id] = nil
        refreshAgents()
    }

    /// The agent's session, or nil for an agent with no chat.
    func session(for agentID: String) -> AgentSession? { runtimes[agentID]?.session }

    /// Tells the surface's header to read the agents again. Called as agents are added,
    /// removed, or renamed.
    func refreshAgents() {
        surface.model.agentsVersion += 1
    }

    /// The agents the surface can show, in the roster's order.
    private var surfaceAgents: [String] {
        roster.agents.map(\.id).filter { runtimes[$0] != nil }
    }

    /// Shows the agent's chat with its field ready. False when there is no such agent.
    @discardableResult
    func showChat(agentID: String) -> Bool {
        guard runtimes[agentID] != nil else { return false }
        surface.handle(.show(agentID), agents: surfaceAgents)
        return true
    }

    /// The agent's own shortcut: shows its chat with the field ready, from any app, and hides
    /// it when it is already in front. False when there is no such agent.
    @discardableResult
    func toggleChat(agentID: String) -> Bool {
        guard runtimes[agentID] != nil else { return false }
        surface.handle(.agentShortcut(agentID), agents: surfaceAgents)
        return true
    }

    /// A click on the menu bar icon. False when there is no agent to show, so the app shows the
    /// launcher instead.
    func menuBarClick() -> Bool {
        surface.handle(.menuBarIcon, agents: surfaceAgents)
    }

    /// Shows the chat the menu bar icon would, and never hides it, for a click on the Dock icon.
    /// False when there is no agent to show.
    func show() -> Bool {
        guard let id = ChatSurfaceRouting.agentForMenuBarIcon(
            lastShown: surface.model.agentID, agents: surfaceAgents, defaultAgentID: roster.defaultAgent?.id)
        else { return false }
        return showChat(agentID: id)
    }

    /// Sends the text to the agent as if typed in its chat, and shows the chat, since sending
    /// always does. While its task runs, the text waits in its queue. False when there is no
    /// such agent.
    @discardableResult
    func send(_ text: String, toAgent agentID: String) -> Bool {
        guard let session = session(for: agentID) else { return false }
        surface.handle(.show(agentID), agents: surfaceAgents)
        session.sendFromLauncher(text)
        return true
    }

    /// Sends images, with text when there is some, and shows the chat. False when there is no
    /// such agent.
    @discardableResult
    func send(images: [ImagePaste.Source], text: String, toAgent agentID: String) -> Bool {
        guard let session = session(for: agentID) else { return false }
        surface.handle(.show(agentID), agents: surfaceAgents)
        session.sendFromLauncher(images: images, text: text)
        return true
    }

    /// Opens the agent's About window, or brings it forward.
    func showAbout(agentID: String) {
        guard let runtime = runtimes[agentID] else { return }
        let controller = aboutWindows[agentID] ?? {
            let model = AgentAboutModel(runtime: runtime, roster: roster, usageLog: usageLog)
            model.shortcut = { [weak self] in self?.shortcutName(agentID) }
            model.editInSettings = { [weak self] in self?.openSettingsAt(agentID) }
            return AgentAboutWindowController(model: model)
        }()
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
                id: entry.id, name: entry.name, subtitle: entry.subtitle,
                isWorking: session.isRunning, unread: session.unreadReplies.count, isDefault: entry.id == defaultID)
        }
    }

    func openSettings(agentID: String?) {
        openSettingsAt(agentID)
    }
}
