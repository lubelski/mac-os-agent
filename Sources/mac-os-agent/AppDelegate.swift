import AppKit
import MacOSAgentCore
import os

let log = Logger(subsystem: "dev.lubelski.mac-os-agent", category: "app")

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let statusMenu = NSMenu()
    /// The app's sign-in, which every session reads.
    private var account: ModelAccount!
    /// The agents, with each one's model and thinking, and which is the default.
    private var roster: AgentRoster!
    /// The agents while the app runs: a runtime per roster entry, built at launch and kept in
    /// step as Settings adds and deletes agents.
    private var agents: AgentsController!
    /// Every agent while the app runs, in the roster's order.
    private var runtimes: [AgentRuntime] { agents?.runtimes ?? [] }
    /// The runtime the main panel and the launcher show: the default agent's. Nil only when
    /// the roster has no agents.
    private var mainRuntime: AgentRuntime?
    /// The session the main panel and the launcher show: the main runtime's, or with no agents
    /// one with no loop, which still opens apps and runs quick actions, and says why a message
    /// goes nowhere.
    private var mainSession: AgentSession!
    /// The main panel, or with the named agents experiment on, the default agent's chat window.
    /// Nil only with the experiment on and no agents.
    private var panel: SummonPanel?
    /// The named agents experiment, read once at launch, since it decides which windows exist.
    private var namedAgents = false
    /// Each agent's chat window, with the named agents experiment on.
    private var chats: AgentChats?
    /// Follows "Chats open in" in Settings › Agents.
    private var chatsOpenInObserver: (any NSObjectProtocol)?
    private var incognito: IncognitoWindowController!
    private var summonTrigger: SummonTriggerController!
    /// The launcher the summon shortcut shows with its experiment on. Made the first time it is
    /// needed, so with the switch off nothing of it exists.
    private var launcher: LauncherPanel?
    private var settings: SettingsWindowController!
    /// Errors since launch, for Settings > Debugging. Shared by every agent and the account.
    private let problems = ProblemLog()
    /// Each line says which Mac and build wrote it, read at the first request, after launch has
    /// set the data folder.
    private let usageLog = UsageLog(device: { UsageDevice.thisMac })
    /// The models Ollama serves on this Mac, read at launch and each time the menu opens.
    private let localModels = LocalModelList()
    /// Created at launch, so it checks on its own schedule. In a build with no feed it does nothing.
    private var updater: AppUpdater!
    /// The MCP servers for this run, started in the background after launch.
    private var mcp: MCPServerPool?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Before anything reads the quick actions folder, which used to be `actions/`.
        let quickActionsMove = QuickActionLibrary.moveFolderFromOldName()
        let installationID = AgentPaths.installationID()
        Task { [localModels] in await localModels.refresh() }
        // A release build moves the sign-in from secrets.json to the Keychain here, once. A
        // development build still keeps other secrets, such as a Brave Search key, in the file.
        let secretStorage = SecretStorage.forThisRun()
        // A development build reaches its models through inference-gateway and has no sign-in,
        // so it never creates an authenticator or reads the sign-in.
        let modelAccess = ModelAccess.forThisRun()
        let authenticator: ChatGPTAuthenticator? = modelAccess == .signIn
            ? ChatGPTAuthenticator(secrets: secretStorage.store, installationID: installationID)
            : nil
        let providerAccess: OpenAIResponsesProvider.Access = authenticator.map { .signIn($0) }
            ?? .gateway(InferenceGateway.baseURL)
        let account = ModelAccount(access: modelAccess, authenticator: authenticator, problems: problems)
        account.openBrowser = { _ = NSWorkspace.shared.open($0) }
        account.showAlert = { title, message in
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = message
            NSApp.activate()
            alert.runModal()
        }
        self.account = account
        // The MCP servers' tools come from their cached lists, so launch never waits for a server.
        let mcp = MCPServerPool.fromDataFolder(problems: problems)
        self.mcp = mcp
        // Read once, since it changes the tool list or the request, which stay fixed for the run.
        let webSearch = WebSearchContext(launched: WebSearchSetting.current(), key: BraveSearchKey(secrets: secretStorage.store))
        let mcpTools = mcp.makeTools()
        // The settings group reads this run's servers and the experiments.
        let onDemandGroups = [
            SettingsToolGroup.make(access: AppSettingsAccess(
                mcp: mcp,
                toolsInThisRun: Dictionary(mcpTools.compactMap { ($0 as? MCPTool).map { ($0.server, 1) } }, uniquingKeysWith: +))),
        ]
        // Made from the `model` preference on the first launch with agents, and read after that.
        let roster = AgentRoster.load(legacyModel: ModelSetting.current(), problems: problems)
        self.roster = roster
        // What every agent shares. Each agent's own thread, instructions, memory, and task links
        // come from its folder. Attached images are kept in the one images folder. The incognito
        // window's loop keeps them in memory, its default.
        let factory = AgentFactory(
            providerAccess: providerAccess,
            installationID: installationID,
            usageLog: usageLog,
            images: ImageFolder(),
            searchWeb: webSearch.launched == .brave ? SearchWebTool(key: webSearch.key) : nil,
            hostedWebSearch: webSearch.launched.usesHostedSearch,
            onDemandGroups: onDemandGroups,
            additionalTools: mcpTools)
        // One copy for every agent's session. The instant actions watch the quick actions
        // folder and the skill commands the skills folder, so each watcher runs once.
        let sharedTools = factory.sharedTools()
        let shared = AgentSession.Shared(
            toolSources: sharedTools.sourceTitles,
            instantActions: .live(summaries: sharedTools.summaries),
            skillCommands: SkillCommandsModel(library: factory.skills))
        let agents = AgentsController(roster: roster, factory: factory, problems: problems) { [problems] agent in
            AgentRuntime(agent, factory: factory, roster: roster, account: account, problems: problems, mcpSettings: mcp.settings, shared: shared)
        }
        self.agents = agents
        let mainRuntime = runtimes.first { $0.definition.id == roster.defaultAgent?.id } ?? runtimes.first
        self.mainRuntime = mainRuntime
        // The default agent's model, for what follows it: the menu, Settings, and the incognito
        // window. With no agents, the model the app last ran on.
        let launchedModel = roster.defaultAgent?.model ?? ModelSetting.current()
        let defaultModel: @Sendable () -> String = { roster.defaultAgent?.model ?? launchedModel }
        let mainSession = mainRuntime?.session ?? {
            let session = AgentSession(loop: nil, account: account, problems: problems)
            session.mcpSettings = mcp.settings
            session.use(shared)
            session.currentModel = defaultModel
            session.noAgentMessage = AgentsController.noAgentsMessage
            return session
        }()
        self.mainSession = mainSession
        // The instructions and tools Settings shows, and the incognito window's instructions:
        // the main agent's, or with no agents the first agent's files, with no thread.
        let mainPrompt = mainRuntime?.prompt ?? factory.prompt(for: .first)
        // The incognito window has a provider of its own with its own cache key, so its
        // requests, with their own instructions and tools, are a separate cached prefix. It
        // runs on the default agent's model.
        let incognitoProvider = OpenAIResponsesProvider(
            access: providerAccess,
            model: defaultModel,
            promptCacheKey: "mac-os-agent-incognito-\(installationID.uuidString.lowercased())")
        let makeIncognitoLoop = { [usageLog = self.usageLog] in
            IncognitoWindowController.makeLoop(provider: incognitoProvider, prompt: mainPrompt, usageLog: usageLog)
        }

        // Read at each send: the session's model, and what Ollama last said about a local model.
        let imageInputSupported: (AgentSession) -> () -> Bool? = { [localModels] session in
            { [weak session] in
                ImageInput.isSupported(modelID: session?.modelID ?? launchedModel, localCapabilities: localModels.capabilities)
            }
        }
        // Each session, and each one Settings adds later, is wired the same way.
        let wire = { [weak self] (session: AgentSession) in
            session.imageInputSupported = imageInputSupported(session)
            session.onStatusChange = { [weak self] in self?.updateStatusIcon() }
            session.openIncognito = { [weak self] in self?.incognito.open() }
        }
        for session in runtimes.map(\.session) + (mainRuntime == nil ? [mainSession] : []) {
            wire(session)
        }
        namedAgents = Experiment.namedAgents.isOn()
        if namedAgents {
            // Each agent has a chat window of its own, made before its session starts, and the
            // default agent's stands in for the main panel. With no agents there is none, and
            // the launcher still opens apps and runs quick actions.
            let chats = AgentChats(roster: roster, usageLog: usageLog)
            // A window each, or one window with a drawer. A change in Settings applies at once.
            chats.mode = ChatsOpenIn.current()
            chatsOpenInObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: .main
            ) { [weak chats] _ in
                MainActor.assumeIsolated { chats?.mode = ChatsOpenIn.current() }
            }
            self.chats = chats
            // Settings for an agent, from the launcher, About, and the menu.
            chats.openSettingsAt = { [weak self] id in self?.showAgentsSettings(agentID: id) }
            for runtime in runtimes { chats.add(runtime) }
            panel = mainRuntime.flatMap { chats.panel(for: $0.definition.id) }
        } else {
            panel = SummonPanel(session: mainSession)
        }
        // A change made while the app was not running, or while it runs, is journaled as made
        // outside the app, so the history has no holes.
        for runtime in runtimes {
            runtime.watchMemory()
        }
        // An agent added or deleted in Settings applies now, with no relaunch.
        agents.didAdd = { [weak self] runtime in
            wire(runtime.session)
            runtime.watchMemory()
            // Its chat window, before its session starts, as at launch.
            self?.chats?.add(runtime)
            Task { await runtime.session.start() }
            self?.followDefaultChat()
            self?.updateStatusIcon()
        }
        agents.willRemove = { [weak self] runtime in self?.chats?.remove(agentID: runtime.definition.id) }
        agents.didRemove = { [weak self] in
            self?.followDefaultChat()
            self?.updateStatusIcon()
        }
        // A chat's title bar follows a rename in Settings, and the menu bar icon the default.
        agents.namesChanged = { [weak self] in
            guard let self, chats != nil else { return }
            for runtime in runtimes {
                guard let entry = roster.agent(runtime.definition.id) else { continue }
                runtime.session.chatTitle = AgentSession.ChatTitle(name: entry.name, subtitle: entry.subtitle)
            }
            followDefaultChat()
            // The launcher's agent rows and where a request goes follow too, and the drawer.
            launcher?.model.refresh()
            chats?.refreshDrawer()
        }

        incognito = IncognitoWindowController(makeSession: {
            let incognito = AgentSession(incognito: makeIncognitoLoop, account: account)
            incognito.toolSources = shared.toolSources
            incognito.instantActions = shared.instantActions.incognitoCopy()
            incognito.currentModel = defaultModel
            incognito.imageInputSupported = imageInputSupported(incognito)
            return incognito
        })
        incognito.mainPanelFrame = { [weak self] in self?.panel?.placedFrame }
        incognito.onChange = { [weak self] in self?.updateStatusIcon() }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusMenu.delegate = self
        // No menu attached, so a left click reaches the action. See `StatusItemClick`.
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemPressed(_:))
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem.button?.setAccessibilityHelp("Shows or hides the panel. Opens the menu with a right click or Control-click.")
        statusItem.button?.setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: "Show or Hide the Panel") { [weak self] in
                self?.statusItemToggle()
                return true
            },
            NSAccessibilityCustomAction(name: "Show Menu") { [weak self] in
                guard let self else { return false }
                statusItem.showMenu(statusMenu)
                return true
            },
        ])
        updateStatusIcon()

        summonTrigger = SummonTriggerController(registrar: CarbonHotKey { [weak self] in self?.summonShortcutPressed() })
        summonTrigger.onChange = { [weak self] in self?.updateStatusIcon() }
        if let problem = summonTrigger.start() {
            problems.record("Shortcut", problem)
        }
        updateStatusIcon()
        if quickActionsMove == .moved { log.notice("Renamed the actions folder to quick-actions") }
        if let problem = quickActionsMove.problem {
            log.notice("\(problem, privacy: .public)")
            problems.record("Quick actions", problem)
        }
        if modelAccess == .gateway {
            log.notice("Models through inference-gateway at \(InferenceGateway.address(), privacy: .public). No sign-in in this build.")
        } else {
            log.notice("Sign-in kept in \(secretStorage.status.place, privacy: .public). \(secretStorage.status.explanation, privacy: .public)")
        }
        if case .failed = secretStorage.status.migration {
            problems.record("Sign-in", secretStorage.status.explanation)
        }
        let unopenedThreads = runtimes.compactMap { runtime in runtime.parts.threadError.map { (runtime, $0) } }
        for (_, error) in unopenedThreads {
            problems.record("Startup", "Could not open the thread: \(error.localizedDescription)")
        }
        let updater = AppUpdater { [weak self] in self?.relaunchActivity() ?? .init() }
        self.updater = updater
        // The panel menu's Check for Updates runs the same check as the menu bar menu's, and
        // like it is there only in a build with a feed. The incognito window's menu has none.
        if updater.isAvailable {
            let updateCheck = PanelPlacement.UpdateCheck(
                canCheck: { updater.canCheck },
                check: { [weak self] in self?.checkForUpdates() })
            panel?.placement.updateCheck = updateCheck
            // Every chat window's menu has it, including one made later.
            for chat in chats?.panels.values.map({ $0 }) ?? [] { chat.placement.updateCheck = updateCheck }
            chats?.configure = { $0.placement.updateCheck = updateCheck }
        }
        settings = SettingsWindowController(
            account: account, roster: roster, prompt: mainPrompt, usageLog: usageLog,
            tools: mainRuntime?.tools ?? sharedTools, history: mainRuntime?.thread,
            historySource: { [weak agents] in agents?.defaultThread }, agents: agents, problems: problems,
            signInStatus: { await authenticator?.status() },
            secretStorage: secretStorage.status,
            summonTrigger: summonTrigger, mcp: mcp, webSearch: webSearch, updater: updater)
        log.notice("Hotkey \(self.summonTrigger.displayName ?? "none", privacy: .public) registered: \(self.summonTrigger.isRegistered, privacy: .public). Status item button: \(self.statusItem.button != nil, privacy: .public)")

        Task { await account.start() }
        for runtime in runtimes {
            Task { await runtime.session.start() }
        }
        if mainRuntime == nil {
            Task { await mainSession.start() }
        }
        Task { await mcp.start() }

        // For checking the panel without pressing the hotkey, such as from a script.
        if CommandLine.arguments.contains("--summon-at-launch") {
            panel?.summon()
        }

        for (runtime, error) in unopenedThreads {
            let alert = NSAlert()
            alert.messageText = runtimes.count == 1
                ? "mac-os-agent could not open its thread"
                : "mac-os-agent could not open \(runtime.definition.name)'s thread"
            alert.informativeText = "\(runtime.folder.threadFile.path)\n\(error.localizedDescription)"
            NSApp.activate()
            alert.runModal()
        }
    }

    /// With chat windows, the default agent's stands in for the panel, so it follows the
    /// default as Settings adds, deletes, or picks agents. With no agents there is none.
    private func followDefaultChat() {
        guard let chats else { return }
        panel = roster.defaultAgent.flatMap { chats.panel(for: $0.id) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        summonTrigger?.stop()
        // Waits up to a second for the servers to exit, then kills what is left, so none
        // outlives the app.
        MCPServerProcess.stopAll()
    }

    /// The summon shortcut: the panel, or with the launcher experiment on, the launcher. The
    /// switch is read at each press, so turning it on or off takes effect at the next one. With
    /// named agents on, always the launcher, since agents are reached from it.
    private func summonShortcutPressed() {
        guard namedAgents || Experiment.launcherWithStackedPanels.isOn() else {
            launcher?.hide()
            panel?.toggle()
            return
        }
        launcherPanel().toggle()
    }

    /// A click on the menu bar icon: the panel, or with named agents on, the default agent's
    /// chat. With named agents on and no agents, there is no chat, so it shows the launcher.
    private func statusItemToggle() {
        // With the drawer, the icon shows or hides whichever agent's chat the window has.
        if let chats, chats.mode == .drawer, let id = chats.shownID, let shown = chats.panel(for: id) {
            shown.toggle()
            return
        }
        if let panel {
            panel.toggle()
        } else {
            launcherPanel().toggle()
        }
    }

    // MARK: - Reaching an agent

    /// Brings an agent's chat window forward. For the launcher's agent rows and the menu's
    /// agents. False without named agents on, or with no such agent.
    @discardableResult
    func showChat(agentID: String) -> Bool {
        chats?.showChat(agentID: agentID) ?? false
    }

    /// Sends text to an agent and brings its chat forward, since sending always does. False
    /// without named agents on, or with no such agent.
    @discardableResult
    func send(_ text: String, toAgent agentID: String) -> Bool {
        chats?.send(text, toAgent: agentID) ?? false
    }

    /// The launcher's Ask the Agent: the default agent's chat with named agents on, and the
    /// main panel otherwise.
    private func askFromLauncher(_ text: String) {
        if namedAgents, let id = roster.defaultAgent?.id, send(text, toAgent: id) { return }
        mainSession.sendFromLauncher(text)
    }

    private func launcherPanel() -> LauncherPanel {
        if let launcher { return launcher }
        let model = LauncherModel(instantActions: mainSession.instantActions, applications: SystemLauncherApplications())
        model.takeInstant = { [weak self] candidate, typed in self?.mainSession.performFromLauncher(candidate, typed: typed) }
        model.askAgent = { [weak self] text in self?.askFromLauncher(text) }
        // With named agents on, the agents are contacts in the launcher: their rows, their
        // levels, and where a request that matches nothing goes.
        if namedAgents, let chats {
            model.agentActions = chats
        }
        let launcher = LauncherPanel(model: model)
        self.launcher = launcher
        return launcher
    }

    /// Settings at Agents: the agent's pane, or the list for nil, as for adding one.
    private func showAgentsSettings(agentID: String?) {
        settings.show(.agents)
        settings.models.agents.showInStack(agentID.map { [$0] } ?? [])
    }

    /// Every session there is now: each agent's, the main panel's when it has no agent, then
    /// the incognito window's when it is open.
    private var allSessions: [AgentSession] {
        var sessions = runtimes.map(\.session)
        if mainRuntime == nil, let mainSession { sessions.append(mainSession) }
        if let incognitoSession = incognito?.session { sessions.append(incognitoSession) }
        return sessions
    }

    /// The icon shows a task running, or waiting for a go-ahead, in any window.
    private func updateStatusIcon() {
        let symbol: String
        let description: String
        let sessions = allSessions
        let name = AppName.display()
        if sessions.contains(where: { $0.pendingConfirmation != nil }) {
            symbol = "hand.raised.fill"
            description = "\(name) is waiting for your go-ahead"
        } else if sessions.contains(where: \.isRunning) {
            symbol = "sparkle.magnifyingglass"
            description = "\(name) is working"
        } else {
            symbol = "sparkle"
            description = name
        }
        // With named agents on, a dot while any agent has replies the owner has not seen.
        let unread = namedAgents && runtimes.contains { $0.session.unreadReplies.count > 0 }
        statusItem.button?.image = StatusIcon.image(symbol: symbol, description: description, unread: unread)
        // The tooltip names the shortcut, read when the pointer rests on the icon.
        statusItem.button?.toolTip = summonTrigger?.displayName.map { "\(description)\n\($0) shows or hides the panel" } ?? description
        // A task ending, a go-ahead answered, or the incognito window closing can be what an
        // update that is ready was waiting for.
        updater?.installPendingUpdate()
    }

    /// What a relaunch into an update would cut off, in any window.
    private func relaunchActivity() -> AppUpdates.Activity {
        let sessions = allSessions
        return AppUpdates.Activity(
            taskRunning: sessions.contains { $0.isRunning },
            waitingForGoAhead: sessions.contains { $0.pendingConfirmation != nil },
            queuedMessages: sessions.contains { !$0.queue.isEmpty },
            incognitoConversation: incognito?.session?.transcript.rows.contains { !$0.isEpisodeStart } == true)
    }

    // MARK: - Menu

    @objc private func statusItemPressed(_ sender: Any?) {
        switch StatusItemClick.action(for: NSApp.currentEvent) {
        case .togglePanel: statusItemToggle()
        case .showMenu: statusItem.showMenu(statusMenu)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        // For the next time it opens. The menu draws with the list as last read.
        Task { [localModels] in await localModels.refresh() }
        menu.removeAllItems()
        if namedAgents, let chats {
            buildNamedAgentsMenu(menu, chats: chats)
            return
        }

        // The panel's presented state, not whether its window is on screen, so during a slide
        // out the item already says Show and brings it back.
        let open = NSMenuItem(
            title: panel == nil ? "Show Launcher" : panel?.menuItemHides == true ? "Hide \(AppName.display())" : "Show \(AppName.display())",
            action: #selector(togglePanel), keyEquivalent: "")
        if let chord = summonTrigger.trigger?.keyChord {
            open.keyEquivalent = chord.menuKeyEquivalent(keys: summonTrigger.keys())
            open.keyEquivalentModifierMask = chord.eventModifierFlags
        }
        open.target = self
        menu.addItem(open)
        if let name = summonTrigger.displayName, !summonTrigger.isRegistered {
            menu.addItem(disabledItem("\(name) is taken by another app"))
        }
        for runtime in runtimes where runtime.session.isRunning {
            // With one agent the item reads as it always has. With more, it names the agent.
            let stop = item(
                runtimes.count == 1 ? "Stop the Current Task" : "Stop \(roster.agent(runtime.definition.id)?.name ?? runtime.definition.name)'s Task",
                #selector(stopTask(_:)))
            stop.representedObject = runtime.definition.id
            menu.addItem(stop)
        }
        if incognito.session?.isRunning == true {
            menu.addItem(item("Stop the Incognito Task", #selector(stopIncognitoTask)))
        }
        menu.addItem(item(incognito.isOpen ? "Show Incognito Window" : "Open Incognito Window", #selector(openIncognito)))
        menu.addItem(.separator())

        switch account.access == .gateway ? nil : account.signInState {
        case nil:
            menu.addItem(disabledItem("Models through inference-gateway"))
        case .signedIn:
            menu.addItem(disabledItem("Signed in with ChatGPT"))
            menu.addItem(item("Sign Out", #selector(signOut)))
        case .signingIn:
            menu.addItem(disabledItem("Waiting for the browser…"))
            menu.addItem(item("Cancel Sign-in", #selector(cancelSignIn)))
        case .signedOut:
            menu.addItem(item("Sign in with ChatGPT…", #selector(signIn)))
        }

        // The default agent's model. With no agents there is none to choose, so the item is
        // left out.
        if let current = roster.defaultAgent?.model {
            menu.addItem(modelMenuItem(current: current))
        }

        menu.addItem(.separator())
        let settingsItem = item("Settings…", #selector(openSettings(_:)))
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
        menu.addItem(item("Show Thread in Finder", #selector(showThread)))
        // Only a release build has a feed. A development build never updates itself, so it
        // has no item.
        if updater.isAvailable {
            menu.addItem(updater.canCheck
                ? item(AppUpdater.checkTitle, #selector(checkForUpdates))
                : disabledItem(AppUpdater.checkTitle))
        }
        menu.addItem(NSMenuItem(title: "Quit \(AppName.display())", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    /// The menu with named agents on: the launcher first, then the agents, then the app's own
    /// items. Built each time it opens, so the agents' unread counts and working dots are
    /// current. The Model submenu and Show Thread in Finder are left out, since each agent has
    /// its own model and thread, set and seen in Settings › Agents.
    private func buildNamedAgentsMenu(_ menu: NSMenu, chats: AgentChats) {
        let launcherItem = item("Show Launcher", #selector(showLauncher))
        if let chord = summonTrigger.trigger?.keyChord {
            launcherItem.keyEquivalent = chord.menuKeyEquivalent(keys: summonTrigger.keys())
            launcherItem.keyEquivalentModifierMask = chord.eventModifierFlags
        }
        menu.addItem(launcherItem)
        if let name = summonTrigger.displayName, !summonTrigger.isRegistered {
            menu.addItem(disabledItem("\(name) is taken by another app"))
        }

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Agents"))
        let agents = AppMenuAgentItem.items(chats.launcherAgents())
        for agent in agents {
            let entry = item(agent.title, #selector(showAgentChat(_:)))
            entry.subtitle = agent.subtitle.isEmpty ? nil : agent.subtitle
            entry.representedObject = agent.id
            if let key = agent.keyEquivalent {
                entry.keyEquivalent = key
                entry.keyEquivalentModifierMask = .command
            }
            switch agent.mark {
            case .unread(let count): entry.badge = NSMenuItemBadge(count: count)
            case .working: entry.badge = NSMenuItemBadge(string: "●")
            case .none: break
            }
            menu.addItem(entry)
        }
        if agents.isEmpty {
            menu.addItem(item("Add an Agent…", #selector(addAgentFromMenu)))
        }

        // A task that runs, in any window, can be stopped from here.
        let stops = runtimes.filter(\.session.isRunning)
        if !stops.isEmpty || incognito.session?.isRunning == true { menu.addItem(.separator()) }
        for runtime in stops {
            let stop = item("Stop \(roster.agent(runtime.definition.id)?.name ?? runtime.definition.name)'s Task", #selector(stopTask(_:)))
            stop.representedObject = runtime.definition.id
            menu.addItem(stop)
        }
        if incognito.session?.isRunning == true {
            menu.addItem(item("Stop the Incognito Task", #selector(stopIncognitoTask)))
        }

        menu.addItem(.separator())
        menu.addItem(item(incognito.isOpen ? "Show Incognito Window" : "Open Incognito Window", #selector(openIncognito)))
        switch account.access == .gateway ? nil : account.signInState {
        case nil:
            menu.addItem(disabledItem("Models through inference-gateway"))
        case .signedIn:
            menu.addItem(disabledItem("Signed in with ChatGPT"))
            menu.addItem(item("Sign Out", #selector(signOut)))
        case .signingIn:
            menu.addItem(disabledItem("Waiting for the browser…"))
            menu.addItem(item("Cancel Sign-in", #selector(cancelSignIn)))
        case .signedOut:
            menu.addItem(item("Sign in with ChatGPT…", #selector(signIn)))
        }

        menu.addItem(.separator())
        let settingsItem = item("Settings…", #selector(openSettings(_:)))
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
        if updater.isAvailable {
            menu.addItem(updater.canCheck
                ? item(AppUpdater.checkTitle, #selector(checkForUpdates))
                : disabledItem(AppUpdater.checkTitle))
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit \(AppName.display())", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func showLauncher() { launcherPanel().toggle() }

    @objc private func showAgentChat(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        showChat(agentID: id)
    }

    @objc private func addAgentFromMenu() { showAgentsSettings(agentID: nil) }

    /// The Model submenu, over the default agent's model: the account's models, then Ollama's.
    private func modelMenuItem(current: String) -> NSMenuItem {
        let modelItem = NSMenuItem(title: "Model", action: nil, keyEquivalent: "")
        let models = NSMenu()
        let choices = account.modelChoices(current: current)
        for model in choices.models where model.id != current || !choices.currentIsUnlisted {
            let entry = item(model.name, #selector(chooseModel(_:)))
            entry.representedObject = model.id
            entry.state = model.id == current ? .on : .off
            models.addItem(entry)
        }
        if choices.currentIsUnlisted {
            let custom = disabledItem("\(choices.models.last?.name ?? current), not in your account's list")
            custom.state = .on
            models.addItem(custom)
        }
        var listed = choices.models.map(\.id)
        models.addItem(.separator())
        let local = localModels.models
        if local.isEmpty { models.addItem(disabledItem("No models in Ollama")) }
        for name in local {
            let id = Ollama.modelID(name)
            let entry = item(Ollama.displayName(name), #selector(chooseModel(_:)))
            entry.representedObject = id
            entry.state = id == current ? .on : .off
            models.addItem(entry)
            listed.append(id)
        }
        if !listed.contains(current) {
            let custom = disabledItem(current)
            custom.state = .on
            models.addItem(custom)
        }
        modelItem.submenu = models
        return modelItem
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    /// From the menu, which takes keyboard focus while it is open, so the panel is never key
    /// here: a presented panel hides and a hidden one, or one sliding out, shows.
    @objc private func togglePanel() {
        if let panel {
            panel.toggleFromMenu()
        } else {
            launcherPanel().toggle()
        }
    }
    @objc func openSettings(_ sender: Any?) { settings.show() }
    @objc private func stopTask(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        runtimes.first { $0.definition.id == id }?.session.stop()
    }

    @objc private func stopIncognitoTask() { incognito.session?.stop() }

    /// Opens the incognito window beside the main panel, or brings it forward. The main panel
    /// stays as it is.
    @objc private func openIncognito() {
        incognito.open()
    }
    @objc private func checkForUpdates() { updater.checkForUpdates() }
    @objc private func signIn() { account.signIn() }
    @objc private func cancelSignIn() { account.cancelSignIn() }
    @objc private func signOut() { account.signOut() }

    @objc private func chooseModel(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        guard let agent = roster.defaultAgent else { return }
        roster.setModel(id, for: agent.id)
    }

    @objc private func showThread() {
        let file = (agents.defaultRuntime?.folder ?? AgentFolder.first).threadFile
        if FileManager.default.fileExists(atPath: file.path) {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } else {
            NSWorkspace.shared.open(AgentPaths.applicationSupport)
        }
    }
}
