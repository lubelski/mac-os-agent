import AppKit
import Carbon.HIToolbox
import Foundation
import MacOSAgentCore
import Testing
@testable import mac_os_agent

/// Each agent's own shortcut, through stand-in hotkeys that never register anything system
/// wide and preferences of their own, so nothing here touches the installed app's.
@MainActor
@Suite(.serialized) struct AgentShortcutsAppTests {
    init() { _ = NSApplication.shared }

    private static let optionShift1 = KeyChord(keyCode: UInt16(kVK_ANSI_1), modifiers: [.option, .shift])
    private static let optionShift2 = KeyChord(keyCode: UInt16(kVK_ANSI_2), modifiers: [.option, .shift])
    private static let controlOptionK = KeyChord(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option])
    private static let launcherChord = KeyChord(keyCode: UInt16(kVK_Space), modifiers: [.option, .shift])

    private let mac = AgentEntry(.first, model: "m")
    private let bob = AgentEntry(id: "bob", name: "Bob", subtitle: "", model: "m")

    /// The hotkeys made, by id, and what pressing each calls.
    @MainActor private final class Hotkeys {
        var made: [(hotKey: StandInHotKey, press: () -> Void)] = []
        var taken: Set<KeyChord> = []
        /// What each holds now.
        var held: Set<KeyChord> { Set(made.compactMap(\.hotKey.registered)) }
    }

    @MainActor private struct Harness {
        let roster: AgentRoster
        let launcherHotKey = StandInHotKey()
        let launcher: SummonTriggerController
        let hotkeys = Hotkeys()
        let shortcuts: AgentShortcutsController
        let defaults: UserDefaults
        var pressed: [String] = []

        init(_ agents: [AgentEntry], launcherChord: KeyChord? = nil) {
            let name = "mac-os-agent-agent-shortcuts-\(UUID().uuidString)"
            defaults = UserDefaults(suiteName: name)!
            defaults.removePersistentDomain(forName: name)
            if let launcherChord { SummonTriggerSetting.save(.keyChord(launcherChord), defaults) }
            roster = .inMemory(agents)
            launcher = SummonTriggerController(
                registrar: launcherHotKey, defaults: defaults, systemShortcuts: { [] }, keys: { USKeyboardLayout() })
            launcher.start()
            let hotkeys = hotkeys
            shortcuts = AgentShortcutsController(
                roster: roster, launcher: launcher, keys: { USKeyboardLayout() }, systemShortcuts: { [] },
                makeRegistrar: { _, press in
                    let hotKey = StandInHotKey()
                    hotKey.taken = hotkeys.taken
                    hotkeys.made.append((hotKey, press))
                    return hotKey
                })
        }
    }

    /// Lets the controller follow a change to the roster, which it hears after the change.
    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(20))
    }

    @Test func eachAgentRegistersItsDefaultAndAPressCallsIt() throws {
        let harness = Harness([mac, bob])
        var pressed: [String] = []
        harness.shortcuts.pressed = { pressed.append($0) }
        #expect(harness.shortcuts.start().isEmpty)
        #expect(harness.hotkeys.held == [Self.optionShift1, Self.optionShift2])
        #expect(harness.shortcuts.chord(for: "first") == Self.optionShift1)
        #expect(harness.shortcuts.displayName(for: "bob") == "⌥⇧2")
        // Each hotkey calls for its own agent.
        for made in harness.hotkeys.made { made.press() }
        #expect(pressed == ["first", "bob"])
    }

    /// Adding an agent registers its default, and deleting one unregisters its shortcut. A
    /// default follows its agent's place in the list.
    @Test func addingAndDeletingApplyLive() async throws {
        let harness = Harness([mac, bob])
        harness.shortcuts.start()
        harness.roster.add(AgentEntry(id: "jane", name: "Jane", subtitle: "", model: "m"))
        await settle()
        #expect(harness.shortcuts.chord(for: "jane") == KeyChord(keyCode: UInt16(kVK_ANSI_3), modifiers: [.option, .shift]))
        #expect(harness.hotkeys.held.count == 3)
        harness.roster.remove("first")
        await settle()
        #expect(harness.shortcuts.chord(for: "first") == nil)
        #expect(harness.shortcuts.chord(for: "bob") == Self.optionShift1)
        #expect(harness.shortcuts.chord(for: "jane") == Self.optionShift2)
        #expect(harness.hotkeys.held == [Self.optionShift1, Self.optionShift2])
    }

    @Test func aRecordedChordNoneAndTheDefault() throws {
        let harness = Harness([mac, bob])
        harness.shortcuts.start()
        let target = harness.shortcuts.target(for: "bob")
        #expect(target.isDefault)
        #expect(target.set(Self.controlOptionK) == .applied(warning: nil))
        #expect(harness.roster.agent("bob")?.shortcut == .chord(Self.controlOptionK))
        #expect(harness.hotkeys.held == [Self.optionShift1, Self.controlOptionK])
        #expect(!target.isDefault)
        target.clear()
        #expect(harness.roster.agent("bob")?.shortcut == AgentShortcut.none)
        #expect(target.chord == nil)
        #expect(harness.hotkeys.held == [Self.optionShift1])
        #expect(target.restoreDefault() == .applied(warning: nil))
        #expect(target.chord == Self.optionShift2)
        #expect(harness.hotkeys.held == [Self.optionShift1, Self.optionShift2])
    }

    /// The recorder refuses a chord another agent or the launcher holds, naming which, and the
    /// launcher's refuses an agent's.
    @Test func aChordAnotherHoldsIsRefused() throws {
        let harness = Harness([mac, bob])
        harness.shortcuts.start()
        let bob = harness.shortcuts.target(for: "bob")
        #expect(bob.rejection(for: Self.optionShift1) == "⌥⇧1 shows or hides Mac's chat. Choose another.")
        #expect(bob.set(Self.optionShift1) == .rejected("⌥⇧1 shows or hides Mac's chat. Choose another."))
        #expect(bob.rejection(for: Self.launcherChord) == "⌥⇧Space shows the launcher. Choose another.")
        // The launcher's own rules refuse ⌥⇧ with a digit already, so give Bob another chord to test.
        #expect(bob.set(Self.controlOptionK) == .applied(warning: nil))
        #expect(harness.launcher.rejection(for: Self.controlOptionK) == "⌃⌥K shows or hides Bob's chat. Choose another.")
        #expect(harness.launcher.set(Self.controlOptionK) == .rejected("⌃⌥K shows or hides Bob's chat. Choose another."))

        // The recorder stays recording with the reason, so another chord can be tried.
        let recorder = ShortcutRecorderModel(controller: bob)
        recorder.startRecording()
        recorder.record(Self.optionShift1)
        #expect(recorder.isRecording)
        #expect(recorder.status?.text == "⌥⇧1 shows or hides Mac's chat. Choose another.")
        recorder.cancel()
    }

    /// A chord another app holds fails to register, and says so in the pane. Recording a new
    /// one that fails keeps the one that worked.
    @Test func aChordAnotherAppHoldsIsReported() throws {
        let harness = Harness([mac, bob])
        harness.hotkeys.taken = [Self.optionShift2]
        let problems = harness.shortcuts.start()
        #expect(problems.count == 1)
        let bob = harness.shortcuts.target(for: "bob")
        #expect(bob.problem?.hasPrefix("⌥⇧2 did not register") == true)
        #expect(bob.set(Self.controlOptionK) == .applied(warning: nil))
        #expect(bob.problem == nil)
        // Bob moved off ⌥⇧2, but another app still holds it, so Mac keeps ⌥⇧1.
        let mac = harness.shortcuts.target(for: "first")
        if case .failed(let reason) = mac.set(Self.optionShift2) {
            #expect(reason.hasSuffix("⌥⇧1 still works."))
        } else {
            Issue.record("⌥⇧2 should fail to register")
        }
        #expect(mac.chord == Self.optionShift1)
        #expect(harness.roster.agent("first")?.shortcut == .standard)
    }

    /// While a recorder runs, every hotkey of the app is away, so it records the chord.
    @Test func recordingTakesEveryHotkeyAway() throws {
        let harness = Harness([mac, bob])
        harness.shortcuts.start()
        let recorder = ShortcutRecorderModel(controller: harness.shortcuts.target(for: "bob"))
        recorder.startRecording()
        #expect(harness.hotkeys.held.isEmpty)
        #expect(harness.launcherHotKey.registered == nil)
        recorder.cancel()
        #expect(harness.hotkeys.held == [Self.optionShift1, Self.optionShift2])
        #expect(harness.launcherHotKey.registered == Self.launcherChord)
        // The launcher's recorder too.
        let launcherRecorder = ShortcutRecorderModel(controller: harness.launcher)
        launcherRecorder.startRecording()
        #expect(harness.hotkeys.held.isEmpty)
        launcherRecorder.cancel()
        #expect(harness.hotkeys.held.count == 2)
    }

    /// A default whose chord the launcher holds is set aside, and the pane says why.
    @Test func aDefaultTheLauncherHoldsIsSetAside() throws {
        let harness = Harness([mac, bob], launcherChord: Self.optionShift1)
        harness.shortcuts.start()
        let mac = harness.shortcuts.target(for: "first")
        #expect(mac.chord == nil)
        #expect(mac.problem == "⌥⇧1 is the launcher's shortcut, so Mac has none. Record another.")
        #expect(harness.hotkeys.held == [Self.optionShift2])
        // Recording another gives Mac one.
        #expect(mac.set(Self.controlOptionK) == .applied(warning: nil))
        #expect(mac.problem == nil)
    }
}

/// An agent's shortcut shows or hides its chat, driven through the real panels with stand-in
/// screens, as the other chat tests are.
@MainActor
@Suite(.serialized) struct AgentShortcutToggleTests {
    init() { _ = NSApplication.shared }

    private let data = FileManager.default.temporaryDirectory
        .appending(path: "mac-os-agent-shortcut-toggle-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let suiteName = "mac-os-agent-shortcut-toggle-\(UUID().uuidString)"
    private let standIn = StandInScreens()
    private let recorder = WindowRecorder()
    private let dock = DockRecorder()

    private func makeChats(mode: ChatsOpenIn) throws -> (AgentChats, UserDefaults) {
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let roster = AgentRoster.inMemory([
            AgentEntry(.first, model: "m"), AgentEntry(id: "bob", name: "Bob", subtitle: "", model: "m"),
        ])
        let factory = AgentFactory(
            providerAccess: .gateway(URL(string: "http://127.0.0.1:9")!), installationID: UUID(), dataFolder: data,
            skills: SkillLibrary(folder: data.appending(path: "skills"), settingsFile: data.appending(path: "skill-settings.json")),
            usageLog: nil, images: ImageFolder(folder: data.appending(path: "images", directoryHint: .isDirectory)),
            runScriptHelper: nil)
        let shared = AgentSession.Shared(toolSources: [:], instantActions: InstantActions(), skillCommands: nil)
        let (standIn, recorder, dock) = (standIn, recorder, dock)
        let chats = AgentChats(roster: roster, usageLog: nil, defaults: defaults) { session, keys in
            let panel = SummonPanel(
                session: session, remembersFrame: false, placementDefaults: defaults, placementKeys: keys,
                screens: { standIn.screens }, mouseLocation: { standIn.mouse })
            panel.orderIn = { _, makeKey in recorder.orderedIn.append(makeKey) }
            panel.orderAway = { _ in recorder.orderedAway += 1 }
            panel.drivesSlidesWithTheDisplay = false
            panel.reduceMotion = { true }
            dock.standIn(for: panel)
            return panel
        }
        chats.mode = mode
        for entry in roster.agents {
            chats.add(AgentRuntime(
                entry, factory: factory, roster: roster, account: ModelAccount(signedIn: true), problems: ProblemLog(),
                mcpSettings: nil, shared: shared))
        }
        return (chats, defaults)
    }

    private func tearDown(_ chats: AgentChats, _ defaults: UserDefaults) {
        for id in chats.order { chats.remove(agentID: id) }
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: data)
    }

    @Test func aPressShowsTheChatWithFocusAndASecondHidesIt() throws {
        let (chats, defaults) = try makeChats(mode: .windowEach)
        defer { tearDown(chats, defaults) }
        let bob = try #require(chats.panel(for: "bob"))
        #expect(chats.toggleChat(agentID: "bob"))
        #expect(bob.isPresented && bob.isOrderedIn)
        #expect(recorder.orderedIn.last == true, "with keyboard focus")
        // In front with focus: the shortcut hides it.
        bob.hasFocus = { _ in true }
        chats.toggleChat(agentID: "bob")
        #expect(!bob.isPresented)
        #expect(!chats.toggleChat(agentID: "nobody"))
    }

    /// Showing but behind another app: the shortcut brings it forward rather than hiding it.
    @Test func aChatBehindAnotherAppComesForward() throws {
        let (chats, defaults) = try makeChats(mode: .windowEach)
        defer { tearDown(chats, defaults) }
        let bob = try #require(chats.panel(for: "bob"))
        chats.toggleChat(agentID: "bob")
        bob.hasFocus = { _ in false }
        let before = recorder.orderedIn.count
        chats.toggleChat(agentID: "bob")
        #expect(bob.isPresented)
        #expect(recorder.orderedIn.count == before + 1)
        #expect(recorder.orderedIn.last == true)
    }

    @Test func aMinimizedChatComesBackFromTheDock() throws {
        let (chats, defaults) = try makeChats(mode: .windowEach)
        defer { tearDown(chats, defaults) }
        let bob = try #require(chats.panel(for: "bob"))
        chats.toggleChat(agentID: "bob")
        bob.minimize()
        #expect(bob.isMinimized)
        chats.toggleChat(agentID: "bob")
        #expect(dock.restored == 1)
        #expect(!bob.isMinimized && bob.isPresented)
    }

    /// With the drawer, the one window shows with that agent chosen.
    @Test func withTheDrawerTheOneWindowShowsThatAgent() throws {
        let (chats, defaults) = try makeChats(mode: .drawer)
        defer { tearDown(chats, defaults) }
        let mac = try #require(chats.panel(for: "first"))
        let bob = try #require(chats.panel(for: "bob"))
        chats.toggleChat(agentID: "first")
        #expect(chats.shownID == "first")
        chats.toggleChat(agentID: "bob")
        #expect(chats.shownID == "bob")
        #expect(bob.isPresented)
        #expect(!mac.isPresented)
        #expect(chats.drawerModel.selectedID == "bob")
    }
}
