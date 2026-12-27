import CoreGraphics
import Foundation

/// Draws the menu bar icon's mark: the app icon's summoned bar with a text cursor in it, without
/// the spark, made for the menu bar and not scaled down from the icon. Drawn in black on a clear
/// canvas in points, with y pointing up, for a template image that the menu bar colors itself.
///
/// Every edge that runs straight sits on a whole point, and the bar's outline is one pixel at 1x
/// and three at 2x, so the mark is crisp at both. Every state draws on the same canvas, so
/// nothing in the menu bar moves when the state changes.
public enum StatusMarkDrawing {
    /// The canvas, in points. Room for the bar, and for the unread dot at its top right.
    public static let canvas = CGSize(width: 20, height: 16)
    /// The bar's outer edge.
    public static let bar = CGRect(x: 2, y: 3, width: 16, height: 10)
    static let cornerRadius: CGFloat = 3.5

    public enum State: String, CaseIterable, Sendable {
        /// The bar with the text cursor at its left, where typing starts.
        case idle
        /// The same bar with three dots in it, in place of the cursor, while a task runs.
        case working
    }

    /// The outline's width: one pixel at 1x, so it stays sharp, and one and a half points from
    /// 2x up, near the weight of the system's symbols beside it.
    public static func lineWidth(scale: CGFloat) -> CGFloat {
        scale >= 2 ? 1.5 : 1
    }

    /// Draws `state` in black, in a context whose units are points with y pointing up and whose
    /// pixels are `scale` to a point.
    public static func draw(_ state: State, in context: CGContext, scale: CGFloat) {
        let line = lineWidth(scale: scale)
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(CGColor(gray: 0, alpha: 1))

        // The bar: its outer edge less its inner edge.
        let outline = CGMutablePath()
        outline.addPath(CGPath(roundedRect: bar, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
        let inner = bar.insetBy(dx: line, dy: line)
        let innerRadius = cornerRadius - line
        outline.addPath(CGPath(roundedRect: inner, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil))
        context.addPath(outline)
        context.fillPath(using: .evenOdd)

        switch state {
        case .idle:
            // The cursor near the left end, a pixel or two clear of the outline above and below,
            // on whole pixels at 1x and at 2x.
            let inset: CGFloat = scale >= 2 ? 2.5 : 2
            let cursor = CGRect(x: bar.minX + 4, y: bar.minY + inset, width: line, height: bar.height - 2 * inset)
            context.fill(cursor)
        case .working:
            // Three dots across the middle: squares at 1x, where a circle two pixels across
            // would come out gray, and circles from 2x up.
            let diameter: CGFloat = 2
            for index in 0..<3 {
                let center = CGPoint(x: bar.midX + CGFloat(index - 1) * 4, y: bar.midY)
                let dot = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
                if scale >= 2 { context.fillEllipse(in: dot) } else { context.fill(dot) }
            }
        }
    }

    /// The mark drawn at `scale` pixels to a point, as an image, for a render or a test.
    public static func image(_ state: State, scale: CGFloat) -> CGImage? {
        let width = Int(canvas.width * scale)
        let height = Int(canvas.height * scale)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        draw(state, in: context, scale: scale)
        return context.makeImage()
    }
}
