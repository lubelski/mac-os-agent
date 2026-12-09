import AppKit
import Foundation
import MacOSAgentCore
import Testing
@testable import mac_os_agent

/// What the Dock does with a chat, as AppKit would report it, recorded so nothing goes to the
/// Dock. Each stand-in posts the notification AppKit posts once the window is there.
@MainActor
final class DockRecorder {
    var minimized = 0
    var restored = 0

    func standIn(for panel: SummonPanel) {
        panel.miniaturizeWindow = { [weak self] panel in
            self?.minimized += 1
            NotificationCenter.default.post(name: NSWindow.didMiniaturizeNotification, object: panel)
        }
        panel.deminiaturizeWindow = { [weak self] panel in
            self?.restored += 1
            NotificationCenter.default.post(name: NSWindow.didDeminiaturizeNotification, object: panel)
        }
    }

    /// A click on the chat's Dock tile: AppKit brings it back itself.
    static func clickTile(of panel: SummonPanel) {
        NotificationCenter.default.post(name: NSWindow.didDeminiaturizeNotification, object: panel)
    }
}

/// Chat windows minimize to the Dock and come back by every way a chat is shown, driven
/// through the real panels and `AgentChats` with stand-in screens. No window goes on screen
/// or to the Dock: ordering in and out and the Dock are recorded.
@MainActor
@Suite(.serialized) struct ChatMinimizeTests {
    init() { _ = NSApplication.shared }

    private let data = FileManager.default.temporaryDirectory
        .appending(path: "mac-os-agent-minimize-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let suiteName = "mac-os-agent-minimize-\(UUID().uuidString)"
    private let standIn = StandInScreens()
    private let recorder = WindowRecorder()
    private let dock = DockRecorder()

    private func makeChats(mode: ChatsOpenIn) throws -> (AgentChats, UserDefaults) {
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let mac = AgentEntry(.first, model: "gpt-6-luna")
        let bob = AgentEntry(id: "bob", name: "Bob", subtitle: "Files and folders", model: "gpt-6.2-sol")
        let roster = AgentRoster.inMemory([mac, bob])
        let factory = AgentFactory(
            providerAccess: .gateway(URL(string: "http://127.0.0.1:9")!), installationID: UUID(), dataFolder: data,
            skills: SkillLibrary(folder: data.appending(path: "skills"), settingsFile: data.appending(path: "skill-settings.json")),
            usageLog: nil, images: ImageFolder(folder: data.appending(path: "images", directoryHint: .isDirectory)),
            runScriptHelper: nil)
        let shared = AgentSession.Shared(toolSources: [:], instantActions: InstantActions(), skillCommands: nil)
        let standIn = standIn
        let recorder = recorder
        let dock = dock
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

    /// Shows Mac's chat and minimizes it, checking it went to the Dock and counts as hidden.
    private func showAndMinimize(_ chats: AgentChats) throws -> SummonPanel {
        let mac = try #require(chats.panel(for: "first"))
        chats.showChat(agentID: "first")
        #expect(mac.isPresented && mac.isOrderedIn)
        mac.minimize()
        #expect(dock.minimized == 1)
        #expect(mac.isMinimized)
        #expect(!mac.isPresented)
        #expect(!mac.isOrderedIn)
        return mac
    }

    /// Back from the Dock: shown, ordered in with focus, and off the Dock.
    private func expectRestored(_ panel: SummonPanel) {
        #expect(!panel.isMinimized)
        #expect(panel.isPresented)
        #expect(panel.isOrderedIn)
        #expect(recorder.orderedIn.last == true)
    }

    @Test func aChatMinimizesAndCountsAsHidden() throws {
        let (chats, defaults) = try makeChats(mode: .windowEach)
        defer { tearDown(chats, defaults) }
        let mac = try showAndMinimize(chats)
        // Hidden as far as the menu and Command-M go: a second minimize does nothing.
        mac.minimize()
        #expect(dock.minimized == 1)
        #expect(mac.placement.barIsHovered == false)
    }

    @Test func itComesBackByItsDockTile() throws {
        let (chats, defaults) = try makeChats(mode: .windowEach)
        defer { tearDown(chats, defaults) }
        let mac = try showAndMinimize(chats)
        DockRecorder.clickTile(of: mac)
        expectRestored(mac)
        // AppKit brought it back itself, so the app asked nothing of the Dock.
        #expect(dock.restored == 0)
    }

    /// The launcher's agent rows and the menu's agents both show a chat through `showChat`.
    @Test func itComesBackWhenItsAgentIsChosen() throws {
        let (chats, defaults) = try makeChats(mode: .windowEach)
        defer { tearDown(chats, defaults) }
        let mac = try showAndMinimize(chats)
        chats.showChat(agentID: "first")
        #expect(dock.restored == 1)
        expectRestored(mac)
    }

    @Test func itComesBackWhenAMessageIsSentToIt() throws {
        let (chats, defaults) = try makeChats(mode: .windowEach)
        defer { tearDown(chats, defaults) }
        let mac = try showAndMinimize(chats)
        chats.send("hello", toAgent: "first")
        #expect(dock.restored == 1)
        expectRestored(mac)
    }

    /// The menu bar icon toggles the default agent's chat: a minimized one comes back, never hides.
    @Test func itComesBackWhenTheMenuBarIconIsClicked() throws {
        let (chats, defaults) = try makeChats(mode: .windowEach)
        defer { tearDown(chats, defaults) }
        let mac = try showAndMinimize(chats)
        mac.toggle()
        #expect(dock.restored == 1)
        expectRestored(mac)
    }

    /// Unread replies count while the chat is in the Dock, and stop counting once it is back.
    @Test func aMinimizedChatIsNotInFront() throws {
        let (chats, defaults) = try makeChats(mode: .windowEach)
        defer { tearDown(chats, defaults) }
        let mac = try #require(chats.panel(for: "first"))
        // Stand in focus, as if the chat were key the whole time.
        mac.hasFocus = { _ in true }
        chats.showChat(agentID: "first")
        let attendedWhenShown = mac.session.windowIsAttended()
        #expect(attendedWhenShown)
        mac.minimize()
        let attendedWhenMinimized = mac.session.windowIsAttended()
        #expect(!attendedWhenMinimized)
        DockRecorder.clickTile(of: mac)
        let attendedWhenBack = mac.session.windowIsAttended()
        #expect(attendedWhenBack)
    }

    /// A reply that arrives while the chat is minimized is unread, and showing the chat reads it.
    @Test func aReplyWhileMinimizedIsUnreadUntilTheChatComesBack() async throws {
        let folder = data.appending(path: "unread", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: data) }
        let thread = try ThreadStore(fileURL: folder.appending(path: "thread.jsonl"))
        let loop = AgentLoop(provider: EchoProvider(), thread: thread, tools: [], episodeTimeout: { 1800 })
        let session = AgentSession(loop: loop, account: ModelAccount(signedIn: true), episodeTimeout: { 1800 })
        session.chatTitle = .init(name: "Mac", subtitle: "Anything on this Mac")
        let panel = SummonPanel(
            session: session, remembersFrame: false, screens: { [standIn] in standIn.screens },
            mouseLocation: { [standIn] in standIn.mouse })
        let recorder = recorder
        panel.orderIn = { _, makeKey in recorder.orderedIn.append(makeKey) }
        panel.orderAway = { _ in recorder.orderedAway += 1 }
        panel.drivesSlidesWithTheDisplay = false
        panel.reduceMotion = { true }
        panel.hasFocus = { _ in true }
        dock.standIn(for: panel)
        panel.summon()
        panel.minimize()
        session.draft = "hello"
        session.submit()
        await session.waitUntilIdle()
        #expect(session.unreadReplies.count == 1)
        panel.summon()
        #expect(session.unreadReplies.count == 0)
        #expect(dock.restored == 1)
    }

    /// With the drawer, the shared window goes to the Dock and comes back as one, still showing
    /// the same agent.
    @Test func withTheDrawerTheSharedWindowMinimizesAndComesBackAsOne() throws {
        let (chats, defaults) = try makeChats(mode: .drawer)
        defer { tearDown(chats, defaults) }
        let mac = try showAndMinimize(chats)
        #expect(chats.shownID == "first")
        DockRecorder.clickTile(of: mac)
        expectRestored(mac)
        #expect(chats.shownID == "first")
        #expect(chats.drawerModel.selectedID == "first")
    }

    /// Choosing another agent while the shared window is in the Dock shows that agent's chat in
    /// its place, and takes the minimized one off the Dock, so there stays one window.
    @Test func withTheDrawerChoosingAnotherAgentTakesTheMinimizedOnesPlace() throws {
        let (chats, defaults) = try makeChats(mode: .drawer)
        defer { tearDown(chats, defaults) }
        let mac = try #require(chats.panel(for: "first"))
        let bob = try #require(chats.panel(for: "bob"))
        chats.showChat(agentID: "first")
        let glass = try #require(mac.placedFrame)
        mac.minimize()
        let away = recorder.orderedAway
        chats.showChat(agentID: "bob")
        #expect(chats.shownID == "bob")
        #expect(bob.isPresented)
        #expect(bob.placedFrame == glass)
        #expect(!mac.isMinimized)
        #expect(!mac.isPresented)
        #expect(recorder.orderedAway == away + 1, "the minimized chat leaves the Dock")
        #expect(dock.restored == 0)
    }

    /// Turning the drawer on while a chat is minimized and none shows keeps it as the one window.
    @Test func turningTheDrawerOnKeepsAMinimizedChatAsTheWindow() throws {
        let (chats, defaults) = try makeChats(mode: .windowEach)
        defer { tearDown(chats, defaults) }
        let mac = try showAndMinimize(chats)
        chats.mode = .drawer
        #expect(chats.shownID == "first")
        #expect(mac.isMinimized)
    }

    /// The incognito window has no minimize control and never minimizes.
    @Test func theIncognitoWindowNeverMinimizes() throws {
        let session = AgentSession(
            incognito: { AgentLoop(provider: EchoProvider(), thread: InMemoryThreadStore(), tools: [], episodeTimeout: { .infinity }) },
            account: ModelAccount(signedIn: true))
        let panel = SummonPanel(
            session: session, role: .incognito, remembersFrame: false, screens: { [standIn] in standIn.screens },
            mouseLocation: { [standIn] in standIn.mouse })
        let recorder = recorder
        panel.orderIn = { _, makeKey in recorder.orderedIn.append(makeKey) }
        panel.orderAway = { _ in recorder.orderedAway += 1 }
        panel.drivesSlidesWithTheDisplay = false
        dock.standIn(for: panel)
        #expect(panel.placement.minimize == nil)
        #expect(!panel.styleMask.contains(.miniaturizable))
        panel.summon()
        panel.minimize()
        #expect(dock.minimized == 0)
        #expect(panel.isPresented)
    }

    /// A chat can go to the Dock, and nothing zooms or goes full screen.
    @Test func aChatMinimizesButNeverZoomsOrGoesFullScreen() throws {
        let (chats, defaults) = try makeChats(mode: .windowEach)
        defer { tearDown(chats, defaults) }
        let mac = try #require(chats.panel(for: "first"))
        #expect(mac.styleMask.contains(.miniaturizable))
        #expect(mac.placement.minimize != nil)
        #expect(!mac.collectionBehavior.contains(.fullScreenPrimary))
    }

    /// Command-M is in the Window menu and minimizes the chat in front.
    @Test func commandMIsInTheWindowMenu() throws {
        let menu = MainMenu.windowMenu()
        let item = try #require(menu.items.first { $0.action == #selector(NSWindow.performMiniaturize(_:)) })
        #expect(item.keyEquivalent == "m")
        #expect(item.keyEquivalentModifierMask == .command)
    }

    @Test func commandMMinimizesAShownChat() throws {
        let (chats, defaults) = try makeChats(mode: .windowEach)
        defer { tearDown(chats, defaults) }
        let mac = try #require(chats.panel(for: "first"))
        let item = NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        #expect(!mac.validateMenuItem(item), "nothing to minimize while hidden")
        chats.showChat(agentID: "first")
        #expect(mac.validateMenuItem(item))
        mac.performMiniaturize(nil)
        #expect(mac.isMinimized)
    }
}
