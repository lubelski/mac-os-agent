import CoreGraphics
import Foundation

/// Where the launcher's pieces sit, in points, from the bar's top-left corner with y growing
/// down, as the mockups measure them. See `planning/launcher-with-stacked-panels.md`.
///
/// - The bar is fixed: 760 by 108, the text field over a row of key hints or the path.
/// - The results sit 14 points under it, at its width.
/// - Each level is 620 wide and sits 12 points lower than the one it opened from. The newest
///   lands with its right edge on the bar's, and each covered panel, the results and then older
///   levels, shows at least `minimumPeek` at its left. Only when the covered panels cannot all
///   show that much inside the bar's width does the stack reach past the bar's right edge, by
///   just enough. Older levels slide left under the newest by `minimumPeek` each.
public enum LauncherLayout {
    public static let barSize = CGSize(width: 760, height: 108)
    /// The text field's row. The row under it, below a hairline, takes the rest of the bar.
    public static let fieldRowHeight: CGFloat = 64
    public static let resultsGap: CGFloat = 14
    public static let levelWidth: CGFloat = 620
    /// How much lower each level sits than the one it opened from.
    public static let levelDrop: CGFloat = 12
    /// The least a covered panel shows at its left: its rows' icons and the start of their names.
    /// Also how far an older level sits left of the one over it.
    public static let minimumPeek: CGFloat = 120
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

    /// Where the newest level's left edge is with `depth` levels open: lined up with the bar's
    /// right edge, or further right when the covered panels need the room.
    public static func newestLevelX(depth: Int) -> CGFloat {
        max(barSize.width - levelWidth, minimumPeek * CGFloat(max(1, depth)))
    }

    /// The stack's right edge with `depth` levels open: the bar's, or the newest level's when it
    /// has to reach past the bar.
    public static func stackRight(depth: Int) -> CGFloat {
        guard depth > 0 else { return barSize.width }
        return max(barSize.width, newestLevelX(depth: depth) + levelWidth)
    }

    /// The furthest right the stack ever reaches, at the deepest level.
    public static var widestStackRight: CGFloat {
        (0...maximumDepth).map(stackRight(depth:)).max() ?? barSize.width
    }

    /// The name over a quiet line at the top of a level that has one, such as an agent's.
    public static let levelHeaderHeight: CGFloat = 52

    /// How tall a panel is for a number of rows, up to `maximumVisibleRows`. A level with a
    /// header shows two rows fewer before it scrolls, so it is never taller than the tallest
    /// panel without one and the window keeps its size.
    public static func panelHeight(rows: Int, hasHeader: Bool = false) -> CGFloat {
        guard hasHeader else { return CGFloat(min(max(rows, 1), maximumVisibleRows)) * rowHeight + panelPadding * 2 }
        return CGFloat(min(max(rows, 1), maximumVisibleRows - 2)) * rowHeight + panelPadding * 2 + levelHeaderHeight
    }

    public static var barFrame: CGRect { CGRect(origin: .zero, size: barSize) }

    public static func resultsFrame(rows: Int) -> CGRect {
        CGRect(x: 0, y: resultsTop, width: barSize.width, height: panelHeight(rows: rows))
    }

    /// Where a level sits while `depth` levels are open. Level 1 opens from the results, level 2
    /// from level 1. The top level, `level == depth`, is at `newestLevelX(depth:)`, and each one
    /// under it is `minimumPeek` further left. Each sits `levelDrop` lower than the one before it.
    public static func levelFrame(_ level: Int, depth: Int, rows: Int, hasHeader: Bool = false) -> CGRect {
        let x = newestLevelX(depth: depth) - minimumPeek * CGFloat(max(0, depth - level))
        let y = resultsTop + levelDrop * CGFloat(level)
        return CGRect(x: x, y: y, width: levelWidth, height: panelHeight(rows: rows, hasHeader: hasHeader))
    }

    /// The window around the stack: every piece at its tallest and deepest, with `margin` on
    /// every side. Its size never changes, so nothing moves when a level opens.
    public static var windowSize: CGSize {
        CGSize(
            width: widestStackRight + margin * 2,
            height: resultsTop + levelDrop * CGFloat(maximumDepth) + panelHeight(rows: maximumVisibleRows) + margin * 2)
    }

    /// How far below the visible area's top the bar's top sits, as a share of its height.
    public static let barTopShare: CGFloat = 0.2
    /// The closest the stack comes to an edge of the visible area.
    public static let screenInset: CGFloat = 12

    /// Where the bar's top-left corner goes, in AppKit screen coordinates (y up), on a screen's
    /// visible area: centered across it, a fifth of the way down. Then a simple clamp keeps the
    /// whole stack on the screen: one near the right edge moves left so the deepest stack still
    /// fits where it reaches past the bar, and one near the bottom moves up so the deepest level
    /// fits.
    public static func barTopLeft(in visible: CGRect) -> CGPoint {
        var x = visible.midX - barSize.width / 2
        x = min(x, visible.maxX - screenInset - widestStackRight)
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
