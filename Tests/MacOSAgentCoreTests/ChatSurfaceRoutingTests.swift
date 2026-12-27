import Foundation
import Testing
@testable import MacOSAgentCore

/// The rule for what a request to show an agent's chat does with the "Chat in a menu bar
/// popover" experiment on. Mac is the default agent, and Bob and Jane are the others.
@Suite struct ChatSurfaceRoutingTests {
    private let agents = ["first", "bob", "jane"]

    private func action(_ request: ChatSurfaceRequest, _ state: ChatSurfaceState) -> ChatSurfaceAction? {
        ChatSurfaceRouting.action(for: request, given: state, agents: agents, defaultAgentID: "first")
    }

    private func docked(shown: Bool, agent: String? = nil) -> ChatSurfaceState {
        ChatSurfaceState(shape: .docked, isShown: shown, agentID: agent)
    }

    private func window(shown: Bool, focused: Bool = false, agent: String? = nil) -> ChatSurfaceState {
        ChatSurfaceState(shape: .brokenOut, isShown: shown, hasFocus: focused, agentID: agent)
    }

    // MARK: The menu bar icon

    @Test func theIconShowsTheDefaultAgentTheFirstTimeAndTheLastShownAfterThat() {
        #expect(action(.menuBarIcon, docked(shown: false)) == .show(agentID: "first"))
        #expect(action(.menuBarIcon, docked(shown: false, agent: "bob")) == .show(agentID: "bob"))
    }

    @Test func aSecondClickClosesThePopover() {
        #expect(action(.menuBarIcon, docked(shown: true, agent: "bob")) == .hide)
        // A popover has focus while it is open, and closes when focus leaves it, so focus is
        // never asked about.
        #expect(action(.menuBarIcon, ChatSurfaceState(shape: .docked, isShown: true, hasFocus: true, agentID: "bob")) == .hide)
    }

    @Test func brokenOutTheIconBringsTheWindowForwardAndHidesItOnlyWhenItIsInFront() {
        #expect(action(.menuBarIcon, window(shown: true, focused: false, agent: "jane")) == .show(agentID: "jane"))
        #expect(action(.menuBarIcon, window(shown: true, focused: true, agent: "jane")) == .hide)
        #expect(action(.menuBarIcon, window(shown: false, agent: "jane")) == .show(agentID: "jane"))
    }

    @Test func anAgentThatIsGoneGivesWayToTheDefaultAndThenTheFirst() {
        #expect(action(.menuBarIcon, docked(shown: false, agent: "deleted")) == .show(agentID: "first"))
        let noDefault = ChatSurfaceRouting.action(
            for: .menuBarIcon, given: docked(shown: false, agent: "deleted"), agents: ["bob", "jane"], defaultAgentID: "first")
        #expect(noDefault == .show(agentID: "bob"))
    }

    @Test func withNoAgentsTheIconShowsTheLauncher() {
        let none = ChatSurfaceRouting.action(for: .menuBarIcon, given: docked(shown: false), agents: [], defaultAgentID: nil)
        #expect(none == .showLauncher)
        // A surface left open on the last agent as it was deleted still closes.
        let open = ChatSurfaceRouting.action(for: .menuBarIcon, given: docked(shown: true, agent: "bob"), agents: [], defaultAgentID: nil)
        #expect(open == .hide)
    }

    // MARK: An agent's shortcut

    @Test func aShortcutOpensItsAgentAndChangesAgentWhenAnotherIsShown() {
        #expect(action(.agentShortcut("bob"), docked(shown: false, agent: "first")) == .show(agentID: "bob"))
        #expect(action(.agentShortcut("bob"), docked(shown: true, agent: "first")) == .show(agentID: "bob"))
        #expect(action(.agentShortcut("bob"), window(shown: true, focused: true, agent: "jane")) == .show(agentID: "bob"))
    }

    @Test func aShortcutPressedWhileTheSurfaceShowsItsAgentClosesIt() {
        #expect(action(.agentShortcut("bob"), docked(shown: true, agent: "bob")) == .hide)
        #expect(action(.agentShortcut("bob"), window(shown: true, focused: true, agent: "bob")) == .hide)
    }

    @Test func aShortcutForAWindowBehindAnotherAppBringsItForward() {
        #expect(action(.agentShortcut("bob"), window(shown: true, focused: false, agent: "bob")) == .show(agentID: "bob"))
    }

    @Test func aShortcutForAnAgentThatIsGoneDoesNothing() {
        #expect(action(.agentShortcut("deleted"), docked(shown: false)) == nil)
    }

    // MARK: Rows and sends

    @Test func aRowOrASendAlwaysShowsItsAgentAndNeverHides() {
        for state in [docked(shown: false), docked(shown: true, agent: "bob"), window(shown: true, focused: true, agent: "bob"),
                      window(shown: false, agent: "jane")]
        {
            #expect(action(.show("bob"), state) == .show(agentID: "bob"), "\(state)")
        }
        #expect(action(.show("deleted"), docked(shown: false)) == nil)
    }

    // MARK: What is kept

    @Test func theShapeAndTheLastAgentAreKeptAndStartDocked() throws {
        let name = "mac-os-agent-chat-surface-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { UserDefaults.standard.removePersistentDomain(forName: name) }
        let memory = ChatSurfaceMemory(defaults: defaults)
        #expect(memory.shape == .docked)
        #expect(memory.agentID == nil)
        memory.shape = .brokenOut
        memory.agentID = "bob"
        let again = ChatSurfaceMemory(defaults: defaults)
        #expect(again.shape == .brokenOut)
        #expect(again.agentID == "bob")
        #expect(ChatSurfaceShape.brokenOut.toggled == .docked)
    }

    @Test func withNoDefaultsNothingIsKept() {
        let memory = ChatSurfaceMemory(defaults: nil)
        memory.shape = .brokenOut
        memory.agentID = "bob"
        memory.keepsOnTop = true
        #expect(memory.shape == .docked)
        #expect(memory.agentID == nil)
        #expect(!memory.keepsOnTop)
    }

    // MARK: Keep on Top

    @Test func keepOnTopIsKeptAndStartsOff() throws {
        let name = "mac-os-agent-chat-surface-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { UserDefaults.standard.removePersistentDomain(forName: name) }
        let memory = ChatSurfaceMemory(defaults: defaults)
        #expect(!memory.keepsOnTop)
        memory.keepsOnTop = true
        #expect(ChatSurfaceMemory(defaults: defaults).keepsOnTop)
        // Apart from the themed panel's setting, which the incognito window follows.
        #expect(defaults.object(forKey: "SummonPanelKeepsOnTop") == nil)
    }

    @Test func keepOnTopIsOfferedOnlyInTheWindow() {
        #expect(ChatSurfaceWindowLevel.offersKeepOnTop(in: .brokenOut))
        #expect(!ChatSurfaceWindowLevel.offersKeepOnTop(in: .docked))
    }

    @Test func theWindowFloatsUnlessAnotherOfTheAppsWindowsHasTheFocus() {
        let level = ChatSurfaceWindowLevel.level
        #expect(level(true, false) == .floating)
        #expect(level(true, true) == .normal, "Settings or an About window comes in front")
        #expect(level(false, false) == .normal)
        #expect(level(false, true) == .normal)
    }
}
