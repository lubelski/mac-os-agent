import CoreGraphics
import Foundation

/// Where the launcher's pieces sit, in points, from the bar's top-left corner with y growing
/// down, as the mockups measure them. See `planning/launcher-with-stacked-panels.md`.
///
/// - The bar is fixed: 760 by 108, the text field over a row of key hints or the path.
/// - The results sit 14 points under it, at its width.
/// - Each level is 620 wide. The newest always lands at x 300, so the stack's right edge stays at
///   920, 160 past the bar's. Older levels slide 180 points left under it, and each level sits
///   12 points lower than the one it opened from.
public enum LauncherLayout {
    public static let barSize = CGSize(width: 760, height: 108)
    /// The text field's row. The row under it, below a hairline, takes the rest of the bar.
    public static let fieldRowHeight: CGFloat = 64
    public static let resultsGap: CGFloat = 14
    public static let levelWidth: CGFloat = 620
    /// Where the newest level's left edge is.
    public static let levelX: CGFloat = 300
    /// How much lower each level sits than the one it opened from.
    public static let levelDrop: CGFloat = 12
    /// How far an older level moves left for each level opened over it.
    public static let olderLevelShift: CGFloat = 180
    public static let rowHeight: CGFloat = 40
    /// Space above the first row and below the last, inside a panel.
    public static let panelPadding: CGFloat = 6
    /// The most rows a panel shows at once. More scroll.
    public static let maximumVisibleRows = 8
    /// The deepest level this slice opens: an app's windows, under the app, over the results.
    public static let maximumDepth = 2
    public static let cornerRadius: CGFloat = 16
    /// Room around the stack in the window, for the pieces' shadows.
    public static let margin: CGFloat = 40

    /// The results' top edge.
    public static var resultsTop: CGFloat { barSize.height + resultsGap }

    /// The stack's right edge, which never moves.
    public static var stackRight: CGFloat { levelX + levelWidth }

    /// How tall a panel is for a number of rows, up to `maximumVisibleRows`.
    public static func panelHeight(rows: Int) -> CGFloat {
        CGFloat(min(max(rows, 1), maximumVisibleRows)) * rowHeight + panelPadding * 2
    }

    public static var barFrame: CGRect { CGRect(origin: .zero, size: barSize) }

    public static func resultsFrame(rows: Int) -> CGRect {
        CGRect(x: 0, y: resultsTop, width: barSize.width, height: panelHeight(rows: rows))
    }

    /// Where a level sits while `depth` levels are open. Level 1 opens from the results, level 2
    /// from level 1. The top level, `level == depth`, is at x 300, and each one under it is
    /// `olderLevelShift` further left. Each sits `levelDrop` lower than the one before it.
    public static func levelFrame(_ level: Int, depth: Int, rows: Int) -> CGRect {
        let x = levelX - olderLevelShift * CGFloat(max(0, depth - level))
        let y = resultsTop + levelDrop * CGFloat(level)
        return CGRect(x: x, y: y, width: levelWidth, height: panelHeight(rows: rows))
    }

    /// The window around the stack: every piece at its tallest and deepest, with `margin` on
    /// every side. Its size never changes, so nothing moves when a level opens.
    public static var windowSize: CGSize {
        CGSize(
            width: stackRight + margin * 2,
            height: resultsTop + levelDrop * CGFloat(maximumDepth) + panelHeight(rows: maximumVisibleRows) + margin * 2)
    }

    /// How far below the visible area's top the bar's top sits, as a share of its height.
    public static let barTopShare: CGFloat = 0.2
    /// The closest the stack comes to an edge of the visible area.
    public static let screenInset: CGFloat = 12

    /// Where the bar's top-left corner goes, in AppKit screen coordinates (y up), on a screen's
    /// visible area: centered across it, a fifth of the way down. Then a simple clamp keeps the
    /// whole stack on the screen: one near the right edge moves left so the levels that hang
    /// past the bar still fit, and one near the bottom moves up so the deepest level fits.
    public static func barTopLeft(in visible: CGRect) -> CGPoint {
        var x = visible.midX - barSize.width / 2
        x = min(x, visible.maxX - screenInset - stackRight)
        x = max(x, visible.minX + screenInset)
        let stackHeight = windowSize.height - margin * 2
        var top = visible.maxY - visible.height * barTopShare
        top = max(top, visible.minY + screenInset + stackHeight)
        top = min(top, visible.maxY - screenInset)
        return CGPoint(x: x.rounded(), y: top.rounded())
    }

    /// The window's frame, in AppKit screen coordinates, for the bar's top-left corner there.
    public static func windowFrame(barTopLeft: CGPoint) -> CGRect {
        let size = windowSize
        return CGRect(x: barTopLeft.x - margin, y: barTopLeft.y + margin - size.height, width: size.width, height: size.height)
    }
}
