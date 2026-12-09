import Foundation
import Testing
@testable import MacOSAgentCore

@MainActor
@Suite struct ModelAccountTests {
    @Test func aBuildThatSignsInStartsSignedOut() {
        let account = ModelAccount(access: .signIn)
        #expect(account.signInState == .signedOut)
        #expect(account.accountModels == nil)
        #expect(!account.hasRegistration)
    }

    @Test func aBuildThroughTheGatewayStartsSignedIn() {
        #expect(ModelAccount(access: .gateway).signInState == .signedIn)
    }

    /// Without an authenticator there is nothing to sign in or out of, so neither changes the
    /// state, which every session reads.
    @Test func signingInOrOutWithoutAnAuthenticatorChangesNothing() async {
        let account = ModelAccount(signedIn: true)
        account.signOut()
        #expect(account.signInState == .signedIn)
        let signedOut = ModelAccount()
        signedOut.signIn()
        #expect(signedOut.signInState == .signedOut)
        await signedOut.start()
        #expect(signedOut.signInState == .signedOut)
    }

    @Test func theModelChoicesFallBackUntilTheAccountsListIsRead() {
        let account = ModelAccount(signedIn: true)
        let current = OpenAIModel.defaultID
        let choices = account.modelChoices(current: current)
        let fallback = OpenAIModel.choices(listed: nil, current: current)
        #expect(choices.models == fallback.models)
        #expect(choices.currentIsUnlisted == fallback.currentIsUnlisted)
        // A local model is offered in Ollama's own list, never added here.
        let local = account.modelChoices(current: Ollama.modelID("llama3"))
        #expect(local.models == OpenAIModel.all)
        #expect(!local.currentIsUnlisted)
    }
}
