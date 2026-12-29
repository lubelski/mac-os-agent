import AppKit
import Carbon.HIToolbox
import MacOSAgentCore
import Observation
import SwiftUI

// The sections, `SettingsSection`, are in the core library, beside the search over them
// (`SettingsSearch`). A new section's view goes in `SettingsSectionContent` below.

/// Which section is showing. It is kept in the preferences, so the window opens where it was left.
@MainActor
@Observable
final class SettingsNavigation {
    static let key = "SettingsSelectedSection"

    var section: SettingsSection {
        didSet {
            defaults.set(section.rawValue, forKey: Self.key)
            didChange?(section)
        }
    }

    /// The whole window as one pane stack: the section list, the section, and the section's own
    /// levels. Kept here so it lasts while the window is open. See `SettingsPaneStack` and
    /// `SettingsOneStackView`.
    let stack = PaneStackState()

    /// Called after the section changes, so the window can title itself with it.
    @ObservationIgnored var didChange: ((SettingsSection) -> Void)?

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        section = Self.section(remembered: defaults.string(forKey: Self.key))
        stack.path = SettingsPaneStack.path(section: section.rawValue)
    }

    /// The sections the list shows, in order.
    var sections: [SettingsSection] { SettingsSection.allCases }

    /// The section a remembered name opens at: Skills & Quick Actions, which became one
    /// section, at it, Instructions and Memory, which became part of each agent's pane, at
    /// Agents, and any other name the list does not have at General.
    static func section(remembered name: String?) -> SettingsSection {
        if let name, let section = SettingsSection.named(name) { return section }
        return ["instructions", "memory"].contains(name) ? .agents : .general
    }
}

/// What the Settings window shows, one model per section that keeps state.
@MainActor
struct SettingsModels {
    /// The app's sign-in and the account's models, for Inference.
    let account: ModelAccount
    /// The agents. General's model is the default agent's.
    let roster: AgentRoster
    let shortcut: ShortcutRecorderModel
    let navigation: SettingsNavigation
    /// The default agent's instructions as Debugging shows them.
    let instructions: InstructionsSettingsModel
    let skills: SkillsSettingsModel
    let quickActions: QuickActionsSettingsModel
    /// The one list over both, which Settings shows.
    let skillsAndQuickActions: SkillsAndQuickActionsModel
    let tools: ToolsSettingsModel
    let mcpServers: MCPServersSettingsModel
    let history: HistorySettingsModel
    /// Settings, Agents, with the "Named agents" experiment on.
    let agents: AgentsSettingsModel
    let debugging: DebuggingSettingsModel
    let webSearch: WebSearchSettingsModel
    let updater: AppUpdater
    /// The models Ollama serves on this Mac, read again each time Inference shows. The app
    /// passes its own list, which it reads at launch and when the menu opens.
    let localModels: @Sendable () async -> [String]
    /// The search at the top of the section list.
    let search: SettingsSearchModel
}

/// A section's view, as the pane over the section list. Tools and History are stacks of their
/// own levels, which `SettingsOneStackView` draws, so they have none here.
struct SettingsSectionContent: View {
    let section: SettingsSection
    let models: SettingsModels

    var body: some View {
        switch section {
        case .general:
            GeneralSettingsView(shortcut: models.shortcut, updater: models.updater)
        case .inference:
            InferenceSettingsView(account: models.account, localModels: models.localModels) {
                models.navigation.section = .agents
            }
        case .coreTools:
            CoreToolsSettingsView(webSearch: models.webSearch, tools: models.tools)
        case .appearance:
            AppearanceSettingsView(model: ThemeModel.shared)
        case .skillsAndQuickActions:
            SkillsAndQuickActionsView(model: models.skillsAndQuickActions)
        case .tools, .history, .agents:
            EmptyView()
        case .mcpServers:
            MCPServersSettingsView(model: models.mcpServers, tools: models.tools)
        case .behaviors:
            BehaviorsSettingsView()
        case .experiments:
            ExperimentsSettingsView()
        case .debugging:
            DebuggingSettingsView(model: models.debugging, instructions: models.instructions)
        }
    }
}

/// The Settings window: one SwiftUI pane stack, the section list under the chosen section,
/// hosted in an AppKit window. The app has no SwiftUI `App`, so it cannot use the `Settings`
/// scene.
///
/// The window keeps one size whichever section is showing. The owner can resize it, and its
/// size and position are remembered.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let defaultSize = NSSize(width: 900, height: 620)
    /// 440 points wide at its narrowest, the width the themed panel shared with it before the
    /// panel was removed.
    static let minimumSize = NSSize(width: 440, height: 480)
    static let frameName = "SettingsWindow"

    let models: SettingsModels
    let titleBar = SettingsTitleBar()
    private var hasBeenShown = false

    /// - Parameters:
    ///   - remembersFrame: False for previews, so they never write the owner's saved frame.
    ///   - historySource: The thread History shows, read each time it reads the thread, so it
    ///     follows the default agent. Nil keeps `history`.
    ///   - agents: What Settings, Agents changes. Nil changes only the roster, as a preview does.
    init(
        account: ModelAccount, roster: AgentRoster, prompt: AgentPrompt, usageLog: UsageLog, tools: ToolRegistry,
        history: ThreadStore?, historyImages: any ImageStorage = ImageFolder(),
        historySource: (@MainActor () -> ThreadStore?)? = nil, agents: (any AgentsControl)? = nil,
        problems: ProblemLog, signInStatus: @escaping @Sendable () async -> SignInStatus?,
        secretStorage: SecretStorage.Status? = nil,
        summonTrigger: SummonTriggerController, agentShortcuts: AgentShortcutsController? = nil,
        defaults: UserDefaults = .standard, remembersFrame: Bool = true,
        privacyAccess: any PrivacyAccessGate = EventKitStore.shared,
        quickActions: QuickActionLibrary = QuickActionLibrary(),
        mcp: MCPServerPool = .empty,
        webSearch: WebSearchContext = WebSearchContext(launched: .off, key: nil),
        updater: AppUpdater = .unavailable(),
        localModels: @escaping @Sendable () async -> [String] = { [] }
    ) {
        let navigation = SettingsNavigation(defaults: defaults)
        let skills = SkillsSettingsModel(library: prompt.skills)
        let quickActionsModel = QuickActionsSettingsModel(library: quickActions, tools: tools.definitions, summaries: tools.summaries)
        models = SettingsModels(
            account: account,
            roster: roster,
            shortcut: ShortcutRecorderModel(controller: summonTrigger),
            navigation: navigation,
            instructions: InstructionsSettingsModel(prompt: prompt),
            skills: skills,
            quickActions: quickActionsModel,
            skillsAndQuickActions: SkillsAndQuickActionsModel(skills: skills, quickActions: quickActionsModel),
            tools: ToolsSettingsModel(registry: tools, access: privacyAccess, mcpSettings: mcp.settings),
            mcpServers: MCPServersSettingsModel(pool: mcp),
            history: HistorySettingsModel(
                history: history, images: historyImages, summaries: tools.summaries.showingDisplayNames(savedNames: mcp.settings),
                source: historySource),
            agents: AgentsSettingsModel(
                control: agents ?? RosterOnlyAgents(roster: roster, dataFolder: AgentPaths.applicationSupport), account: account,
                // Without the app's, as in previews and tests, hotkeys that never register.
                shortcuts: agentShortcuts ?? Self.standInAgentShortcuts(roster: roster, launcher: summonTrigger)),
            debugging: DebuggingSettingsModel(
                prompt: prompt, usageLog: usageLog, tools: tools, problems: problems,
                signInStatus: signInStatus, secretStorage: secretStorage, modelAccess: account.access,
                model: { roster.defaultAgent?.model ?? "none" },
                threadFile: { AgentFolder(agentID: roster.defaultAgent?.id ?? AgentDefinition.firstID).threadFile },
                webSearch: webSearch, defaults: defaults),
            webSearch: WebSearchSettingsModel(context: webSearch),
            updater: updater,
            localModels: localModels,
            search: SettingsSearchModel())
        models.search.connect(models)

        let root = SettingsOneStackView(models: models, navigation: models.navigation)
            .defaultAppStorage(defaults)
        let hosting = NSHostingController(rootView: root)
        // The window keeps its own size, so switching sections never resizes it.
        hosting.sizingOptions = []
        // The window's title and title bar are set below, not by SwiftUI.
        hosting.sceneBridgingOptions = []

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        // A title bar across the whole window, above the stack, with a hairline
        // under it. The content starts below it. The system draws a window's own title at the
        // leading edge, so the title is hidden and the toolbar's one centered item says it.
        window.titleVisibility = .hidden
        window.toolbar = titleBar.toolbar
        window.toolbarStyle = .unifiedCompact
        window.titlebarSeparatorStyle = .line
        window.contentViewController = hosting
        window.setContentSize(Self.defaultSize)
        window.contentMinSize = Self.minimumSize
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenNone]
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        showTitle(of: models.navigation.section)
        models.navigation.didChange = { [weak self] in self?.showTitle(of: $0) }
        models.agents.presentAddBundle = { [weak self] agentID in
            guard let self, let window = self.window else { return }
            let holder = SheetHolder()
            let sheet = AddBundleSheetWindow.make(agentID: agentID, model: models.agents) { [weak window] in
                if let sheet = holder.sheet { window?.endSheet(sheet) }
            }
            holder.sheet = sheet
            window.beginSheet(sheet)
        }
        models.agents.confirmDeletion = { [weak self] deletion, delete in
            guard let window = self?.window else { return }
            AgentDeletionAlert.make(deletion).beginSheetModal(for: window) { response in
                if response == AgentDeletionAlert.deleteResponse { delete() }
            }
        }
        if remembersFrame {
            hasBeenShown = window.setFrameUsingName(Self.frameName)
            Self.raiseToMinimum(window)
            window.setFrameAutosaveName(Self.frameName)
        }
    }

    /// Agents' shortcuts for a window with no app around it, as in previews and tests: each
    /// "registers" with a stand-in that holds nothing, so it never takes the installed app's.
    static func standInAgentShortcuts(
        roster: AgentRoster, launcher: SummonTriggerController, taken: Set<KeyChord> = []
    ) -> AgentShortcutsController {
        let controller = AgentShortcutsController(
            roster: roster, launcher: launcher, keys: launcher.keys, systemShortcuts: { [] },
            makeRegistrar: { _, _ in
                let hotKey = StandInHotKey()
                hotKey.taken = taken
                return hotKey
            })
        controller.start()
        return controller
    }

    /// A remembered frame smaller than the minimum, such as one saved before the minimum was
    /// raised, opens at the minimum instead. Restoring a frame does not apply the minimum by
    /// itself. The top left corner stays where it was.
    static func raiseToMinimum(_ window: NSWindow) {
        let content = window.contentRect(forFrameRect: window.frame)
        let size = NSSize(width: max(content.width, minimumSize.width), height: max(content.height, minimumSize.height))
        guard size != content.size else { return }
        let top = window.frame.maxY
        window.setContentSize(size)
        window.setFrameTopLeftPoint(NSPoint(x: window.frame.minX, y: top))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Titles the window with the section's name.
    private func showTitle(of section: SettingsSection) {
        window?.title = section.title
        titleBar.title = section.title
    }

    /// Shows the window in front of everything and gives it focus. The release has no Dock icon,
    /// so it has to activate itself first or the window would open behind the frontmost app.
    /// A preview passes `takeFocus: false`, so it never takes the keyboard from the owner.
    func show(_ section: SettingsSection? = nil, takeFocus: Bool = true) {
        if let section { models.navigation.section = section }
        guard let window else { return }
        // The list of skills and quick actions shows both kinds each time the window opens.
        if !window.isVisible { models.skillsAndQuickActions.showAll() }
        if !hasBeenShown {
            window.center()
            hasBeenShown = true
        }
        if takeFocus {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
        window.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        models.shortcut.cancel()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // The agent can write skills and the person can edit files in Finder while the window
        // is closed, so read them again whenever it comes forward.
        models.skillsAndQuickActions.reload()
        models.instructions.reloadIfUnchanged()
        models.debugging.reload()
        models.history.reload()
        models.agents.reload()
        models.tools.reloadAccess()
        Task { await models.mcpServers.reload() }
    }
}

/// Holds a sheet's window for the button inside it that ends it.
@MainActor
private final class SheetHolder {
    weak var sheet: NSWindow?
}

/// The Settings window's title bar: a compact toolbar with nothing in it but the title, centered
/// on the whole window, and at the right a development build's mark. The window's
/// own title stays set, for the Window menu and VoiceOver.
@MainActor
final class SettingsTitleBar: NSObject, NSToolbarDelegate {
    static let titleItem = NSToolbarItem.Identifier("SettingsTitle")
    static let developmentItem = NSToolbarItem.Identifier("SettingsDevelopmentMark")

    let toolbar = NSToolbar(identifier: "Settings")
    let label = NSTextField(labelWithString: "")

    var title: String {
        get { label.stringValue }
        set { label.stringValue = newValue }
    }

    override init() {
        super.init()
        // The font the system uses for a window's title.
        label.font = .titleBarFont(ofSize: 0)
        label.textColor = .windowFrameTextColor
        label.lineBreakMode = .byTruncatingTail
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.centeredItemIdentifiers = [Self.titleItem]
    }

    private var items: [NSToolbarItem.Identifier] {
        AppBuild.shown == .development ? [Self.titleItem, .flexibleSpace, Self.developmentItem] : [Self.titleItem]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { items }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { items }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.view = identifier == Self.developmentItem ? NSHostingView(rootView: DevelopmentMark().padding(.trailing, 8)) : label
        item.isBordered = false
        item.visibilityPriority = .high
        return item
    }
}

/// The Settings window with stand-in data, for screenshots. `--preview-settings <section>`
/// shows it, and `--preview-item <name>` selects a skill or tool in that section.
@MainActor
enum SettingsPreview {
    private static var controller: SettingsWindowController?

    /// - Parameter formerFilter: The kind filter a former section's name stands for, such as
    ///   Quick Actions for `--preview-settings actions`.
    static func show(_ section: SettingsSection, item: String?, formerFilter: SkillsAndQuickActionsFilter? = nil) {
        // The names General took before the sign-in and web search moved out of it still show
        // them, in the section that holds them now.
        var section = section
        if section == .general, item == "gateway" { section = .inference }
        if section == .general, item?.hasPrefix("brave") == true { section = .coreTools }
        // `search-<text>` shows the search with that text typed, its results in the section
        // list's place, in any section but History, whose own search it is. `reveal-<anchor>`
        // shows the setting at that anchor marked, as a result opening it leaves it.
        var item = item
        var searchText: String?
        var revealAnchor: String?
        if let word = item, section != .history, word.hasPrefix(searchPrefix) {
            searchText = String(word.dropFirst(searchPrefix.count)).replacingOccurrences(of: "_", with: " ")
            item = nil
        } else if let word = item, word.hasPrefix(revealPrefix) {
            revealAnchor = String(word.dropFirst(revealPrefix.count))
            item = nil
        }
        // `--preview-item gateway` in Inference or Debugging shows a run with
        // `--inference-gateway`, which reaches its models through it and has no sign-in.
        let modelAccess: ModelAccess = item == "gateway" && [.inference, .debugging].contains(section) ? .gateway : .signIn
        let account = ModelAccount(access: modelAccess, signedIn: true)
        // Preferences of their own, so the model picker never reads or writes the real setting.
        let defaults = UserDefaults(suiteName: "dev.lubelski.mac-os-agent.preview") ?? .standard
        // The experiments a preview shows on: the ones `--preview-experiment` names. The rest
        // are off, whatever an earlier preview left.
        let agentWords = section == .agents ? paneStackWords(item ?? "") : []
        for experiment in Experiment.allCases {
            experiment.set(previewExperiments.contains(experiment), defaults)
        }
        // For Agents, Mac, Bob, and Jane, or only Mac for `one`. Otherwise the first agent on
        // the preview preferences' model. Held in memory only.
        let roster = section == .agents
            ? standInAgents(only: agentWords.contains("one"), defaults: defaults)
            : AgentRoster.inMemory([AgentEntry(.first, model: ModelSetting.current(defaults))])
        let agentsFolder = FileManager.default.temporaryDirectory
            .appending(path: "mac-os-agent-preview-agents-\(UUID().uuidString)", directoryHint: .isDirectory)
        writeStandInAgentFiles(roster, in: agentsFolder)
        // Skills & Quick Actions shows stand-in skill folders and quick action files in
        // temporary folders, never the real ones, beside the skills that are part of the app.
        // `empty` leaves the quick actions out.
        let listWords = section == .skillsAndQuickActions ? SkillsAndQuickActionsPreview.words(item) : nil
        let prompt = section == .skillsAndQuickActions
            ? AgentPrompt(skills: standInSkills(), memories: MemoryLibrary())
            : AgentPrompt(memories: MemoryLibrary())
        let quickActions = listWords.map { SkillsAndQuickActionsPreview.standInQuickActions(empty: $0.empty) } ?? QuickActionLibrary()
        let problems = ProblemLog()
        problems.record(
            "Request", "OpenAI API error (429): The usage limit for this plan was reached. Try again in 12 minutes.",
            date: Date().addingTimeInterval(-40 * 60))
        let (history, historyImages) = standInHistory()
        // A stand-in hotkey that never registers, so a preview cannot take the installed app's.
        let hotKey = StandInHotKey()
        let summonTrigger = SettingsPreview.summonTrigger(hotKey: hotKey, defaults: defaults, state: section == .general ? item : nil)
        let webSearch = SettingsPreview.webSearch(defaults: defaults, state: section == .coreTools ? item : nil)
        // A preview of MCP Servers, or of an MCP tool, has the stand-in servers. Other previews
        // have none.
        // A Tools item is dot-separated words, any of which may name a tool.
        let toolWords = section == .tools ? Set((item ?? "").split(separator: ".").map(String.init)) : []
        let showsMCP = section == .mcpServers || (section == .tools && item?.contains(MCPToolNaming.separator) == true)
        let mcp = showsMCP ? standInMCPServers() : .empty
        let controller = SettingsWindowController(
            account: account, roster: roster, prompt: prompt, usageLog: UsageLog(),
            tools: ToolRegistry(
                builtIn: BuiltInTools.make(
                    skills: prompt.skills, history: history,
                    taskLinks: SetLinksTool(store: TaskLinkStore(fileURL: URL(filePath: "/dev/null"))),
                    onDemandGroups: [SettingsToolGroup.make(access: AppSettingsAccess(
                        serversFile: URL(filePath: "/dev/null"), mcp: mcp, toolsInThisRun: [:], defaults: defaults))]),
                additional: mcp.makeTools()
            ).addingRunScript(),
            history: history,
            historyImages: historyImages,
            agents: RosterOnlyAgents(roster: roster, dataFolder: agentsFolder, bundleCatalog: standInBundleCatalog(defaults: defaults)),
            problems: problems,
            signInStatus: {
                SignInStatus(
                    isSignedIn: true, accessTokenExpires: Date().addingTimeInterval(52 * 60),
                    lastTokenDate: Date().addingTimeInterval(-8 * 60))
            },
            // A stand-in. A preview decides nothing about the real store and never opens the Keychain.
            secretStorage: SecretStorage.Status(location: .file, reason: .anotherDataFolder, migration: nil),
            summonTrigger: summonTrigger,
            // `taken` makes the open agent's default fail as if another app held it.
            agentShortcuts: SettingsWindowController.standInAgentShortcuts(
                roster: roster, launcher: summonTrigger,
                taken: agentWords.contains("taken") ? Set(AgentShortcuts.defaultChords) : []),
            defaults: defaults, remembersFrame: false,
            privacyAccess: StandInPrivacyAccess(), quickActions: quickActions, mcp: mcp,
            webSearch: webSearch,
            localModels: { ["inkling-2-mini:latest", "sample-coder:7b"] })
        self.controller = controller
        if let searchText { controller.models.search.showPreviewSearch(searchText) }
        if let revealAnchor,
           let entry = SettingsSearchEntry.fixed.first(where: { $0.section == section && $0.anchor == revealAnchor })
        {
            controller.models.search.showPreviewReveal(entry)
        }
        if let listWords {
            listWords.show(in: controller.models.skillsAndQuickActions, formerFilter: formerFilter)
        }
        if section == .general, let item {
            showShortcut(item, in: controller.models.shortcut)
        } else if let item {
            if section == .history { showHistoryPaneStack(item, in: controller) }
            if section == .agents {
                controller.models.agents.showInStack(agentWords)
                // `keyboard` scrolls the agent's pane to its shortcut, and `conflict` records
                // the first agent's chord there, which is refused.
                if agentWords.contains("keyboard") || agentWords.contains("conflict") || agentWords.contains("taken") {
                    controller.models.agents.previewScrollTarget = AgentPane.keyboardID
                }
                if agentWords.contains("conflict"),
                   case .agent(let agent)? = AgentsPaneStack.pane(at: 1, of: controller.models.agents.stack.path, agents: roster.agents),
                   let recorder = controller.models.agents.shortcutRecorder(for: agent.id),
                   let chord = AgentShortcuts.defaultChord(at: 0)
                {
                    recorder.startRecording()
                    recorder.record(chord)
                }
            }
            if section == .tools { showPaneStack(item, in: controller) }
            if section == .mcpServers {
                // `example.tools.narrow` selects example, shows its Tools tab, and shrinks the
                // window to its minimum size.
                controller.models.mcpServers.showPreviewItem(item)
                if item.split(separator: ".").dropFirst().contains("narrow") {
                    controller.window?.setContentSize(SettingsWindowController.minimumSize)
                }
            }
            controller.models.debugging.scrollTarget = item == "gateway" ? "sign-in" : item
            // `--preview-item glass` in Appearance scrolls to Use glass.
            if section == .appearance { ThemeModel.shared.previewScrollTarget = item }
            // `--preview-item launcherWithStackedPanels` in Experiments scrolls to that switch.
            if section == .experiments { ExperimentsSettingsView.previewScrollTarget = item }
        }
        controller.models.debugging.reload()
        if let width = previewWidth(), let window = controller.window {
            window.setContentSize(NSSize(width: width, height: window.contentRect(forFrameRect: window.frame).height))
        }
        // `delete` shows the sheet that asks before deleting the open agent, or the default one.
        let deletion = agentWords.contains("delete")
            ? AgentDeletion(
                AgentsPaneStack.pane(at: 1, of: controller.models.agents.stack.path, agents: roster.agents).flatMap {
                    if case .agent(let agent) = $0 { agent.id } else { nil }
                } ?? roster.defaultAgent?.id ?? "",
                in: roster.contents)
            : nil
        // `add` shows the sheet that adds a bundle to the open agent.
        let addingBundleTo = agentWords.contains("add")
            ? AgentsPaneStack.pane(at: 1, of: controller.models.agents.stack.path, agents: roster.agents).flatMap {
                if case .agent(let agent) = $0 { agent.id } else { nil }
            }
            : nil
        if PreviewRender.isRendering, let window = controller.window {
            // Drawn offscreen, never ordered in. See `PreviewRender`.
            controller.models.navigation.section = section
            window.center()
            if let agentID = addingBundleTo {
                let sheet = AddBundleSheetWindow.make(agentID: agentID, model: controller.models.agents) {}
                PreviewRender.render(window, fillsAlongside: true) {
                    sheet.setFrameTopLeftPoint(NSPoint(
                        x: window.frame.midX - sheet.frame.width / 2,
                        y: window.frame.maxY - 40))
                    return [sheet]
                }
                return
            }
            guard let deletion else {
                PreviewRender.render(window)
                return
            }
            // A sheet is a window of its own, drawn with the window where it would sit: centered
            // across it, near its top.
            let alert = AgentDeletionAlert.make(deletion)
            // A render runs outside the bundle, so the alert would show a folder for the app.
            alert.icon = standInAppIcon()
            alert.layout()
            PreviewRender.render(window, fillsAlongside: true) {
                let sheet = alert.window
                sheet.setFrameTopLeftPoint(NSPoint(
                    x: window.frame.midX - sheet.frame.width / 2,
                    y: window.frame.maxY - 40))
                return [sheet]
            }
            return
        }
        if let deletion {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                controller.models.agents.confirmDeletion?(deletion) {}
            }
        }
        if let agentID = addingBundleTo {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                controller.models.agents.presentAddBundle?(agentID)
            }
        }
        controller.show(section, takeFocus: false)
        // Quits on its own, so a failed capture script cannot leave it on screen.
        Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { _ in exit(0) }
    }

    /// The start of a `--preview-item` that types into the search. An underscore in the text
    /// stands for a space.
    static let searchPrefix = "search-"
    /// The start of a `--preview-item` that marks a setting as a search result opening it does.
    static let revealPrefix = "reveal-"

    /// `--preview-experiment <key>` turns an experiment on in the preview's own preferences,
    /// by its `Experiment` raw value. It may be given more than once. Every other experiment is
    /// off in a preview.
    static let experimentArgument = "--preview-experiment"

    private static var previewExperiments: Set<Experiment> {
        let arguments = CommandLine.arguments
        return Set(arguments.indices.compactMap { index in
            guard arguments[index] == experimentArgument, index + 1 < arguments.count else { return nil }
            return Experiment(rawValue: arguments[index + 1])
        })
    }

    /// The app's icon, drawn from `AppIconDrawing` on its gradient and rounded, for an alert
    /// in a render, which runs outside the bundle and has no icon of its own.
    private static func standInAppIcon() -> NSImage {
        let design = AppIconDrawing.shipped
        return NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let inset = rect.insetBy(dx: 6, dy: 6)
            context.addPath(CGPath(roundedRect: inset, cornerWidth: 12, cornerHeight: 12, transform: nil))
            context.clip()
            let colors = [design.gradient.top, design.gradient.bottom].map { CGColor(srgbRed: $0[0], green: $0[1], blue: $0[2], alpha: 1) }
            if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 1]) {
                context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: inset.maxY), end: CGPoint(x: 0, y: inset.minY), options: [])
            }
            for layer in design.layers.reversed() {
                if let image = AppIconDrawing.image(of: layer) { context.draw(image, in: inset) }
            }
            return true
        }
    }

    /// The stand-in agents: Mac, the default, then Bob and Jane, each on its own model and
    /// thinking. Placeholder names only. `only` keeps Mac alone.
    private static func standInAgents(only: Bool, defaults: UserDefaults) -> AgentRoster {
        let mac = AgentEntry(.first, model: ModelSetting.current(defaults))
        guard !only else { return .inMemory([mac]) }
        // Bob has three of the app's bundles and Linear narrowed to four of its tools. The rest
        // are left for Add Bundle….
        var bob = AgentToolBundles()
        for id in ["app:apps", "app:reminders", "app:calendar", "app:themes", "app:quick-actions", "app:web-search", "app:settings", "mcp:github"] {
            bob[id] = .removed
        }
        bob["app:shell"] = .off
        bob["mcp:linear"] = .narrowed(Set(["create_issue", "update_issue", "list_issues", "get_issue"].map { "linear__\($0)" }))
        return .inMemory([
            mac,
            AgentEntry(
                id: "bob", name: "Bob", subtitle: "Files and folders", model: "ollama/inkling-2-mini", thinking: .medium,
                sharedMemory: true, bundles: bob),
            AgentEntry(id: "jane", name: "Jane", subtitle: "Research and writing", model: ModelSetting.current(defaults), thinking: .high, memory: false),
        ])
    }

    /// The bundles a preview offers: the app's, with web search and the settings group, and two
    /// stand-in MCP servers, Linear with 52 tools and GitHub with 40, that start nothing.
    private static func standInBundleCatalog(defaults: UserDefaults) -> [ToolBundle] {
        let groups = [SettingsToolGroup.make(access: AppSettingsAccess(
            serversFile: URL(filePath: "/dev/null"), mcp: .empty, toolsInThisRun: [:], defaults: defaults))]
        let linear = ["create_issue", "update_issue", "list_issues", "get_issue", "delete_issue", "list_projects", "create_project",
                      "list_cycles", "list_comments", "create_comment", "list_labels", "list_teams", "list_users"]
            + (1...39).map { "linear_tool_\($0)" }
        let github = (1...40).map { "github_tool_\($0)" }
        func tools(_ server: String, _ names: [String]) -> [any AgentTool] {
            names.map { name in
                MCPTool(
                    server: server,
                    info: MCPToolInfo(name: name, description: name.replacingOccurrences(of: "_", with: " ").capitalized + ".", inputSchema: ["type": "object"]),
                    name: "\(server)__\(name)", pool: .empty)
            }
        }
        return ToolBundleCatalog.make(
            tools: BuiltInTools.make(webSearch: SearchWebTool(key: nil), taskLinks: SetLinksTool(), onDemandGroups: groups)
                + tools("linear", linear) + tools("github", github),
            onDemandGroups: groups, offersHostedWebSearch: false)
    }

    /// Instructions and a memory file for each stand-in agent, in a temporary folder.
    private static func writeStandInAgentFiles(_ roster: AgentRoster, in folder: URL) {
        let instructions = [
            "bob": "Tidy, sort, and rename files in the folders I name. Ask before deleting anything.",
            "jane": "Find sources, summarize them, and draft short notes.",
        ]
        for agent in roster.agents {
            let own = AgentFolder(agentID: agent.id, dataFolder: folder)
            try? FileManager.default.createDirectory(at: own.memoryFolder, withIntermediateDirectories: true)
            if let text = instructions[agent.id] {
                try? Data(text.utf8).write(to: own.instructionsFile)
            }
            try? Data("Prefers dates as 2026-12-08.\n".utf8).write(to: own.memoryFolder.appending(path: "core.md"))
        }
    }

    /// `--preview-settings-width <points>` shows the window that wide, and
    /// `--preview-settings-width minimum` at its minimum width, at the default height. A width
    /// under the minimum is raised to it, as the window would be.
    static let widthArgument = "--preview-settings-width"

    private static func previewWidth() -> CGFloat? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: widthArgument), index + 1 < arguments.count else { return nil }
        let value = arguments[index + 1]
        let width = value == "minimum" ? SettingsWindowController.minimumSize.width : Double(value).map { CGFloat($0) }
        return width.map { max($0, SettingsWindowController.minimumSize.width) }
    }

    /// A first word that older preview commands put before a pane stack's words, from when the
    /// stack was an experiment and `stack` asked for it. It is accepted and means nothing now.
    static let formerPaneStackWord = "stack"

    /// The words of a Tools or History `--preview-item`, separated by dots, without a leading
    /// `stack`.
    static func paneStackWords(_ item: String) -> [String] {
        let words = item.split(separator: ".").map(String.init)
        return words.first == formerPaneStackWord ? Array(words.dropFirst()) : words
    }

    /// Tools, from dot-separated words: a group's id or a tool's name opens it (a tool opens its
    /// group too), `end` scrolls the top pane to its end, `schema` shows a tool's JSON Schema
    /// instead of its description, and `narrow` shrinks the window to its minimum size.
    /// `system.narrow` opens System at the minimum width, and `find_files.end` opens find_files
    /// scrolled to its end.
    private static func showPaneStack(_ item: String, in controller: SettingsWindowController) {
        let tools = controller.models.tools
        for word in paneStackWords(item) {
            switch word {
            case "end": tools.stack.topStartsAtEnd = true
            case "schema": tools.textTab = .schema
            case "narrow": controller.window?.setContentSize(SettingsWindowController.minimumSize)
            default: tools.showInStack(word)
            }
        }
    }

    /// History, from dot-separated words: an episode's number opens it, a command's call id
    /// opens its episode and the command, `search-<text>` searches for the text, and `narrow`
    /// shrinks the window to its minimum size. `search-receipts.6` searches for receipts and
    /// opens episode 6 at the line that matched, and `call_5` opens the command `call_5`.
    private static func showHistoryPaneStack(_ item: String, in controller: SettingsWindowController) {
        let history = controller.models.history
        for word in paneStackWords(item) {
            if word.hasPrefix("search-") {
                history.query = String(word.dropFirst("search-".count))
            } else if word == "narrow" {
                controller.window?.setContentSize(SettingsWindowController.minimumSize)
            } else {
                history.showInStack(word)
            }
        }
    }

    /// The summon shortcut in a preview. `--preview-item` picks a state for General:
    /// `recording`, `conflict` (Command-Space while Spotlight still has it), or `taken` (a chord
    /// another app holds). The preview's own preferences start from the default each time.
    private static func summonTrigger(hotKey: StandInHotKey, defaults: UserDefaults, state: String?) -> SummonTriggerController {
        SummonTriggerSetting.restoreDefault(defaults)
        let spotlight = SystemShortcut(keyCode: UInt16(kVK_Space), carbonModifiers: UInt32(cmdKey), isEnabled: true)
        let controller = SummonTriggerController(
            registrar: hotKey, defaults: defaults,
            systemShortcuts: { state == "conflict" ? [spotlight] : [] })
        controller.start()
        if state == "taken" {
            hotKey.taken = [KeyChord(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option])]
        }
        return controller
    }

    /// Web search in a preview, as if the run launched with it off. `--preview-item` picks a
    /// state for General: `brave` (Brave Search chosen, no key yet) or `brave-saved` (a key
    /// saved). The key lives in a temporary file, never the Keychain or the real data folder.
    private static func webSearch(defaults: UserDefaults, state: String?) -> WebSearchContext {
        WebSearchSetting.set(state?.hasPrefix("brave") == true ? .brave : .off, defaults)
        let file = FileManager.default.temporaryDirectory
            .appending(path: "mac-os-agent-preview-\(UUID().uuidString)", directoryHint: .isDirectory)
            .appending(path: "secrets.json")
        let key = BraveSearchKey(secrets: FileSecrets(fileURL: file))
        if state == "brave-saved" { try? key.save("preview-key") }
        return WebSearchContext(launched: .off, key: key)
    }

    private static func showShortcut(_ state: String, in recorder: ShortcutRecorderModel) {
        switch state {
        case "recording":
            // The preview window never has focus, so the recorder's monitor sees no keys.
            recorder.startRecording()
        case "conflict":
            recorder.record(KeyChord(keyCode: UInt16(kVK_Space), modifiers: .command))
        case "taken":
            recorder.record(KeyChord(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option]))
        case "rejected":
            recorder.startRecording()
            recorder.record(KeyChord(keyCode: UInt16(kVK_ANSI_W), modifiers: .command))
        default:
            break
        }
    }

    /// Access as a preview shows it: Reminders allowed, Calendars not asked yet. It never asks
    /// the owner for anything.
    private struct StandInPrivacyAccess: PrivacyAccessGate {
        func status(_ kind: PrivacyAccessKind) -> PrivacyAccessStatus {
            kind == .reminders ? .fullAccess : .notDetermined
        }

        func requestAccess(_ kind: PrivacyAccessKind) async -> PrivacyAccessStatus { status(kind) }
    }

    /// The MCP servers in the data folder's files, with stand-in connections that start no
    /// process. Without `--data-folder` it reads nothing and shows no servers. Each server acts
    /// by its name: `notes` fails, `files` never finishes starting, and the rest connect with
    /// their cached tools, or a stand-in list when they have none.
    private static func standInMCPServers() -> MCPServerPool {
        guard CommandLine.arguments.contains(AgentPaths.dataFolderArgument) else { return .empty }
        let settings = MCPSettingsStore()
        let cache = MCPToolCache.read()
        let pool = MCPServerPool(
            config: MCPServerConfig.read(), settings: settings, cache: cache, cacheFile: nil,
            factory: { entry in StandInMCPConnection(name: entry.name, cached: cache.servers[entry.name]?.tools) })
        Task { await pool.start() }
        return pool
    }

    /// A connection that acts by the server's name and never starts a process.
    private struct StandInMCPConnection: MCPServerConnection {
        let name: String
        let cached: [MCPToolInfo]?

        func connect() async throws {
            switch name {
            case "notes":
                throw MCPConnectionError.exited(status: 1, message: "Error: NOTES_API_TOKEN is not set.")
            case "files":
                try await Task.sleep(for: .seconds(60))
            default:
                break
            }
        }

        func listTools() async throws -> [MCPToolInfo] {
            cached ?? [
                MCPToolInfo(name: "current_time", description: "The current time in a time zone.", inputSchema: [
                    "type": "object", "properties": ["zone": ["type": "string", "description": "An IANA time zone, such as Europe/Lisbon."]],
                ], readOnly: true),
                MCPToolInfo(name: "set_timer", description: "Starts a countdown timer.", inputSchema: [
                    "type": "object", "properties": ["minutes": ["type": "number"]], "required": ["minutes"],
                ]),
            ]
        }

        func callTool(name: String, arguments: JSONValue) async throws -> MCPCallResult {
            MCPCallResult(content: [.text("A stand-in result.")])
        }

        func stop() async {}

        /// What a server says about itself: `weather` gives a description, and `clock` only
        /// instructions, so Settings shows each source of a description.
        var serverInfo: MCPServerInfo? {
            switch name {
            case "weather":
                MCPServerInfo(
                    name: "weather-mcp", title: "Weather", version: "1.4.0",
                    description: "Forecasts and severe weather alerts from a stand-in weather service.")
            case "clock":
                MCPServerInfo(
                    name: "clock-mcp", version: "0.3.1",
                    instructions: "Use these tools to read the time in any zone and to start timers. Timers last until the server stops.")
            default:
                nil
            }
        }
    }

    /// What the stand-in history's commands printed, by command. Placeholder folders only.
    private static let standInOutputs: [String: String] = [
        "du -sh ~/Library/Caches ~/Downloads ~/Movies 2>/dev/null | sort -hr":
            "38G\t/Users/sam/Movies\n12G\t/Users/sam/Downloads\n4.1G\t/Users/sam/Library/Caches\n",
        "pmset -g batt":
            "Now drawing from 'AC Power'\n -InternalBattery-0 (id=4653155)\t81%; charging; 0:42 remaining present: true\n",
        "ls ~/Desktop/Receipts | grep -c 2026": "5\n",
    ]

    /// Two stand-in skill folders in a temporary folder, one of them named like a skill that is
    /// part of the app so Settings shows it as not used, and placeholder versions.
    private static func standInSkills() -> SkillLibrary {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "mac-os-agent-preview-skills-\(UUID().uuidString)", directoryHint: .isDirectory)
        let skills: [(String, String)] = [
            ("rename-photos", "Rename photos in a folder by the date they were taken."),
            (AppSkills.fileIssueAboutThisAppName, "Open an issue about the app with the shell."),
        ]
        for (name, description) in skills {
            let skillFolder = folder.appending(path: name, directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: skillFolder, withIntermediateDirectories: true)
            let text = "---\nname: \(name)\ndescription: \(description)\n---\n\nStand-in steps.\n"
            try? Data(text.utf8).write(to: skillFolder.appending(path: SkillLibrary.fileName))
        }
        return SkillLibrary(
            folder: folder, settingsFile: folder.appending(path: "skill-settings.json"),
            appSkillContext: AppSkillContext(appVersion: "1.0.0", macOSVersion: "Version 27.0 (Build 27A100)"))
    }

    /// A few episodes of stand-in conversation in a temporary folder, never the real thread.
    private static func standInHistory() -> (ThreadStore?, any ImageStorage) {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "mac-os-agent-preview-\(UUID().uuidString)", directoryHint: .isDirectory)
        let images = InMemoryImageStore()
        guard let store = try? ThreadStore(fileURL: folder.appending(path: "thread.jsonl")) else { return (nil, images) }
        let now = Date()
        let episodes: [(Double, [(String, String?, String)])] = [
            (6 * 24 * 60, [("what's eating my disk space", "du -sh ~/Library/Caches ~/Downloads ~/Movies 2>/dev/null | sort -hr", "Movies is the big one at 38 GB, then Downloads at 12 GB.")]),
            (3 * 24 * 60, [("turn on dark mode", "osascript -e 'tell application \"System Events\" to tell appearance preferences to set dark mode to true'", "Dark mode is on."),
                           ("and set the accent color to purple", "defaults write -g AppleAccentColor -int 5", "The accent color is purple now. Some apps pick it up after a restart.")]),
            (26 * 60, [("open notion", "open -a Notion", "Notion is open.")]),
            (95, [("how long until my battery is full", "pmset -g batt", "About 42 minutes. It’s at 81% and charging.")]),
            (12, [("move every PDF from Downloads with receipt in its name into a Receipts folder", "mkdir -p ~/Desktop/Receipts && mv ~/Downloads/*receipt*.pdf ~/Desktop/Receipts/", "Moved 7 receipts into Receipts on the desktop."),
                  ("how many are from this year", "ls ~/Desktop/Receipts | grep -c 2026", "Five of the seven are from 2026.")]),
        ]
        var call = 0
        Task {
            for (index, (minutesAgo, exchanges)) in episodes.enumerated() {
                var clock = now.addingTimeInterval(-minutesAgo * 60)
                func tick() -> Date { clock = clock.addingTimeInterval(20); return clock }
                if index > 0 { try? await store.append(.episodeStart(.init(reason: .timeout)), date: clock) }
                for (message, command, reply) in exchanges {
                    try? await store.append(.userMessage(text: message), date: tick())
                    if let command {
                        call += 1
                        let arguments: JSONValue = ["command": .string(command), "destructive": false]
                        try? await store.append(.toolCall(.init(callID: "call_\(call)", name: "run_shell_command", arguments: arguments.encodedString(), provider: "openai", model: "gpt-6-luna")), date: tick())
                        // What a few of the commands printed, for the command's pane.
                        let started = clock
                        try? await store.append(.toolResult(.init(
                            callID: "call_\(call)", output: (standInOutputs[command] ?? "") + "[exit status 0]",
                            details: ToolRunDetails(started: started, seconds: 0.4, source: "Built into the app", exitStatus: 0))), date: tick())
                    }
                    try? await store.append(.assistantMessage(.init(text: reply, provider: "openai", model: "gpt-6-luna")), date: tick())
                }
                // Between the battery and the receipts: an episode that is only apps opened
                // from the instant row, as the main panel logs them.
                if minutesAgo == 95 {
                    var clock = now.addingTimeInterval(-50 * 60)
                    try? await store.append(.episodeStart(.init(reason: .timeout)), date: clock)
                    for (name, id, path) in [("Calendar", "com.apple.iCal", "/System/Applications/Calendar.app"),
                                             ("Notes", "com.apple.Notes", "/System/Applications/Notes.app")] {
                        clock = clock.addingTimeInterval(40)
                        try? await store.append(.appOpened(.init(
                            name: name, bundleIdentifier: id, path: path,
                            message: ThreadItem.AppOpening.message(name: name, bundleIdentifier: id))), date: clock)
                    }
                }
            }
            // The newest episode, asked for with /new: a hosted web search, a quick action that
            // failed at its second step, and an app opened from the instant row.
            var clock = now.addingTimeInterval(-4 * 60)
            func tick() -> Date { clock = clock.addingTimeInterval(20); return clock }
            try? await store.append(.episodeStart(.init(reason: .requested)), date: clock)
            // A screenshot drawn in code, sent with a question.
            let screenshot = StandInImages.prepared(.errorDialog)
            images.keep(screenshot)
            try? await store.append(
                .userMessage(text: "what does this error mean", images: [screenshot.attachment]), date: tick())
            try? await store.append(.assistantMessage(.init(text: "The disk named Backup is full, so Time Machine stopped. Delete old backups or use a larger disk.", provider: "openai", model: "gpt-6-luna")), date: tick())
            try? await store.append(.userMessage(text: "will it rain in Lisbon tomorrow"), date: tick())
            let search: JSONValue = [
                "type": "web_search_call", "id": "ws_preview_1", "status": "completed",
                "action": ["type": "search", "query": "Lisbon weather tomorrow"],
            ]
            try? await store.append(.providerItem(.init(provider: "openai", model: "gpt-6-luna", payload: search)), date: tick())
            try? await store.append(.assistantMessage(.init(text: "Light rain after 3 PM, about 70% chance. Mornings stay dry.", provider: "openai", model: "gpt-6-luna")), date: tick())
            let runID = UUID()
            let focus = QuickAction(
                id: "focus-mode", name: "Focus Mode", description: "Quits Mail and turns on Do Not Disturb.",
                steps: [.init(tool: "quit_or_hide_application", arguments: ["application": "Mail", "action": "quit"]),
                        .init(tool: "run_shell_command", arguments: ["command": "shortcuts run \"Do Not Disturb On\"", "destructive": false])])
            let steps = [
                ThreadItem.QuickActionRun.Step(
                    callID: QuickActionRunStart.callID(entryID: runID, index: 0), tool: "quit_or_hide_application",
                    arguments: focus.steps[0].arguments.encodedString(), output: "Mail quit."),
                ThreadItem.QuickActionRun.Step(
                    callID: QuickActionRunStart.callID(entryID: runID, index: 1), tool: "run_shell_command",
                    arguments: focus.steps[1].arguments.encodedString(),
                    output: "Error: no shortcut named Do Not Disturb On.\n[exit status 1]"),
            ]
            try? await store.append(.userMessage(text: "focus", action: .init(
                id: focus.id, name: focus.name, stepCount: 2, steps: steps, failedStep: 1,
                message: ThreadItem.QuickActionRun.message(typed: "focus", action: focus, steps: steps, failedStep: 1))),
                date: tick(), id: runID)
            try? await store.append(.appOpened(.init(
                name: "Slack", bundleIdentifier: "com.tinyspeck.slackmacgap", path: "/Applications/Slack.app",
                message: ThreadItem.AppOpening.message(name: "Slack", bundleIdentifier: "com.tinyspeck.slackmacgap"))), date: tick())
            // The list may have been read while the episodes were still being written. Read it
            // again once they are all there.
            controller?.models.history.reload()
        }
        return (store, images)
    }
}
