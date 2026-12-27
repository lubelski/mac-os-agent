import AppKit
import MacOSAgentCore

/// The menu bar icon's states drawn to a PNG, for `scripts/render-previews.sh menubar:states`.
/// No window: each state is drawn into a bitmap in the menu bar's color for the appearance, on a
/// stand-in of the menu bar's background, which the real menu bar tints with the wallpaper.
///
/// Rows, top to bottom: the mark drawn at 4x, the pixels it has on a 2x screen and on a 1x
/// screen, each enlarged with no smoothing so a blurred edge shows, and the 2x image at its
/// real size.
@MainActor
enum StatusIconPreview {
    static let names = ["states", "states-outlined"]
    static let argument = "--preview-status-icon"

    private struct Column {
        let title: String
        let image: NSImage
    }

    private static func columns() -> [Column] {
        let name = AppName.display()
        return [
            Column(title: "Idle", image: StatusIcon.image(.idle, description: name, unread: false)),
            Column(title: "Working", image: StatusIcon.image(.working, description: name, unread: false)),
            Column(title: "Go-ahead", image: StatusIcon.image(.waitingForGoAhead, description: name, unread: false)),
            Column(title: "Idle, unread", image: StatusIcon.image(.idle, description: name, unread: true)),
            Column(title: "Working, unread", image: StatusIcon.image(.working, description: name, unread: true)),
        ]
    }

    /// Writes the PNG. False for a name that is not a state, or when it could not be written.
    static func render(_ name: String, dark: Bool, to url: URL) -> Bool {
        guard names.contains(name) else { return false }
        StatusMarkDrawing.outlined = name == "states-outlined"
        let columns = columns()
        let canvas = StatusIcon.canvas
        let ink = dark ? NSColor(white: 1, alpha: 0.9) : NSColor(white: 0, alpha: 0.85)
        let background = dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.93, alpha: 1)
        let labelColor = dark ? NSColor(white: 1, alpha: 0.6) : NSColor(white: 0, alpha: 0.55)

        // Each row: its label, the scale the mark is drawn at, and how much its pixels are
        // enlarged.
        let rows: [(label: String, scale: CGFloat, enlarge: CGFloat)] = [
            ("Drawn at 4x", 4, 2), ("2x pixels, enlarged", 2, 4), ("1x pixels, enlarged", 1, 8), ("2x, real size", 2, 1),
        ]
        let cell = CGSize(width: canvas.width * 8 + 40, height: canvas.height * 8 + 36)
        let labelWidth: CGFloat = 190
        let header: CGFloat = 44
        let size = CGSize(width: labelWidth + cell.width * CGFloat(columns.count), height: header + cell.height * CGFloat(rows.count))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: rep)
        else { return false }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        background.setFill()
        CGRect(origin: .zero, size: size).fill()
        let font = NSFont.systemFont(ofSize: 15)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: labelColor]
        for (index, column) in columns.enumerated() {
            let x = labelWidth + CGFloat(index) * cell.width
            (column.title as NSString).draw(at: CGPoint(x: x + 20, y: size.height - header + 12), withAttributes: attributes)
        }
        for (rowIndex, row) in rows.enumerated() {
            let top = size.height - header - CGFloat(rowIndex) * cell.height
            (row.label as NSString).draw(at: CGPoint(x: 20, y: top - cell.height / 2 - 9), withAttributes: attributes)
            for (index, column) in columns.enumerated() {
                guard let pixels = tinted(column.image, scale: row.scale, ink: ink) else { continue }
                let drawn = CGSize(width: CGFloat(pixels.width) * row.enlarge, height: CGFloat(pixels.height) * row.enlarge)
                let x = labelWidth + CGFloat(index) * cell.width + 20
                let rect = CGRect(x: x, y: top - (cell.height + drawn.height) / 2, width: drawn.width, height: drawn.height)
                context.cgContext.interpolationQuality = CGInterpolationQuality.none
                context.cgContext.draw(pixels, in: rect)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        do {
            try data.write(to: url)
            print("rendered \(url.path) \(Int(size.width))x\(Int(size.height))")
            return true
        } catch {
            return false
        }
    }

    /// The template image drawn at `scale` pixels to a point, in the menu bar's ink.
    private static func tinted(_ image: NSImage, scale: CGFloat, ink: NSColor) -> CGImage? {
        let canvas = image.size
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(canvas.width * scale), pixelsHigh: Int(canvas.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        // Points first, so the context draws `scale` pixels to each.
        rep.size = canvas
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: CGRect(origin: .zero, size: canvas))
        context.compositingOperation = .sourceIn
        ink.setFill()
        CGRect(origin: .zero, size: canvas).fill(using: .sourceIn)
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }
}
