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
///
/// A chat can be minimized to the Dock. It then counts as hidden, so its replies are unread,
/// and every way of showing it brings it back from the Dock. With the drawer, the drawer goes
/// with it and comes back with it, and showing another agent's chat takes the minimized one's
/// place and takes it off the Dock, so it stays one window.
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
    /// Each chat's own place from before the drawer, by agent id, kept across launches so
    /// leaving the drawer puts every chat back where it was.
    static let savedPlacesKey = "ChatsDrawerSavedPlaces"
    /// Why a chat cannot slide over beside the drawer, as the panel menu says it.
    static let slideOverUnavailableReason = "Slide over is off while chats share one window with a drawer"

    /// A chat's own place: its layout, and its frame when it had one of its own. A chat that
    /// never had one, such as an agent added while the drawer was on, has none and cascades
    /// when it leaves the drawer.
    struct SavedPlace: Equatable {
        var preset: PanelPreset
        var frame: CGRect?
    }

    private(set) var savedPlaces: [String: SavedPlace] = [:]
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
    /// An agent's own shortcut as menus show it, for its About window. Set by the app.
    var shortcutName: (String) -> String? = { _ in nil }
    /// The chat surface of the "Chat in a menu bar popover" experiment: a popover under the
    /// menu bar icon that breaks out into a window. Set by the app. While the switch is on,
    /// everything that shows an agent's chat window shows the surface on that agent instead.
    var surface: ChatSurfaceController? {
        didSet { surfaceWasOn = routesToSurface }
    }
    /// Whether the switch is on. Read at each request, so a change takes effect at once.
    var surfaceIsOn: () -> Bool = { Experiment.chatInMenuBarPopover.isOn() }
    /// The switch as last seen, to tell when it changed.
    private var surfaceWasOn = false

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
        savedPlaces = Self.readSavedPlaces(defaults)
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
        routeThroughSurface(session, agentID: id)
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
        panel.willMinimize = { [weak self] in self?.panelWillMinimize(id) }
        resizeObservers[id] = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.panelDidPresent(id) }
        }
        configure(panel)
        refreshDrawer()
        // Made while the drawer is on: its frame is the drawer's, never its own, so it has no
        // place to go back to and cascades when the drawer goes.
        if mode == .drawer {
            if savedPlaces[id] == nil { savePlace(SavedPlace(preset: panel.placement.preset, frame: nil), for: id) }
            enterDrawer(panel)
        }
        return panel
    }

    /// Takes the agent's chat window away, and its About window.
    func remove(agentID id: String) {
        surface?.agentRemoved(id)
        if shownID == id {
            drawerWindow?.detach()
            shownID = nil
        }
        if let observer = resizeObservers.removeValue(forKey: id) { NotificationCenter.default.removeObserver(observer) }
        if savedPlaces.removeValue(forKey: id) != nil { Self.writeSavedPlaces(savedPlaces, defaults) }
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
        surface?.model.agentsVersion += 1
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
        if let current = shownID, current != id, let shown = panels[current], shown.isPresented || shown.isMinimized {
            // Its own place is kept before it takes the drawer's.
            if savedPlaces[id] == nil {
                savePlace(SavedPlace(preset: panel.placement.preset, frame: panel.placedFrame), for: id)
            }
            if let glass = shown.placedFrame { panel.move(to: glass) }
            drawerWindow?.detach()
            shown.dismiss()
        }
        shownID = id
        drawerModel.selectedID = id
    }

    /// With the drawer, the shared window goes to the Dock with the drawer. The drawer comes
    /// back beside it when it is shown again.
    private func panelWillMinimize(_ id: String) {
        guard mode == .drawer, shownID == id else { return }
        drawerWindow?.detach()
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
            // Every chat's own place, before the drawer moves any of them.
            for id in order where savedPlaces[id] == nil {
                guard let panel = panels[id] else { continue }
                savePlace(SavedPlace(preset: panel.placement.preset, frame: panel.placedFrame), for: id)
            }
            for id in order { panels[id].map(enterDrawer) }
            let showing = order.filter { panels[$0]?.isPresented == true }
            // With none showing, a minimized chat is the one window, left in the Dock. Any
            // other minimized chat comes off the Dock, so there is one window.
            let minimized = order.filter { panels[$0]?.isMinimized == true }
            shownID = showing.first ?? minimized.first
            for id in showing.dropFirst() { panels[id]?.dismiss() }
            for id in minimized where id != shownID { panels[id]?.dismiss() }
            for runtime in runtimes.values { runtime.session.drawerIsOpen = drawerIsOpen }
            drawerModel.selectedID = shownID
            if let id = shownID { panelDidPresent(id) }
        case .windowEach:
            drawerWindow?.detach()
            let shown = shownID
            shownID = nil
            for runtime in runtimes.values { runtime.session.drawerIsOpen = nil }
            // Every chat back where it was before the drawer. One that never had a place of
            // its own cascades from the one before it the next time it shows, unless it is the
            // one on screen, which stays put.
            for id in order {
                guard let panel = panels[id] else { continue }
                panel.placement.slideOverUnavailable = nil
                let saved = savedPlaces[id]
                if let saved, saved.preset != .centered {
                    panel.choose(saved.preset)
                } else if let frame = saved?.frame {
                    panel.move(to: frame)
                } else if id != shown || panel.isPresented == false {
                    panel.forgetPlacement()
                }
            }
            savedPlaces = [:]
            Self.writeSavedPlaces(savedPlaces, defaults)
        }
    }

    /// A chat in the drawer is Centered, since the drawer rides beside it, and cannot slide
    /// over while there. Its own layout is kept to go back to.
    private func enterDrawer(_ panel: SummonPanel) {
        if panel.placement.preset != .centered { panel.choose(.centered) }
        panel.placement.slideOverUnavailable = Self.slideOverUnavailableReason
    }

    private func savePlace(_ place: SavedPlace, for id: String) {
        savedPlaces[id] = place
        Self.writeSavedPlaces(savedPlaces, defaults)
    }

    static func readSavedPlaces(_ defaults: UserDefaults?) -> [String: SavedPlace] {
        guard let stored = defaults?.dictionary(forKey: savedPlacesKey) as? [String: [String: String]] else { return [:] }
        return stored.compactMapValues { fields in
            guard let preset = fields["preset"].flatMap(PanelPreset.init(rawValue:)) else { return nil }
            return SavedPlace(preset: preset, frame: fields["frame"].map(NSRectFromString))
        }
    }

    static func writeSavedPlaces(_ places: [String: SavedPlace], _ defaults: UserDefaults?) {
        guard let defaults else { return }
        if places.isEmpty {
            defaults.removeObject(forKey: savedPlacesKey)
            return
        }
        defaults.set(places.mapValues { place in
            var fields = ["preset": place.preset.rawValue]
            if let frame = place.frame { fields["frame"] = NSStringFromRect(frame) }
            return fields
        }, forKey: savedPlacesKey)
    }

    func panel(for agentID: String) -> SummonPanel? { panels[agentID] }

    /// Brings the agent's chat window forward with its field ready. False when there is no
    /// such agent.
    @discardableResult
    func showChat(agentID: String) -> Bool {
        guard let panel = panels[agentID] else { return false }
        if let surface = activeSurface {
            surface.handle(.show(agentID), agents: surfaceAgents)
            return true
        }
        panel.summon()
        return true
    }

    /// The agent's own shortcut: shows its chat with the field ready, from any app, back from
    /// the Dock, or in the drawer's one window, and hides it when it is already in front. False
    /// when there is no such agent.
    @discardableResult
    func toggleChat(agentID: String) -> Bool {
        guard let panel = panels[agentID] else { return false }
        if let surface = activeSurface {
            surface.handle(.agentShortcut(agentID), agents: surfaceAgents)
            return true
        }
        panel.toggle()
        return true
    }

    /// Sends the text to the agent as if typed in its chat, and brings the chat forward, since
    /// sending always does. While its task runs, the text waits in its queue. False when there
    /// is no such agent.
    @discardableResult
    func send(_ text: String, toAgent agentID: String) -> Bool {
        guard let panel = panels[agentID] else { return false }
        if let surface = activeSurface {
            surface.handle(.show(agentID), agents: surfaceAgents)
        } else if !panel.isPresented {
            panel.summon()
        }
        panel.session.sendFromLauncher(text)
        return true
    }

    /// Sends images, with text when there is some, and brings the chat forward. False when
    /// there is no such agent.
    @discardableResult
    func send(images: [ImagePaste.Source], text: String, toAgent agentID: String) -> Bool {
        guard let panel = panels[agentID] else { return false }
        if let surface = activeSurface {
            surface.handle(.show(agentID), agents: surfaceAgents)
        } else if !panel.isPresented {
            panel.summon()
        }
        panel.session.sendFromLauncher(images: images, text: text)
        return true
    }

    // MARK: - The chat surface

    /// The surface, while the switch is on.
    private var activeSurface: ChatSurfaceController? {
        routesToSurface ? surface : nil
    }

    private var routesToSurface: Bool { surface != nil && surfaceIsOn() }

    /// The agents the surface can show, in the roster's order.
    private var surfaceAgents: [String] {
        roster.agents.map(\.id).filter { panels[$0] != nil }
    }

    /// The session's own ways to show, hide, and tell whether it is in front go to the surface
    /// while the switch is on, and to its chat window otherwise, so a request sent from the
    /// launcher or a task that needs the chat finds whichever is in use.
    private func routeThroughSurface(_ session: AgentSession, agentID id: String) {
        let showPanel = session.showPanel
        let hidePanel = session.hidePanel
        let windowIsAttended = session.windowIsAttended
        session.showPanel = { [weak self] in
            guard let self, let surface = activeSurface else { return showPanel?() ?? () }
            surface.handle(.show(id), agents: surfaceAgents)
        }
        session.hidePanel = { [weak self] in
            guard let self, let surface = activeSurface else { return hidePanel?() ?? () }
            if surface.model.agentID == id { surface.hide() }
        }
        session.windowIsAttended = { [weak self] in
            guard let self, let surface = activeSurface else { return windowIsAttended() }
            return surface.isAttending(id)
        }
    }

    /// A click on the menu bar icon while the switch is on. False when there is no agent to
    /// show, so the app shows the launcher instead. Nil while the switch is off.
    func surfaceMenuBarClick() -> Bool? {
        guard let surface = activeSurface else { return nil }
        return surface.handle(.menuBarIcon, agents: surfaceAgents)
    }

    /// The switch changed: turned on, the chat windows that are showing hide, since chats now
    /// show in the surface. Turned off, the surface closes, and chats show in their windows
    /// again. Called as the app's preferences change.
    func surfaceSwitchMayHaveChanged() {
        let on = routesToSurface
        guard on != surfaceWasOn else { return }
        surfaceWasOn = on
        if on {
            drawerWindow?.detach()
            for panel in panels.values where panel.isPresented || panel.isMinimized { panel.dismiss() }
        } else {
            surface?.hideEverything()
        }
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
