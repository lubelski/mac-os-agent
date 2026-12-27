import MacOSAgentCore
import Testing

/// The chat surface's requests walked in sequence, as the app's controller carries them out:
/// each request is read against `ChatSurfacePresence`, decided by `ChatSurfaceRouting`, and
/// recorded back.
@Suite struct ChatSurfacePresenceTests {
    /// A surface with Mac and Bob, Mac the default.
    struct Surface {
        var presence = ChatSurfacePresence(shape: .docked)
        var agentID: String?
        /// The window has the focus, as it does once the surface brings it forward.
        var windowHasFocus = false

        @discardableResult
        mutating func request(_ request: ChatSurfaceRequest, click: Int? = nil) -> ChatSurfaceAction? {
            let state = presence.state(for: request, click: click, windowHasFocus: windowHasFocus, agentID: agentID)
            let action = ChatSurfaceRouting.action(for: request, given: state, agents: ["mac", "bob"], defaultAgentID: "mac")
            guard let action else { return nil }
            presence.record(action)
            switch action {
            case .show(let id):
                agentID = id
                if presence.shape == .brokenOut { windowHasFocus = true }
            case .hide:
                windowHasFocus = false
            case .showLauncher:
                break
            }
            return action
        }

        /// The header's button in the window: docks, then shows the chat in the popover.
        mutating func dockWithHeaderButton() {
            presence.docked()
            presence.record(.show(agentID: agentID ?? "mac"))
        }

        /// The header's button in the popover, or dragging the popover away.
        mutating func breakOut() {
            presence.brokeOut()
            windowHasFocus = true
        }
    }

    @Test func everyPressOfAnAgentsShortcutTogglesThePopover() {
        // The owner's sequence: open, close, open, close.
        var surface = Surface()
        #expect(surface.request(.agentShortcut("mac")) == .show(agentID: "mac"))
        #expect(surface.presence.popoverIsOpen)
        #expect(surface.request(.agentShortcut("mac")) == .hide)
        #expect(!surface.presence.popoverIsOpen)
        #expect(surface.request(.agentShortcut("mac")) == .show(agentID: "mac"))
        #expect(surface.request(.agentShortcut("mac")) == .hide)
        #expect(surface.request(.agentShortcut("mac")) == .show(agentID: "mac"))
    }

    @Test func aShortcutRightAfterTheIconClosedThePopoverOpensIt() {
        // The icon's press closed the popover. A shortcut pressed straight after never counts
        // that press: it opens the popover again.
        var surface = Surface()
        surface.request(.menuBarIcon, click: 1)
        surface.presence.popoverClosed(duringIconPress: .numbered(2))
        #expect(surface.request(.agentShortcut("mac")) == .show(agentID: "mac"))
    }

    @Test func aShortcutAfterThePopoverClosedOnItsOwnOpensIt() {
        // A click outside, or Escape.
        var surface = Surface()
        surface.request(.agentShortcut("mac"))
        surface.presence.popoverClosed()
        #expect(surface.request(.agentShortcut("mac")) == .show(agentID: "mac"))
    }

    @Test func theClickWhosePressClosedThePopoverDoesNotOpenItAgain() {
        var surface = Surface()
        #expect(surface.request(.menuBarIcon, click: 1) == .show(agentID: "mac"))
        // The press of click 2 closes the transient popover, then click 2's action arrives.
        surface.presence.popoverClosed(duringIconPress: .numbered(2))
        #expect(surface.request(.menuBarIcon, click: 2) == .hide)
        #expect(!surface.presence.popoverIsOpen)
        #expect(surface.request(.menuBarIcon, click: 3) == .show(agentID: "mac"))
        #expect(surface.request(.menuBarIcon, click: 4) == .hide)
    }

    @Test func aPressThatNeverBecameAClickIsForgotten() {
        // The press closed the popover, but the release was off the icon, so no action came.
        var surface = Surface()
        surface.request(.menuBarIcon, click: 1)
        surface.presence.popoverClosed(duringIconPress: .numbered(2))
        #expect(surface.request(.menuBarIcon, click: 3) == .show(agentID: "mac"))
    }

    @Test func anUnnumberedPressCountsForTheNextClickOnly() {
        var surface = Surface()
        surface.request(.menuBarIcon, click: 1)
        surface.presence.popoverClosed(duringIconPress: .unnumbered)
        #expect(surface.request(.menuBarIcon, click: 2) == .hide)
        #expect(surface.request(.menuBarIcon, click: 3) == .show(agentID: "mac"))
    }

    @Test func aPressOnAClosedPopoverKeepsNothing() {
        var surface = Surface()
        surface.request(.agentShortcut("mac"))
        surface.request(.agentShortcut("mac"))
        surface.presence.popoverClosed(duringIconPress: .numbered(5))
        #expect(surface.request(.menuBarIcon, click: 5) == .show(agentID: "mac"))
    }

    @Test func outWithTheHeaderButtonAndBackOpensThePopoverAndKeepsToggling() {
        var surface = Surface()
        surface.request(.menuBarIcon, click: 1)
        surface.breakOut()
        #expect(surface.presence.shape == .brokenOut)
        #expect(surface.presence.windowIsOpen)
        #expect(!surface.presence.popoverIsOpen)
        surface.dockWithHeaderButton()
        #expect(surface.presence.shape == .docked)
        #expect(!surface.presence.windowIsOpen)
        #expect(surface.presence.popoverIsOpen)
        // The icon, then the shortcut, each toggle from here.
        #expect(surface.request(.menuBarIcon, click: 2) == .hide)
        #expect(surface.request(.menuBarIcon, click: 3) == .show(agentID: "mac"))
        #expect(surface.request(.agentShortcut("mac")) == .hide)
        #expect(surface.request(.agentShortcut("mac")) == .show(agentID: "mac"))
    }

    @Test func draggedOutThenBackWithTheHeaderButtonStillOpens() {
        // The case that wedged: a popover dragged away, then docked with the header's button.
        var surface = Surface()
        surface.request(.agentShortcut("mac"))
        surface.breakOut()
        surface.dockWithHeaderButton()
        #expect(surface.request(.agentShortcut("mac")) == .hide)
        #expect(surface.request(.agentShortcut("mac")) == .show(agentID: "mac"))
        #expect(surface.request(.menuBarIcon, click: 1) == .hide)
        #expect(surface.request(.menuBarIcon, click: 2) == .show(agentID: "mac"))
    }

    @Test func draggedOutThenTheWindowClosedTheNextRequestOpensThePopover() {
        var surface = Surface()
        surface.request(.menuBarIcon, click: 1)
        surface.breakOut()
        surface.presence.windowClosed()
        #expect(surface.presence.shape == .docked)
        #expect(!surface.presence.windowIsOpen)
        #expect(surface.request(.menuBarIcon, click: 2) == .show(agentID: "mac"))
        #expect(surface.presence.popoverIsOpen)
        #expect(surface.request(.menuBarIcon, click: 3) == .hide)

        var byShortcut = Surface()
        byShortcut.request(.agentShortcut("mac"))
        byShortcut.breakOut()
        byShortcut.presence.windowClosed()
        #expect(byShortcut.request(.agentShortcut("mac")) == .show(agentID: "mac"))
        #expect(byShortcut.request(.agentShortcut("mac")) == .hide)
    }

    @Test func brokenOutTheIconAndTheShortcutPutTheFocusedWindowAwayAndBringItBack() {
        var surface = Surface()
        surface.request(.menuBarIcon, click: 1)
        surface.breakOut()
        #expect(surface.request(.menuBarIcon, click: 2) == .hide)
        #expect(!surface.presence.windowIsOpen)
        #expect(surface.presence.shape == .brokenOut)
        #expect(surface.request(.menuBarIcon, click: 3) == .show(agentID: "mac"))
        #expect(surface.request(.agentShortcut("mac")) == .hide)
        #expect(surface.request(.agentShortcut("mac")) == .show(agentID: "mac"))
        // Behind another app's window, the icon brings it forward.
        surface.windowHasFocus = false
        #expect(surface.request(.menuBarIcon, click: 4) == .show(agentID: "mac"))
    }

    @Test func aPressOnTheIconMeansNothingToTheWindow() {
        var surface = Surface()
        surface.request(.menuBarIcon, click: 1)
        surface.presence.popoverClosed(duringIconPress: .numbered(2))
        surface.breakOut()
        surface.windowHasFocus = false
        #expect(surface.request(.menuBarIcon, click: 2) == .show(agentID: "mac"))
    }

    @Test func puttingEverythingAwayKeepsTheShape() {
        var surface = Surface()
        surface.request(.menuBarIcon, click: 1)
        surface.breakOut()
        surface.presence.hidAll()
        #expect(surface.presence.shape == .brokenOut)
        #expect(!surface.presence.windowIsOpen)
        #expect(surface.request(.agentShortcut("mac")) == .show(agentID: "mac"))
    }
}
