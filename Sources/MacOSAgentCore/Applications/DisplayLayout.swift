import CoreGraphics

/// A display, in the coordinates the Accessibility API and Apple events use for windows: the
/// origin at the top left of the primary display, and y growing downward.
public struct Display: Sendable, Equatable {
    public var frame: CGRect
    /// The frame without the menu bar and the Dock.
    public var visibleFrame: CGRect

    public init(frame: CGRect, visibleFrame: CGRect) {
        self.frame = frame
        self.visibleFrame = visibleFrame
    }

    /// Where a window of this size goes to sit in the middle of the display, made smaller when
    /// it does not fit. In whole points.
    public func centered(_ size: CGSize) -> CGRect {
        let width = min(size.width, visibleFrame.width).rounded(.down)
        let height = min(size.height, visibleFrame.height).rounded(.down)
        return CGRect(
            x: (visibleFrame.midX - width / 2).rounded(),
            y: (visibleFrame.midY - height / 2).rounded(),
            width: width, height: height)
    }
}

/// The connected displays and the pointer, worked out from AppKit's screen rectangles alone.
/// AppKit's origin is the bottom left of the primary screen with y growing upward, so
/// everything is turned over here, once.
public struct DisplayLayout: Sendable, Equatable {
    public let displays: [Display]
    /// The display under the pointer, or the primary one when it is on none. Nil only with no
    /// displays.
    public let displayUnderPointer: Display?

    /// - Parameters:
    ///   - screens: each screen's `frame` and `visibleFrame`, the primary screen first, as
    ///     `NSScreen.screens` lists them.
    ///   - pointer: the pointer, as `NSEvent.mouseLocation` gives it.
    public init(screens: [(frame: CGRect, visibleFrame: CGRect)], pointer: CGPoint) {
        let top = screens.first?.frame.maxY ?? 0
        func flipped(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
        }
        displays = screens.map { Display(frame: flipped($0.frame), visibleFrame: flipped($0.visibleFrame)) }
        let point = CGPoint(x: pointer.x, y: top - pointer.y)
        // The pointer resting against a far edge counts as outside a rectangle, so a point of
        // slack finds its display, after a look for one that plainly holds it.
        displayUnderPointer = displays.first { $0.frame.contains(point) }
            ?? displays.first { $0.frame.insetBy(dx: -1, dy: -1).contains(point) }
            ?? displays.first
    }

    /// The display that holds the largest part of a window, or nil when it is off them all.
    public func display(holdingMostOf window: CGRect) -> Display? {
        func area(_ display: Display) -> CGFloat {
            let part = display.frame.intersection(window)
            return part.isNull ? 0 : part.width * part.height
        }
        guard let best = displays.max(by: { area($0) < area($1) }), area(best) > 0 else { return nil }
        return best
    }
}
