import AppKit
import SwiftUI

/// A reply's text, selectable, with the pointing hand over its links.
///
/// Selectable text shows the I-beam everywhere, links included, and `pointerStyle` covers a
/// whole `Text`, not a part of it. So each link's area is read from the text once it is laid
/// out, and a view over the text shows the hand there. That view takes no clicks: opening a
/// link, selecting, and the context menu stay with the text.
struct SelectableLinkText: View {
    let text: AttributedString

    var body: some View {
        if text.runs.contains(where: { $0.link != nil }) {
            marked
                .textSelection(.enabled)
                .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                    GeometryReader { geometry in
                        LinkPointerAreas(areas: layouts.flatMap { Self.linkAreas(in: $0.layout, at: geometry[$0.origin]) })
                    }
                    .accessibilityHidden(true)
                }
        } else {
            Text(text).textSelection(.enabled)
        }
    }

    /// The same text with its links marked, so their areas can be found once it is laid out.
    private var marked: Text {
        text.runs[\.link].reduce(Text(verbatim: "")) { result, run in
            let part = Text(AttributedString(text[run.1]))
            return Text("\(result)\(run.0 == nil ? part : part.customAttribute(LinkMark()))")
        }
    }

    private static func linkAreas(in layout: Text.Layout, at origin: CGPoint) -> [CGRect] {
        layout.flatMap { line in
            line.filter { $0[LinkMark.self] != nil }
                .map { $0.typographicBounds.rect.offsetBy(dx: origin.x, dy: origin.y) }
        }
    }
}

private struct LinkMark: TextAttribute {}

private struct LinkPointerAreas: NSViewRepresentable {
    let areas: [CGRect]

    func makeNSView(context: Context) -> LinkPointerView { LinkPointerView() }
    func updateNSView(_ view: LinkPointerView, context: Context) { view.areas = areas }
}

/// Shows the pointing hand over `areas`, and lets every click through to what is under it.
///
/// It uses tracking areas, not cursor rects: the selectable text sets the I-beam itself as the
/// pointer moves, and wins over a cursor rect.
final class LinkPointerView: NSView {
    var areas: [CGRect] = [] {
        didSet { if areas != oldValue { updateTrackingAreas() } }
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        for area in areas {
            addTrackingArea(NSTrackingArea(
                rect: area, options: [.cursorUpdate, .mouseMoved, .activeInKeyWindow], owner: self))
        }
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.pointingHand.set() }
    override func mouseMoved(with event: NSEvent) { NSCursor.pointingHand.set() }
}
