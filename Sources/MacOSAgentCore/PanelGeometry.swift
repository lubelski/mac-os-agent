import CoreGraphics

/// A side of the screen, or of the panel.
public enum PanelEdge: String, Sendable, CaseIterable {
    case left, right

    public var opposite: PanelEdge { self == .left ? .right : .left }
}

/// The name from when the panel docked to an edge. Kept so work written against it still
/// builds. New code says `PanelEdge`.
public typealias PanelDock = PanelEdge

/// Where the summon panel goes, worked out from screen rectangles alone. Every rectangle is in
/// AppKit's screen coordinates, with the origin at the bottom left of the primary screen and y
/// growing upward. A screen's `visible` rectangle leaves out the menu bar and the Dock.
public enum PanelGeometry {
    /// The gap a window kept beside the panel, such as the inspector, leaves from the screen's
    /// edges. A slide over panel itself has no gap: it is flush against its edge.
    public static let windowEdgeMargin: CGFloat = 10
    /// The least room left around a centered panel.
    public static let screenMargin: CGFloat = 20
    /// A slide over panel is at most this share of the screen's width.
    public static let slideOverWidthShare: CGFloat = 0.5
    /// How far an edge can be from where it belongs and still count as in place.
    public static let tolerance: CGFloat = 1

    /// The panel's default place: centered across the screen, with its top a little below the
    /// menu bar. The size shrinks to fit a small screen.
    public static func defaultFrame(size: CGSize, in visible: CGRect) -> CGRect {
        let width = min(size.width, visible.width - 2 * screenMargin)
        let height = min(size.height, visible.height - 2 * screenMargin)
        let top = visible.maxY - visible.height * 0.12
        return CGRect(
            x: (visible.midX - width / 2).rounded(),
            y: max(visible.minY + screenMargin, top - height).rounded(),
            width: width, height: height)
    }

    /// The panel in slide over at one edge of the screen: flush against that edge of the
    /// visible area, which is the Dock's edge when the Dock is on that side, at its full height
    /// from the menu bar down to the bottom, and the width asked for, kept between the minimum
    /// and half the screen.
    public static func slideOverFrame(_ edge: PanelEdge, width: CGFloat, minimumWidth: CGFloat, in visible: CGRect) -> CGRect {
        let widest = max(minimumWidth, (visible.width * slideOverWidthShare).rounded(.down))
        let fitted = min(visible.width, max(minimumWidth, min(width, widest))).rounded()
        let x = edge == .left ? visible.minX : visible.maxX - fitted
        return CGRect(x: x, y: visible.minY, width: fitted, height: visible.height)
    }

    /// The frame a preset puts the panel at, and the one place that says so. Choosing a preset,
    /// choosing it again, and anything else that puts the panel back where its preset belongs
    /// all use it.
    /// - Centered: `centeredSize` in the middle of the screen, from `defaultFrame(size:in:)`.
    /// - Slide over: flush against its edge at the full height, from `slideOverFrame`, at
    ///   `slideOverWidth`.
    public static func presetFrame(
        _ preset: PanelPreset, centeredSize: CGSize, slideOverWidth: CGFloat, minimumWidth: CGFloat, in visible: CGRect
    ) -> CGRect {
        guard let edge = preset.slideOverEdge else { return defaultFrame(size: centeredSize, in: visible) }
        return slideOverFrame(edge, width: slideOverWidth, minimumWidth: minimumWidth, in: visible)
    }

    /// Whether a frame still sits where a slide over panel at that edge belongs. The edge, the
    /// top, and the bottom must be in place. The free edge can move, so the owner can change
    /// the width.
    public static func isInSlideOver(_ frame: CGRect, at edge: PanelEdge, in visible: CGRect) -> Bool {
        flushEdges(of: frame, in: visible).contains(edge)
            && abs(frame.minY - visible.minY) <= tolerance
            && abs(frame.maxY - visible.maxY) <= tolerance
    }

    /// The sides of a frame that are flush against the same side of the screen's visible area.
    /// The panel's corners on such a side are square, and they are rounded again as soon as it
    /// moves off that edge. Only the left and right count: the top and bottom keep their
    /// corners, so a full height panel still reads as a sheet against its edge.
    public static func flushEdges(of frame: CGRect, in visible: CGRect) -> Set<PanelEdge> {
        guard frame.width > 0, frame.height > 0, !visible.isEmpty,
              frame.maxY > visible.minY, frame.minY < visible.maxY else { return [] }
        var edges: Set<PanelEdge> = []
        if abs(frame.minX - visible.minX) <= tolerance { edges.insert(.left) }
        if abs(frame.maxX - visible.maxX) <= tolerance { edges.insert(.right) }
        return edges
    }

    /// The frame moved and shrunk as little as needed to fit inside the screen, with a margin.
    /// It never shrinks below the minimum size unless the screen itself is smaller.
    public static func clamped(_ frame: CGRect, minimumSize: CGSize, in visible: CGRect) -> CGRect {
        let room = visible.insetBy(dx: screenMargin, dy: screenMargin)
        let width = max(min(frame.width, room.width), min(minimumSize.width, visible.width))
        let height = max(min(frame.height, room.height), min(minimumSize.height, visible.height))
        func place(_ origin: CGFloat, _ length: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            // Centered when it does not fit between the margins.
            if length > high - low { return (low + high) / 2 - length / 2 }
            return min(max(origin, low), high - length)
        }
        return CGRect(
            x: place(frame.minX, width, room.minX, room.maxX),
            y: place(frame.minY, height, room.minY, room.maxY),
            width: width, height: height)
    }

    /// The gap between the main panel and a window placed beside it.
    public static let besideGap: CGFloat = 16

    /// Where a second window, such as the incognito window, goes beside the main panel:
    /// to its right when it fits there inside the screen's margin, then to its left, and
    /// otherwise against the screen's margin on the side with more room, overlapping the panel
    /// as little as the screen allows. Its top lines up with the panel's top.
    public static func besideFrame(size: CGSize, beside panel: CGRect, in visible: CGRect) -> CGRect {
        let room = visible.insetBy(dx: screenMargin, dy: screenMargin)
        let width = min(size.width, room.width)
        let height = min(size.height, room.height)
        let y = min(max(panel.maxY - height, room.minY), room.maxY - height)
        let right = panel.maxX + besideGap
        let left = panel.minX - besideGap - width
        let x: CGFloat
        if right + width <= room.maxX {
            x = right
        } else if left >= room.minX {
            x = left
        } else if room.maxX - panel.maxX >= panel.minX - room.minX {
            x = room.maxX - width
        } else {
            x = room.minX
        }
        return CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }

    /// How far each window steps from the one before when windows cascade, as macOS steps
    /// new document windows.
    public static let cascadeStep: CGFloat = 28

    /// A window opening for the first time after another: a step right and down from its top
    /// left, at its own size. It stays inside the screen's margin: past the right or bottom
    /// it goes back to the margin on that side.
    public static func cascadedFrame(size: CGSize, after previous: CGRect, in visible: CGRect) -> CGRect {
        let room = visible.insetBy(dx: screenMargin, dy: screenMargin)
        let width = min(size.width, room.width)
        let height = min(size.height, room.height)
        var x = previous.minX + cascadeStep
        var top = previous.maxY - cascadeStep
        if x + width > room.maxX { x = room.minX }
        if top - height < room.minY { top = room.maxY }
        x = min(max(x, room.minX), room.maxX - width)
        top = min(max(top, room.minY + height), room.maxY)
        return CGRect(x: x.rounded(), y: (top - height).rounded(), width: width, height: height)
    }

    /// Whether enough of the frame is on a screen for the owner to see it and grab it.
    public static func isReachable(_ frame: CGRect, on visibleFrames: [CGRect]) -> Bool {
        visibleFrames.contains { $0.intersection(frame).height >= 60 && $0.intersection(frame).width >= 120 }
    }

    /// The index of the screen that holds the largest part of the frame, or nil when no screen
    /// holds any of it.
    public static func screenIndex(for frame: CGRect, among screenFrames: [CGRect]) -> Int? {
        var best: (index: Int, area: CGFloat)?
        for (index, screen) in screenFrames.enumerated() {
            let overlap = screen.intersection(frame)
            guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { continue }
            let area = overlap.width * overlap.height
            if area > (best?.area ?? 0) { best = (index, area) }
        }
        return best?.index
    }

    /// The index of the screen under a point, such as the mouse, or nil when it is on none.
    public static func screenIndex(containing point: CGPoint, among screenFrames: [CGRect]) -> Int? {
        // A screen's frame includes its bottom and left edges. The mouse can sit on the top edge.
        screenFrames.firstIndex { $0.contains(point) || ($0.minX...$0.maxX ~= point.x && point.y == $0.maxY) }
    }
}

/// Where the tool call inspector goes beside the panel.
public struct InspectorPlacement: Equatable, Sendable {
    public enum Side: String, Equatable, Sendable {
        case left, right
    }

    public var frame: CGRect
    public var side: Side
    /// True on a screen too narrow for both side by side, where the inspector covers part of
    /// the panel's far side, and leaves the rest of the conversation in view.
    public var overlapsPanel: Bool

    public init(frame: CGRect, side: Side, overlapsPanel: Bool) {
        self.frame = frame
        self.side = side
        self.overlapsPanel = overlapsPanel
    }
}

extension PanelGeometry {
    /// The gap between the panel and the inspector beside it.
    public static let inspectorGap: CGFloat = 8
    /// The narrowest the inspector gets beside the panel.
    public static let inspectorMinimumWidth: CGFloat = 320
    /// The narrowest it gets when it has to cover part of the panel.
    public static let inspectorNarrowestWidth: CGFloat = 260
    /// How much of the conversation stays in view when the inspector covers part of the panel.
    public static let conversationKeptInView: CGFloat = 280

    /// The inspector's frame: the panel's height and top, against the side of the panel that has
    /// room. That is the panel's free side, from `PanelPreset.freeSide`: the right, or the left
    /// when the panel is in slide over at the right. When the free side has no room for the
    /// minimum width, it is the other side. When neither side has room, it goes against the
    /// screen's edge on the side with more room and covers the panel's far side, leaving at
    /// least `conversationKeptInView` of the panel in view when the screen allows it.
    public static func inspectorPlacement(
        panel: CGRect, freeSide: PanelEdge, width: CGFloat, in visible: CGRect
    ) -> InspectorPlacement {
        let margin = windowEdgeMargin
        let roomRight = visible.maxX - margin - (panel.maxX + inspectorGap)
        let roomLeft = (panel.minX - inspectorGap) - (visible.minX + margin)
        let preferred: InspectorPlacement.Side = freeSide == .left ? .left : .right
        let other: InspectorPlacement.Side = preferred == .right ? .left : .right
        func room(_ side: InspectorPlacement.Side) -> CGFloat { side == .right ? roomRight : roomLeft }
        let wanted = max(width, inspectorMinimumWidth)

        func beside(_ side: InspectorPlacement.Side) -> InspectorPlacement {
            let fitted = min(wanted, room(side)).rounded(.down)
            let x = side == .right ? panel.maxX + inspectorGap : panel.minX - inspectorGap - fitted
            return InspectorPlacement(
                frame: CGRect(x: x, y: panel.minY, width: fitted, height: panel.height), side: side, overlapsPanel: false)
        }
        if room(preferred) >= inspectorMinimumWidth { return beside(preferred) }
        if room(other) >= inspectorMinimumWidth { return beside(other) }

        // Neither side fits: cover the far side of the panel from the edge with more room.
        let side: InspectorPlacement.Side = room(other) > room(preferred) ? other : preferred
        let edge = side == .right ? visible.maxX - margin : visible.minX + margin
        // Keep the conversation's near part in view: the inspector reaches at most this far in.
        let reach = side == .right
            ? edge - (panel.minX + conversationKeptInView)
            : (panel.maxX - conversationKeptInView) - edge
        let fitted = max(inspectorNarrowestWidth, min(wanted, reach, visible.width - 2 * margin)).rounded(.down)
        let x = side == .right ? edge - fitted : edge
        return InspectorPlacement(
            frame: CGRect(x: x, y: panel.minY, width: fitted, height: panel.height), side: side, overlapsPanel: true)
    }
}
