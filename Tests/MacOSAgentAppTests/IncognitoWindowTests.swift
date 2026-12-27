import AppKit
import Foundation
import MacOSAgentCore
import Testing
@testable import mac_os_agent

/// Every file in a flat folder with its bytes, by name.
private func snapshot(of folder: URL) throws -> [String: Data] {
    var files: [String: Data] = [:]
    let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
    while let url = enumerator?.nextObject() as? URL {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
        files[url.lastPathComponent] = try Data(contentsOf: url)
    }
    return files
}

/// What the incognito window put on and took off the screen, in place of doing it.
@MainActor
final class WindowRecorder {
    var orderedIn = 0
    var orderedAway = 0
}

/// The incognito window, driven through the real controller, session, window, and views, with a
/// kept thread, its index, the usage log, and the instant actions file in a temporary folder.
/// The window never goes on screen: ordering in and out is recorded.
@MainActor
@Suite(.serialized) struct IncognitoWindowTests {
    init() { _ = NSApplication.shared }

    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "mac-os-agent-incognito-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let keptProvider = EchoProvider()
    private let incognitoProvider = EchoProvider()
    private let recorder = WindowRecorder()

    private struct Harness {
        let main: AgentSession
        let thread: ThreadStore
        let controller: IncognitoWindowController
        let store: InstantActionHistoryStore
        var opened: () -> [String]
    }

    private func makeHarness() throws -> Harness {
        let thread = try ThreadStore(fileURL: folder.appending(path: "thread.jsonl"), searchIndexURL: folder.appending(path: "history-index.sqlite"))
        let usageLog = UsageLog(fileURL: folder.appending(path: "usage.jsonl"))
        let prompt = AgentPrompt(
            instructions: InstructionsStore(fileURL: folder.appending(path: "instructions.md")),
            skills: SkillLibrary(folder: folder.appending(path: "skills"), settingsFile: folder.appending(path: "skill-settings.json")))
        let main = AgentSession(
            loop: AgentLoop(
                provider: keptProvider, thread: thread, tools: [], instructionsForEpisode: { _ in AgentInstructions.defaultPrompt },
                usageLog: usageLog, episodeTimeout: { 1800 }, images: ImageFolder(folder: folder.appending(path: "images"))),
            account: ModelAccount(signedIn: true), episodeTimeout: { 1800 })
        let store = InstantActionHistoryStore(fileURL: folder.appending(path: "instant-actions.json"))
        final class Opened { var names: [String] = [] }
        let opened = Opened()
        main.instantActions = InstantActions(applications: InstantActionPreview.applications, store: store, open: { opened.names.append($0.name) })

        let incognitoProvider = incognitoProvider
        let recorder = recorder
        let controller = IncognitoWindowController(makeSession: {
            let session = AgentSession(
                incognito: { IncognitoWindowController.makeLoop(provider: incognitoProvider, prompt: prompt, usageLog: usageLog) },
                account: main.account)
            session.instantActions = main.instantActions.incognitoCopy()
            return session
        })
        controller.orderIn = { _ in recorder.orderedIn += 1 }
        controller.orderAway = { _ in recorder.orderedAway += 1 }
        main.openIncognito = { controller.open() }
        return Harness(main: main, thread: thread, controller: controller, store: store, opened: { opened.names })
    }

    private func cleanUp() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Opens an app from the field, as Return does while the draft completes to it with "Open
    /// apps from the chat's field" on.
    private func openFromTheField(_ typed: String, in session: AgentSession, model: ChatSurfaceModel) throws {
        session.draft = typed
        let match = try #require(model.appMatch(for: session, isOn: true))
        model.open(match, in: session)
    }

    /// Opens an app in the launcher's way, through a kept session, which learns from it and logs
    /// the opening in its thread.
    private func openFromTheLauncher(_ typed: String, in session: AgentSession) throws {
        let candidate = try #require(session.instantActions.applicationSuggestion(for: typed)?.choices.first)
        session.instantActions.learnFromLauncher(candidate, typed: typed)
        session.performFromLauncher(candidate, typed: typed)
    }

    /// Lays the window's views out and gives the text field keyboard focus, as showing it does.
    private func editor(in window: NSWindow) throws -> InputTextView {
        window.contentView?.layoutSubtreeIfNeeded()
        ChatHarness.turnTheRunLoop()
        let editor = try #require(ChatHarness.first(InputTextView.self, in: window.contentView!) { _ in true })
        if window.firstResponder !== editor { window.makeFirstResponder(editor) }
        return editor
    }

    private func send(_ text: String, in session: AgentSession) async {
        session.draft = text
        session.submit()
        await session.waitUntilIdle()
    }

    private func userTexts(_ session: AgentSession) -> [String] {
        session.transcript.rows.compactMap { if case .user(let text, _, _) = $0.kind { text } else { nil } }
    }

    @Test func itLeavesNoTraceByteForByte() async throws {
        defer { cleanUp() }
        let harness = try makeHarness()
        // Something kept first, so every file exists, and an app taken once, so the instant
        // actions file has something in it.
        await send("kept message", in: harness.main)
        try openFromTheLauncher("safari", in: harness.main)
        try await Task.sleep(for: .milliseconds(20))
        await harness.store.waitForWrites()
        // The kept session logs the opening in its thread, a moment after the app opens.
        for _ in 0..<200 where !(await harness.thread.entries.contains { if case .appOpened = $0.item { true } else { false } }) {
            try await Task.sleep(for: .milliseconds(5))
        }
        let mainRows = harness.main.transcript.rows
        let before = try snapshot(of: folder)
        let usageBefore = try #require(before["usage.jsonl"])
        #expect(before["instant-actions.json"] != nil)
        let frameKeysBefore = UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix("NSWindow Frame") }

        await send("/incognito", in: harness.main)
        let session = try #require(harness.controller.session)
        let window = try #require(harness.controller.window)
        let model = try #require(harness.controller.model)
        #expect(session.isIncognito)
        await send("a secret plan for saturday", in: session)
        try openFromTheField("xco", in: session, model: model)
        try await Task.sleep(for: .milliseconds(20))
        #expect(harness.opened() == ["Safari", "Xcode"])
        await send("/new", in: session)
        await send("another secret about saturday", in: session)
        // The owner moves and resizes the window.
        window.setFrame(CGRect(x: 100, y: 100, width: 600, height: 520), display: false)
        window.performClose(nil)
        #expect(!harness.controller.isOpen)
        await harness.store.waitForWrites()

        // The model saw the incognito tools and instructions, never the kept thread.
        #expect(incognitoProvider.requests.count == 2)
        for request in incognitoProvider.requests {
            #expect(request.tools.map(\.name) == BuiltInTools.incognitoNames)
            #expect(request.instructions == AgentInstructions.assembleIncognito(editable: AgentInstructions.defaultEditable))
            #expect(!request.entries.contains { $0.item == .userMessage(text: "kept message") })
        }
        #expect(keptProvider.requests.count == 1)

        // On disk, only the usage log grew, by token counts with no content.
        var after = try snapshot(of: folder)
        let removedUsage = after.removeValue(forKey: "usage.jsonl")
        let usageAfter = try #require(removedUsage)
        var beforeWithoutUsage = before
        beforeWithoutUsage.removeValue(forKey: "usage.jsonl")
        #expect(after == beforeWithoutUsage)
        #expect(usageAfter.count > usageBefore.count)
        #expect(usageAfter.prefix(usageBefore.count) == usageBefore)
        #expect(!String(decoding: usageAfter, as: UTF8.self).contains("secret"))
        for (_, data) in after { #expect(data.range(of: Data("secret".utf8)) == nil) }
        #expect(await harness.thread.search("secret").isEmpty)
        #expect(await harness.thread.search("saturday").isEmpty)
        // Nothing learned, and the window's size and place kept nowhere.
        #expect(!harness.store.history.wasPicked("application:/Applications/Xcode.app", for: "xco"))
        let frameKeysAfter = UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix("NSWindow Frame") }
        #expect(Set(frameKeysAfter) == Set(frameKeysBefore))
        #expect(UserDefaults.standard.object(forKey: "NSWindow Frame IncognitoWindow") == nil)
        // The kept session is exactly as it was.
        #expect(harness.main.transcript.rows == mainRows)
        #expect(harness.main.kind == .kept)
    }

    /// An image in the incognito window is held in memory with the conversation. The model gets
    /// it, and no file is written: the data folder is byte for byte as it was, apart from the
    /// usage log's token counts.
    @Test func anImageInTheIncognitoWindowWritesNothing() async throws {
        defer { cleanUp() }
        let harness = try makeHarness()
        // A kept message with an image first, so the images folder exists with one file.
        let kept = StandInImages.prepared(.chart)
        harness.main.attach(prepared: [kept])
        await send("kept with a picture", in: harness.main)
        let before = try snapshot(of: folder)
        #expect(before[kept.attachment.fileName] != nil)

        await send("/incognito", in: harness.main)
        let session = try #require(harness.controller.session)
        let secret = StandInImages.prepared(.errorDialog)
        session.attach(prepared: [secret])
        await send("what does this say", in: session)
        // The model was sent it, and the follow-up sends it again, from memory.
        await send("and in short?", in: session)
        #expect(incognitoProvider.requests.count == 2)
        #expect(incognitoProvider.requests.allSatisfy { $0.images == [secret.id: secret.data] })
        #expect(session.transcript.rows.contains { $0.images == [secret.attachment] })
        #expect(session.imageData(for: secret.attachment) == secret.data)

        var after = try snapshot(of: folder)
        after.removeValue(forKey: "usage.jsonl")
        var beforeWithoutUsage = before
        beforeWithoutUsage.removeValue(forKey: "usage.jsonl")
        #expect(after == beforeWithoutUsage)
        #expect(after[secret.attachment.fileName] == nil)
        for (_, data) in after { #expect(data.range(of: Data(secret.attachment.id.utf8)) == nil) }
        harness.controller.requestClose()
        #expect(!harness.controller.isOpen)
    }

    @Test func openingAgainBringsTheSameWindowForward() async throws {
        defer { cleanUp() }
        let harness = try makeHarness()
        harness.controller.open()
        let window = try #require(harness.controller.window)
        let session = try #require(harness.controller.session)
        await send("/incognito", in: harness.main)
        #expect(harness.controller.window === window)
        #expect(harness.controller.session === session)
        #expect(recorder.orderedIn == 2)
        // `/incognito` inside the window says so and sends nothing.
        await send("/incognito", in: session)
        #expect(session.transcript.rows.contains { $0.kind == .notice("This window is already incognito. Nothing from it is kept.") })
        #expect(incognitoProvider.requests.isEmpty)
        #expect(harness.controller.window === window)
    }

    /// An ordinary titled window, "Incognito" in its title bar, at the normal level whatever
    /// Keep on Top says, drawn by the native views, and keeping no size or place.
    @Test func itIsAnOrdinaryTitledWindow() throws {
        defer { cleanUp() }
        let harness = try makeHarness()
        harness.controller.open()
        let window = try #require(harness.controller.window)
        #expect(window.title == IncognitoView.title)
        #expect(window.title == "Incognito")
        #expect(window.styleMask.isSuperset(of: [.titled, .closable, .miniaturizable, .resizable]))
        #expect(!(window is NSPanel))
        #expect(window.level == .normal)
        #expect(window.frameAutosaveName.isEmpty)
        #expect(window.contentViewController is IncognitoHostingController)
        #expect(IncognitoView.subtitle == "Not saved")
    }

    @Test func itHasNoTimeout() async throws {
        defer { cleanUp() }
        let harness = try makeHarness()
        harness.controller.open()
        let session = try #require(harness.controller.session)
        await send("first question", in: session)
        session.clock = { Date().addingTimeInterval(9 * 60 * 60) }
        harness.controller.open()
        #expect(userTexts(session) == ["first question"])
        await send("second question", in: session)
        #expect(incognitoProvider.requests.last?.entries.map(\.item).filter { if case .userMessage = $0 { true } else { false } }
                == [.userMessage(text: "first question"), .userMessage(text: "second question")])
    }

    @Test func slashNewClearsAndKeepsTheWindowOpen() async throws {
        defer { cleanUp() }
        let harness = try makeHarness()
        harness.controller.open()
        let session = try #require(harness.controller.session)
        await send("first question", in: session)
        await send("/new", in: session)
        #expect(harness.controller.isOpen)
        #expect(userTexts(session).isEmpty)
        #expect(session.transcript.rows.allSatisfy { $0.isEpisodeStart })
        await send("second question", in: session)
        #expect(incognitoProvider.requests.last?.entries.map(\.item) == [.userMessage(text: "second question")])
    }

    /// Escape in the field puts an app completion away first, then does nothing: it never
    /// closes the window, since closing it discards the conversation.
    @Test func escapeNeverClosesIt() async throws {
        defer { cleanUp() }
        let harness = try makeHarness()
        harness.controller.open()
        let window = try #require(harness.controller.window)
        let session = try #require(harness.controller.session)
        let model = try #require(harness.controller.model)
        await send("open maps", in: session)
        let editor = try editor(in: window)
        session.draft = "xco"
        model.previewOpensApps = true
        #expect(model.appMatch(for: session, isOn: true) != nil)
        for _ in 0..<3 {
            window.sendEvent(TextInputTests.key("\u{1b}", code: 53, [], window: window))
            ChatHarness.turnTheRunLoop()
        }
        #expect(model.dismissedCompletionDraft == "xco", "the first Escape put the completion away")
        #expect(window.firstResponder === editor)
        #expect(harness.controller.isOpen)
        #expect(recorder.orderedAway == 0)
        #expect(userTexts(session) == ["open maps"])
    }

    /// The field completes an app's name, and Return opens it without asking the model. The
    /// window stays up. This is all the window matches as you type: no match cards and no quick
    /// actions.
    @Test func openingAnAppFromTheFieldKeepsTheWindowUp() async throws {
        defer { cleanUp() }
        let harness = try makeHarness()
        harness.controller.open()
        let session = try #require(harness.controller.session)
        let model = try #require(harness.controller.model)
        try openFromTheField("xco", in: session, model: model)
        try await Task.sleep(for: .milliseconds(20))
        #expect(harness.opened() == ["Xcode"])
        #expect(harness.controller.isOpen)
        #expect(recorder.orderedAway == 0)
        #expect(incognitoProvider.requests.isEmpty)
        #expect(session.transcript.rows.allSatisfy { $0.isEpisodeStart })
        #expect(session.draft.isEmpty)
    }

    /// Return on its own never takes an instant action: "open xcode" goes to the model.
    @Test func returnSendsTheTextToTheModel() async throws {
        defer { cleanUp() }
        let harness = try makeHarness()
        harness.controller.open()
        let session = try #require(harness.controller.session)
        await send("open xcode", in: session)
        #expect(harness.opened().isEmpty)
        #expect(incognitoProvider.requests.count == 1)
        #expect(userTexts(session) == ["open xcode"])
        #expect(session.instantActions.suggestion == nil)
    }

    @Test func closingWithNoTaskIsImmediate() throws {
        defer { cleanUp() }
        let harness = try makeHarness()
        harness.controller.open()
        harness.controller.window?.performClose(nil)
        #expect(!harness.controller.isOpen)
        #expect(harness.controller.session == nil)
        #expect(recorder.orderedAway == 1)
        // Opening again starts over.
        harness.controller.open()
        #expect(harness.controller.session?.transcript.rows.allSatisfy { $0.isEpisodeStart } == true)
    }

    @Test func closingWhileATaskRunsAsksFirst() async throws {
        defer { cleanUp() }
        let harness = try makeHarness()
        incognitoProvider.holds = true
        harness.controller.open()
        let window = try #require(harness.controller.window)
        let session = try #require(harness.controller.session)
        let model = try #require(harness.controller.model)
        session.draft = "a slow question"
        session.submit()
        #expect(session.isRunning)

        window.performClose(nil)
        #expect(session.pendingDiscard == .close)
        #expect(harness.controller.isOpen)
        // Escape, like Keep Open, answers no.
        model.escape()
        #expect(session.pendingDiscard == nil)
        #expect(harness.controller.isOpen)
        #expect(session.isRunning)

        harness.controller.requestClose()
        #expect(session.pendingDiscard == .close)
        session.confirmDiscard()
        #expect(!harness.controller.isOpen)
        #expect(!session.isRunning)
        #expect(session.transcript.rows.isEmpty)
        try await Task.sleep(for: .milliseconds(50))
        // The stopped task wrote nothing back into the discarded conversation.
        #expect(session.transcript.rows.isEmpty)
    }

    @Test func clearingWhileATaskRunsAsksThenStartsOver() async throws {
        defer { cleanUp() }
        let harness = try makeHarness()
        incognitoProvider.holds = true
        harness.controller.open()
        let session = try #require(harness.controller.session)
        session.draft = "a slow question"
        session.submit()
        session.requestDiscard(.clear)
        #expect(session.pendingDiscard == .clear)
        session.confirmDiscard()
        #expect(harness.controller.isOpen)
        #expect(!session.isRunning)
        #expect(session.transcript.rows.allSatisfy { $0.isEpisodeStart })
        try await Task.sleep(for: .milliseconds(50))
        #expect(session.transcript.rows.allSatisfy { $0.isEpisodeStart }, "the old task's Stopped line never lands on the new page")

        incognitoProvider.holds = false
        await send("a new question", in: session)
        #expect(incognitoProvider.requests.last?.entries.map(\.item) == [.userMessage(text: "a new question")])
    }
}
