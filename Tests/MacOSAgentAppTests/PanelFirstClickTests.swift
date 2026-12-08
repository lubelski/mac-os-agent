import AppKit
import MacOSAgentCore
import Testing
@testable import mac_os_agent

/// A click on the panel while it does not have focus gives it focus and then reaches what was
/// clicked, so a link in a reply opens on the first click. See `SummonPanel.sendEvent`.
struct PanelFirstClickTests {
    @Test func aPressWithoutFocusTakesFocusFirst() {
        #expect(SummonPanel.takesFocusFirst(for: .leftMouseDown, hasFocus: false, isVisible: true))
    }

    @Test func aPressWithFocusIsHandledAsItIs() {
        #expect(!SummonPanel.takesFocusFirst(for: .leftMouseDown, hasFocus: true, isVisible: true))
    }

    @Test func aHiddenPanelNeverTakesFocus() {
        #expect(!SummonPanel.takesFocusFirst(for: .leftMouseDown, hasFocus: false, isVisible: false))
    }

    @Test(arguments: [NSEvent.EventType.leftMouseUp, .leftMouseDragged, .rightMouseDown, .mouseMoved, .scrollWheel, .keyDown])
    func otherEventsLeaveFocusAlone(_ type: NSEvent.EventType) {
        #expect(!SummonPanel.takesFocusFirst(for: type, hasFocus: false, isVisible: true))
    }
}

/// The step the real panel's `sendEvent` takes before AppKit handles a press. The panel is never
/// ordered in: it stands in that it is on screen, and records focus instead of taking it, so
/// nothing shows and nothing takes focus.
@MainActor
@Suite(.serialized) struct PanelFirstClickAppTests {
    init() { _ = NSApplication.shared }

    private let suiteName = "mac-os-agent-first-click-tests-\(UUID().uuidString)"

    /// Counts the times the panel took focus.
    @MainActor final class FocusRecorder { var taken = 0 }

    private func makePanel(role: SummonPanel.Role) throws -> (SummonPanel, FocusRecorder, UserDefaults) {
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let session = AgentSession(previewEntries: [], incognito: role == .incognito)
        session.preferences = defaults
        let panel = SummonPanel(
            session: session, role: role, remembersFrame: false, placementDefaults: defaults,
            screens: { [StandInScreens.laptop] }, mouseLocation: { CGPoint(x: 700, y: 400) })
        panel.orderIn = { _, _ in }
        panel.orderAway = { _ in }
        panel.isOnScreenForAFirstClick = { _ in true }
        let recorder = FocusRecorder()
        panel.takeFocusForAFirstClick = { _ in recorder.taken += 1 }
        return (panel, recorder, defaults)
    }

    @Test(arguments: [SummonPanel.Role.main, .incognito])
    func aPressTakesFocusFirst(_ role: SummonPanel.Role) throws {
        let (panel, focus, defaults) = try makePanel(role: role)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        panel.takeFocusBeforeAFirstClick(.leftMouseDown)
        #expect(focus.taken == 1)
        panel.takeFocusBeforeAFirstClick(.rightMouseDown)
        #expect(focus.taken == 1, "a right click keeps opening its menu without taking focus")
    }
}
