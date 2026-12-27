import AppKit
import Foundation
import MacOSAgentCore
import SwiftUI
import Testing
@testable import mac_os_agent

/// Apps opened from the launcher or a chat's field, through a session with a real loop and
/// thread, so it is plain what reaches the model and the files. A session never takes an
/// instant action on Return: see `ChatSessionTests`.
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

    /// Opens what the text matches, as the launcher does with its top row.
    private func open(_ typed: String, in session: AgentSession) throws {
        let candidate = try #require(session.instantActions.launcherMatches(for: typed).first)
        session.instantActions.learnFromLauncher(candidate, typed: typed)
        session.performFromLauncher(candidate, typed: typed)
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

        try open("open safari", in: session)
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

        // Return sends the same text to the agent.
        session.draft = "open safari"
        session.submit()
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
        // As Return does in the window's field with the app completed.
        let model = ChatSurfaceModel()
        model.session = session
        session.draft = "xco"
        let match = try #require(model.appMatch(for: session, isOn: true))
        model.open(match, in: session)
        try await Task.sleep(for: .milliseconds(20))
        await store.waitForWrites()
        #expect(opened == ["Xcode"])
        #expect(provider.requests == 0)
        #expect(store.history == InstantActionHistory())
        #expect(session.instantActions.history == InstantActionHistory())
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    @Test func theIncognitoWindowRanksByWhatTheLauncherLearned() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = InstantActionHistoryStore(fileURL: folder.appending(path: "instant-actions.json"))
        let main = try makeSession(provider: CountingProvider(), store: store) { _ in }
        let calculator = try #require(main.instantActions.launcherMatches(for: "cal").first { $0.title == "Calculator" })
        main.instantActions.learnFromLauncher(calculator, typed: "cal")
        await store.waitForWrites()
        let saved = try Data(contentsOf: folder.appending(path: "instant-actions.json"))
        let copy = main.instantActions.incognitoCopy()
        #expect(copy.applicationSuggestion(for: "cal")?.top.title == "Calculator")
        copy.learnFromLauncher(try #require(copy.applicationSuggestion(for: "cal")?.choices.last), typed: "cal")
        await store.waitForWrites()
        #expect(try Data(contentsOf: folder.appending(path: "instant-actions.json")) == saved)
    }

    @Test func whatTheOwnerPicksRanksFirstNextTime() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = InstantActionHistoryStore(fileURL: folder.appending(path: "instant-actions.json"))
        var opened: [String] = []
        let session = try makeSession(provider: CountingProvider(), store: store) { opened.append($0) }
        let actions = session.instantActions
        #expect(actions.applicationSuggestion(for: "cal")?.choices.map(\.title) == ["Calendar", "Calculator"])
        let calculator = try #require(actions.launcherMatches(for: "cal").first { $0.title == "Calculator" })
        actions.learnFromLauncher(calculator, typed: "cal")
        session.performFromLauncher(calculator, typed: "cal")
        try await Task.sleep(for: .milliseconds(20))
        #expect(opened == ["Calculator"])
        #expect(actions.applicationSuggestion(for: "cal")?.choices.map(\.title) == ["Calculator"])
    }

    @Test func aFailedLaunchShowsTheChatWithALine() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        struct Gone: LocalizedError { var errorDescription: String? { "The app is no longer there." } }
        let session = try makeSession(provider: CountingProvider(), store: InstantActionHistoryStore(fileURL: folder.appending(path: "instant-actions.json"))) { _ in }
        session.instantActions.openApplication = { _ in throw Gone() }
        var shown = 0
        session.showPanel = { shown += 1 }
        try open("xcode", in: session)
        try await Task.sleep(for: .milliseconds(50))
        #expect(shown == 1)
        #expect(session.problems.problems.count == 1)
        #expect(session.transcript.rows.last?.kind == .notice("Could not open Xcode. The app is no longer there."))
    }

    /// Opening to the open call, with a stand-in opener, so this is the app's own share of the time.
    @Test func timesOpeningToLaunch() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var opened = ContinuousClock.now
        let session = try makeSession(provider: CountingProvider(), store: InstantActionHistoryStore(fileURL: folder.appending(path: "instant-actions.json"))) { _ in opened = .now }
        let start = ContinuousClock.now
        try open("xcode", in: session)
        try await Task.sleep(for: .milliseconds(250))
        let elapsed = opened - start
        print("instant-actions: opening to the open call \(elapsed)")
        #expect(elapsed < .milliseconds(200))
    }
}
