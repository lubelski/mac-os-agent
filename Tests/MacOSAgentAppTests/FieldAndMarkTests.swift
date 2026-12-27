import AppKit
import MacOSAgentCore
import SwiftUI
import Testing
@testable import mac_os_agent

/// The text field's measures and the app's mark.
@MainActor
@Suite struct FieldAndMarkTests {
    /// The field's default is 38 points tall for one line with 14 point text. More lines make
    /// it taller a line at a time, up to eight, and then it stops growing.
    @Test func theFieldIsThirtyEightPointsForOneLineAndGrowsToEight() {
        let metrics = InputFieldMetrics.pill
        #expect(metrics.font.pointSize == 14)
        #expect(metrics.rowHeight == 38)
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 38))
        textView.font = metrics.font
        textView.textContainer?.lineFragmentPadding = 0
        textView.string = "one line"
        #expect(metrics.height(of: textView, width: 400) == 38)
        textView.string = "one\ntwo\nthree"
        let three = metrics.height(of: textView, width: 400)
        #expect(abs(three - (metrics.lineHeight * 3 + metrics.verticalInset * 2)) <= 1)
        textView.string = (1...20).map(String.init).joined(separator: "\n")
        let most = metrics.height(of: textView, width: 400)
        #expect(abs(most - (metrics.lineHeight * CGFloat(InputField.maximumLines) + metrics.verticalInset * 2)) <= 1)
        #expect(InputField.rowHeight == 38)
    }

    /// The logo is a triangle pointing right, close to equilateral, centered in its rect.
    @Test func theLogoIsATrianglePointingRight() {
        let rect = CGRect(x: 0, y: 0, width: 12, height: 12)
        let bounds = LogoTriangle().path(in: rect).boundingRect
        // Rounded tips trim a little from each extent.
        #expect(bounds.height > 8.5 && bounds.height <= 12, "\(bounds.height)")
        let ratio = bounds.width / bounds.height
        #expect(ratio > 0.8 && ratio < 0.92, "\(ratio)")
        #expect(abs(bounds.midY - rect.midY) < 0.5)
        #expect(LogoTriangle().path(in: rect).contains(CGPoint(x: bounds.maxX - 1.5, y: rect.midY)))
        #expect(!LogoTriangle().path(in: rect).contains(CGPoint(x: bounds.maxX - 1.5, y: bounds.minY + 1)))
    }
}

/// Messages sent while a task runs wait in the queue, and can be edited or removed.
@MainActor
@Suite struct QueuedMessageTests {
    private func suite() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "mac-os-agent-queued-\(UUID().uuidString)"))
    }

    private func thread() -> [ThreadEntry] {
        var thread = StandInConversations.StandInThread(now: Date())
        thread.user("make the dock smaller", minutesAgo: 1)
        return thread.entries
    }

    @Test func aMessageSentWhileATaskRunsIsQueued() throws {
        let session = AgentSession(previewEntries: thread(), isRunning: true)
        session.preferences = try suite()
        session.draft = "and the menu bar too"
        session.submitToAgent()
        #expect(session.queue.items.map(\.text) == ["and the menu bar too"])
    }

    @Test func editAndRemoveWork() throws {
        let session = AgentSession(previewEntries: thread(), isRunning: true)
        session.preferences = try suite()
        for text in ["and the menu bar too", "then set an alarm for 7"] {
            session.draft = text
            session.submitToAgent()
        }
        #expect(session.queue.items.map(\.text) == ["and the menu bar too", "then set an alarm for 7"])
        session.editQueued(session.queue.items[0].id)
        #expect(session.draft == "and the menu bar too")
        #expect(session.queue.items.map(\.text) == ["then set an alarm for 7"])
        session.draft = ""
        session.removeQueued(session.queue.items[0].id)
        #expect(session.queue.isEmpty)
    }

    @Test func theWorkingRowSaysWhatItIs() {
        #expect(NativeWorkingRow.title == "Working…")
        #expect(NativeWorkingRow.spokenTitle == "Working")
        #expect(NativeWorkingRow.stopTitle == "Stop")
    }
}
