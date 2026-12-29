import AppKit
import MacOSAgentCore
import Observation
import SwiftUI

// Settings, Agents, with the "Named agents" experiment on: the agents in a list, each one's
// pane over it, and that agent's instructions, tool bundles, and memory over its pane, with a
// bundle's tools over its bundles. The section's levels
// are in the window's one pane stack, as Tools' and History's are. See `AgentsPaneStack` for
// what each depth shows and `SettingsOneStackView` for how the window asks for them.

/// What Settings, Agents shows and changes. The roster is read live, so a change from
/// anywhere, such as the model in the menu bar menu, shows at once.
@MainActor
@Observable
final class AgentsSettingsModel {
    /// Where the pane stack is: `[agent]`, `[agent, instructions, bundles, or memory]`, or
    /// `[agent, bundles, bundle]`. Kept here so the stack and its scroll places last while the
    /// window is open.
    let stack = PaneStackState()
    /// The agent whose name field takes focus when its pane shows: one just added.
    var focusesNameOf: String?
    @ObservationIgnored let control: any AgentsControl
    @ObservationIgnored let account: ModelAccount
    /// Shows the sheet that asks before deleting, and calls the closure on Delete. Set by the
    /// window, which the sheet goes on.
    @ObservationIgnored var confirmDeletion: ((AgentDeletion, @escaping () -> Void) -> Void)?
    /// Shows the sheet that lists the bundles an agent does not have. Set by the window, which
    /// the sheet goes on.
    @ObservationIgnored var presentAddBundle: ((String) -> Void)?
    /// Each agent's instructions editor and memory, made the first time its pane asks, by the
    /// agent's id and memory switch, so a change of switch gets the prompt it runs on.
    @ObservationIgnored private var instructionModels: [String: InstructionsSettingsModel] = [:]
    @ObservationIgnored private var memoryModels: [String: MemorySettingsModel] = [:]

    /// Each agent's own shortcut. Nil leaves the pane without its Keyboard section.
    @ObservationIgnored let shortcuts: AgentShortcutsController?
    /// A part of an agent's pane to scroll to when it shows, such as its Keyboard section. For
    /// previews.
    @ObservationIgnored var previewScrollTarget: String?
    /// Each agent's recorder, made the first time its pane asks.
    @ObservationIgnored private var recorders: [String: ShortcutRecorderModel] = [:]

    init(control: any AgentsControl, account: ModelAccount, shortcuts: AgentShortcutsController? = nil) {
        self.control = control
        self.account = account
        self.shortcuts = shortcuts
    }

    /// The recorder for an agent's own shortcut, which shows or hides its chat.
    func shortcutRecorder(for id: String) -> ShortcutRecorderModel? {
        guard let shortcuts else { return nil }
        if let recorder = recorders[id] { return recorder }
        let recorder = ShortcutRecorderModel(controller: shortcuts.target(for: id))
        recorders[id] = recorder
        return recorder
    }

    var roster: AgentRoster { control.roster }
    var agents: [AgentEntry] { roster.agents }
    /// The bundles there are in this run.
    var catalog: [ToolBundle] { control.bundleCatalog }

    /// A path that names an agent or a bundle that is gone, such as one just deleted or
    /// removed, falls back to the part that is still there.
    func fallBack() {
        let valid = AgentsPaneStack.validPrefix(of: stack.path, agents: agents, catalog: catalog)
        if valid != stack.path { stack.path = valid }
    }

    /// Opens an agent's pane, and what is under it, from a preview's words.
    func showInStack(_ words: [String]) {
        stack.path = AgentsPaneStack.path(showing: words, agents: agents, catalog: catalog)
    }

    // MARK: - Changes

    /// Adds an agent, opens its pane, and puts the cursor in its name.
    func add() {
        guard let agent = control.addAgent() else { return }
        focusesNameOf = agent.id
        stack.path = PaneStackPath([agent.id])
    }

    /// Asks on a sheet before deleting the agent, with Cancel the default.
    func requestDelete(_ id: String) {
        guard let deletion = AgentDeletion(id, in: roster.contents) else { return }
        confirmDeletion?(deletion) { [weak self] in self?.delete(id) }
    }

    /// Deletes the agent at once and goes back to the list.
    func delete(_ id: String) {
        stack.path = PaneStackPath()
        instructionModels = instructionModels.filter { !$0.key.hasPrefix("\(id)|") }
        memoryModels = memoryModels.filter { !$0.key.hasPrefix("\(id)|") }
        Task {
            await control.deleteAgent(id)
            fallBack()
        }
    }

    func setMemory(_ on: Bool, for id: String) {
        control.setMemory(on, for: id)
    }

    func setSharedMemory(_ on: Bool, for id: String) {
        control.setSharedMemory(on, for: id)
    }

    // MARK: - Bundles

    /// Turns a bundle on, every tool in it, or off. It stays in the agent's list either way.
    func setBundle(_ on: Bool, _ bundle: ToolBundle, for id: String) {
        control.setBundle(on ? .on : .off, bundle.id, for: id)
    }

    /// Keeps or drops one tool of a bundle: some but not all narrows it, all is on, none is off.
    func setTool(_ name: String, kept: Bool, in bundle: ToolBundle, for id: String) {
        guard let agent = roster.agent(id) else { return }
        let setting = agent.bundles[bundle.id]
        var names = Set(bundle.tools.map(\.name).filter { setting.includes($0) })
        if kept { names.insert(name) } else { names.remove(name) }
        var bundles = agent.bundles
        bundles.keep(names, of: bundle)
        control.setBundle(bundles[bundle.id], bundle.id, for: id)
    }

    /// Takes a bundle out of the agent's list. Add Bundle… brings it back.
    func removeBundle(_ bundle: ToolBundle, for id: String) {
        if stack.path.entry(at: 3) == bundle.id { stack.path = stack.path.prefix(2) }
        control.setBundle(.removed, bundle.id, for: id)
    }

    /// Puts a bundle back in the agent's list, on.
    func addBundle(_ bundle: ToolBundle, for id: String) {
        control.setBundle(.on, bundle.id, for: id)
    }

    /// The bundles the agent does not have, for Add Bundle….
    func bundlesToAdd(for agent: AgentEntry) -> [ToolBundle] {
        catalog.filter { !agent.bundles[$0.id].isListed }
    }

    // MARK: - An agent's instructions and memory

    /// By what the agent's prompt is built from, so a change gets the prompt it runs on.
    private func key(_ agent: AgentEntry) -> String {
        "\(agent.id)|\(agent.memory)|\(agent.sharedMemory)|\(agent.bundles.hashValue)"
    }

    func instructions(for agent: AgentEntry) -> InstructionsSettingsModel? {
        if let model = instructionModels[key(agent)] { return model }
        guard let prompt = control.prompt(for: agent.id) else { return nil }
        let model = InstructionsSettingsModel(prompt: prompt)
        instructionModels[key(agent)] = model
        return model
    }

    /// The agent's memory. With its switch off, the folder as it was left, which it no longer
    /// reads or changes.
    func memory(for agent: AgentEntry) -> MemorySettingsModel? {
        if let model = memoryModels[key(agent)] { return model }
        guard let prompt = control.prompt(for: agent.id) else { return nil }
        var shown = prompt
        if prompt.memories == nil, let folder = control.folder(for: agent.id) {
            shown = AgentPrompt(memories: MemoryLibrary(folder: folder.memoryFolder))
        }
        let model = MemorySettingsModel(prompt: shown)
        memoryModels[key(agent)] = model
        return model
    }

    /// The first line of the agent's instructions, for its row.
    func instructionsSummary(for agent: AgentEntry) -> String {
        guard let text = control.prompt(for: agent.id)?.instructions.load() else { return "" }
        return text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#-* ")) }
            .first { !$0.isEmpty } ?? ""
    }

    /// Reads each open agent's files again, since the agent and the owner change them while
    /// the window is closed.
    func reload() {
        for model in instructionModels.values { model.reloadIfUnchanged() }
        for model in memoryModels.values { model.reload() }
    }
}

/// Settings, Agents, as levels of the window's pane stack: the agents, an agent's pane, its
/// instructions, bundles, or memory, and a bundle's tools. Asked with its first level at depth
/// 0, as `ToolsStackPanes` is.
@MainActor
struct AgentsStackPanes {
    /// How much of the list shows beside an agent's pane: the agents' names.
    static let listStripWidth: CGFloat = 200
    /// How much of an agent's pane shows beside its instructions, bundles, or memory.
    static let agentStripWidth: CGFloat = 170
    /// How much of the bundles shows beside a bundle's tools: the start of their names.
    static let bundlesStripWidth: CGFloat = 170

    let model: AgentsSettingsModel

    func stripWidth(_ strip: PaneStrip) -> CGFloat {
        switch strip.depth {
        case 0: strip.isNearest ? Self.listStripWidth : PaneStackLayout.collapsedWidth
        case 1: strip.isNearest ? Self.agentStripWidth : PaneStackLayout.collapsedWidth
        default: Self.bundlesStripWidth
        }
    }

    func title(_ level: PaneLevel) -> String {
        AgentsPaneStack.pane(at: level.depth, of: level.path, agents: model.agents, catalog: model.catalog)?.title ?? ""
    }

    func rows(_ path: PaneStackPath) -> [String] {
        AgentsPaneStack.rows(of: path, agents: model.agents, catalog: model.catalog)
    }

    @ViewBuilder
    func pane(_ level: PaneLevel) -> some View {
        switch AgentsPaneStack.pane(at: level.depth, of: level.path, agents: model.agents, catalog: model.catalog) {
        case .agents:
            AgentListPane(model: model)
        case .agent(let agent):
            AgentPane(agentID: agent.id, model: model)
                // Another agent starts with its own fields.
                .id(agent.id)
        case .instructions(let agent):
            AgentDrillPane(agent: agent, title: "Instructions") {
                if let instructions = model.instructions(for: agent) {
                    InstructionsSettingsView(model: instructions)
                }
            }
        case .bundles(let agent):
            AgentBundlesPane(agentID: agent.id, model: model)
        case .bundle(let bundle, let agent):
            AgentBundlePane(agentID: agent.id, bundle: bundle, model: model)
                .id(bundle.id)
        case .memory(let agent):
            AgentDrillPane(agent: agent, title: "Memory") {
                if let memory = model.memory(for: agent) {
                    MemorySettingsView(model: memory)
                }
            }
        case nil:
            Color.clear
        }
    }
}

/// The base pane: what the section is, the default agent, a row per agent, and Add Agent….
struct AgentListPane: View {
    let model: AgentsSettingsModel

    var body: some View {
        let contents = model.roster.contents
        Form {
            Section {
                Picker("Default agent", selection: Binding(
                    get: { contents.defaultAgentID ?? "" },
                    set: { model.roster.setDefault($0) }
                )) {
                    ForEach(contents.agents) { agent in
                        Text(agent.name).tag(agent.id)
                    }
                    if contents.agents.isEmpty {
                        Text("None").tag("")
                    }
                }
                .disabled(contents.agents.isEmpty)
            } header: {
                Text("Up to three agents. Each has its own chat.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .textCase(nil)
            }
            if !contents.agents.isEmpty {
                Section {
                    ForEach(contents.agents) { agent in
                        PaneStackLink(id: agent.id) {
                            AgentRow(agent: agent)
                        }
                        .accessibilityHint(Text("Shows the agent's settings"))
                    }
                }
            }
            Section {
                HStack {
                    Button("Add Agent…") { model.add() }
                        .disabled(contents.isFull)
                    Spacer()
                }
            } footer: {
                if contents.isFull {
                    Text("Three agents is the most. Delete one to add another.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// An agent in the list: its name and subtitle, its model on the right, and a ›.
struct AgentRow: View {
    let agent: AgentEntry

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.name).fontWeight(.semibold).lineLimit(1)
                if !agent.subtitle.isEmpty {
                    Text(agent.subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(ModelSetting.displayName(id: agent.model))
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            PaneChevron()
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(agent.name), \(ModelSetting.displayName(id: agent.model))"))
    }
}

/// One agent's pane: its name and subtitle, its model and thinking, its instructions, its
/// memory, and Delete Agent….
struct AgentPane: View {
    /// The Keyboard section's id, for scrolling to it.
    static let keyboardID = "keyboard"

    let agentID: String
    let model: AgentsSettingsModel
    @State private var name = ""
    @State private var subtitle = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        if let agent = model.roster.agent(agentID) {
            VStack(alignment: .leading, spacing: 0) {
                PaneTitle(
                    title: Text(agent.name).font(.title3.weight(.semibold)),
                    subtitle: agent.subtitle.isEmpty ? nil : agent.subtitle)
                Divider().opacity(0.6)
                ScrollViewReader { proxy in
                    form(agent)
                        .task {
                            guard let target = model.previewScrollTarget else { return }
                            try? await Task.sleep(for: .milliseconds(100))
                            proxy.scrollTo(target, anchor: .top)
                        }
                }
            }
            .onAppear {
                name = agent.name
                subtitle = agent.subtitle
                if model.focusesNameOf == agentID {
                    model.focusesNameOf = nil
                    // After the pane has slid in, so the field is there to take focus.
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        nameFocused = true
                    }
                }
            }
        }
    }

    private func form(_ agent: AgentEntry) -> some View {
        Form {
            Section("Agent") {
                TextField("Name", text: $name)
                    .focused($nameFocused)
                    .onChange(of: name) { _, typed in model.roster.rename(agentID, to: typed) }
                    .onChange(of: nameFocused) { _, focused in
                        // A name left empty goes back to the one saved.
                        if !focused, name.trimmingCharacters(in: .whitespaces).isEmpty {
                            name = model.roster.agent(agentID)?.name ?? name
                        }
                    }
                TextField("Subtitle", text: $subtitle, prompt: Text("What it is for"))
                    .onChange(of: subtitle) { _, typed in model.roster.setSubtitle(typed, for: agentID) }
            }
            Section("Model") {
                AgentModelPicker(account: model.account, selection: Binding(
                    get: { agent.model },
                    set: { model.roster.setModel($0, for: agentID) }))
                Picker("Thinking", selection: Binding(
                    get: { agent.thinking },
                    set: { model.roster.setThinking($0, for: agentID) }
                )) {
                    ForEach(AgentThinking.allCases, id: \.self) { thinking in
                        Text(thinking.title).tag(thinking)
                    }
                }
            }
            Section("What \(agent.name) does") {
                PaneStackLink(id: AgentsPaneStack.instructions) {
                    AgentDrillRow(title: "Instructions", value: model.instructionsSummary(for: agent))
                }
                PaneStackLink(id: AgentsPaneStack.bundles) {
                    AgentDrillRow(title: "Tool Bundles", value: agent.bundles.describe(in: model.catalog))
                }
            }
            Section("Memory") {
                Toggle(isOn: Binding(
                    get: { agent.memory },
                    set: { model.setMemory($0, for: agentID) }
                )) {
                    Text("Memory")
                    Text("Remembers things between conversations")
                }
                // Shared memory needs the agent's own, so with memory off it is off and greyed.
                Toggle(isOn: Binding(
                    get: { agent.usesSharedMemory },
                    set: { model.setSharedMemory($0, for: agentID) }
                )) {
                    Text("Shared memory")
                    Text("Reads and adds to the memory every agent can see")
                }
                .disabled(!agent.memory)
                PaneStackLink(id: AgentsPaneStack.memory) {
                    AgentDrillRow(title: "Memory", value: agent.memory ? "" : "Not used while off")
                }
            }
            if let recorder = model.shortcutRecorder(for: agentID) {
                AgentShortcutSection(agentName: agent.name, recorder: recorder)
                    .id(Self.keyboardID)
            }
            Section {
                HStack {
                    Spacer()
                    Button("Delete Agent…", role: .destructive) { model.requestDelete(agentID) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// A row in an agent's pane that opens a level over it: its title, a quiet value, and a ›.
struct AgentDrillRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 16)
            Text(value)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            PaneChevron()
        }
        .padding(.vertical, 2)
    }
}

/// An agent's instructions or memory, as a pane over the agent's: the existing section's view
/// under a title that says whose it is.
struct AgentDrillPane<Content: View>: View {
    let agent: AgentEntry
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneTitle(scope: agent.name, title: Text(title).font(.headline))
            Divider().opacity(0.6)
            content
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        }
    }
}

/// An agent's model: the account's models, then the ones Ollama serves on this Mac, as
/// Settings, General offers them.
struct AgentModelPicker: View {
    let account: ModelAccount
    @Binding var selection: String
    /// Read from Ollama when the picker appears.
    @State private var localModels: [String] = []

    var body: some View {
        let choices = account.modelChoices(current: selection)
        let listed = choices.models.map(\.id) + localModels.map(Ollama.modelID)
        Picker("Model", selection: $selection) {
            ForEach(choices.models) { model in
                Text(model.name).tag(model.id)
            }
            if !localModels.isEmpty {
                Section("Ollama") {
                    ForEach(localModels, id: \.self) { name in
                        Text(Ollama.displayName(name)).tag(Ollama.modelID(name))
                    }
                }
            }
            if !listed.contains(selection) {
                Text(ModelSetting.displayName(id: selection)).tag(selection)
            }
        }
        .task {
            localModels = await Ollama.installedModels()
        }
    }
}

/// The sheet that asks before an agent is deleted. Cancel is the default button, so Return
/// keeps the agent.
@MainActor
enum AgentDeletionAlert {
    /// The response for Delete, the second button.
    static let deleteResponse = NSApplication.ModalResponse.alertSecondButtonReturn

    static func make(_ deletion: AgentDeletion) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = deletion.title
        alert.informativeText = deletion.message
        // The first button is the default, and sits on the trailing side.
        alert.addButton(withTitle: "Cancel")
        let delete = alert.addButton(withTitle: "Delete")
        delete.hasDestructiveAction = true
        return alert
    }
}

/// An agent's tool bundles: the ones it has, each with a switch and a › into its tools, and
/// Add Bundle… for the rest. A bundle switched off stays in the list.
struct AgentBundlesPane: View {
    let agentID: String
    let model: AgentsSettingsModel

    var body: some View {
        if let agent = model.roster.agent(agentID) {
            let listed = agent.bundles.listed(in: model.catalog)
            VStack(alignment: .leading, spacing: 0) {
                PaneTitle(
                    scope: agent.name,
                    title: Text("\(agent.name)'s Tool Bundles").font(.headline),
                    subtitle: agent.bundles.describe(in: model.catalog))
                Divider().opacity(0.6)
                PaneScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if listed.isEmpty {
                            Text("\(agent.name) has no tool bundles. It still reads its chat history, loads skills, and sets links.")
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, AgentBundleRow.inset)
                                .padding(.vertical, 12)
                        }
                        ForEach(listed) { bundle in
                            AgentBundleRow(
                                bundle: bundle, setting: agent.bundles[bundle.id],
                                isOn: Binding(
                                    get: { agent.bundles[bundle.id].isOn },
                                    set: { model.setBundle($0, bundle, for: agentID) }))
                            .contextMenu {
                                Button("Remove Bundle") { model.removeBundle(bundle, for: agentID) }
                            }
                            if bundle.id != listed.last?.id {
                                PaneRowDivider(leading: AgentBundleRow.textStart)
                            }
                        }
                        Button("Add Bundle…") { model.presentAddBundle?(agentID) }
                            .disabled(model.bundlesToAdd(for: agent).isEmpty)
                            .padding(.horizontal, AgentBundleRow.inset)
                            .padding(.vertical, 14)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }
}

/// One bundle in an agent's list: its symbol, its name over what it is and how many of its
/// tools the agent has, a switch, and a › into its tools.
struct AgentBundleRow: View {
    static let inset: CGFloat = 16
    static let symbolWidth: CGFloat = 22
    static let spacing: CGFloat = 12
    static var textStart: CGFloat { inset + symbolWidth + spacing }

    let bundle: ToolBundle
    let setting: AgentBundleSetting
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 10) {
            PaneStackLink(id: bundle.id) {
                HStack(spacing: Self.spacing) {
                    Image(systemName: bundle.symbolName)
                        .foregroundStyle(.secondary)
                        .frame(width: Self.symbolWidth)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(bundle.title).fontWeight(.semibold).lineLimit(1)
                        Text(bundle.detail(setting))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
                .padding(.leading, Self.inset)
                .padding(.vertical, 10)
            }
            .accessibilityHint(Text("Shows the bundle's tools"))
            Toggle(bundle.title, isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
            PaneChevron()
                .padding(.trailing, 16)
        }
    }
}

/// One bundle's tools, each with a tick. Ticking some but not all narrows the bundle to them.
struct AgentBundlePane: View {
    let agentID: String
    let bundle: ToolBundle
    let model: AgentsSettingsModel

    var body: some View {
        if let agent = model.roster.agent(agentID) {
            let setting = agent.bundles[bundle.id]
            StackPane(
                scope: "\(agent.name)'s Tool Bundles",
                title: Text(bundle.title).font(.headline),
                subtitle: bundle.detail(setting)
            ) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(bundle.tools) { tool in
                        Toggle(isOn: Binding(
                            get: { setting.includes(tool.name) },
                            set: { model.setTool(tool.name, kept: $0, in: bundle, for: agentID) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tool.title).font(.body.monospaced()).lineLimit(1)
                                if !tool.summary.isEmpty {
                                    Text(tool.summary)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(TrailingCheckboxStyle())
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        if tool.id != bundle.tools.last?.id {
                            PaneRowDivider(leading: 20)
                        }
                    }
                    HStack {
                        Spacer()
                        Button("Remove Bundle") { model.removeBundle(bundle, for: agentID) }
                    }
                    .padding(20)
                }
                .padding(.vertical, 6)
            }
        }
    }
}

/// A checkbox at the trailing end of its row, after the label, as a list of ticks reads.
struct TrailingCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label
            Toggle("", isOn: configuration.$isOn)
                .toggleStyle(.checkbox)
                .labelsHidden()
        }
        .contentShape(.rect)
        .onTapGesture { configuration.isOn.toggle() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
    }
}

/// The sheet that lists the bundles an agent does not have, grouped by where they come from,
/// with a search field and Add for each.
struct AddBundleSheet: View {
    let agentID: String
    let model: AgentsSettingsModel
    var done: () -> Void
    @State private var search = ""

    static let size = CGSize(width: 460, height: 560)

    var body: some View {
        let agent = model.roster.agent(agentID)
        let missing = agent.map { model.bundlesToAdd(for: $0) } ?? []
        let query = search.trimmingCharacters(in: .whitespaces)
        let shown = query.isEmpty ? missing : missing.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.tools.contains { $0.title.localizedCaseInsensitiveContains(query) }
        }
        VStack(alignment: .leading, spacing: 12) {
            Text("Add a Bundle to \(agent?.name ?? "the Agent")").font(.headline)
            TextField("Search bundles", text: $search, prompt: Text("Search bundles"))
                .textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if missing.isEmpty {
                        Text("\(agent?.name ?? "The agent") has every bundle.")
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    } else if shown.isEmpty {
                        Text("No bundle matches.")
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    }
                    group("Built into the app", shown.filter { $0.kind == .app })
                    group("MCP servers", shown.filter { $0.kind == .mcpServer })
                }
            }
            HStack {
                Spacer()
                Button("Done", action: done)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: Self.size.width, height: Self.size.height)
    }

    @ViewBuilder
    private func group(_ caption: String, _ bundles: [ToolBundle]) -> some View {
        if !bundles.isEmpty {
            Text(caption)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(bundles) { bundle in
                HStack(spacing: 12) {
                    Image(systemName: bundle.symbolName)
                        .foregroundStyle(.secondary)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(bundle.title).fontWeight(.semibold).lineLimit(1)
                        Text(bundle.detail(.on)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button("Add") { model.addBundle(bundle, for: agentID) }
                }
                .padding(.vertical, 6)
                if bundle.id != bundles.last?.id { Divider().opacity(0.5).padding(.leading, 34) }
            }
        }
    }
}

/// The Add Bundle sheet's window, which goes on the Settings window.
@MainActor
enum AddBundleSheetWindow {
    static func make(agentID: String, model: AgentsSettingsModel, done: @escaping () -> Void) -> NSWindow {
        let hosting = NSHostingController(rootView: AddBundleSheet(agentID: agentID, model: model, done: done))
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled]
        window.setContentSize(AddBundleSheet.size)
        return window
    }
}

/// An agent's own shortcut, as General has the launcher's: the recorder, ⊗ to remove it, and
/// Restore Default, with what is wrong with it under them.
struct AgentShortcutSection: View {
    let agentName: String
    @Bindable var recorder: ShortcutRecorderModel

    /// "⌥⇧1 for the first agent, ⌥⇧2 for the second, ⌥⇧3 for the third"
    private static let defaultsText: String = zip(0..., ["the first agent", "the second", "the third"])
        .compactMap { index, place in
            AgentShortcuts.defaultChord(at: index).map { "\($0.displayName(keys: USKeyboardLayout())) for \(place)" }
        }
        .joined(separator: ", ")

    var body: some View {
        Section {
            LabeledContent("Show or hide \(agentName)'s chat") {
                HStack {
                    ShortcutRecorderView(model: recorder)
                    Button("Restore Default") { recorder.restoreDefault() }
                        .disabled(recorder.controller.isDefault && recorder.controller.problem == nil)
                }
            }
        } header: {
            Text("Keyboard")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let status = recorder.status {
                    Text(status.text)
                        .foregroundStyle(status.kind == .problem ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Works from any app. Its default follows \(agentName)'s place in the list: \(Self.defaultsText).")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
