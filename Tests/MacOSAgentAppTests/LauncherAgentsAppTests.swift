import AppKit
import Foundation
import MacOSAgentCore
import Testing
@testable import mac_os_agent

/// The launcher's model with named agents on: what each agent row and level does, with stand-in
/// agents that record what they are asked. No window is shown, no browser opens, and nothing
/// reaches an agent.
@MainActor
@Suite struct LauncherAgentsAppTests {
    init() { _ = NSApplication.shared }

    final class Agents: LauncherAgentActions {
        var list = LauncherPreview.StandInAgents.three
        var shown: [String] = []
        var sent: [(String, String)] = []
        var sentImages: [([ImagePaste.Source], String)] = []
        var about: [String] = []
        var settings: [String?] = []

        func launcherAgents() -> [LauncherAgent] { list }
        func showChat(agentID: String) -> Bool { shown.append(agentID); return true }
        func send(_ text: String, toAgent agentID: String) -> Bool { sent.append((text, agentID)); return true }
        func send(images: [ImagePaste.Source], text: String, toAgent agentID: String) -> Bool {
            sentImages.append((images, agentID))
            return true
        }
        func showAbout(agentID: String) { about.append(agentID) }
        func openSettings(agentID: String?) { settings.append(agentID) }
    }

    private struct Harness {
        let model: LauncherModel
        let agents: Agents
        let opened: () -> [URL]
        let closes: () -> Int
    }

    private func makeModel(
        agents list: [LauncherAgent] = LauncherPreview.StandInAgents.three,
        clipboard: LauncherPreview.StandInClipboard = .init(), file: URL? = nil
    ) -> Harness {
        let model = LauncherModel(
            instantActions: InstantActions(applications: InstantActionPreview.applications),
            applications: LauncherPreview.StandInApplications(windowsNeedAccess: false))
        let agents = Agents()
        agents.list = list
        model.agentActions = agents
        model.clipboard = { clipboard }
        model.chooseFile = { file }
        final class Box { var urls: [URL] = []; var closes = 0 }
        let box = Box()
        model.openURL = { box.urls.append($0) }
        model.close = { box.closes += 1 }
        model.askAgent = { _ in Issue.record("Ask the Agent is not used with named agents") }
        model.prepareToShow()
        return Harness(model: model, agents: agents, opened: { box.urls }, closes: { box.closes })
    }

    private func hint(_ model: LauncherModel) -> String {
        LauncherHints.text(for: model.navigation)
    }

    @Test func returnOnAnAgentOpensItsChat() {
        let harness = makeModel()
        harness.model.type("bo")
        #expect(hint(harness.model).contains("\(Mark.returnKey) opens Bob's chat"))
        harness.model.submit()
        #expect(harness.agents.shown == ["bob"])
        #expect(harness.closes() == 1)
    }

    @Test func aRequestThatMatchesNothingSendsToTheDefaultAgent() {
        let harness = makeModel()
        harness.model.type("flights to lisbon in may")
        #expect(hint(harness.model).contains("\(Mark.returnKey) sends to Mac"))
        harness.model.submit()
        #expect(harness.agents.sent.map(\.0) == ["flights to lisbon in may"])
        #expect(harness.agents.sent.map(\.1) == ["first"])
    }

    @Test func withNoAgentsReturnSearchesTheWeb() throws {
        let harness = makeModel(agents: [])
        harness.model.type("flights to lisbon")
        #expect(hint(harness.model).contains("\(Mark.returnKey) searches the web"))
        harness.model.submit()
        #expect(harness.opened() == [try #require(LauncherSearch.webSearch("flights to lisbon"))])
        // Add an Agent… opens Settings at Agents.
        harness.model.type("flights")
        #expect(harness.model.performResult(3))
        #expect(harness.agents.settings == [nil])
    }

    @Test func anAgentsLevelReachesItsAboutAndSettings() {
        let harness = makeModel()
        harness.model.type("bo")
        harness.model.openSelected()
        harness.model.type("about")
        harness.model.submit()
        #expect(harness.agents.about == ["bob"])
        harness.model.type("bo")
        harness.model.openSelected()
        harness.model.type("settings")
        harness.model.submit()
        #expect(harness.agents.settings == ["bob"])
    }

    @Test func theClipboardsTextIsSentAsAMessage() {
        let harness = makeModel(clipboard: .init(plainText: "a list of flights"))
        harness.model.type("bo")
        harness.model.openSelected()
        harness.model.type("clipboard")
        #expect(harness.model.navigation.top.rows.first?.subtitle == "a list of flights")
        harness.model.submit()
        #expect(harness.agents.sent.map(\.0) == ["a list of flights"])
        #expect(harness.agents.sent.map(\.1) == ["bob"])
    }

    @Test func theClipboardsImageIsAttached() {
        let screenshot = URL(filePath: "/Users/owner/Desktop/Screenshot 12.02.png")
        let harness = makeModel(clipboard: .init(fileURLs: [screenshot]))
        harness.model.type("bo")
        harness.model.openSelected()
        harness.model.type("clipboard")
        harness.model.submit()
        #expect(harness.agents.sentImages.map(\.0) == [[.file(screenshot)]])
        #expect(harness.agents.sent.isEmpty)
    }

    @Test func aFileIsSentAsAnImageOrByItsPath() {
        let photo = URL(filePath: "/Users/owner/Pictures/photo.jpg")
        let notes = URL(filePath: "/Users/owner/Documents/notes.txt")
        let first = makeModel(file: photo)
        first.model.type("bo")
        first.model.openSelected()
        first.model.type("file")
        first.model.submit()
        #expect(first.agents.sentImages.map(\.0) == [[.file(photo)]])

        let second = makeModel(file: notes)
        second.model.type("bo")
        second.model.openSelected()
        second.model.type("file")
        second.model.submit()
        #expect(second.agents.sent.map(\.0) == [LauncherModel.fileMessage(notes)])
        #expect(LauncherModel.fileMessage(notes) == "Take a look at this file: /Users/owner/Documents/notes.txt")

        // Cancelling the open panel sends nothing.
        let third = makeModel(file: nil)
        third.model.type("bo")
        third.model.openSelected()
        third.model.type("file")
        third.model.submit()
        #expect(third.agents.sent.isEmpty && third.agents.sentImages.isEmpty)
    }
}

/// The agents the app gives the launcher, from its chats and the roster.
@MainActor
@Suite(.serialized) struct AgentChatsLauncherTests {
    init() { _ = NSApplication.shared }

    @Test func theLauncherListsTheAgentsInTheRostersOrder() throws {
        let harness = AgentChatsHarness(defaultAgentID: "bob")
        defer { harness.tearDown() }
        let chats = harness.chats
        let agents = chats.launcherAgents()
        #expect(agents.map(\.id) == ["first", "bob"])
        #expect(agents.map(\.name) == ["Mac", "Bob"])
        #expect(agents.map(\.isDefault) == [false, true])
        #expect(agents.allSatisfy { !$0.isWorking && $0.unread == 0 })
        var asked: [String?] = []
        chats.openSettingsAt = { asked.append($0) }
        chats.openSettings(agentID: "bob")
        #expect(asked == ["bob"])
    }
}
