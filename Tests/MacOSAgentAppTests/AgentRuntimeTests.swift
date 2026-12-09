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

    private func runtime(_ agent: AgentDefinition, account: ModelAccount, problems: ProblemLog = ProblemLog()) -> AgentRuntime {
        AgentRuntime(
            agent, factory: factory, account: account, problems: problems, mcpSettings: nil,
            instantActions: InstantActions(), skillCommands: { _ in nil })
    }

    @Test func theSessionRunsOnTheAgentsOwnStores() async throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let account = ModelAccount(signedIn: true)
        let problems = ProblemLog()
        let runtime = runtime(.first, account: account, problems: problems)
        let session = runtime.session
        #expect(runtime.definition == .first)
        #expect(session.account === account)
        #expect(session.problems === problems)
        #expect(session.kind == .kept)
        // The links row reads the store `set_links` writes.
        #expect(session.taskLinkStore?.fileURL == runtime.parts.taskLinks.fileURL)
        #expect(session.taskLinkStore?.fileURL == data.appending(path: "task-links.json"))
        #expect(session.memories?.folder == runtime.folder.memoryFolder)
        #expect(session.toolSources == runtime.tools.sourceTitles)
        #expect(runtime.thread?.fileURL == data.appending(path: "thread.jsonl"))
    }

    @Test func twoAgentsKeepTheirOwnThreads() async throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let account = ModelAccount(signedIn: true)
        let first = runtime(.first, account: account)
        let helper = runtime(AgentDefinition(id: "helper", name: "Helper", subtitle: ""), account: account)
        #expect(first.thread?.fileURL != helper.thread?.fileURL)
        #expect(first.session.taskLinkStore?.fileURL != helper.session.taskLinkStore?.fileURL)
        #expect(helper.thread?.fileURL == data.appending(path: "agents/helper/thread.jsonl"))
        #expect(helper.session.account === first.session.account)
    }

    /// Signing out reaches every session at once, the incognito window's too, since they all
    /// read the one account.
    @Test func everySessionReadsTheOneSignIn() async throws {
        defer { try? FileManager.default.removeItem(at: data) }
        let authenticator = ChatGPTAuthenticator(secrets: NoSecrets(), installationID: UUID(), transport: NoTransport())
        let account = ModelAccount(authenticator: authenticator, signedIn: true)
        let first = runtime(.first, account: account)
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
