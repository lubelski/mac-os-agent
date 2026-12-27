import AppKit
import Foundation
import MacOSAgentCore
import Testing
@testable import mac_os_agent

/// The menu bar icon's unread dot, and the app's name. No window goes on screen, and nothing
/// reads or writes the owner's preferences.
@MainActor
@Suite(.serialized) struct NamedAgentsPolishTests {
    init() { _ = NSApplication.shared }

    private let data = FileManager.default.temporaryDirectory
        .appending(path: "mac-os-agent-polish-\(UUID().uuidString)", directoryHint: .isDirectory)

    // MARK: - The menu bar icon

    @Test func theIconHasADotWhileRepliesAreUnreadAndStaysATemplate() throws {
        let plain = StatusIcon.image(.idle, description: "mac-os-agent", unread: false)
        let dotted = StatusIcon.image(.idle, description: "mac-os-agent", unread: true)
        #expect(plain.isTemplate && dotted.isTemplate)
        // Every state on one canvas, so nothing in the menu bar moves when it changes.
        for state in StatusIcon.State.allCases {
            #expect(StatusIcon.image(state, description: "mac-os-agent", unread: false).size == StatusIcon.canvas)
        }
        #expect(dotted.size == StatusIcon.canvas)
        #expect(plain.accessibilityDescription == "mac-os-agent")
        #expect(dotted.accessibilityDescription == "mac-os-agent, with unread replies")
        // Its top right corner is drawn, where the dot is, and the plain one's is not.
        #expect(alpha(dotted, atTopRight: true) > 0.5)
        if let folder = ProcessInfo.processInfo.environment["MAC_OS_AGENT_RENDER_STATUS_ICON"] {
            try writePNG(plain, to: URL(filePath: folder).appending(path: "status-icon.png"))
            try writePNG(dotted, to: URL(filePath: folder).appending(path: "status-icon-unread.png"))
        }
    }

    /// The dot follows the session: a reply while its window is away tells the app, and so
    /// does the window coming back.
    @Test func anUnreadChangeTellsTheApp() async throws {
        let thread = try ThreadStore(fileURL: data.appending(path: "thread.jsonl"))
        defer { try? FileManager.default.removeItem(at: data) }
        let session = AgentSession(
            loop: AgentLoop(provider: EchoProvider(), thread: thread, tools: []), account: ModelAccount(signedIn: true))
        var changes = 0
        session.onStatusChange = { changes += 1 }
        session.windowIsAttended = { false }
        session.draft = "hello"
        session.submit()
        await session.waitUntilIdle()
        #expect(session.unreadReplies.count == 1)
        let before = changes
        session.windowAttended()
        #expect(changes == before + 1)
        session.windowAttended()
        #expect(changes == before + 1, "nothing to clear the second time")
    }

    // MARK: - The app's name

    @Test func theMenuNamesTheAppByTheBundlesName() throws {
        // The bundle the app ships with names it "mac-os-agent", display name and name alike.
        let plist = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Resources/Info.plist")
        if let data = try? Data(contentsOf: plist),
           let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        {
            #expect(info["CFBundleDisplayName"] as? String == "mac-os-agent")
        }
        // A run with no app bundle, as here, reads the same name.
        #expect(AppName.display() == "mac-os-agent")
    }

    // MARK: - Helpers

    private func alpha(_ image: NSImage, atTopRight: Bool) -> CGFloat {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(image.size.width), pixelsHigh: Int(image.size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: CGRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        let x = Int(image.size.width) - Int(StatusIcon.dotSize / 2) - 1
        let y = Int(StatusIcon.dotSize / 2) + 1
        return rep.colorAt(x: x, y: y)?.alphaComponent ?? 0
    }

    private func writePNG(_ image: NSImage, to url: URL) throws {
        let scale: CGFloat = 4
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
