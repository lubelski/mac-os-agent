import CoreGraphics
import Foundation

/// Draws the app icon's artwork: white shapes on a clear background, one image per layer of
/// the Icon Composer file. `scripts/render-icon.sh` turns them into `Resources/AppIcon.icon`,
/// and the system adds the background, the rounded shape, and the glass.
///
/// There are four designs, kept from when the icon was chosen. `shipped` is the one in the
/// release. A fifth, `development`, is a development build's, in `Resources/AppIconDevelopment.icon`.
public enum AppIconDrawing {
    /// The side of the square canvas, in pixels. Icon Composer's canvas for a Mac icon.
    public static let canvas: CGFloat = 1024

    /// The design in `Resources/AppIcon.icon`.
    public static let shipped = Design.summonBar

    public enum Design: Int, CaseIterable, Sendable {
        /// The panel's own `›` prompt mark, with a spark where the answer will be.
        case promptSpark = 1
        /// The summoned panel as a bar with a text cursor in it, and a spark above. The shipped
        /// design, on the teal of the first. Its spark is large and clear of the bar, and its
        /// cursor wide, so both still show at 16 points.
        case summonBar = 2
        /// A pointer whose tip gives off a short burst, for acting on the system.
        case pointerBurst = 3
        /// Three keys of a shortcut, with a spark where a fourth would be.
        case keyChord = 4
        /// A development build's: the shipped design's bar on orange, taller, with DEV in
        /// it in place of the cursor. It has no spark, so it is told from the shipped one by its
        /// color and by its shape, at any size.
        case development = 5

        public var title: String {
            switch self {
            case .promptSpark: "Prompt and spark"
            case .summonBar: "Summoned bar"
            case .pointerBurst: "Pointer that acts"
            case .keyChord: "Key chord"
            case .development: "Development build"
            }
        }

        /// The background gradient, top color first, as sRGB components. The first two share teal.
        public var gradient: (top: [CGFloat], bottom: [CGFloat]) {
            switch self {
            case .promptSpark, .summonBar: ([0.12, 0.64, 0.68], [0.03, 0.30, 0.38])
            case .pointerBurst: ([0.93, 0.33, 0.48], [0.55, 0.08, 0.27])
            case .keyChord: ([0.30, 0.72, 0.45], [0.07, 0.36, 0.24])
            case .development: ([1.00, 0.62, 0.10], [0.86, 0.30, 0.02])
            }
        }

        /// The layers, front first, as Icon Composer lists them.
        public var layers: [Layer] {
            switch self {
            case .promptSpark:
                [Layer(name: "spark", draw: { AppIconDrawing.spark(in: $0, center: CGPoint(x: 694, y: 610), radius: 168) }),
                 Layer(name: "prompt", draw: AppIconDrawing.promptChevron)]
            case .summonBar:
                [Layer(name: "spark", draw: { AppIconDrawing.spark(in: $0, center: CGPoint(x: 704, y: 676), radius: 172) }),
                 Layer(name: "bar", draw: AppIconDrawing.summonBar)]
            case .pointerBurst:
                [Layer(name: "burst", draw: AppIconDrawing.burst),
                 Layer(name: "pointer", draw: AppIconDrawing.pointer)]
            case .keyChord:
                [Layer(name: "spark", draw: { AppIconDrawing.spark(in: $0, center: CGPoint(x: 722, y: 638), radius: 128) }),
                 Layer(name: "keys", draw: AppIconDrawing.keys)]
            case .development:
                [Layer(name: "bar", draw: AppIconDrawing.developmentBar)]
            }
        }
    }

    /// One layer of the icon: a name for its image, and a routine that draws it in white on a
    /// clear, canvas-sized context with y pointing up.
    public struct Layer: Sendable {
        public let name: String
        public let draw: @Sendable (CGContext) -> Void
    }

    static let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)

    // MARK: Shapes

    /// A four-pointed spark, taller than it is wide, with curved sides and softened tips.
    static func sparkPath(center c: CGPoint, radius r: CGFloat) -> CGPath {
        let w = r * 0.78
        let pinch = r * 0.14
        let path = CGMutablePath()
        path.move(to: CGPoint(x: c.x, y: c.y + r))
        path.addQuadCurve(to: CGPoint(x: c.x + w, y: c.y), control: CGPoint(x: c.x + pinch, y: c.y + pinch))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x + pinch, y: c.y - pinch))
        path.addQuadCurve(to: CGPoint(x: c.x - w, y: c.y), control: CGPoint(x: c.x - pinch, y: c.y - pinch))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x - pinch, y: c.y + pinch))
        path.closeSubpath()
        return path
    }

    /// Fills a spark, and strokes it with round joins so its tips are not needle sharp.
    static func spark(in context: CGContext, center: CGPoint, radius: CGFloat) {
        let path = sparkPath(center: center, radius: radius - 8)
        context.setFillColor(white)
        context.setStrokeColor(white)
        context.addPath(path)
        context.fillPath()
        context.setLineWidth(16)
        context.setLineJoin(.round)
        context.addPath(path)
        context.strokePath()
    }

    static func strokeRound(_ context: CGContext, width: CGFloat, points: [CGPoint]) {
        context.setStrokeColor(white)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addLines(between: points)
        context.strokePath()
    }

    @Sendable static func promptChevron(_ context: CGContext) {
        strokeRound(context, width: 124, points: [
            CGPoint(x: 270, y: 676), CGPoint(x: 462, y: 484), CGPoint(x: 270, y: 292),
        ])
    }

    @Sendable static func summonBar(_ context: CGContext) {
        let bar = CGRect(x: 192, y: 184, width: 640, height: 260)
        context.setFillColor(white)
        context.addPath(CGPath(roundedRect: bar, cornerWidth: 72, cornerHeight: 72, transform: nil))
        context.fillPath()
        // The text cursor, cut out of the bar.
        context.setBlendMode(.clear)
        let caret = CGRect(x: 280, y: 236, width: 80, height: 156)
        context.addPath(CGPath(roundedRect: caret, cornerWidth: 20, cornerHeight: 20, transform: nil))
        context.fillPath()
        context.setBlendMode(.normal)
    }

    /// The bar with DEV cut out of it. The letters are strokes, so no font decides how they look.
    @Sendable static func developmentBar(_ context: CGContext) {
        let bar = CGRect(x: 172, y: 322, width: 680, height: 380)
        context.setFillColor(white)
        context.addPath(CGPath(roundedRect: bar, cornerWidth: 92, cornerHeight: 92, transform: nil))
        context.fillPath()
        context.setBlendMode(.clear)
        let bottom: CGFloat = 412, top: CGFloat = 612, middle: CGFloat = 512
        context.setLineWidth(54)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        // D
        context.move(to: CGPoint(x: 262, y: bottom))
        context.addLine(to: CGPoint(x: 262, y: top))
        context.addLine(to: CGPoint(x: 294, y: top))
        context.addArc(center: CGPoint(x: 294, y: middle), radius: 100, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: true)
        context.closePath()
        context.strokePath()
        // E
        context.addLines(between: [
            CGPoint(x: 580, y: top), CGPoint(x: 478, y: top), CGPoint(x: 478, y: bottom), CGPoint(x: 580, y: bottom),
        ])
        context.strokePath()
        context.addLines(between: [CGPoint(x: 478, y: middle), CGPoint(x: 562, y: middle)])
        context.strokePath()
        // V
        context.addLines(between: [
            CGPoint(x: 644, y: top), CGPoint(x: 704, y: bottom), CGPoint(x: 764, y: top),
        ])
        context.strokePath()
        context.setBlendMode(.normal)
    }

    /// The pointer's outline, with its tip at the origin and y pointing down.
    static let pointerOutline: [CGPoint] = [
        CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 420), CGPoint(x: 100, y: 330),
        CGPoint(x: 172, y: 492), CGPoint(x: 246, y: 460), CGPoint(x: 174, y: 300),
        CGPoint(x: 300, y: 296),
    ]
    static let pointerTip = CGPoint(x: 472, y: 639)
    static let pointerScale: CGFloat = 0.9

    @Sendable static func pointer(_ context: CGContext) {
        let path = CGMutablePath()
        path.addLines(between: pointerOutline.map { CGPoint(x: pointerTip.x + pointerScale * $0.x, y: pointerTip.y - pointerScale * $0.y) })
        path.closeSubpath()
        context.setFillColor(white)
        context.setStrokeColor(white)
        context.addPath(path)
        context.fillPath()
        context.setLineWidth(44)
        context.setLineJoin(.round)
        context.addPath(path)
        context.strokePath()
    }

    @Sendable static func burst(_ context: CGContext) {
        // Three short strokes around the tip, up, up and to the left, and to the left.
        for degrees: CGFloat in [94, 135, 176] {
            let a = degrees * .pi / 180
            let from = CGPoint(x: pointerTip.x - 12 + 80 * cos(a), y: pointerTip.y + 12 + 80 * sin(a))
            let to = CGPoint(x: pointerTip.x - 12 + 170 * cos(a), y: pointerTip.y + 12 + 170 * sin(a))
            strokeRound(context, width: 58, points: [from, to])
        }
    }

    /// Two modifier keys over a space bar, as the summon shortcut is pressed.
    @Sendable static func keys(_ context: CGContext) {
        context.setFillColor(white)
        let keys = [
            CGRect(x: 192, y: 540, width: 196, height: 196),
            CGRect(x: 412, y: 540, width: 196, height: 196),
            CGRect(x: 192, y: 300, width: 640, height: 196),
        ]
        for key in keys {
            context.addPath(CGPath(roundedRect: key, cornerWidth: 56, cornerHeight: 56, transform: nil))
        }
        context.fillPath()
    }

    // MARK: Output

    /// Draws one layer on a clear canvas.
    public static func image(of layer: Layer) -> CGImage? {
        let size = Int(canvas)
        guard let context = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        layer.draw(context)
        return context.makeImage()
    }

    /// The Icon Composer file's `icon.json` for a design, naming each layer's image as
    /// `<name>.png`.
    public static func iconJSON(for design: Design) -> String {
        func color(_ c: [CGFloat]) -> String {
            "srgb:" + (c + [1]).map { String(format: "%.5f", Double($0)) }.joined(separator: ",")
        }
        let layers = design.layers.map {
            """
                    {
                      "image-name" : "\($0.name).png",
                      "name" : "\($0.name)"
                    }
            """
        }.joined(separator: ",\n")
        return """
        {
          "fill" : {
            "linear-gradient" : [
              "\(color(design.gradient.top))",
              "\(color(design.gradient.bottom))"
            ]
          },
          "groups" : [
            {
              "layers" : [
        \(layers)
              ],
              "shadow" : {
                "kind" : "neutral",
                "opacity" : 0.5
              },
              "translucency" : {
                "enabled" : false,
                "value" : 0.5
              }
            }
          ],
          "supported-platforms" : {
            "squares" : [
              "macOS"
            ]
          }
        }

        """
    }
}
