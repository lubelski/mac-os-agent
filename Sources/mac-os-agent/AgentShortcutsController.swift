import AppKit
import Carbon.HIToolbox
import MacOSAgentCore
import Observation

/// Each agent's own global shortcut, which shows or hides its chat: what is in effect, what is
/// registered, and changing it while the app runs.
///
/// It keeps one hotkey per agent in step with the roster and the launcher's shortcut. Adding
/// an agent registers its default, deleting one unregisters its shortcut, a default follows its
/// agent's place in the list, and a change in Settings applies at once. See `AgentShortcuts`
/// for which chord each agent has.
@MainActor
@Observable
final class AgentShortcutsController {
    /// Each agent's shortcut in effect, by id, as last worked out.
    private(set) var resolved: [String: AgentShortcuts.Resolved] = [:]
    /// The chord each agent's hotkey holds now, by id.
    private(set) var registered: [String: KeyChord] = [:]
    /// Why an agent's shortcut did not register, by id.
    private(set) var problems: [String: String] = [:]
    /// True while a recorder runs, with every hotkey taken away.
    private(set) var isSuspended = false

    @ObservationIgnored let roster: AgentRoster
    @ObservationIgnored let launcher: SummonTriggerController?
    @ObservationIgnored let keys: () -> any KeyCharacterSource
    @ObservationIgnored private let systemShortcuts: () -> [SystemShortcut]
    /// Makes an agent's hotkey, which calls the closure when pressed.
    @ObservationIgnored private let makeRegistrar: (_ id: UInt32, _ pressed: @escaping @MainActor () -> Void) -> any HotKeyRegistrar
    @ObservationIgnored private var registrars: [String: any HotKeyRegistrar] = [:]
    @ObservationIgnored private var nextHotKeyID = CarbonHotKey.launcherID + 1
    @ObservationIgnored private var targets: [String: AgentShortcutTarget] = [:]
    /// An agent's shortcut was pressed. Set by the app, which shows or hides its chat.
    @ObservationIgnored var pressed: ((String) -> Void)?

    init(
        roster: AgentRoster, launcher: SummonTriggerController?,
        keys: @escaping () -> any KeyCharacterSource = { CurrentKeyboardLayout() },
        systemShortcuts: @escaping () -> [SystemShortcut] = { SystemShortcut.current() },
        makeRegistrar: @escaping (_ id: UInt32, _ pressed: @escaping @MainActor () -> Void) -> any HotKeyRegistrar = {
            CarbonHotKey(id: $0, action: $1)
        }
    ) {
        self.roster = roster
        self.launcher = launcher
        self.keys = keys
        self.systemShortcuts = systemShortcuts
        self.makeRegistrar = makeRegistrar
        // The launcher's recorder refuses an agent's chord, and takes the agents' hotkeys away
        // while it records.
        launcher?.heldElsewhere = { [weak self] chord in
            guard let self else { return nil }
            let holder = AgentShortcuts.holder(of: chord, in: roster.contents, launcher: nil)
            return AgentShortcuts.refusal(for: chord, holder: holder, keys: keys())
        }
        launcher?.othersSuspended = { [weak self] suspended in
            if suspended { self?.suspendAgents() } else { self?.resumeAgents() }
        }
    }

    /// Registers every agent's shortcut, and follows the roster and the launcher's shortcut
    /// from now on. Returns a problem for each that did not register, to record.
    @discardableResult
    func start() -> [String] {
        sync()
        follow()
        return roster.agents.compactMap { problems[$0.id] }
    }

    /// Unregisters every agent's hotkey, as quitting does.
    func stop() {
        for registrar in registrars.values { registrar.unregister() }
        registered = [:]
    }

    /// Works out each agent's shortcut again and changes the hotkeys that differ: a new agent's
    /// is registered, a deleted one's goes, and one whose chord changed moves.
    func sync() {
        let contents = roster.contents
        resolved = AgentShortcuts.resolve(contents, launcher: launcher?.chord)
        let ids = Set(contents.agents.map(\.id))
        for id in registrars.keys where !ids.contains(id) {
            registrars.removeValue(forKey: id)?.unregister()
            registered[id] = nil
            problems[id] = nil
            targets[id] = nil
        }
        guard !isSuspended else { return }
        for agent in contents.agents {
            register(agent.id, resolved[agent.id]?.chord)
        }
    }

    private func register(_ id: String, _ chord: KeyChord?) {
        guard registered[id] != chord || (chord != nil && problems[id] != nil) else { return }
        guard let chord else {
            registrars[id]?.unregister()
            registered[id] = nil
            problems[id] = nil
            return
        }
        let registrar = registrars[id] ?? {
            let made = makeRegistrar(nextHotKeyID) { [weak self] in self?.pressed?(id) }
            nextHotKeyID += 1
            registrars[id] = made
            return made
        }()
        let status = registrar.register(chord)
        if status == noErr {
            registered[id] = chord
            problems[id] = nil
        } else {
            registered[id] = nil
            let name = roster.agent(id)?.name ?? "the agent"
            problems[id] = "\(chord.displayName(keys: keys())) did not register (error \(status)). Another app may hold it. Choose another shortcut for \(name)."
        }
    }

    /// Syncs again whenever the roster or the launcher's shortcut changes.
    private func follow() {
        withObservationTracking {
            _ = roster.contents
            _ = launcher?.trigger
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.sync()
                self?.follow()
            }
        }
    }

    // MARK: - While a recorder runs

    /// Takes every agent's hotkey away, so a recorder sees the chord.
    func suspendAgents() {
        guard !isSuspended else { return }
        isSuspended = true
        for registrar in registrars.values { registrar.unregister() }
        registered = [:]
    }

    func resumeAgents() {
        guard isSuspended else { return }
        isSuspended = false
        sync()
    }

    // MARK: - Reading

    /// The chord in effect for an agent, if any.
    func chord(for id: String) -> KeyChord? { resolved[id]?.chord }

    /// Each agent's chord in effect, by id, for the menu.
    var chords: [String: KeyChord] { resolved.compactMapValues(\.chord) }

    /// The shortcut as menus show it, such as `⌥⇧2`, or nil when there is none.
    func displayName(for id: String) -> String? { chord(for: id).map { $0.displayName(keys: keys()) } }

    /// What Settings changes for an agent, for its recorder.
    func target(for id: String) -> AgentShortcutTarget {
        if let target = targets[id] { return target }
        let target = AgentShortcutTarget(agentID: id, controller: self)
        targets[id] = target
        return target
    }

    // MARK: - Changing

    /// Sets an agent's shortcut. A chord that does not register leaves the one before in place.
    func set(_ shortcut: AgentShortcut, for id: String) -> ShortcutOutcome {
        guard let agent = roster.agent(id) else { return .rejected("There is no such agent.") }
        let before = agent.shortcut
        roster.setShortcut(shortcut, for: id)
        sync()
        if let problem = problems[id], !isSuspended {
            // Put the shortcut that worked back.
            roster.setShortcut(before, for: id)
            sync()
            let fallback = displayName(for: id).map { " \($0) still works." } ?? ""
            return .failed(problem.components(separatedBy: " Choose another").first.map { $0 + fallback } ?? problem)
        }
        return .applied(warning: systemConflict(for: id))
    }

    /// A warning when one of macOS's own shortcuts that is turned on uses the agent's chord.
    func systemConflict(for id: String) -> String? {
        guard let chord = chord(for: id) else { return nil }
        return SystemShortcut.conflict(for: chord, in: systemShortcuts(), keys: keys())
    }
}

/// One agent's shortcut, as its recorder in Settings, Agents changes it.
@MainActor
@Observable
final class AgentShortcutTarget: ShortcutTarget {
    let agentID: String
    @ObservationIgnored private unowned let controller: AgentShortcutsController

    init(agentID: String, controller: AgentShortcutsController) {
        self.agentID = agentID
        self.controller = controller
    }

    private var entry: AgentEntry? { controller.roster.agent(agentID) }

    var chord: KeyChord? { controller.chord(for: agentID) }
    var displayName: String? { controller.displayName(for: agentID) }
    var spokenName: String? { chord?.spokenName(keys: keys()) }
    var keys: () -> any KeyCharacterSource { controller.keys }

    /// True when the agent has its default, whether or not it holds it now.
    var isDefault: Bool { entry?.shortcut == .standard }

    var accessibilityName: String { "\(entry?.name ?? "Agent")'s shortcut" }

    /// Why the shortcut does not work: it did not register, or its default is another's.
    var problem: String? {
        if let problem = controller.problems[agentID] { return problem }
        if case .setAside(let chord, let holder)? = controller.resolved[agentID] {
            return AgentShortcuts.setAsideNote(chord, heldBy: holder, agentName: entry?.name ?? "the agent", keys: keys())
        }
        return nil
    }

    var systemConflict: String? { controller.systemConflict(for: agentID) }

    func rejection(for chord: KeyChord) -> String? {
        AgentShortcuts.rejection(
            for: chord, agentID: agentID, in: controller.roster.contents, launcher: controller.launcher?.chord, keys: keys())
    }

    func suspend() {
        controller.suspendAgents()
        controller.launcher?.suspendHotKey()
    }

    func resume() {
        controller.launcher?.resumeHotKey()
        controller.resumeAgents()
    }

    func set(_ chord: KeyChord) -> ShortcutOutcome {
        if let reason = rejection(for: chord) { return .rejected(reason) }
        return controller.set(.chord(chord), for: agentID)
    }

    func clear() {
        _ = controller.set(.none, for: agentID)
    }

    func restoreDefault() -> ShortcutOutcome {
        controller.set(.standard, for: agentID)
    }
}
