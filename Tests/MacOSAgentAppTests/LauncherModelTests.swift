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

    /// Chrome's level: New Window opens it as the result does, and Bring to Front as any app.
    @Test func chromesLevelOpensANewWindowOrBringsItToTheFront() async throws {
        var opened: [String] = []
        let actions = InstantActions(
            applications: [LauncherPreview.chrome], open: { opened.append("open \($0.name)") },
            openAsUsual: { opened.append("as usual \($0.name)") })
        let model = LauncherModel(
            instantActions: actions, applications: LauncherPreview.StandInApplications(windowsNeedAccess: false))
        var taken: [InstantActionCandidate] = []
        model.takeInstant = { candidate, _ in taken.append(candidate) }
        for row in 0...1 {
            model.prepareToShow()
            model.type("chrome")
            model.openSelected()
            model.select(row)
            model.submit()
        }
        for candidate in taken { try await actions.perform(candidate) }
        #expect(opened == ["open Google Chrome", "as usual Google Chrome"])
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

    // MARK: - The field's keys, sent as its field editor would

    @MainActor
    private struct Field {
        let coordinator: LauncherField.Coordinator
        let editor = NSTextView()

        /// Whether the launcher took the key. False leaves it to the field.
        func press(_ key: Selector) -> Bool {
            coordinator.control(NSTextField(), textView: editor, doCommandBy: key)
        }
    }

    private func makeField(_ model: LauncherModel) -> Field {
        let field = Field(coordinator: LauncherField.Coordinator(model: model))
        field.editor.string = model.text
        field.editor.setSelectedRange(NSRange(location: (model.text as NSString).length, length: 0))
        return field
    }

    @Test func rightIsTheLaunchersOnlyWithTheCaretAtTheEndAndNothingSelected() {
        let (model, _, _) = makeModel()
        model.type("saf")
        let field = makeField(model)
        for range in [NSRange(location: 1, length: 0), NSRange(location: 0, length: 3), NSRange(location: 2, length: 1)] {
            field.editor.setSelectedRange(range)
            #expect(!field.press(#selector(NSResponder.moveRight(_:))))
            #expect(model.navigation.depth == 0)
        }
        field.editor.setSelectedRange(NSRange(location: 3, length: 0))
        #expect(field.press(#selector(NSResponder.moveRight(_:))))
        #expect(model.navigation.depth == 1)
    }

    @Test func leftIsTheLaunchersOnlyWithTheCaretAtTheStartAndNothingSelected() {
        let (model, _, _) = makeModel()
        model.type("saf")
        model.openSelected()
        model.type("qu")
        let field = makeField(model)
        for range in [NSRange(location: 2, length: 0), NSRange(location: 0, length: 2)] {
            field.editor.setSelectedRange(range)
            #expect(!field.press(#selector(NSResponder.moveLeft(_:))))
            #expect(model.navigation.depth == 1)
        }
        field.editor.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(field.press(#selector(NSResponder.moveLeft(_:))))
        #expect(model.navigation.depth == 0)
    }

    @Test func upDownAndTabNeverReachTheField() {
        let (model, _, _) = makeModel()
        let field = makeField(model)
        let keys = [
            #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)),
            #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)),
        ]
        // With nothing listed, and then with rows.
        for key in keys { #expect(field.press(key)) }
        model.type("cal")
        for (key, selection) in zip(keys, [1, 2, 1, 0]) {
            #expect(field.press(key))
            #expect(model.navigation.top.selection == selection)
            #expect(model.navigation.showsCaret == (selection == 0))
        }
        #expect(field.press(keys[3]))
    }

    @Test func aKeyThatMovesThroughTheTextBringsTheCaretBack() {
        let (model, _, _) = makeModel()
        model.type("cal")
        let field = makeField(model)
        model.move(by: 1)
        #expect(!field.press(#selector(NSResponder.moveWordLeft(_:))))
        #expect(model.navigation.showsCaret)
        #expect(model.navigation.top.selection == 1)
    }

    // MARK: - Hints

    @Test func theHintsNameOnlyKeysThatDoSomething() {
        let (model, _, _) = makeModel()
        func hints() -> String { LauncherHints.text(for: model.navigation) }
        let arrows = "\(Mark.up)\(Mark.down) chooses"
        #expect(hints() == "Type an app, a quick action, or a request for the agent   esc closes")
        model.type("saf")
        #expect(hints().hasPrefix("\(arrows)   → shows more   \(Mark.returnKey) "))
        #expect(hints().hasSuffix("esc closes"))
        // Open has no level.
        model.openSelected()
        #expect(hints() == "\(arrows)   \(Mark.returnKey) opens   ← or esc goes back")
        // With the caret in typed text, ← moves it.
        model.type("qu")
        #expect(hints() == "\(arrows)   \(Mark.returnKey) quits   esc goes back")
        model.move(by: 1)
        #expect(hints() == "\(arrows)   \(Mark.returnKey) asks the agent   ← or esc goes back")
        // One row leaves nothing to choose.
        model.type("is it up to date")
        #expect(hints() == "\(Mark.returnKey) asks the agent   esc goes back")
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
