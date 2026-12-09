import AppKit
import Foundation
import MacOSAgentCore
import Testing
@testable import mac_os_agent

/// The chats in one window with a drawer, driven through the real panels with stand-in
/// screens and a defaults suite of their own. No window goes on screen: ordering in and out is
/// recorded, and the drawer is made but never shown.
@MainActor
@Suite(.serialized) struct ChatDrawerTests {
    init() { _ = NSApplication.shared }

    private let data = FileManager.default.temporaryDirectory
        .appending(path: "mac-os-agent-drawer-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let suiteName = "mac-os-agent-drawer-\(UUID().uuidString)"
    private let standIn = StandInScreens()
    private let recorder = WindowRecorder()

    private func makeChats(mode: ChatsOpenIn) throws -> (AgentChats, UserDefaults) {
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let mac = AgentEntry(.first, model: "gpt-6-luna")
        let bob = AgentEntry(id: "bob", name: "Bob", subtitle: "Files and folders", model: "gpt-6.2-sol")
        let jane = AgentEntry(id: "jane", name: "Jane", subtitle: "Research and writing", model: "gpt-6-luna")
        let roster = AgentRoster.inMemory([mac, bob, jane])
        let factory = AgentFactory(
            providerAccess: .gateway(URL(string: "http://127.0.0.1:9")!), installationID: UUID(), dataFolder: data,
            skills: SkillLibrary(folder: data.appending(path: "skills"), settingsFile: data.appending(path: "skill-settings.json")),
            usageLog: nil, images: ImageFolder(folder: data.appending(path: "images", directoryHint: .isDirectory)),
            runScriptHelper: nil)
        let shared = AgentSession.Shared(toolSources: [:], instantActions: InstantActions(), skillCommands: nil)
        let standIn = standIn
        let recorder = recorder
        let chats = AgentChats(roster: roster, usageLog: nil, defaults: defaults) { session, keys in
            let panel = SummonPanel(
                session: session, remembersFrame: false, placementDefaults: defaults, placementKeys: keys,
                screens: { standIn.screens }, mouseLocation: { standIn.mouse })
            panel.orderIn = { _, makeKey in recorder.orderedIn.append(makeKey) }
            panel.orderAway = { _ in recorder.orderedAway += 1 }
            panel.drivesSlidesWithTheDisplay = false
            panel.reduceMotion = { true }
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

    @Test func theDrawerListsTheAgentsInTheRostersOrder() throws {
        let (chats, defaults) = try makeChats(mode: .drawer)
        defer { tearDown(chats, defaults) }
        #expect(chats.drawerModel.items.map(\.name) == ["Mac", "Bob", "Jane"])
        #expect(chats.drawerModel.items.map(\.subtitle) == ["Anything on this Mac", "Files and folders", "Research and writing"])
        // Every chat's title bar has the drawer's button, open by default.
        #expect(chats.panels.values.allSatisfy { $0.session.drawerIsOpen == true })
    }

    /// Choosing another agent shows its chat in the same window: it takes the shown one's
    /// place, and that one hides.
    @Test func choosingAnAgentShowsItsChatInTheSameWindow() throws {
        let (chats, defaults) = try makeChats(mode: .drawer)
        defer { tearDown(chats, defaults) }
        let mac = try #require(chats.panel(for: "first"))
        let bob = try #require(chats.panel(for: "bob"))
        chats.showChat(agentID: "first")
        let glass = try #require(mac.placedFrame)
        #expect(chats.shownID == "first")

        chats.drawerModel.choose("bob")
        #expect(chats.shownID == "bob")
        #expect(chats.drawerModel.selectedID == "bob")
        #expect(bob.isPresented)
        #expect(!mac.isPresented)
        #expect(bob.placedFrame == glass)
    }

    /// Sending from the launcher reaches the agent through the same window.
    @Test func sendingToAnotherAgentSwapsTheChat() throws {
        let (chats, defaults) = try makeChats(mode: .drawer)
        defer { tearDown(chats, defaults) }
        chats.showChat(agentID: "first")
        chats.send("tidy my Downloads", toAgent: "jane")
        #expect(chats.shownID == "jane")
        #expect(chats.panel(for: "jane")?.isPresented == true)
        #expect(chats.panel(for: "first")?.isPresented == false)
    }

    @Test func theDrawersButtonOpensAndClosesItAndIsKept() throws {
        let (chats, defaults) = try makeChats(mode: .drawer)
        defer { tearDown(chats, defaults) }
        chats.toggleDrawer()
        #expect(!chats.drawerIsOpen)
        #expect(chats.panels.values.allSatisfy { $0.session.drawerIsOpen == false })
        #expect(defaults.object(forKey: AgentChats.drawerOpenKey) as? Bool == false)
    }

    @Test func withAWindowEachEveryChatIsItsOwnWindow() throws {
        let (chats, defaults) = try makeChats(mode: .windowEach)
        defer { tearDown(chats, defaults) }
        chats.showChat(agentID: "first")
        chats.showChat(agentID: "bob")
        #expect(chats.panel(for: "first")?.isPresented == true)
        #expect(chats.panel(for: "bob")?.isPresented == true)
        #expect(chats.shownID == nil)
        #expect(chats.panels.values.allSatisfy { $0.session.drawerIsOpen == nil })
    }

    /// A change of the setting applies at once: to the drawer, one chat stays and the others hide.
    @Test func changingTheSettingAppliesAtOnce() throws {
        let (chats, defaults) = try makeChats(mode: .windowEach)
        defer { tearDown(chats, defaults) }
        chats.showChat(agentID: "first")
        chats.showChat(agentID: "bob")
        chats.mode = .drawer
        #expect(chats.shownID == "first")
        #expect(chats.panel(for: "bob")?.isPresented == false)
        #expect(chats.panels.values.allSatisfy { $0.session.drawerIsOpen == true })
        chats.mode = .windowEach
        #expect(chats.shownID == nil)
        #expect(chats.panels.values.allSatisfy { $0.session.drawerIsOpen == nil })
    }

    @Test func theDrawerSitsDownTheChatsLeftSide() {
        let glass = CGRect(x: 400, y: 200, width: 640, height: 560)
        let drawer = ChatDrawerWindow.frame(beside: glass)
        #expect(drawer.width == ChatDrawerWindow.width)
        #expect(drawer.maxX == glass.minX + ChatDrawerWindow.underChat)
        #expect(drawer.height == (560 * 0.9).rounded())
        #expect(abs(drawer.midY - glass.midY) <= 1)
    }
}
