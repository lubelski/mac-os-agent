import CoreGraphics
import Foundation

/// How big the chat surface's popover may be, and what a drag on its edge does. The popover
/// can be resized by its bottom edge and its two bottom corners, within limits, and its size is
/// kept across launches. It has no window in it, so it is tested here.
public enum ChatSurfaceSize {
    /// The first size, before the owner has resized it.
    public static let standard = CGSize(width: 420, height: 560)
    /// The smallest it goes. The broken-out window has the same minimum.
    public static let minimum = CGSize(width: 360, height: 420)
    /// The widest it goes.
    public static let maximumWidth: CGFloat = 720
    /// Room kept free below the menu bar, for the popover's arrow and a little air under its
    /// bottom edge.
    public static let screenMargin: CGFloat = 48

    /// Where a drag starts: the bottom edge, or one of the bottom corners.
    public enum Edge: String, CaseIterable, Sendable {
        case bottom
        case bottomLeft
        case bottomRight
    }

    /// The tallest it goes on a screen whose visible area is `visibleHeight` points tall: that
    /// less a margin, but never less than the minimum.
    public static func maximumHeight(visibleHeight: CGFloat) -> CGFloat {
        max(minimum.height, visibleHeight - screenMargin)
    }

    /// `size` within the limits on this screen. A kept size larger than the screen allows is
    /// clamped where it is shown, and kept as it was, so a larger screen gets it back.
    public static func clamped(_ size: CGSize, visibleHeight: CGFloat) -> CGSize {
        CGSize(
            width: min(max(size.width, minimum.width), maximumWidth),
            height: min(max(size.height, minimum.height), maximumHeight(visibleHeight: visibleHeight)))
    }

    /// The size after dragging `edge` by `dx` and `dy` points from where it was `start`, in
    /// screen terms, y up. The popover hangs from the icon by its top center, so its width grows
    /// on both sides: a corner moved out by a point widens it by two, which keeps the corner
    /// under the pointer. A drag down makes it taller.
    public static func resized(
        from start: CGSize, edge: Edge, dx: CGFloat, dy: CGFloat, visibleHeight: CGFloat
    ) -> CGSize {
        var size = start
        size.height = start.height - dy
        switch edge {
        case .bottom: break
        case .bottomRight: size.width = start.width + 2 * dx
        case .bottomLeft: size.width = start.width - 2 * dx
        }
        return clamped(size, visibleHeight: visibleHeight)
    }
}
