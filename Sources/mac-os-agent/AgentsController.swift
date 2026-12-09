import AppKit
import MacOSAgentCore
import Observation

/// What Settings, Agents asks of the app: the roster, and the changes that need more than a
/// roster edit, because an agent's runtime has to be built, built again, or taken down.
///
/// The app's `AgentsController` does each for real. A preview stands in one that changes only
/// the roster (`RosterOnlyAgents`).
@MainActor
protocol AgentsControl: AnyObject {
    var roster: AgentRoster { get }
    /// The agent's prompt as it runs, for its instructions editor. Nil for an agent that is not
    /// listed.
    func prompt(for id: String) -> AgentPrompt?
    /// Where the agent's own files are, for its memory when the switch is off.
    func folder(for id: String) -> AgentFolder?
    /// The default agent's thread, which History shows. Nil with no agents.
    var defaultThread: ThreadStore? { get }
    /// Adds an agent as Add Agent… makes it and builds its runtime. Nil at the limit.
    func addAgent() -> AgentEntry?
    /// Stops the agent's task, closes its window, takes its runtime down, removes it from the
    /// roster, and moves its files to the Trash.
    func deleteAgent(_ id: String) async
    /// Turns the agent's memory on or off, and builds it again to apply it, now if it is idle or
    /// when its task ends.
    func setMemory(_ on: Bool, for id: String)
    /// Turns the agent's shared memory on or off, applied the same way.
    func setSharedMemory(_ on: Bool, for id: String)
    /// Sets how the agent has one bundle, applied the same way.
    func setBundle(_ setting: AgentBundleSetting, _ bundleID: String, for id: String)
    /// The bundles there are in this run: the app's, then one per MCP server.
    var bundleCatalog: [ToolBundle] { get }
}

/// The agents while the app runs: the roster and a runtime per entry, kept in step as
/// Settings adds and deletes agents and changes their memory. Nothing needs a relaunch.
///
/// The app builds it at launch and keeps it. It tells the app about a runtime it built or is
/// about to take down through `didAdd` and `willRemove`, so the app can wire a new session as
/// it wired the ones built at launch, and close a deleted agent's window.
@MainActor
final class AgentsController: AgentsControl {
    /// What the main panel says when a message is sent and there are no agents.
    static let noAgentsMessage = "There is no agent to send this to. With no agents, the launcher opens apps, runs quick actions, and searches."

    let roster: AgentRoster
    let factory: AgentFactory
    /// Every agent's runtime, in the roster's order.
    private(set) var runtimes: [AgentRuntime]
    /// Builds an agent's runtime, as the app does at launch.
    private let makeRuntime: (AgentEntry) -> AgentRuntime
    private let problems: ProblemLog?
    /// Moves one item to the Trash. Tests stand in one.
    private let trash: (URL) throws -> Void
    /// The model a new agent gets when there is no default agent to take one from.
    var fallbackModel: () -> String = { ModelSetting.current() }
    /// After a runtime is built for an agent Settings added, so the app wires and starts its
    /// session.
    var didAdd: ((AgentRuntime) -> Void)?
    /// After a deleted agent's task has stopped, before its runtime is taken down, so the app
    /// can close its window.
    var willRemove: ((AgentRuntime) -> Void)?
    /// After an agent is gone from the list, the roster, and its folder.
    var didRemove: (() -> Void)?
    /// After any agent's name or subtitle changes, or which agent is the default, so what
    /// shows them can follow.
    var namesChanged: (() -> Void)? {
        didSet { if namesChanged != nil { watchNames() } }
    }
    /// Agents whose memory or bundles changed while a task ran, each waiting for the task to end.
    private var memoryWaits: [String: Task<Void, Never>] = [:]
    /// Journals a change made to the shared memory folder outside the app.
    private var sharedMemoryWatcher: FolderWatcher?
    /// The bundles there are in this run, read once: the tool list is fixed for a run.
    let bundleCatalog: [ToolBundle]
    /// Agents being deleted, so a second Delete waits for nothing.
    private var deleting: Set<String> = []

    init(
        roster: AgentRoster, factory: AgentFactory, problems: ProblemLog?,
        trash: @escaping (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
        makeRuntime: @escaping (AgentEntry) -> AgentRuntime
    ) {
        self.roster = roster
        self.factory = factory
        self.problems = problems
        self.trash = trash
        self.makeRuntime = makeRuntime
        bundleCatalog = factory.bundleCatalog()
        runtimes = roster.agents.map(makeRuntime)
        // A change made to the shared memory while the app was not running, or while it runs,
        // is journaled as made outside the app, as each agent's own memory is.
        let shared = factory.sharedMemory
        shared.reconcile()
        sharedMemoryWatcher = FolderWatcher(folder: shared.folder) { shared.reconcile() }
    }

    /// The agents' ids, names, and subtitles, and the default, as `namesChanged` last saw them.
    private var shownNames: [String] = []

    /// Calls `namesChanged` each time the agents' names or subtitles, or the default, change.
    private func watchNames() {
        shownNames = withObservationTracking {
            roster.agents.map { "\($0.id)|\($0.name)|\($0.subtitle)" } + [roster.contents.defaultAgentID ?? ""]
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let before = shownNames
                watchNames()
                if shownNames != before { namesChanged?() }
            }
        }
    }

    func runtime(_ id: String) -> AgentRuntime? {
        runtimes.first { $0.definition.id == id }
    }

    /// The default agent's runtime. Nil with no agents.
    var defaultRuntime: AgentRuntime? {
        roster.defaultAgent.flatMap { runtime($0.id) }
    }

    var defaultThread: ThreadStore? { defaultRuntime?.thread }

    func prompt(for id: String) -> AgentPrompt? { runtime(id)?.prompt }

    func folder(for id: String) -> AgentFolder? { runtime(id)?.folder }

    func addAgent() -> AgentEntry? {
        guard case .success(let entry) = roster.addNewAgent(fallbackModel: fallbackModel()) else { return nil }
        let runtime = makeRuntime(entry)
        runtimes.append(runtime)
        didAdd?(runtime)
        return entry
    }

    func deleteAgent(_ id: String) async {
        guard let entry = roster.agent(id), !deleting.contains(id) else { return }
        deleting.insert(id)
        defer { deleting.remove(id) }
        memoryWaits.removeValue(forKey: id)?.cancel()
        let runtime = runtime(id)
        if let runtime {
            // The task writes a result for every call before it returns, so the thread is
            // complete before its file moves.
            runtime.session.stop()
            await runtime.session.waitUntilIdle()
            willRemove?(runtime)
            let othersRemain = roster.agents.contains { $0.id != id }
            runtime.tearDown(saying: othersRemain
                ? "\(entry.name) was deleted, so there is no agent here to send this to."
                : Self.noAgentsMessage)
            runtimes.removeAll { $0 === runtime }
        }
        roster.remove(id)
        let folder = runtime?.folder ?? factory.folder(for: entry.definition)
        do {
            try folder.moveToTrash(agentName: entry.name, trash: trash)
        } catch {
            problems?.record("Agents", "Could not move \(entry.name)'s files to the Trash: \(error.localizedDescription)")
        }
        didRemove?()
    }

    func setMemory(_ on: Bool, for id: String) {
        roster.setMemory(on, for: id)
        applyBuildSettings(id)
    }

    func setSharedMemory(_ on: Bool, for id: String) {
        roster.setSharedMemory(on, for: id)
        applyBuildSettings(id)
    }

    func setBundle(_ setting: AgentBundleSetting, _ bundleID: String, for id: String) {
        roster.setBundle(setting, bundleID, for: id)
        applyBuildSettings(id)
    }

    /// Builds the agent again when what it is built with (its memory switches and bundles)
    /// differs from what it runs on: now when it is idle, or once its task, and any queued
    /// after it, has ended.
    private func applyBuildSettings(_ id: String) {
        memoryWaits.removeValue(forKey: id)?.cancel()
        guard let runtime = runtime(id), let entry = roster.agent(id) else { return }
        guard factory.settings(for: entry) != runtime.parts.settings else { return }
        if runtime.rebuild(factory: factory, roster: roster) { return }
        memoryWaits[id] = Task { [weak self, weak runtime] in
            while let runtime, runtime.session.isRunning, !Task.isCancelled {
                await runtime.session.waitUntilIdle()
                // A queued message can start the next task as one ends.
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled, let self else { return }
            memoryWaits[id] = nil
            applyBuildSettings(id)
        }
    }

    /// True while an agent waits for its task to end to apply a memory change. For tests.
    func isWaitingToApplyBuildSettings(_ id: String) -> Bool { memoryWaits[id] != nil }
}

/// Settings over a roster with no runtimes, as previews show it: adding and deleting change
/// only the roster, and each agent's instructions and memory are files in a folder of its own.
@MainActor
final class RosterOnlyAgents: AgentsControl {
    let roster: AgentRoster
    let dataFolder: URL
    let bundleCatalog: [ToolBundle]

    init(roster: AgentRoster, dataFolder: URL, bundleCatalog: [ToolBundle] = []) {
        self.roster = roster
        self.dataFolder = dataFolder
        self.bundleCatalog = bundleCatalog
    }

    func prompt(for id: String) -> AgentPrompt? {
        guard let folder = folder(for: id), let agent = roster.agent(id) else { return nil }
        return AgentPrompt(
            instructions: InstructionsStore(fileURL: folder.instructionsFile),
            memories: agent.memory ? MemoryLibrary(folder: folder.memoryFolder) : nil)
    }

    func folder(for id: String) -> AgentFolder? {
        guard roster.agent(id) != nil else { return nil }
        return AgentFolder(agentID: id, dataFolder: dataFolder)
    }

    var defaultThread: ThreadStore? { nil }

    func addAgent() -> AgentEntry? {
        try? roster.addNewAgent(fallbackModel: OpenAIModel.defaultID).get()
    }

    func deleteAgent(_ id: String) async {
        roster.remove(id)
    }

    func setMemory(_ on: Bool, for id: String) {
        roster.setMemory(on, for: id)
    }

    func setSharedMemory(_ on: Bool, for id: String) {
        roster.setSharedMemory(on, for: id)
    }

    func setBundle(_ setting: AgentBundleSetting, _ bundleID: String, for id: String) {
        roster.setBundle(setting, bundleID, for: id)
    }
}
