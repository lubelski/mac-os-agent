import AppKit
import Foundation
import MacOSAgentCore
import SwiftUI
import Testing
@testable import mac_os_agent

/// Instant actions in the real panel, driven with key presses as in `TextInputTests`.
/// The panel is never put on screen, and no app is opened: the opener is a stand-in.
@MainActor
@Suite(.serialized) struct InstantActionInputTests {
    init() { _ = NSApplication.shared }

    final class Recorder {
        var opened: [String] = []
        var hides = 0
    }

    /// The panel with the stand-in apps from the preview, an empty field, and nothing opened for real.
    private func makeHarness() throws -> (PanelHarness, Recorder) {
        let harness = try PanelHarness(draft: "", preview: "instant-one")
        let recorder = Recorder()
        harness.session.instantActions.openApplication = { recorder.opened.append($0.name) }
        harness.session.hidePanel = { recorder.hides += 1 }
        return (harness, recorder)
    }

    private var returnKey: (String, UInt16) { ("\r", 36) }

    @Test func returnOpensTheAppAndHidesThePanelWithoutSendingAnything() async throws {
        let (harness, recorder) = try makeHarness()
        let rowsBefore = harness.session.transcript.rows.count
        harness.type("open safari")
        await harness.settle()
        #expect(harness.session.instantActions.suggestion?.choices.map(\.title) == ["Safari"])
        harness.press("\r", code: 36, [])
        await harness.settle()
        #expect(recorder.opened == ["Safari"])
        #expect(recorder.hides == 1)
        #expect(harness.session.draft == "")
        #expect(harness.session.instantActions.suggestion == nil)
        #expect(harness.session.transcript.rows.count == rowsBefore, "nothing is added to the conversation")
        #expect(!harness.session.isRunning)
    }

    @Test func returnRightAfterTypingUsesTheTextOnScreen() async throws {
        let (harness, recorder) = try makeHarness()
        // No settle between typing and Return, as with a fast typist.
        harness.type("xco")
        harness.press("\r", code: 36, [])
        await harness.settle()
        #expect(recorder.opened == ["Xcode"])
    }

    @Test func commandReturnSendsToTheAgentInstead() async throws {
        let (harness, recorder) = try makeHarness()
        harness.type("open safari")
        await harness.settle()
        #expect(harness.session.instantActions.suggestion != nil)
        harness.press("\r", code: 36, [.command])
        await harness.settle()
        #expect(recorder.opened.isEmpty)
        #expect(recorder.hides == 0)
        #expect(harness.session.draft == "open safari", "the preview has no model, so the agent path leaves the text in place")
    }

    @Test func commandReturnReachesTheSendToAgentAction() async throws {
        let session = AgentSession(previewEntries: [])
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        var sends = 0, agentSends = 0
        window.contentView = NSHostingView(rootView: InputField(
            text: Bindable(session).draft, placeholder: "", focusRequest: 1,
            onSubmit: { sends += 1 }, onCancel: {}, onSubmitToAgent: { agentSends += 1 }))
        window.contentView?.layoutSubtreeIfNeeded()
        PanelHarness.turnTheRunLoop()
        let editor = try #require(PanelHarness.first(InputTextView.self, in: window.contentView!) { _ in true })
        window.makeFirstResponder(editor)
        editor.insertText("open safari", replacementRange: NSRange(location: NSNotFound, length: 0))
        window.sendEvent(TextInputTests.key("\r", code: 36, [.command], window: window))
        #expect(agentSends == 1)
        #expect(sends == 0)
        #expect(session.draft == "open safari", "no line was added")
        #expect(InputCommand(#selector(NSResponder.insertNewline(_:)), modifiers: .command, composing: false) == .sendToAgent)
        #expect(InputCommand(#selector(NSResponder.insertNewline(_:)), modifiers: .command, composing: true) == .standard)
    }

    @Test func withNoConfidentMatchReturnGoesToTheAgent() async throws {
        let (harness, recorder) = try makeHarness()
        harness.type("what is safari")
        await harness.settle()
        #expect(harness.session.instantActions.suggestion == nil)
        harness.press("\r", code: 36, [])
        await harness.settle()
        #expect(recorder.opened.isEmpty)
        #expect(recorder.hides == 0)
    }

    /// The match card opens by itself. The arrows and Tab move its highlight and stop at its
    /// first and last rows, and Return opens the highlighted match.
    @Test func theArrowsAndTabChooseBetweenMatches() async throws {
        let (harness, recorder) = try makeHarness()
        harness.type("cal")
        await harness.settle()
        let session = harness.session
        #expect(session.instantActions.suggestion?.choices.map(\.title) == ["Calendar", "Calculator"])
        #expect(session.suggestionList.isOpen, "the card opens by itself")
        #expect(session.suggestionList.highlight == 0)
        harness.press("\u{F700}", code: 126, [.function, .numericPad]) // Up stops at the first row
        #expect(session.suggestionList.highlight == 0)
        #expect(session.suggestionList.isOpen)
        harness.press("\u{F701}", code: 125, [.function, .numericPad]) // Down
        #expect(session.suggestionList.highlight == 1)
        harness.press("\u{19}", code: 48, [.shift]) // Shift-Tab
        #expect(session.suggestionList.highlight == 0)
        harness.press("\t", code: 48, []) // Tab
        #expect(session.suggestionList.highlight == 1)
        #expect(session.draft == "cal", "no key added a tab or moved the text")
        #expect(session.returnTarget?.title == "Calculator")
        harness.press("\r", code: 36, [])
        await harness.settle()
        #expect(recorder.opened == ["Calculator"])
    }

    @Test func theArrowsMoveTheCursorWhenThereIsNothingToChoose() async throws {
        let (harness, _) = try makeHarness()
        // Up on the first line would otherwise recall an earlier message from the history.
        let preferences = StandInPreferences(recall: false)
        defer { preferences.forget() }
        harness.session.preferences = preferences.defaults
        harness.type("tell me a joke")
        harness.press("\u{F700}", code: 126, [.function, .numericPad]) // Up goes to the start
        harness.type("x")
        await harness.settle()
        #expect(harness.session.draft == "xtell me a joke")
        harness.press("\t", code: 48, [])
        await harness.settle()
        #expect(harness.session.draft.contains("\t"), "Tab types a tab as before")
    }

    @Test func escapeDismissesTheSuggestionThenClosesTheInspectorThenHidesThePanel() async throws {
        let (harness, recorder) = try makeHarness()
        let panel = try #require(harness.panel as? SummonPanel)
        let callID = try #require(harness.session.transcript.toolCallIDs.first)
        panel.inspector.open(callID)
        harness.type("cal")
        await harness.settle()
        #expect(harness.session.instantActions.suggestion != nil)

        // The arrows choose between matches while there is text, and leave the inspector alone.
        harness.press("\u{F701}", code: 125, [.function, .numericPad])
        #expect(panel.inspector.selectedCallID == callID)
        #expect(harness.session.suggestionList.highlight == 1)

        harness.press("\u{1B}", code: 53, [])
        #expect(harness.session.instantActions.suggestion == nil)
        #expect(!harness.session.suggestionList.isOpen, "the card closes with the suggestion")
        #expect(panel.inspector.isOpen, "the first Escape only dismissed the suggestion")
        #expect(harness.session.draft == "cal")

        harness.press("\u{1B}", code: 53, [])
        #expect(!panel.inspector.isOpen, "the second Escape closes the inspector")

        // Return after dismissing sends to the agent.
        harness.press("\r", code: 36, [])
        await harness.settle()
        #expect(recorder.opened.isEmpty)
    }

    @Test func aDismissedSuggestionStaysAwayWhileTheOwnerKeepsTyping() async throws {
        let (harness, _) = try makeHarness()
        let actions = harness.session.instantActions
        harness.type("saf")
        #expect(actions.suggestion != nil)
        _ = actions.dismiss()
        harness.type("a")
        #expect(actions.suggestion == nil)
        harness.session.draft = ""
        harness.session.draft = "safari"
        #expect(actions.suggestion?.top.title == "Safari", "clearing the field ends the dismissal")
    }

    @Test func theSuggestionAlwaysAnswersTheCurrentText() async throws {
        let (harness, _) = try makeHarness()
        let actions = harness.session.instantActions
        for (index, character) in "open safari and mail".enumerated() {
            harness.type(String(character))
            let text = harness.session.draft
            if let suggestion = actions.suggestion {
                #expect(suggestion.input == text, "step \(index)")
            }
        }
        #expect(actions.suggestion == nil)
    }

    @Test func aSlashCommandNeverShowsAnInstantAction() async throws {
        let (harness, _) = try makeHarness()
        harness.type("/new")
        #expect(harness.session.instantActions.suggestion == nil)
    }
}

/// Against a real loop and thread, so it is plain what reaches the model and the files.
@MainActor
@Suite(.serialized) struct InstantActionSessionTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "mac-os-agent-instant-tests-\(UUID().uuidString)", directoryHint: .isDirectory)

    private final class CountingProvider: ModelProvider, @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var requests: Int { lock.withLock { count } }
        func streamReply(to request: ModelRequest) -> AsyncThrowingStream<ModelStreamEvent, Error> {
            lock.withLock { count += 1 }
            return AsyncThrowingStream { continuation in
                continuation.yield(.item(.assistantMessage(.init(text: "ok", provider: "test", model: "test-model"))))
                continuation.finish()
            }
        }
    }

    private func makeSession(provider: CountingProvider, store: InstantActionHistoryStore, opened: @escaping (String) -> Void) throws -> AgentSession {
        let thread = try ThreadStore(fileURL: folder.appending(path: "thread.jsonl"), searchIndexURL: folder.appending(path: "history-index.sqlite"))
        let loop = AgentLoop(provider: provider, thread: thread, tools: [], episodeTimeout: { 1800 })
        let session = AgentSession(loop: loop, account: ModelAccount(signedIn: true), episodeTimeout: { 1800 })
        session.instantActions = InstantActions(
            applications: InstantActionPreview.applications, store: store,
            open: { opened($0.name) })
        return session
    }

    @Test func anInstantLaunchNeverReachesTheModelAndIsOnlyLogged() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let provider = CountingProvider()
        let store = InstantActionHistoryStore(fileURL: folder.appending(path: "instant-actions.json"))
        var opened: [String] = []
        let session = try makeSession(provider: provider, store: store) { opened.append($0) }

        session.draft = "hello"
        session.submit()
        await session.waitUntilIdle()
        #expect(provider.requests == 1)
        let threadAfterMessage = try Data(contentsOf: folder.appending(path: "thread.jsonl"))

        session.draft = "open safari"
        session.submit()
        await session.waitUntilIdle()
        // The opening is logged after the app opens, as one `app_opened` entry: a record the
        // model reads with the next request, never a request of its own. See "An app opened
        // from the instant row" in planning/decided.md, and ConversationLineSessionTests.
        let file = folder.appending(path: "thread.jsonl")
        for _ in 0..<200 where try Data(contentsOf: file) == threadAfterMessage {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(opened == ["Safari"])
        #expect(provider.requests == 1, "no model request")
        let threadAfterOpening = try Data(contentsOf: file)
        #expect(threadAfterOpening.starts(with: threadAfterMessage), "what was there stays as it was")
        let added = String(decoding: threadAfterOpening.dropFirst(threadAfterMessage.count), as: UTF8.self)
            .split(separator: "\n")
        #expect(added.count == 1, "only the opening is written to the thread")
        #expect(added.first?.contains(#""type":"app_opened""#) == true)

        // Command-Return's path sends the same text to the agent.
        session.draft = "open safari"
        session.submitToAgent()
        await session.waitUntilIdle()
        #expect(provider.requests == 2)
        #expect(opened == ["Safari"])

        await store.waitForWrites()
        #expect(store.history.wasPicked("application:/Applications/Safari.app", for: "safari"))
    }

    @Test func theIncognitoWindowLearnsNothingAndWritesNoFile() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "instant-actions.json")
        let store = InstantActionHistoryStore(fileURL: file)
        var opened: [String] = []
        let main = try makeSession(provider: CountingProvider(), store: store) { opened.append($0) }
        let provider = CountingProvider()
        let session = AgentSession(
            incognito: { AgentLoop(provider: provider, thread: InMemoryThreadStore(), tools: [], episodeTimeout: { .infinity }) },
            account: ModelAccount(signedIn: true))
        session.instantActions = main.instantActions.incognitoCopy()
        #expect(!session.instantActions.learns)
        session.draft = "xcode"
        session.submit()
        try await Task.sleep(for: .milliseconds(20))
        await store.waitForWrites()
        #expect(opened == ["Xcode"])
        #expect(provider.requests == 0)
        #expect(store.history == InstantActionHistory())
        #expect(session.instantActions.history == InstantActionHistory())
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    @Test func theIncognitoWindowRanksByWhatTheMainPanelLearned() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = InstantActionHistoryStore(fileURL: folder.appending(path: "instant-actions.json"))
        let main = try makeSession(provider: CountingProvider(), store: store) { _ in }
        main.draft = "cal"
        _ = main.chooseInFooter(by: 1)
        main.submit()
        try await Task.sleep(for: .milliseconds(20))
        await store.waitForWrites()
        let saved = try Data(contentsOf: folder.appending(path: "instant-actions.json"))
        let copy = main.instantActions.incognitoCopy()
        copy.draftChanged("cal")
        #expect(copy.suggestion?.choices.map(\.title) == ["Calculator"])
        _ = copy.take(for: "cal")
        await store.waitForWrites()
        #expect(try Data(contentsOf: folder.appending(path: "instant-actions.json")) == saved)
    }

    @Test func whatTheOwnerPicksRanksFirstNextTime() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = InstantActionHistoryStore(fileURL: folder.appending(path: "instant-actions.json"))
        var opened: [String] = []
        let session = try makeSession(provider: CountingProvider(), store: store) { opened.append($0) }
        session.draft = "cal"
        #expect(session.instantActions.suggestion?.choices.map(\.title) == ["Calendar", "Calculator"])
        _ = session.chooseInFooter(by: 1)
        session.submit()
        try await Task.sleep(for: .milliseconds(20))
        #expect(opened == ["Calculator"])
        session.draft = "cal"
        #expect(session.instantActions.suggestion?.choices.map(\.title) == ["Calculator"])
    }

    @Test func aFailedLaunchBringsThePanelBackWithTheTextAndALine() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        struct Gone: LocalizedError { var errorDescription: String? { "The app is no longer there." } }
        let session = try makeSession(provider: CountingProvider(), store: InstantActionHistoryStore(fileURL: folder.appending(path: "instant-actions.json"))) { _ in }
        session.instantActions.openApplication = { _ in throw Gone() }
        var shown = 0
        session.showPanel = { shown += 1 }
        session.draft = "xcode"
        session.submit()
        try await Task.sleep(for: .milliseconds(50))
        #expect(shown == 1)
        #expect(session.draft == "xcode")
        #expect(session.problems.problems.count == 1)
    }

    /// Return to the open call, with a stand-in opener, so this is the app's own share of the time.
    @Test func timesReturnToLaunch() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var opened = ContinuousClock.now
        let session = try makeSession(provider: CountingProvider(), store: InstantActionHistoryStore(fileURL: folder.appending(path: "instant-actions.json"))) { _ in opened = .now }
        session.draft = "xcode"
        let start = ContinuousClock.now
        session.submit()
        try await Task.sleep(for: .milliseconds(250))
        let elapsed = opened - start
        print("instant-actions: Return to the open call \(elapsed)")
        #expect(elapsed < .milliseconds(200))
    }
}
