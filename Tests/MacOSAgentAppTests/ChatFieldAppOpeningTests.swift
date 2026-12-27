import Foundation
import MacOSAgentCore
import Testing
@testable import mac_os_agent

/// The chat surface's field with "Open apps from the chat's field" on. Draws nothing and opens
/// nothing: the apps are made up and opening one is recorded.
@MainActor
@Suite struct ChatFieldAppOpeningTests {
    static let applications = ["Safari", "Slack", "Spotify", "Xcode"].map { name in
        InstalledApplication(name: name, bundleIdentifier: "com.example.\(name.lowercased())",
                             url: URL(filePath: "/Applications/\(name).app", directoryHint: .isDirectory))
    }

    final class Opened { var names: [String] = [] }

    private func surface(_ opened: Opened = Opened()) -> (ChatSurfaceModel, AgentSession) {
        let model = ChatSurfaceModel()
        let session = AgentSession(previewEntries: [], chatTitle: AgentSession.ChatTitle(name: "Mac", subtitle: ""))
        session.instantActions = InstantActions(applications: Self.applications, open: { opened.names.append($0.name) })
        model.session = session
        return (model, session)
    }

    @Test func offItMatchesNothing() {
        let (model, session) = surface()
        session.draft = "saf"
        #expect(model.appMatch(for: session, isOn: false) == nil)
        #expect(model.appMatch(for: session, isOn: true)?.application.name == "Safari")
    }

    @Test func escapePutsItAwayForTheDraftAndWhatFollows() {
        let (model, session) = surface()
        session.draft = "saf"
        #expect(model.dismissCompletion(for: session, isOn: true))
        #expect(model.appMatch(for: session, isOn: true) == nil)
        session.draft = "safa"
        model.draftChanged(session.draft)
        #expect(model.appMatch(for: session, isOn: true) == nil)
        // Nothing to put away now, so Escape goes on to close the popover.
        #expect(!model.dismissCompletion(for: session, isOn: true))
        session.draft = "sa"
        model.draftChanged(session.draft)
        session.draft = "saf"
        model.draftChanged(session.draft)
        #expect(model.appMatch(for: session, isOn: true)?.application.name == "Safari")
    }

    @Test func tabOrRightArrowTakesTheRestAsTypedText() {
        let (model, session) = surface()
        session.draft = "xc"
        #expect(model.acceptCompletion(for: session, isOn: true))
        #expect(session.draft == "xcode")
        #expect(model.appMatch(for: session, isOn: true)?.application.name == "Xcode")
        // Typed in full, there is nothing left to take, so the key does what it always does.
        #expect(!model.acceptCompletion(for: session, isOn: true))
    }

    @Test func returnOpensTheAppEmptiesTheFieldAndClosesThePopover() async throws {
        let opened = Opened()
        let (model, session) = surface(opened)
        var closed = 0
        model.closeAfterOpeningApp = { closed += 1 }
        session.draft = "spot"
        let match = try #require(model.appMatch(for: session, isOn: true))
        model.open(match, in: session)
        #expect(session.draft == "")
        #expect(closed == 1)
        for _ in 0..<50 where opened.names.isEmpty { await Task.yield() }
        #expect(opened.names == ["Spotify"])
    }

    @Test func theHintsSayWhatReturnOpens() {
        let content = InputFooterContent.make(.appCompletion(name: "Safari"), recallsMessages: true)
        #expect(content.leading.first?.text == "↵ open Safari")
        #expect(content.spoken.hasPrefix("Return, open Safari"))
    }
}
