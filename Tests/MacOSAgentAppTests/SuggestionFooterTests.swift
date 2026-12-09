import AppKit
import MacOSAgentCore
import SwiftUI
import Testing
@testable import mac_os_agent

private let up = ("\u{F700}", UInt16(126))
private let down = ("\u{F701}", UInt16(125))
private let arrowFlags: NSEvent.ModifierFlags = [.function, .numericPad]

/// Polls until the condition holds, for work that finishes on a later turn of the run loop.
@MainActor
private func eventually(_ condition: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

/// What the status line says in each state, for each setting that changes it.
@MainActor
struct InputFooterContentTests {
    private func make(_ state: InputFooterContent.State, recall: Bool = true) -> InputFooterContent {
        .make(state, recallsMessages: recall)
    }

    @Test func idleSaysWhatAnEmptyFieldCanDo() {
        let content = make(.idle)
        #expect(content.leading.map(\.text) == ["↑ earlier messages", "/ commands"])
        #expect(content.trailing == nil, "the model's name is in the title bar")
        #expect(make(.idle, recall: false).leading.map(\.text) == ["/ commands"], "only hints that are true for the settings")
    }

    @Test func typingAMessage() {
        let content = make(.typing)
        #expect(content.leading.map(\.text) == ["↵ send", "⇧↵ new line"])
        #expect(content.trailing == nil)
    }

    /// How to stop at the left, and how to queue at the right. There is no hint for steering.
    @Test func whileATaskRuns() {
        #expect(make(.running(queuedCount: 0)).leading.map(\.text) == ["⌘. stop"])
        #expect(make(.running(queuedCount: 0)).trailing?.text == "↵ queue")
        #expect(make(.running(queuedCount: 2)).leading.map(\.text) == ["⌘. stop", "↑ edit queued"])
        #expect(make(.running(queuedCount: 2)).spoken == "Command-Period, stop. Up Arrow, edit queued. Return, queue")
        for queued in [0, 2] {
            let content = make(.running(queuedCount: queued))
            #expect(!(content.leading + [content.trailing].compactMap { $0 }).contains { $0.text.contains("steer") })
        }
    }

    @Test func whileASuggestionShows() {
        let app = InstantActionTarget.application(StandInMatches.applications[0])
        let content = make(.suggestion(app, others: 2))
        #expect(content.leading.map(\.text) == ["↵ open", "↓ 2 more"])
        #expect(content.trailing?.text == "⌘↵ ask the agent")
        #expect(make(.suggestion(.quickAction(id: "x"), others: 0)).leading.map(\.text) == ["↵ run"])
    }

    @Test func withTheListOpen() {
        let app = InstantActionTarget.application(StandInMatches.applications[0])
        #expect(make(.list(app)).leading.map(\.text) == ["↵ open", "↑↓ choose", "esc close"])
        #expect(make(.list(.quickAction(id: "x"))).leading.first?.text == "↵ run")
        #expect(make(.list(nil)).leading.first?.text == "↵ ask", "on the Ask row")
        #expect(make(.list(app)).trailing?.text == "⌘↵ ask the agent")
    }

    @Test func withTheSlashList() {
        #expect(make(.commands(count: 3, completes: true)).leading.map(\.text) == ["↵ complete", "↑↓ choose", "esc close"])
        #expect(make(.commands(count: 1, completes: false)).leading.map(\.text) == ["↵ run", "esc close"])
    }

    @Test func voiceOverReadsTheKeysInWords() {
        let content = make(.suggestion(.application(StandInMatches.applications[0]), others: 2))
        #expect(content.spoken == "Return, open. Down Arrow, 2 more. Command-Return, ask the agent")
    }

    @Test func theModelIsShownByItsName() {
        #expect(InputFooterContent.modelName(id: "gpt-6-luna") == "GPT-6 Luna")
        #expect(InputFooterContent.modelName(id: "some-custom-model") == "some-custom-model")
    }
}

/// Suggestions in the field: the gray completion, the status line, and the match card's list,
/// in the real panel, driven with key presses as in `TextInputTests`. The panel is never put on
/// screen and no app is opened: the opener is a stand-in. The card's own window and its room
/// are tested in `MatchCardTests`.
@MainActor
@Suite(.serialized) struct SuggestionFooterTests {
    init() { _ = NSApplication.shared }

    final class Recorder {
        var opened: [String] = []
    }

    private func harness(incognito: Bool = false, preferences: StandInPreferences? = nil) throws -> (PanelHarness, Recorder) {
        let session = AgentSession(previewEntries: StandInMatches.thread(), incognito: incognito)
        StandInMatches.configure(session)
        if let preferences { session.preferences = preferences.defaults }
        let recorder = Recorder()
        session.instantActions.openApplication = { recorder.opened.append($0.name) }
        session.hidePanel = {}
        return (try PanelHarness(session: session), recorder)
    }

    private func press(_ harness: PanelHarness, _ key: (String, UInt16), _ flags: NSEvent.ModifierFlags = arrowFlags) {
        harness.press(key.0, code: key.1, flags)
    }

    private func completionView(_ harness: PanelHarness) -> InlineCompletionView? {
        harness.editor.subviews.compactMap { $0 as? InlineCompletionView }.first
    }

    // MARK: - The footer's state

    @Test func theFooterFollowsTheWindow() async throws {
        let (harness, _) = try harness()
        let session = harness.session
        #expect(session.footerState == .idle)
        harness.type("light mode please")
        await harness.settle()
        #expect(session.footerState == .typing)
        session.draft = "chr"
        await harness.settle()
        // The card opens by itself, on the best match.
        guard case .list(.application(let app)) = session.footerState else {
            Issue.record("expected the card on an app, got \(session.footerState)")
            return
        }
        #expect(app.name == "Google Chrome")
        session.draft = "/"
        await harness.settle()
        #expect(session.footerState == .commands(count: session.commandSuggestions.count, completes: true))
    }

    // MARK: - The mark and the gray text

    @Test func theMarkAndTheGrayTextShowWhatReturnWillActOn() async throws {
        let (harness, _) = try harness()
        harness.type("chr")
        await harness.settle()
        let session = harness.session
        #expect(session.returnTarget?.title == "Google Chrome")
        #expect(session.inlineCompletion == InlineCompletion(rest: "ome", name: "Google Chrome"))
        #expect(harness.editor.inlineCompletion == session.inlineCompletion)
        #expect(harness.editor.isShowingInlineCompletion)
        let view = try #require(completionView(harness))
        #expect(view.completion == InlineCompletion(rest: "ome", name: "Google Chrome"))
        #expect(view.origin.x > 0, "after the typed text")
        // The gray text is never in the text: what is sent, copied, or recalled is "chr".
        #expect(harness.editor.string == "chr")
        #expect(session.draft == "chr")
        // A message, not a match: there is no gray text.
        session.draft = "light mode please"
        await harness.settle()
        #expect(session.returnTarget == nil)
        #expect(session.inlineCompletion == nil)
        #expect(!harness.editor.isShowingInlineCompletion)
    }

    @Test func theGrayTextShowsOnlyAtTheEndOfASingleLine() async throws {
        #expect(InputTextView.showsInlineCompletion(text: "chr", selection: NSRange(location: 3, length: 0), composing: false))
        #expect(!InputTextView.showsInlineCompletion(text: "chr", selection: NSRange(location: 1, length: 0), composing: false),
                "the insertion point in the middle of the text")
        #expect(!InputTextView.showsInlineCompletion(text: "chr", selection: NSRange(location: 0, length: 3), composing: false),
                "text selected")
        #expect(!InputTextView.showsInlineCompletion(text: "chr\nome", selection: NSRange(location: 7, length: 0), composing: false),
                "several lines")
        #expect(!InputTextView.showsInlineCompletion(text: "chr", selection: NSRange(location: 3, length: 0), composing: true),
                "an input method composing")

        let (harness, _) = try harness()
        harness.type("chr")
        await harness.settle()
        #expect(harness.editor.isShowingInlineCompletion)
        harness.editor.setSelectedRange(NSRange(location: 1, length: 0))
        #expect(!harness.editor.isShowingInlineCompletion)
        #expect(completionView(harness)?.completion == nil, "the drawing follows the insertion point")
        harness.editor.setSelectedRange(NSRange(location: 3, length: 0))
        #expect(completionView(harness)?.completion != nil)
        harness.editor.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(!harness.editor.isShowingInlineCompletion)
        #expect(completionView(harness)?.completion == nil)
        harness.editor.unmarkText()
    }

    @Test func aQuickActionShowsItsSymbolAndRuns() async throws {
        let (harness, _) = try harness()
        harness.type("chrome incognito")
        await harness.settle()
        let target = try #require(harness.session.returnTarget)
        #expect(target.target == .quickAction(id: "chrome-incognito"))
        guard case .list(.quickAction) = harness.session.footerState else {
            Issue.record("expected a quick action, got \(harness.session.footerState)")
            return
        }
    }

    // MARK: - The list

    @Test func theArrowsMoveThroughTheCard() async throws {
        let (harness, _) = try harness()
        harness.type("chr")
        await harness.settle()
        let session = harness.session
        let matches = try #require(session.instantActions.suggestion?.matches)
        #expect(matches.count > 1)
        #expect(session.suggestionList.isOpen, "the card opens by itself")
        #expect(session.highlightedRowIndex == 0, "on the best match")
        #expect(session.suggestionRows.count == matches.count + 1)
        #expect(session.suggestionRows.last == .ask("chr"))
        press(harness, down)
        #expect(session.highlightedRowIndex == 1)
        #expect(session.returnTarget == matches[1], "the field shows the highlighted row")
        #expect(session.inlineCompletion == InlineCompletion.forName(matches[1].title, typed: "chr"))
        // Down stops at the Ask row, which shows the sparkle and no gray text.
        for _ in 0..<10 { press(harness, down) }
        #expect(session.highlightedRow == .ask("chr"))
        #expect(session.returnTarget == nil)
        #expect(session.inlineCompletion == nil)
        #expect(session.footerState == .list(nil))
        // Up goes back, and stops at the first row.
        for _ in 0..<session.suggestionRows.count + 2 { press(harness, up) }
        #expect(session.highlightedRowIndex == 0)
        #expect(session.suggestionList.isOpen)
        #expect(session.draft == "chr", "the arrows leave the text alone")
    }

    @Test func returnOpensTheHighlightedApp() async throws {
        let (harness, recorder) = try harness()
        harness.type("chr")
        await harness.settle()
        let matches = try #require(harness.session.instantActions.suggestion?.matches)
        let canary = try #require(matches.firstIndex { $0.title == "Google Chrome Canary" })
        #expect(canary > 0)
        for _ in 0..<canary { press(harness, down) }
        #expect(harness.session.returnTarget?.title == "Google Chrome Canary")
        harness.press("\r", code: 36, [])
        await harness.settle()
        #expect(recorder.opened == ["Google Chrome Canary"])
        #expect(harness.session.draft == "")
        #expect(!harness.session.suggestionList.isOpen)
        #expect(harness.session.instantActions.history.wasPicked(matches[canary].id, for: "chr"), "the choice is learned")
    }

    @Test func returnOnAQuickActionRowTakesIt() async throws {
        let (harness, recorder) = try harness()
        harness.type("chr")
        await harness.settle()
        let matches = try #require(harness.session.instantActions.suggestion?.matches)
        let action = try #require(matches.firstIndex { $0.target == .quickAction(id: "chrome-incognito") })
        for _ in 0..<action { press(harness, down) }
        #expect(harness.session.footerState == .list(.quickAction(id: "chrome-incognito")))
        harness.press("\r", code: 36, [])
        await harness.settle()
        // The preview has no loop to run it with, so only what Return took is checked.
        #expect(recorder.opened.isEmpty)
        #expect(harness.session.instantActions.history.wasPicked(matches[action].id, for: "chr"))
        #expect(!harness.session.suggestionList.isOpen)
    }

    @Test func returnTakesTheFirstMatch() async throws {
        let (harness, recorder) = try harness()
        harness.type("chr")
        await harness.settle()
        harness.press("\r", code: 36, [])
        await harness.settle()
        #expect(recorder.opened == ["Google Chrome"])
    }

    @Test func returnOnTheAskRowAndCommandReturnSendToTheAgent() async throws {
        let provider = GateProvider(open: true)
        let session = AgentSession(
            loop: AgentLoop(provider: provider, thread: InMemoryThreadStore(), tools: [], episodeTimeout: { 1800 }),
            account: ModelAccount(signedIn: true), episodeTimeout: { 1800 })
        StandInMatches.configure(session)
        var opened: [String] = []
        session.instantActions.openApplication = { opened.append($0.name) }
        let harness = try PanelHarness(session: session)
        harness.type("chr")
        await harness.settle()
        for _ in 0..<10 { press(harness, down) }
        #expect(session.highlightedRow == .ask("chr"))
        harness.press("\r", code: 36, [])
        #expect(await eventually { provider.messages == ["chr"] })
        await session.waitUntilIdle()
        #expect(!session.suggestionList.isOpen)
        await harness.settle()
        #expect(harness.editor.string == "", "the field cleared after sending")

        harness.type("chr")
        await harness.settle()
        harness.press("\r", code: 36, [.command])
        #expect(await eventually { provider.messages == ["chr", "chr"] }, "Command-Return always sends to the agent")
        await session.waitUntilIdle()
        #expect(opened.isEmpty)
    }

    /// The card would open again by itself, so Escape closes it and dismisses the suggestion.
    @Test func escapeClosesTheCardAndDismissesTheSuggestion() async throws {
        let (harness, _) = try harness()
        let panel = try #require(harness.panel as? SummonPanel)
        harness.type("chr")
        await harness.settle()
        #expect(harness.session.suggestionList.isOpen)
        panel.escape()
        #expect(!harness.session.suggestionList.isOpen)
        #expect(harness.session.instantActions.suggestion == nil)
        #expect(harness.session.returnTarget == nil)
    }

    @Test func typingFiltersTheListAndClosesItWhenNothingMatches() async throws {
        let (harness, _) = try harness()
        harness.type("chr")
        await harness.settle()
        let matches = try #require(harness.session.instantActions.suggestion?.matches)
        let canary = try #require(matches.firstIndex { $0.title == "Google Chrome Canary" })
        for _ in 0..<canary { press(harness, down) }
        let highlighted = try #require(harness.session.returnTarget)
        #expect(highlighted.title == "Google Chrome Canary")
        harness.type("o")
        await harness.settle()
        #expect(harness.session.suggestionList.isOpen, "typing keeps the list open")
        #expect(harness.session.returnTarget?.id == highlighted.id, "on the same match")
        #expect(harness.session.suggestionRows.last == .ask("chro"))
        harness.type("zzz")
        await harness.settle()
        #expect(!harness.session.suggestionList.isOpen)
        #expect(harness.session.suggestionRows.isEmpty)
    }

    @Test func downBelongsToRecallWhileRecalling() async throws {
        let preferences = StandInPreferences(recall: true)
        defer { preferences.forget() }
        let session = AgentSession(previewEntries: [
            ThreadEntry(date: Date().addingTimeInterval(-60), item: .userMessage(text: "chr")),
            ThreadEntry(date: Date().addingTimeInterval(-55), item: .assistantMessage(.init(text: "ok", provider: "t", model: "t"))),
            ThreadEntry(date: Date().addingTimeInterval(-50), item: .userMessage(text: "light mode")),
            ThreadEntry(date: Date().addingTimeInterval(-45), item: .assistantMessage(.init(text: "ok", provider: "t", model: "t"))),
        ])
        StandInMatches.configure(session)
        session.preferences = preferences.defaults
        let harness = try PanelHarness(session: session)
        await harness.settle()
        press(harness, up)
        press(harness, up)
        #expect(session.draft == "chr")
        #expect(session.instantActions.suggestion != nil, "the recalled text is a match")
        press(harness, down)
        #expect(!session.suggestionList.isOpen, "Down comes forward through the earlier messages")
        #expect(session.draft == "light mode")
    }

    @Test func theListDoesNotOpenWhileATaskRuns() async throws {
        let preferences = StandInPreferences()
        defer { preferences.forget() }
        let session = AgentSession(previewEntries: [], isRunning: true)
        StandInMatches.configure(session)
        session.preferences = preferences.defaults
        session.draft = "chr"
        #expect(!session.chooseInFooter(by: 1))
        #expect(session.returnTarget == nil, "Return does not run it while a task runs")
        #expect(session.footerState == .running(queuedCount: 0))
    }

    @Test func clickingARowActsOnIt() async throws {
        let (harness, recorder) = try harness()
        harness.type("chr")
        await harness.settle()
        press(harness, down)
        let matches = try #require(harness.session.instantActions.suggestion?.matches)
        let canary = try #require(matches.firstIndex { $0.title == "Google Chrome Canary" })
        harness.session.activateSuggestionRow(canary)
        await harness.settle()
        #expect(recorder.opened == ["Google Chrome Canary"])
    }

    // MARK: - From the first character

    /// A session that sends to a stand-in model, with the stand-in apps and two whose names
    /// start with a one-letter word.
    private func sendingHarness() throws -> (PanelHarness, GateProvider, Recorder) {
        let provider = GateProvider(open: true)
        let session = AgentSession(
            loop: AgentLoop(provider: provider, thread: InMemoryThreadStore(), tools: [], episodeTimeout: { 1800 }),
            account: ModelAccount(signedIn: true), episodeTimeout: { 1800 })
        StandInMatches.configure(session)
        session.instantActions.setApplications(StandInMatches.applications + [
            InstalledApplication(name: "iMovie", bundleIdentifier: "com.apple.iMovieApp",
                                 url: URL(filePath: "/Applications/iMovie.app", directoryHint: .isDirectory)),
            InstalledApplication(name: "App Store", bundleIdentifier: "com.apple.AppStore",
                                 url: URL(filePath: "/System/Applications/App Store.app", directoryHint: .isDirectory)),
        ])
        let recorder = Recorder()
        session.instantActions.openApplication = { recorder.opened.append($0.name) }
        session.hidePanel = {}
        return (try PanelHarness(session: session), provider, recorder)
    }

    /// True when a word of the name starts with the text, ignoring case.
    private func startsAWord(_ name: String, _ text: String) -> Bool {
        name.lowercased().split(whereSeparator: \.isWhitespace).contains { $0.hasPrefix(text) }
    }

    @Test func oneCharacterShowsTheBestMatchInTheCard() async throws {
        let (harness, _) = try harness()
        let session = harness.session
        harness.type("x")
        await harness.settle()
        #expect(session.returnTarget?.title == "Xcode")
        #expect(session.inlineCompletion == InlineCompletion(rest: "code"))
        #expect(harness.editor.isShowingInlineCompletion)
        #expect(session.footerState == .list(session.returnTarget!.target))

        session.draft = ""

        await harness.settle()
        harness.type("c")
        await harness.settle()
        let suggestion = try #require(session.instantActions.suggestion)
        #expect(suggestion.matches.count > 1, "many names start with c")
        let target = try #require(session.returnTarget)
        #expect(target == suggestion.matches[0], "the best match")
        #expect(startsAWord(target.title, "c"))
        #expect(session.suggestionList.isOpen)
        #expect(session.suggestionRows == suggestion.matches.map(SuggestionRow.candidate) + [.ask("c")])
        press(harness, down)
        #expect(session.returnTarget == suggestion.matches[1])
        // Typing on filters the list, as it does for longer input.
        harness.type("h")
        await harness.settle()
        #expect(session.suggestionList.isOpen)
        #expect(session.suggestionRows.allSatisfy {
            if case .candidate(let candidate) = $0 { startsAWord(candidate.title, "ch") } else { true }
        })
    }

    @Test func returnOnOneCharacterRunsTheSuggestion() async throws {
        let (harness, recorder) = try harness()
        harness.type("x")
        await harness.settle()
        harness.press("\r", code: 36, [])
        await harness.settle()
        #expect(recorder.opened == ["Xcode"])
        #expect(harness.session.draft == "")
        #expect(harness.session.instantActions.history.wasPicked("application:/Applications/Xcode.app", for: "x"))
    }

    @Test func commandReturnSendsTheCharacterToTheAgent() async throws {
        let (harness, provider, recorder) = try sendingHarness()
        harness.type("x")
        await harness.settle()
        #expect(harness.session.returnTarget?.title == "Xcode")
        harness.press("\r", code: 36, [.command])
        #expect(await eventually { provider.messages == ["x"] })
        await harness.session.waitUntilIdle()
        #expect(recorder.opened.isEmpty)
    }

    @Test func aOneLetterWordSuggestsThenGoesAwayAndTheSentenceIsSent() async throws {
        let (harness, provider, recorder) = try sendingHarness()
        let session = harness.session
        for (letter, name) in [("i", "iMovie"), ("a", "App Store")] {
            session.draft = ""
            await harness.settle()
            harness.type(letter)
            await harness.settle()
            #expect(session.returnTarget?.title == name)
            // A space makes it a word that starts a sentence: the mark, the gray text, and the
            // footer go back at once.
            harness.type(" ")
            await harness.settle()
            #expect(session.returnTarget == nil)
            #expect(session.inlineCompletion == nil)
            #expect(completionView(harness)?.completion == nil, "no gray text is drawn")
            #expect(session.footerState == .typing)
            #expect(!session.suggestionList.isOpen, "the card closes")
        }
        session.draft = ""
        await harness.settle()
        harness.type("i")
        await harness.settle()
        #expect(session.suggestionList.isOpen)
        harness.type(" want to rename photos")
        await harness.settle()
        #expect(!session.suggestionList.isOpen, "the list closes once nothing matches")
        #expect(session.returnTarget == nil)
        harness.press("\r", code: 36, [])
        #expect(await eventually { provider.messages == ["i want to rename photos"] })
        await session.waitUntilIdle()
        #expect(recorder.opened.isEmpty)
    }

    @Test func aSlashASpaceOrPunctuationFirstSuggestsNothing() async throws {
        let (harness, _) = try harness()
        let session = harness.session
        harness.type("/")
        await harness.settle()
        #expect(!session.commandSuggestions.isEmpty, "the slash list")
        #expect(session.suggestionRows.first == .command(.builtIn(.new)))
        #expect(session.returnTarget == nil)
        for text in [" ", " x", ".", ",", "?", "-"] {
            session.draft = ""
            await harness.settle()
            harness.type(text)
            await harness.settle()
            #expect(session.instantActions.suggestion == nil, "\(text.debugDescription)")
            #expect(session.returnTarget == nil)
            #expect(session.suggestionRows.isEmpty)
        }
    }

    @Test func nothingShowsWhileAnInputMethodComposes() async throws {
        let (harness, _) = try harness()
        let session = harness.session
        // A romaji or pinyin input method shows the Latin letter typed while it composes.
        harness.editor.setMarkedText("x", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        await harness.settle()
        #expect(harness.editor.hasMarkedText())
        #expect(session.returnTarget == nil)
        #expect(session.inlineCompletion == nil || !harness.editor.isShowingInlineCompletion)
        #expect(session.footerState == .typing || session.footerState == .idle)
        press(harness, down)
        #expect(!session.suggestionList.isOpen)
        // What the input method puts in the field is judged as typed text.
        harness.editor.insertText("か", replacementRange: NSRange(location: 0, length: 1))
        await harness.settle()
        #expect(!harness.editor.hasMarkedText())
        #expect(session.draft == "か")
        #expect(session.returnTarget == nil)
        session.draft = ""
        await harness.settle()
        harness.editor.setMarkedText("x", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        harness.editor.unmarkText()
        await harness.settle()
        #expect(session.returnTarget?.title == "Xcode", "the letter, once it is in the field")
    }

    // MARK: - Slash commands

    @Test func slashOpensTheListByItself() async throws {
        let (harness, _) = try harness()
        harness.session.skillCommands = SkillCommandsModel(menu: StandInMatches.skills)
        harness.type("/")
        await harness.settle()
        let session = harness.session
        #expect(session.suggestionRows.count == session.commandSuggestions.count)
        #expect(session.suggestionRows.first == .command(.builtIn(.new)))
        #expect(session.inlineCompletion == InlineCompletion(rest: "new"))
        #expect(session.returnTarget == nil, "the mark stays the sparkle")
        // Up and Down choose as before, and the gray text follows.
        press(harness, down)
        #expect(session.hintSelection == 1)
        #expect(session.inlineCompletion == InlineCompletion(rest: "incognito"))
        harness.type("re")
        await harness.settle()
        #expect(session.inlineCompletion == InlineCompletion(rest: "name-photos"))
        // Return on a partial name completes it, as before.
        harness.press("\r", code: 36, [])
        await harness.settle()
        #expect(session.draft == "/rename-photos ")
        #expect(session.inlineCompletion == nil, "a skill's text is being typed")
        // Escape hides the list for the draft, as before.
        session.draft = "/"
        (harness.panel as? SummonPanel)?.escape()
        #expect(session.suggestionRows.isEmpty)
    }

    // MARK: - Incognito

    @Test func theIncognitoWindowListsAppsOnly() async throws {
        let (harness, recorder) = try harness(incognito: true)
        harness.type("chr")
        await harness.settle()
        let rows = harness.session.suggestionRows
        #expect(!rows.isEmpty)
        #expect(!rows.contains { if case .candidate(let c) = $0, case .quickAction = c.target { true } else { false } },
                "it has no quick actions")
        harness.press("\r", code: 36, [])
        await harness.settle()
        #expect(recorder.opened == ["Google Chrome"])
        #expect(!harness.session.instantActions.learns)
        harness.session.draft = "/"
        await harness.settle()
        #expect(harness.session.suggestionRows == [.command(.builtIn(.new)), .command(.builtIn(.incognito))])
    }
}
