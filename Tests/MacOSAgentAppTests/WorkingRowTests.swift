import AppKit
import MacOSAgentCore
import SwiftUI
import Testing
@testable import mac_os_agent

/// Stop is on a working row at the end of the thread while a task runs, and nothing is added to
/// the band with the field. Checked on pixels of the real window drawn offscreen, since its
/// accessibility tree is not built there.
@MainActor
@Suite(.serialized) struct WorkingRowTests {
    init() { _ = NSApplication.shared }

    /// The same thread drawn with a task running and without one. The pill is the same in both,
    /// so nothing is added to it while a task runs, and the thread above differs, because the
    /// working row is its last row.
    @Test(arguments: [false, true])
    func theWorkingRowShowsOnlyWhileATaskRuns(incognito: Bool) throws {
        let running = try Self.drawn(running: true, incognito: incognito)
        let idle = try Self.drawn(running: false, incognito: incognito)
        let size = PanelBarDrawing.size
        // The pill and the inset above it, above the status line.
        let pillTop = size.height - InputFooter.height - PanelFrame.pillHeight
        let pill = CGRect(x: 0, y: pillTop, width: size.width, height: PanelFrame.pillHeight)
        #expect(Self.same(running, idle, in: pill), "the field is the same with a task running, incognito \(incognito)")
        // Just above the band, where the thread's last row is.
        let bandTop = pillTop - PanelFrame.inset - 1
        let lastRow = CGRect(
            x: 16, y: bandTop - HistoryView.bottomPadding - PanelWorkingRow.height, width: 120, height: PanelWorkingRow.height)
        #expect(!Self.same(running, idle, in: lastRow), "the working row ends the thread while a task runs, incognito \(incognito)")
    }

    @Test func theWorkingRowKeepsItsHelpAndItsName() {
        #expect(PanelWorkingRow.stopTitle == "Stop")
        #expect(PanelWorkingRow.spokenTitle == "Working", "VoiceOver reads the row as Working")
        #expect(PanelWorkingRow.stopHelp == "Stop the task (Command-Period)")
        #expect(PanelWorkingRow.height <= 22, "about the height of a tool row")
    }

    // MARK: - Support

    private static func session(running: Bool, incognito: Bool) -> AgentSession {
        var thread = PanelPreview.StandInThread(now: Date())
        thread.user("change the wallpaper to a sunset", minutesAgo: 2)
        thread.tool("osascript -e 'tell application \"System Events\" to tell every desktop to set picture to \"Sunset.heic\"'",
                    output: "[exit status 0]")
        thread.reply("Done. Every desktop now shows the Sunset picture.")
        return AgentSession(previewEntries: thread.entries, isRunning: running, incognito: incognito)
    }

    private static func drawn(running: Bool, incognito: Bool) throws -> NSBitmapImageRep {
        let session = session(running: running, incognito: incognito)
        return try PanelBarDrawing.draw(PanelBarDrawing.panel(session, model: try PanelBarDrawing.model("paper")), dark: false)
    }

    /// Whether two drawings match within a level everywhere in `rect`, in points from the
    /// panel's top left.
    private static func same(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, in rect: CGRect) -> Bool {
        let scale = CGFloat(a.pixelsWide) / a.size.width
        let margin = PanelBarDrawing.margin
        for y in stride(from: rect.minY, to: rect.maxY, by: 1) {
            for x in stride(from: rect.minX, to: rect.maxX, by: 1) {
                let px = Int(((x + margin) * scale).rounded()), py = Int(((y + margin) * scale).rounded())
                guard let one = a.colorAt(x: px, y: py)?.usingColorSpace(.sRGB),
                      let two = b.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) else { return false }
                let difference = [one.redComponent - two.redComponent, one.greenComponent - two.greenComponent,
                                  one.blueComponent - two.blueComponent].map(abs).max() ?? 0
                if difference > 2.0 / 255 { return false }
            }
        }
        return true
    }
}
