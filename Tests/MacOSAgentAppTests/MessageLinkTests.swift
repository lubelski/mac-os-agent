import AppKit
import SwiftUI
import Testing
@testable import mac_os_agent

/// A link in a reply opens when clicked and has the pointing hand over it, and the text beside
/// it does neither.
///
/// SwiftUI delivers clicks only to a window that has been ordered in, so the panel is shown
/// past the edge of every screen, where nobody sees it. It never takes focus, and the clicks
/// go to it directly, not through the real pointer.
///
/// The test waits with `Task.sleep` and never asks `NSApplication` for the next event: doing so
/// ended the whole test process with status 0, which reads as a pass.
@Suite(.serialized) @MainActor struct MessageLinkTests {
    init() { _ = NSApplication.shared }

    @Test(arguments: [
        ("paragraph", "Read [the page](https://example.com/link) before you begin."),
        ("heading", "## Read [the page](https://example.com/link) before you begin"),
        ("list", "- Read [the page](https://example.com/link) before you begin."),
        ("table", "| Page | Use |\n|---|---|\n| [documentation](https://example.com/link) | Before you begin |"),
        ("wrapped table column", "| Page | Use |\n|---|---|\n| See [the page](https://example.com/link) first, and then read all of the rest of it in order | Before you begin |"),
    ])
    func onlyTheLinkOpensAndHasTheHand(name: String, markdown: String) async throws {
        let size = NSSize(width: 420, height: 160)
        var opened: [URL] = []
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: NativeReply(text: markdown)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .environment(\.openURL, OpenURLAction { opened.append($0); return .handled }))
        panel.contentView = host
        let right = NSScreen.screens.map(\.frame.maxX).max() ?? 0
        panel.setFrameOrigin(NSPoint(x: right + 200, y: 0))
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
        }

        let pointer = try #require(Self.pointerViews(in: host).first, "Nothing shows the hand in the \(name)")
        let area = try #require(pointer.areas.first)
        #expect(pointer.areas.count == 1)
        #expect(pointer.trackingAreas.map(\.rect) == pointer.areas)
        let link = pointer.convert(NSPoint(x: area.midX, y: area.midY), to: nil)
        let beside = pointer.convert(NSPoint(x: area.maxX + 12, y: area.midY), to: nil)

        try await click(beside, in: panel)
        #expect(opened.isEmpty, "A click beside the link opened it in the \(name)")
        try await click(link, in: panel)
        #expect(opened == [URL(string: "https://example.com/link")!], "A click on the link did not open it once in the \(name)")
    }

    private static func pointerViews(in view: NSView) -> [LinkPointerView] {
        (view as? LinkPointerView).map { [$0] } ?? view.subviews.flatMap(pointerViews)
    }

    private func click(_ point: NSPoint, in panel: NSPanel) async throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApplication.shared.sendEvent(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0)!)
            try await Task.sleep(for: .milliseconds(30))
        }
    }
}
