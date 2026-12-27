import CoreGraphics
import Foundation

/// Draws the menu bar icon's mark: the app's triangle, the mark at the left of the chat's text
/// field, made for the menu bar. Drawn in black on a clear canvas in points, with y pointing up,
/// for a template image that the menu bar colors itself.
///
/// The triangle is the field's: close to equilateral, pointing right, with slightly rounded
/// tips. Its upright left edge sits on a whole point, so it is crisp at 1x and at 2x. Every
/// state draws on the same canvas, so nothing in the menu bar moves when the state changes.
public enum StatusMarkDrawing {
    /// The canvas, in points. Room for the triangle, and for the unread dot at its top right.
    public static let canvas = CGSize(width: 20, height: 16)
    /// How round the tips are, as a fraction of a side, as in the field's mark.
    static let tipRoundness: CGFloat = 0.14

    /// The idle triangle's side, its height.
    public static let side: CGFloat = 12
    /// Its left edge. The triangle's weight is at its left, so it sits a little right of the
    /// canvas's middle to look centered.
    public static let left: CGFloat = 5

    public enum State: String, CaseIterable, Sendable {
        /// The one triangle.
        case idle
        /// Three smaller triangles in a row, the themed chat window's working marks, while a
        /// task runs.
        case working
    }

    /// The three working triangles: their side, their left edges, each on a whole point, and
    /// their middle. The row sits a point below the canvas's middle, low as an ellipsis sits, so
    /// the third stays clear of the unread dot's ring.
    public static let workingSide: CGFloat = 6
    public static let workingLefts: [CGFloat] = [1, 7, 13]
    public static let workingMidY: CGFloat = 7
    /// Each working triangle's strength, as the working row shows one step of its marks: the
    /// first full and the others fainter, so the row reads as the app's marks and not as a
    /// fast-forward button.
    public static let workingStrengths: [CGFloat] = [1, 0.55, 0.55]

    /// A triangle pointing right with its left edge at `left`, centered on `midY`, `side` tall.
    public static func triangle(left: CGFloat, midY: CGFloat, side: CGFloat) -> CGPath {
        let width = side * (3 as CGFloat).squareRoot() / 2
        let top = CGPoint(x: left, y: midY + side / 2)
        let tip = CGPoint(x: left + width, y: midY)
        let bottom = CGPoint(x: left, y: midY - side / 2)
        let radius = side * tipRoundness
        let path = CGMutablePath()
        // Start halfway along the left edge, so every tip is rounded by the same arc.
        path.move(to: CGPoint(x: left, y: midY))
        path.addArc(tangent1End: top, tangent2End: tip, radius: radius)
        path.addArc(tangent1End: tip, tangent2End: bottom, radius: radius)
        path.addArc(tangent1End: bottom, tangent2End: top, radius: radius)
        path.closeSubpath()
        return path
    }

    /// TEMPORARY: a second style to compare in a render.
    nonisolated(unsafe) public static var outlined = false

    /// Draws `state` in black, in a context whose units are points with y pointing up.
    public static func draw(_ state: State, in context: CGContext) {
        if outlined {
            let scale = context.userSpaceToDeviceSpaceTransform.a
            context.setStrokeColor(CGColor(gray: 0, alpha: 1))
            context.setLineWidth(scale >= 2 ? 1.5 : 1)
            context.setLineJoin(.round)
            let inset = scale >= 2 ? 0.75 : 0.5
            switch state {
            case .idle:
                context.addPath(triangle(left: left + inset, midY: canvas.height / 2, side: side - 2 * inset))
                context.strokePath()
            case .working:
                for (left, strength) in zip(workingLefts, workingStrengths) {
                    context.setFillColor(CGColor(gray: 0, alpha: strength))
                    context.addPath(triangle(left: left, midY: workingMidY, side: workingSide))
                    context.fillPath()
                }
            }
            return
        }
        context.saveGState()
        defer { context.restoreGState() }
        let midY = canvas.height / 2
        switch state {
        case .idle:
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.addPath(triangle(left: left, midY: midY, side: side))
            context.fillPath()
        case .working:
            for (left, strength) in zip(workingLefts, workingStrengths) {
                context.setFillColor(CGColor(gray: 0, alpha: strength))
                context.addPath(triangle(left: left, midY: workingMidY, side: workingSide))
                context.fillPath()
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
        draw(state, in: context)
        return context.makeImage()
    }
}
