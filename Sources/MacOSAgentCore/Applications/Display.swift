import CoreGraphics

/// A display, in the coordinates Apple events use for windows: the origin at the top left of
/// the primary display, and y growing downward.
public struct Display: Sendable, Equatable {
    /// The display without the menu bar and the Dock.
    public var visibleFrame: CGRect

    public init(visibleFrame: CGRect) {
        self.visibleFrame = visibleFrame
    }

    /// The display under the pointer, or the primary one when it is on none. Nil only with no
    /// displays. AppKit's origin is the bottom left of the primary screen with y growing
    /// upward, so everything is turned over here.
    /// - Parameters:
    ///   - screens: each screen's `frame` and `visibleFrame`, the primary screen first, as
    ///     `NSScreen.screens` lists them.
    ///   - pointer: the pointer, as `NSEvent.mouseLocation` gives it.
    public init?(underPointer pointer: CGPoint, screens: [(frame: CGRect, visibleFrame: CGRect)]) {
        guard let primary = screens.first else { return nil }
        func flipped(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
        let point = CGPoint(x: pointer.x, y: primary.frame.maxY - pointer.y)
        // The pointer resting against a far edge counts as outside a rectangle, so a point of
        // slack finds its display, after a look for one that plainly holds it.
        let screen = screens.first { flipped($0.frame).contains(point) }
            ?? screens.first { flipped($0.frame).insetBy(dx: -1, dy: -1).contains(point) }
            ?? primary
        visibleFrame = flipped(screen.visibleFrame)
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
