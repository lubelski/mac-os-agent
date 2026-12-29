import Foundation
import Observation

/// The account the app reaches its models through, one for the whole app: the ChatGPT
/// sign-in, the account's model list, and the choices the model pickers offer. Every agent's
/// session reads it, and so do the incognito window, Settings, and the menu bar menu, so a
/// sign-in or a sign-out reaches all of them at once.
///
/// A run with `--inference-gateway` reaches its models through it (`access` is `.gateway`).
/// It has no authenticator, starts signed in, and shows no sign-in controls.
@MainActor
@Observable
public final class ModelAccount {
    public enum SignInState: Equatable, Sendable {
        case signedOut
        case signingIn
        case signedIn
    }

    public let access: ModelAccess
    public private(set) var signInState: SignInState = .signedOut
    /// True when this Mac keeps a registration with OpenAI, signed in or not, so a sign-in
    /// reuses it. Settings then offers to register a different account instead.
    public private(set) var hasRegistration = false
    /// The signed-in account's own model list, or nil until it has been read, when signed out,
    /// and when reading it failed. The pickers fall back to `OpenAIModel.all`.
    public private(set) var accountModels: [OpenAIModel]?

    /// Nil in a run with `--inference-gateway` and in tests.
    @ObservationIgnored public let authenticator: ChatGPTAuthenticator?
    /// Reads the account's model list. Nil without an authenticator, which then offers
    /// `OpenAIModel.all`.
    @ObservationIgnored private let modelCatalog: OpenAIModelCatalog?
    /// Where a sign-in, sign-out, or model list that went wrong is recorded, for Settings >
    /// Debugging.
    @ObservationIgnored private let problems: ProblemLog
    /// Goes up at every sign-in and sign-out, so a model list read for an earlier account is
    /// dropped.
    @ObservationIgnored private var generation = 0
    /// Opens the sign-in page in the browser. Set by the app.
    @ObservationIgnored public var openBrowser: (URL) -> Void = { _ in }
    /// Tells the owner a sign-in or sign-out did not go as asked, with a title and a message.
    /// Set by the app, which shows an alert.
    @ObservationIgnored public var showAlert: (String, String) -> Void = { _, _ in }

    /// - Parameters:
    ///   - access: How this run reaches its models. `.gateway` starts signed in.
    ///   - authenticator: The ChatGPT sign-in, in a build that signs in itself.
    ///   - signedIn: For tests and previews, which run without an authenticator.
    public init(
        access: ModelAccess = .signIn, authenticator: ChatGPTAuthenticator? = nil, signedIn: Bool = false,
        problems: ProblemLog = ProblemLog()
    ) {
        self.access = access
        self.authenticator = authenticator
        self.problems = problems
        modelCatalog = authenticator.map { OpenAIModelCatalog(authenticator: $0) }
        if signedIn || access == .gateway { signInState = .signedIn }
    }

    /// Checks for a stored sign-in, and reads the account's models when there is one. Called
    /// once at launch.
    public func start() async {
        guard let authenticator else { return }
        hasRegistration = await authenticator.registration() != nil
        if await authenticator.isSignedIn() {
            signInState = .signedIn
            refreshModels()
        }
    }

    /// What the model pickers offer: the account's list when it has been read, the fallback
    /// otherwise, and the saved model after them when the list leaves it out. A local model is
    /// offered in its own list, from Ollama, so it is never added here as an OpenAI model.
    public func modelChoices(current: String) -> (models: [OpenAIModel], currentIsUnlisted: Bool) {
        if Ollama.modelName(fromID: current) != nil { return (accountModels ?? OpenAIModel.all, false) }
        return OpenAIModel.choices(listed: accountModels, current: current)
    }

    /// Reads the signed-in account's model list in the background. Nothing waits on it: the
    /// pickers show the fallback until it arrives, and keep it when reading fails.
    private func refreshModels() {
        guard let modelCatalog else { return }
        let generation = generation
        Task {
            do {
                let models = try await modelCatalog.fetch()
                guard generation == self.generation, signInState == .signedIn else { return }
                accountModels = models
            } catch {
                guard generation == self.generation else { return }
                accountModels = nil
                problems.record("Models", Self.describe(error))
            }
        }
    }

    /// - Parameter differentAccount: Register anew for another ChatGPT account, instead of
    ///   reusing the kept registration.
    public func signIn(differentAccount: Bool = false) {
        guard let authenticator, signInState != .signingIn else { return }
        signInState = .signingIn
        Task {
            do {
                try await authenticator.signIn(differentAccount: differentAccount) { [weak self] url in
                    await MainActor.run { self?.openBrowser(url) }
                }
                signInState = .signedIn
                // A sign-in may be a different account, so its list is read again.
                generation += 1
                accountModels = nil
                refreshModels()
            } catch ChatGPTSignIn.SignInError.cancelled {
                signInState = await authenticator.isSignedIn() ? .signedIn : .signedOut
            } catch {
                signInState = await authenticator.isSignedIn() ? .signedIn : .signedOut
                problems.record("Sign-in", Self.describe(error))
                showAlert("Sign-in did not finish", Self.describe(error))
            }
            hasRegistration = await authenticator.registration() != nil
        }
    }

    public func cancelSignIn() {
        guard let authenticator else { return }
        Task { await authenticator.cancelSignIn() }
    }

    /// Signs out at once on this Mac, then waits for OpenAI to confirm the revocation. When it
    /// does not, the owner is told in the same way as a sign-in that did not finish.
    public func signOut() {
        guard let authenticator else { return }
        signInState = .signedOut
        generation += 1
        accountModels = nil
        Task {
            let result = await authenticator.signOut()
            hasRegistration = await authenticator.registration() != nil
            if result == .notConfirmed {
                let message = "You are signed out on this Mac, but OpenAI did not confirm that it ended the session. To be sure, disconnect \(ChatGPTSignIn.agentNameHint) in ChatGPT Settings."
                problems.record("Sign-out", message)
                showAlert("Signed out on this Mac only", message)
            }
        }
    }

    /// The sign-in's details for Settings > Debugging. Nil without an authenticator.
    public func status() async -> SignInStatus? {
        await authenticator?.status()
    }

    private static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
