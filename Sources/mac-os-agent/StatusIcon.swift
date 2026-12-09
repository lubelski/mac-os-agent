import AppKit

/// The app's name as macOS shows it, from the bundle: its display name, else its name. The
/// menu bar menu names the app by it. A run with no bundle, such as the tests, has neither and
/// reads "mac-os-agent", which is what the bundle holds.
enum AppName {
    static let fallback = "mac-os-agent"

    static func display(_ bundle: Bundle = .main) -> String {
        let info = bundle.infoDictionary ?? [:]
        let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String)
        guard let name, !name.isEmpty, name != "xctest", !name.hasSuffix("PackageTests") else { return fallback }
        return name
    }
}

/// The menu bar icon: a symbol for what the app is doing, and with named agents on, a small
/// dot at its top right while any agent has replies the owner has not seen. It stays a
/// template image, so the menu bar draws it in its own color, light or dark.
enum StatusIcon {
    /// The dot's diameter, and the clear ring cut around it so it reads against the symbol.
    static let dotSize: CGFloat = 6
    static let ringWidth: CGFloat = 1.5
    static let canvas = NSSize(width: 20, height: 16)

    static func image(symbol: String, description: String, unread: Bool) -> NSImage? {
        guard let base = NSImage(systemSymbolName: symbol, accessibilityDescription: description)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        else { return nil }
        guard unread else {
            base.isTemplate = true
            return base
        }
        let image = NSImage(size: canvas, flipped: false) { rect in
            let size = base.size
            let symbolRect = CGRect(
                x: ((rect.width - size.width) / 2).rounded(), y: ((rect.height - size.height) / 2).rounded(),
                width: size.width, height: size.height)
            base.draw(in: symbolRect)
            let dot = CGRect(x: rect.maxX - dotSize, y: rect.maxY - dotSize, width: dotSize, height: dotSize)
            // A clear ring first, so the dot stands apart from the symbol under it.
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: dot.insetBy(dx: -ringWidth, dy: -ringWidth)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "\(description), with unread replies"
        return image
    }
}
