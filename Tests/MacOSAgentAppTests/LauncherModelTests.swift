import AppKit
import Foundation
import MacOSAgentCore
import Testing
@testable import mac_os_agent

/// The launcher's model with the stand-in apps from its previews. No window is shown, no app is
/// opened, and nothing reaches an agent.
@MainActor
@Suite struct LauncherModelTests {
    init() { _ = NSApplication.shared }

    final class Recorder {
        var taken: [(String, String)] = []
        var asked: [String] = []
        var opened: [URL] = []
        var closes = 0
    }

    private func makeModel() -> (LauncherModel, Recorder, InstantActions) {
        let actions = InstantActions(applications: InstantActionPreview.applications)
        let model = LauncherModel(
            instantActions: actions, applications: LauncherPreview.StandInApplications(windowsNeedAccess: false))
        let recorder = Recorder()
        model.takeInstant = { candidate, typed in recorder.taken.append((candidate.title, typed)) }
        model.askAgent = { recorder.asked.append($0) }
        model.close = { recorder.closes += 1 }
        // A search opens a browser, so here it is only recorded.
        model.openURL = { recorder.opened.append($0) }
        model.prepareToShow()
        return (model, recorder, actions)
    }

    @Test func matchingInTheLauncherLeavesThePanelsSuggestionAlone() {
        let (model, _, actions) = makeModel()
        actions.draftChanged("open safari")
        let before = actions.suggestion
        model.type("cal")
        #expect(model.navigation.top.rows.map(\.title).prefix(3) == ["Calendar", "Calculator", "Notion Calendar"])
        #expect(actions.suggestion == before)
    }

    @Test func returnOnAResultClosesAndTakesItWithTheTypedText() {
        let (model, recorder, _) = makeModel()
        model.type("cal")
        model.submit()
        #expect(recorder.closes == 1)
        #expect(recorder.taken.map(\.0) == ["Calendar"])
        #expect(recorder.taken.map(\.1) == ["cal"])
    }

    /// With no agents, a request that matches nothing is searched. Sending to an agent is in
    /// `LauncherAgentsAppTests`.
    @Test func withNoAgentsARequestIsSearched() throws {
        let (model, recorder, _) = makeModel()
        model.type("what is on my calendar today")
        model.submit()
        #expect(recorder.opened == [try #require(LauncherSearch.webSearch("what is on my calendar today"))])
        #expect(recorder.asked.isEmpty)
        #expect(recorder.closes == 1)
    }

    @Test func escapeGoesBackAndThenCloses() {
        let (model, recorder, _) = makeModel()
        model.type("saf")
        model.openSelected()
        #expect(model.navigation.depth == 1)
        model.escape()
        #expect(model.navigation.depth == 0)
        #expect(recorder.closes == 0)
        model.escape()
        #expect(recorder.closes == 1)
    }

    @Test func hidingStartsOverAtOnceSoTheNextShowIsAlreadyEmpty() {
        // The window is made but never ordered in.
        let (model, _, _) = makeModel()
        let panel = LauncherPanel(model: model)
        model.type("saf")
        model.openSelected()
        model.move(by: 1)
        model.openSelected()
        #expect(model.navigation.depth == 2)
        panel.hide()
        #expect(model.navigation.depth == 0)
        #expect(model.text == "")
        #expect(model.navigation.top.rows.isEmpty)
        #expect(!panel.isVisible)
    }

    @Test func returnOnAnActionClosesAndStartsOver() {
        let (model, recorder, _) = makeModel()
        let panel = LauncherPanel(model: model)
        model.close = { recorder.closes += 1; panel.hide() }
        model.type("saf")
        model.openSelected()
        model.submit()
        #expect(recorder.closes == 1)
        #expect(model.navigation.depth == 0)
        #expect(model.text == "")
    }

    @Test func rightOpensALevelOnlyWithFocusInTheList() {
        let (model, _, _) = makeModel()
        model.type("saf")
        #expect(!model.arrowRight())
        #expect(model.navigation.depth == 0)
        model.move(by: 1)
        #expect(model.navigation.focus == .list)
        #expect(model.arrowRight())
        #expect(model.navigation.depth == 1)
        #expect(model.navigation.focus == .list)
        #expect(model.arrowLeft())
        #expect(model.navigation.depth == 0)
    }

    @Test func showingAgainStartsOver() {
        let (model, _, _) = makeModel()
        model.type("saf")
        model.openSelected()
        let request = model.focusRequest
        model.prepareToShow()
        #expect(model.navigation.depth == 0)
        #expect(model.text == "")
        #expect(model.focusRequest == request + 1)
    }
}
