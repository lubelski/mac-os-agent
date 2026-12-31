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
@MainActor struct MessageLinkTests {
    init() { _ = NSApplication.shared }

    /// One reply with a link in each kind of text, drawn once: every window drawn here holds
    /// up the tests that run beside it.
    private static let reply = """
        ## Read [heading](https://example.com/heading) before you begin

        Read [paragraph](https://example.com/paragraph) before you begin.

        - Read [list](https://example.com/list) before you begin.

        | Page | Use |
        |---|---|
        | See [wrapped](https://example.com/wrapped) first, and then read all of the rest of it in order | [cell](https://example.com/cell) |
        """

    @Test func onlyALinkOpensAndHasTheHand() async throws {
        let size = NSSize(width: 420, height: 260)
        var opened: [String] = []
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: NativeReply(text: Self.reply)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .environment(\.openURL, OpenURLAction { opened.append($0.lastPathComponent); return .handled }))
        panel.contentView = host
        let right = NSScreen.screens.map(\.frame.maxX).max() ?? 0
        panel.setFrameOrigin(NSPoint(x: right + 200, y: 0))
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(100))

        let pointers = Self.pointerViews(in: host)
        #expect(pointers.count == 5)
        for pointer in pointers {
            #expect(pointer.areas.count == 1)
            #expect(pointer.trackingAreas.map(\.rect) == pointer.areas)
            let area = try #require(pointer.areas.first)
            let before = opened.count
            try await click(pointer.convert(NSPoint(x: area.maxX + 8, y: area.midY), to: nil), in: panel)
            #expect(opened.count == before, "A click beside a link opened one")
            try await click(pointer.convert(NSPoint(x: area.midX, y: area.midY), to: nil), in: panel)
            #expect(opened.count == before + 1, "A click on a link did not open it once")
        }
        #expect(Set(opened) == ["heading", "paragraph", "list", "wrapped", "cell"])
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
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
