import Foundation
import MacOSAgentCore
import Testing
@testable import mac_os_agent

/// One agent's runtime as the app builds it at launch, over a temporary data folder, and the
/// sign-in every session shares.
@MainActor
@Suite(.serialized) struct AgentRuntimeTests {
    private let data = FileManager.default.temporaryDirectory
        .appending(path: "mac-os-agent-app-tests-\(UUID().uuidString)", directoryHint: .isDirectory)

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

    private let helper = AgentEntry(id: "helper", name: "Helper", subtitle: "", model: "gpt-6.2-sol", thinking: .high)
    private let first = AgentEntry(.first, model: "gpt-6-luna")
    /// One copy for every runtime, as the app makes it.
    private let shared = AgentSession.Shared(
        toolSources: [:], instantActions: InstantActions(), skillCommands: SkillCommandsModel(menu: .builtInOnly))

    private func runtime(
        _ agent: AgentEntry, roster: AgentRoster? = nil, account: ModelAccount, problems: ProblemLog = ProblemLog()
    ) -> AgentRuntime {
        AgentRuntime(
            agent, factory: factory, roster: roster ?? .inMemory([agent]), account: account, problems: problems,
            mcpSettings: nil, shared: shared)
    }

    @Test func theSessionRunsOnTheAgentsOwnStores() async throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let account = ModelAccount(signedIn: true)
        let problems = ProblemLog()
        let runtime = runtime(first, account: account, problems: problems)
        let session = runtime.session
        #expect(runtime.definition == .first)
        #expect(session.account === account)
        #expect(session.problems === problems)
        #expect(session.kind == .kept)
        // The links row reads the store `set_links` writes.
        #expect(session.taskLinkStore?.fileURL == runtime.parts.taskLinks.fileURL)
        #expect(session.taskLinkStore?.fileURL == data.appending(path: "task-links.json"))
        #expect(session.memories?.folder == runtime.folder.memoryFolder)
        #expect(session.instantActions === shared.instantActions)
        #expect(runtime.thread?.fileURL == data.appending(path: "thread.jsonl"))
    }

    @Test func twoAgentsKeepTheirOwnThreads() async throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let account = ModelAccount(signedIn: true)
        let roster = AgentRoster.inMemory([self.first, self.helper])
        let first = runtime(self.first, roster: roster, account: account)
        let helper = runtime(self.helper, roster: roster, account: account)
        #expect(first.thread?.fileURL != helper.thread?.fileURL)
        #expect(first.session.taskLinkStore?.fileURL != helper.session.taskLinkStore?.fileURL)
        #expect(helper.thread?.fileURL == data.appending(path: "agents/helper/thread.jsonl"))
        #expect(helper.session.account === first.session.account)
    }

    /// What watches a folder is made once and shared, so two agents do not watch it twice.
    @Test func everyAgentSharesOneCopyOfWhatWatchesFolders() async throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let account = ModelAccount(signedIn: true)
        let roster = AgentRoster.inMemory([first, helper])
        let one = runtime(first, roster: roster, account: account)
        let two = runtime(helper, roster: roster, account: account)
        #expect(one.session.instantActions === two.session.instantActions)
        #expect(one.session.skillCommands === two.session.skillCommands)
        #expect(one.session.skillCommands === shared.skillCommands)
    }

    /// Each session's model is its own agent's, read from the roster as it is now.
    @Test func eachSessionReadsItsOwnAgentsModel() async throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let account = ModelAccount(signedIn: true)
        let roster = AgentRoster.inMemory([first, helper])
        let one = runtime(first, roster: roster, account: account)
        let two = runtime(helper, roster: roster, account: account)
        #expect(one.session.modelID == "gpt-6-luna")
        #expect(two.session.modelID == "gpt-6.2-sol")
        roster.setModel("ollama/inkling-2-mini", for: AgentDefinition.firstID)
        #expect(one.session.modelID == "ollama/inkling-2-mini")
        #expect(two.session.modelID == "gpt-6.2-sol")
    }

    /// With no agents, the main panel's session has no loop. A message stays in the field, and
    /// the panel says why it went nowhere.
    @Test func aSessionWithNoAgentSaysWhyAMessageWentNowhere() async throws {
        let session = AgentSession(loop: nil, account: ModelAccount(signedIn: true))
        session.noAgentMessage = "There is no agent to send this to."
        session.draft = "what's on my calendar"
        session.submit()
        #expect(session.transcript.rows.last?.kind == .error("There is no agent to send this to."))
        #expect(session.draft == "what's on my calendar")
        #expect(!session.isRunning)
    }

    /// Signing out reaches every session at once, the incognito window's too, since they all
    /// read the one account.
    @Test func everySessionReadsTheOneSignIn() async throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let authenticator = ChatGPTAuthenticator(secrets: NoSecrets(), installationID: UUID(), transport: NoTransport())
        let account = ModelAccount(authenticator: authenticator, signedIn: true)
        let first = runtime(self.first, account: account)
        let incognito = AgentSession(
            incognito: { AgentLoop(provider: EchoProvider(), thread: InMemoryThreadStore(), tools: []) }, account: account)
        #expect(first.session.signInState == .signedIn)
        #expect(incognito.signInState == .signedIn)
        account.signOut()
        #expect(first.session.signInState == .signedOut)
        #expect(incognito.signInState == .signedOut)
    }
}

private struct NoSecrets: SecretStore {
    func read(_ key: String) -> String? { nil }
    func write(_ value: String, for key: String) throws {}
    func delete(_ key: String) {}
}

/// Answers every request with a 400, so nothing reaches the network.
private struct NoTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        (Data(), HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!)
    }
}
