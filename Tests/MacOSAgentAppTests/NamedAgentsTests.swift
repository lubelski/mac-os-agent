import AppKit
import Foundation
import MacOSAgentCore
import Testing
@testable import mac_os_agent

/// The named agents experiment's chat windows, driven through the real panels with stand-in
/// screens and a defaults suite of their own. No window goes on screen: ordering in and out is
/// recorded, and nothing reads or writes the owner's saved frames.
@MainActor
@Suite(.serialized) struct NamedAgentsTests {
    init() { _ = NSApplication.shared }

    private let data = FileManager.default.temporaryDirectory
        .appending(path: "mac-os-agent-named-agents-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let suiteName = "mac-os-agent-named-agents-\(UUID().uuidString)"
    private let standIn = StandInScreens()
    private let recorder = WindowRecorder()
    private let mac = AgentEntry(.first, model: "gpt-6-luna")
    private let bob = AgentEntry(id: "bob", name: "Bob", subtitle: "Files and folders", model: "gpt-6.2-sol")

    private var factory: AgentFactory {
        AgentFactory(
            providerAccess: .gateway(URL(string: "http://127.0.0.1:9")!),
            installationID: UUID(),
            dataFolder: data,
            skills: SkillLibrary(folder: data.appending(path: "skills"), settingsFile: data.appending(path: "skill-settings.json")),
            usageLog: nil,
            images: ImageFolder(folder: data.appending(path: "images", directoryHint: .isDirectory)),
            runScriptHelper: nil)
    }

    private struct Harness {
        let chats: AgentChats
        let runtimes: [AgentRuntime]
        let defaults: UserDefaults
    }

    private func makeHarness() throws -> Harness {
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let roster = AgentRoster.inMemory([mac, bob])
        let shared = AgentSession.Shared(toolSources: [:], instantActions: InstantActions(), skillCommands: nil)
        let account = ModelAccount(signedIn: true)
        let factory = factory
        let runtimes = roster.agents.map {
            AgentRuntime($0, factory: factory, roster: roster, account: account, problems: ProblemLog(), mcpSettings: nil, shared: shared)
        }
        let standIn = standIn
        let recorder = recorder
        let chats = AgentChats(roster: roster, usageLog: nil) { session, keys in
            let panel = SummonPanel(
                session: session, remembersFrame: false, placementDefaults: defaults, placementKeys: keys,
                screens: { standIn.screens }, mouseLocation: { standIn.mouse })
            panel.orderIn = { _, makeKey in recorder.orderedIn.append(makeKey) }
            panel.orderAway = { _ in recorder.orderedAway += 1 }
            panel.drivesSlidesWithTheDisplay = false
            panel.reduceMotion = { true }
            return panel
        }
        for runtime in runtimes { chats.add(runtime) }
        return Harness(chats: chats, runtimes: runtimes, defaults: defaults)
    }

    private func tearDown(_ harness: Harness) {
        for id in harness.chats.order { harness.chats.remove(agentID: id) }
        harness.defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: data)
    }

    @Test func eachAgentHasAChatWithItsNameAndSubtitle() throws {
        let harness = try makeHarness()
        defer { tearDown(harness) }
        let (first, second) = (harness.runtimes[0].session, harness.runtimes[1].session)
        #expect(first.chatTitle == .init(name: "Mac", subtitle: "Anything on this Mac"))
        #expect(second.chatTitle == .init(name: "Bob", subtitle: "Files and folders"))
        #expect(first.isChat && !first.matchesInstantActions)
        #expect(first.showAbout != nil)
        #expect(harness.chats.order == ["first", "bob"])
    }

    /// Mac's window keeps the main panel's names, so it opens where the panel did. Bob's has
    /// names of its own.
    @Test func eachWindowKeepsItsPlaceUnderNamesOfItsOwn() throws {
        #expect(SummonPanel.PlacementKeys.agent(AgentDefinition.firstID) == .main)
        #expect(SummonPanel.PlacementKeys.main.preset == SummonPanel.presetKey)
        #expect(SummonPanel.PlacementKeys.main.centeredFrame == SummonPanel.centeredFrameKey)
        let bob = SummonPanel.PlacementKeys.agent("bob")
        #expect(bob.frameName == "SummonPanel.bob")
        #expect(bob.preset == "SummonPanelPreset.bob")

        let harness = try makeHarness()
        defer { tearDown(harness) }
        let panel = try #require(harness.chats.panel(for: "bob"))
        panel.choose(.slideOverRight)
        #expect(harness.defaults.string(forKey: "SummonPanelPreset.bob") == PanelPreset.slideOverRight.rawValue)
        #expect(harness.defaults.string(forKey: SummonPanel.presetKey) == nil)
    }

    @Test func aSecondWindowOpensCascadedFromTheFirst() throws {
        let harness = try makeHarness()
        defer { tearDown(harness) }
        let mac = try #require(harness.chats.panel(for: "first"))
        let bob = try #require(harness.chats.panel(for: "bob"))
        #expect(harness.chats.showChat(agentID: "first"))
        let macFrame = try #require(mac.placedFrame)
        #expect(harness.chats.showChat(agentID: "bob"))
        let bobFrame = try #require(bob.placedFrame)
        #expect(bobFrame.minX == macFrame.minX + PanelGeometry.cascadeStep)
        #expect(bobFrame.maxY == macFrame.maxY - PanelGeometry.cascadeStep)
    }

    @Test func showingAChatBringsItForwardWithFocus() throws {
        let harness = try makeHarness()
        defer { tearDown(harness) }
        #expect(harness.chats.showChat(agentID: "bob"))
        #expect(recorder.orderedIn.last == true)
        #expect(harness.chats.panel(for: "bob")?.isPresented == true)
        #expect(!harness.chats.showChat(agentID: "nobody"))
    }

    /// Sending always brings the chat forward, and the text goes to that agent's session.
    @Test func sendingToAnAgentShowsItsChatAndSends() async throws {
        let harness = try makeHarness()
        defer { tearDown(harness) }
        #expect(harness.chats.send("tidy my Downloads", toAgent: "bob"))
        #expect(harness.chats.panel(for: "bob")?.isPresented == true)
        let bob = harness.runtimes[1].session
        await bob.waitUntilIdle()
        #expect(bob.transcript.rows.contains { if case .user(let text, _, _) = $0.kind { text == "tidy my Downloads" } else { false } })
        #expect(harness.runtimes[0].session.transcript.rows.isEmpty)
        #expect(!harness.chats.send("hello", toAgent: "nobody"))
    }

    @Test func removingAnAgentTakesItsWindowAway() throws {
        let harness = try makeHarness()
        defer { tearDown(harness) }
        harness.chats.showChat(agentID: "bob")
        harness.chats.remove(agentID: "bob")
        #expect(harness.chats.panel(for: "bob") == nil)
        #expect(harness.chats.order == ["first"])
        #expect(!harness.chats.showChat(agentID: "bob"))
    }
}

/// A chat session, against a kept thread in a temporary folder.
@MainActor
@Suite(.serialized) struct ChatSessionTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "mac-os-agent-chat-tests-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func makeSession(provider: EchoProvider, chat: Bool, opened: @escaping (String) -> Void = { _ in }) throws -> (AgentSession, ThreadStore) {
        let thread = try ThreadStore(fileURL: folder.appending(path: "thread.jsonl"))
        let loop = AgentLoop(provider: provider, thread: thread, tools: [], episodeTimeout: { 1800 })
        let session = AgentSession(loop: loop, account: ModelAccount(signedIn: true), episodeTimeout: { 1800 })
        session.instantActions = InstantActions(applications: InstantActionPreview.applications, open: { opened($0.name) })
        if chat { session.chatTitle = .init(name: "Mac", subtitle: "Anything on this Mac") }
        return (session, thread)
    }

    /// A chat is only a chat: Return on an app's name sends it to the agent.
    @Test func returnInAChatNeverTakesAnInstantAction() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let provider = EchoProvider()
        var opened: [String] = []
        let (session, _) = try makeSession(provider: provider, chat: true) { opened.append($0) }
        session.draft = "xcode"
        #expect(session.instantActions.suggestion == nil)
        session.submit()
        await session.waitUntilIdle()
        #expect(opened.isEmpty)
        #expect(provider.requests.count == 1)
    }

    @Test func theMainPanelStillTakesIt() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let provider = EchoProvider()
        var opened: [String] = []
        let (session, _) = try makeSession(provider: provider, chat: false) { opened.append($0) }
        session.draft = "xcode"
        session.submit()
        try await Task.sleep(for: .milliseconds(100))
        #expect(opened == ["Xcode"])
        #expect(provider.requests.isEmpty)
    }

    @Test func aChatDrawsNoLineForAnAppOpened() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let (session, thread) = try makeSession(provider: EchoProvider(), chat: true)
        _ = try await thread.append(.userMessage(text: "hello"))
        _ = try await thread.append(.appOpened(.init(
            name: "Calendar", bundleIdentifier: "com.apple.iCal", path: "/System/Applications/Calendar.app", message: "opened")))
        await session.start()
        #expect(session.transcript.rows.allSatisfy { if case .line = $0.kind { false } else { true } })
        #expect(session.transcript.rows.contains { if case .user = $0.kind { true } else { false } })
    }

    @Test func repliesWhileTheWindowIsAwayAreUnreadUntilItIsShown() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let (session, _) = try makeSession(provider: EchoProvider(), chat: true)
        var attended = false
        session.windowIsAttended = { attended }
        session.draft = "hello"
        session.submit()
        await session.waitUntilIdle()
        #expect(session.unreadReplies.count == 1)
        session.windowAttended()
        #expect(session.unreadReplies.count == 0)
        attended = true
        session.draft = "again"
        session.submit()
        await session.waitUntilIdle()
        #expect(session.unreadReplies.count == 0)
    }

    /// The incognito window's usage lines are marked, so they count toward no agent.
    @Test func theIncognitoWindowsUsageCarriesItsOwnID() {
        let loop = IncognitoWindowController.makeLoop(provider: EchoProvider(), prompt: AgentPrompt(), usageLog: nil)
        #expect(loop.agentID == AgentDefinition.incognitoUsageID)
    }
}
