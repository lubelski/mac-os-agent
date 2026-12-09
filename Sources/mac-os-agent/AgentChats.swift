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
///
/// With "Chats open in" set to one window with a drawer, only one agent's chat shows at a
/// time, with the drawer of agents down its left side. Showing another agent's chat, from the
/// drawer, the launcher, or the menu, puts its window where the shown one was and hides that
/// one, so it reads as one window. A change of the setting applies at once.
@MainActor
final class AgentChats {
    /// A window each, or one window with a drawer.
    var mode: ChatsOpenIn = .windowEach {
        didSet { if mode != oldValue { applyMode() } }
    }
    /// The agent whose chat the drawer's window shows. Nil with a window each.
    private(set) var shownID: String?
    /// Whether the drawer is open, kept for the next launch.
    private(set) var drawerIsOpen: Bool
    let drawerModel = ChatDrawerModel()
    private var drawerWindow: ChatDrawerWindow?
    private let defaults: UserDefaults?
    private var resizeObservers: [String: NSObjectProtocol] = [:]
    static let drawerOpenKey = "ChatsDrawerOpen"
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

    /// - Parameter defaults: Where the drawer's open state is kept. Nil keeps it in memory.
    init(
        roster: AgentRoster, usageLog: UsageLog?, defaults: UserDefaults? = .standard,
        makePanel: @escaping (AgentSession, SummonPanel.PlacementKeys) -> SummonPanel = {
            SummonPanel(session: $0, placementKeys: $1)
        }
    ) {
        self.roster = roster
        self.usageLog = usageLog
        self.defaults = defaults
        self.makePanel = makePanel
        drawerIsOpen = defaults?.object(forKey: Self.drawerOpenKey) as? Bool ?? true
        drawerModel.choose = { [weak self] id in self?.showChat(agentID: id) }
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
        session.toggleDrawer = { [weak self] in self?.toggleDrawer() }
        session.drawerIsOpen = mode == .drawer ? drawerIsOpen : nil
        panel.willPresent = { [weak self] in self?.panelWillPresent(id) }
        panel.didPresent = { [weak self] in self?.panelDidPresent(id) }
        resizeObservers[id] = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.panelDidPresent(id) }
        }
        configure(panel)
        refreshDrawer()
        return panel
    }

    /// Takes the agent's chat window away, and its About window.
    func remove(agentID id: String) {
        if shownID == id {
            drawerWindow?.detach()
            shownID = nil
        }
        if let observer = resizeObservers.removeValue(forKey: id) { NotificationCenter.default.removeObserver(observer) }
        panels[id]?.inspector.close()
        panels[id]?.dismiss()
        aboutWindows[id]?.window.close()
        panels[id] = nil
        runtimes[id] = nil
        aboutWindows[id] = nil
        order.removeAll { $0 == id }
        refreshDrawer()
    }

    // MARK: - The drawer

    /// The drawer's agents, in the roster's order, by the names the roster has now. Called as
    /// agents are added, removed, or renamed.
    func refreshDrawer() {
        drawerModel.items = roster.agents.compactMap { entry in
            guard let runtime = runtimes[entry.id] else { return nil }
            return ChatDrawerModel.Item(id: entry.id, name: entry.name, subtitle: entry.subtitle, session: runtime.session)
        }
        drawerModel.selectedID = shownID
    }

    /// Opens or closes the drawer beside the shown chat, and keeps the choice.
    func toggleDrawer() {
        guard mode == .drawer else { return }
        drawerIsOpen.toggle()
        defaults?.set(drawerIsOpen, forKey: Self.drawerOpenKey)
        for runtime in runtimes.values { runtime.session.drawerIsOpen = drawerIsOpen }
        if drawerIsOpen, let id = shownID {
            panelDidPresent(id)
        } else {
            drawerWindow?.detach()
        }
    }

    /// With the drawer, the chat about to show takes the place of the one showing, which hides.
    private func panelWillPresent(_ id: String) {
        guard mode == .drawer, let panel = panels[id] else { return }
        if let current = shownID, current != id, let shown = panels[current], shown.isPresented {
            if let glass = shown.placedFrame { panel.move(to: glass) }
            drawerWindow?.detach()
            shown.dismiss()
        }
        shownID = id
        drawerModel.selectedID = id
    }

    /// With the drawer open, it goes beside the chat that showed, or follows it when it resizes.
    private func panelDidPresent(_ id: String) {
        // Only beside a chat really on screen, so a stand-in panel in a test never brings one.
        guard mode == .drawer, drawerIsOpen, shownID == id, let panel = panels[id], panel.isPresented, panel.isVisible,
              let glass = panel.placedFrame
        else { return }
        let drawer = drawerWindow ?? ChatDrawerWindow(model: drawerModel)
        drawerWindow = drawer
        drawer.attach(to: panel, glass: glass)
    }

    /// A change of "Chats open in": to the drawer, the first chat showing stays and the others
    /// hide. To a window each, the drawer goes and every chat is its own window again.
    private func applyMode() {
        switch mode {
        case .drawer:
            let showing = order.filter { panels[$0]?.isPresented == true }
            shownID = showing.first
            for id in showing.dropFirst() { panels[id]?.dismiss() }
            for runtime in runtimes.values { runtime.session.drawerIsOpen = drawerIsOpen }
            drawerModel.selectedID = shownID
            if let id = shownID { panelDidPresent(id) }
        case .windowEach:
            drawerWindow?.detach()
            shownID = nil
            for runtime in runtimes.values { runtime.session.drawerIsOpen = nil }
        }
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
                id: entry.id, name: entry.name, subtitle: entry.subtitle,
                isWorking: session.isRunning, unread: session.unreadReplies.count, isDefault: entry.id == defaultID)
        }
    }

    func openSettings(agentID: String?) {
        openSettingsAt(agentID)
    }
}
