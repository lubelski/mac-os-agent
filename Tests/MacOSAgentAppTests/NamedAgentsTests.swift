import AppKit
import Foundation
import MacOSAgentCore
import Testing
@testable import mac_os_agent

/// Each agent's chat, shown in the chat surface. The surface never goes on screen: it has no
/// menu bar icon to hang from, and nothing reads or writes the owner's preferences.
@MainActor
@Suite(.serialized) struct NamedAgentsTests {
    init() { _ = NSApplication.shared }

    @Test func eachAgentHasAChatWithItsNameAndSubtitle() throws {
        let harness = AgentChatsHarness()
        defer { harness.tearDown() }
        let (first, second) = (harness.runtimes[0].session, harness.runtimes[1].session)
        #expect(first.chatTitle == .init(name: "Mac", subtitle: "Anything on this Mac"))
        #expect(second.chatTitle == .init(name: "Bob", subtitle: "Files and folders"))
        #expect(first.isChat)
        #expect(first.showAbout != nil)
        #expect(harness.surface.session("bob") === second)
        #expect(harness.surface.defaultAgentID() == "first")
        #expect(harness.surface.model.agents().map(\.id) == ["first", "bob"])
    }

    @Test func showingAChatPutsItInTheSurface() throws {
        let harness = AgentChatsHarness()
        defer { harness.tearDown() }
        #expect(harness.chats.showChat(agentID: "bob"))
        #expect(harness.shownID == "bob")
        #expect(harness.surface.model.session === harness.runtimes[1].session)
        #expect(!harness.chats.showChat(agentID: "nobody"))
        #expect(harness.shownID == "bob")
    }

    /// The session's own way to show itself, as a task that needs the chat uses, reaches the
    /// surface.
    @Test func theSessionShowsItselfInTheSurface() throws {
        let harness = AgentChatsHarness()
        defer { harness.tearDown() }
        harness.runtimes[1].session.showPanel?()
        #expect(harness.shownID == "bob")
    }

    /// The menu bar icon shows the default agent's chat when the surface has none yet, and
    /// tells the app to show the launcher when there is no agent at all.
    @Test func theMenuBarIconShowsTheDefaultAgent() throws {
        let harness = AgentChatsHarness(defaultAgentID: "bob")
        defer { harness.tearDown() }
        #expect(harness.chats.menuBarClick())
        #expect(harness.shownID == "bob")

        let empty = AgentChatsHarness(agents: [])
        defer { empty.tearDown() }
        #expect(!empty.chats.menuBarClick())
    }

    /// Sending always brings the chat forward, and the text goes to that agent's session.
    @Test func sendingToAnAgentShowsItsChatAndSends() async throws {
        let harness = AgentChatsHarness()
        defer { harness.tearDown() }
        #expect(harness.chats.send("tidy my Downloads", toAgent: "bob"))
        #expect(harness.shownID == "bob")
        let bob = harness.runtimes[1].session
        await bob.waitUntilIdle()
        #expect(bob.transcript.rows.contains { if case .user(let text, _, _) = $0.kind { text == "tidy my Downloads" } else { false } })
        #expect(harness.runtimes[0].session.transcript.rows.isEmpty)
        #expect(!harness.chats.send("hello", toAgent: "nobody"))
    }

    /// Deleting the agent the surface shows moves it to the default agent.
    @Test func removingTheShownAgentMovesTheSurfaceToTheDefault() throws {
        let harness = AgentChatsHarness()
        defer { harness.tearDown() }
        harness.chats.showChat(agentID: "bob")
        harness.chats.remove(agentID: "bob")
        #expect(harness.chats.session(for: "bob") == nil)
        #expect(harness.shownID == "first")
        #expect(!harness.chats.showChat(agentID: "bob"))
        #expect(harness.surface.model.agents().map(\.id) == ["first"])
    }

    /// Adding and removing agents tells the surface's header to read them again.
    @Test func addingAnAgentRefreshesTheHeader() throws {
        let harness = AgentChatsHarness()
        defer { harness.tearDown() }
        let before = harness.surface.model.agentsVersion
        let jane = AgentEntry(id: "jane", name: "Jane", subtitle: "Research and writing", model: "gpt-6-luna")
        harness.roster.update { $0.agents.append(jane) }
        _ = harness.add(jane)
        #expect(harness.surface.model.agentsVersion > before)
        #expect(harness.surface.model.agents().map(\.id) == ["first", "bob", "jane"])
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

    /// No session takes an instant action on Return any more, chat or not: that starts in the
    /// launcher.
    @Test func noSessionTakesItOnReturn() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let provider = EchoProvider()
        var opened: [String] = []
        let (session, _) = try makeSession(provider: provider, chat: false) { opened.append($0) }
        session.draft = "xcode"
        session.submit()
        await session.waitUntilIdle()
        #expect(opened.isEmpty)
        #expect(provider.requests.count == 1)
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
