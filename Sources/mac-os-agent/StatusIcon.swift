import AppKit
import MacOSAgentCore

/// The app's name as macOS shows it, from the bundle: its display name, else its name. The
/// menu bar menu names the app by it. A run with no bundle, such as the tests, has neither and
/// reads "mac-os-agent", which is what the release's bundle holds. See `AppBuild.displayName`.
enum AppName {
    static func display(_ bundle: Bundle = .main) -> String { AppBuild.displayName(bundle) }
}

/// The menu bar icon: the app's own mark for what the app is doing, the triangle of the chat's
/// text field, or three smaller ones while a task runs, or a raised hand while a go-ahead waits. With
/// named agents on, a small dot sits at its top right while any agent has replies the owner has
/// not seen. Every state is drawn on one canvas, so nothing in the menu bar moves when it
/// changes, and it stays a template image, so the menu bar draws it in its own color.
enum StatusIcon {
    /// The dot's diameter, and the clear ring cut around it so it reads against the mark.
    static let dotSize: CGFloat = 6
    static let ringWidth: CGFloat = 1.5
    static let canvas = NSSize(width: StatusMarkDrawing.canvas.width, height: StatusMarkDrawing.canvas.height)

    enum State: CaseIterable {
        case idle
        case working
        case waitingForGoAhead
    }

    /// How round a development build's tile is.
    static let tileRadius: CGFloat = 4

    /// In a development build the same mark is cut out of a filled tile the size of the canvas,
    /// so beside the release's icon it reads as its negative.
    static func image(_ state: State, description: String, unread: Bool, build: AppBuild = .shown) -> NSImage {
        let hand = state == .waitingForGoAhead
            ? NSImage(systemSymbolName: "hand.raised.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
            : nil
        let image = NSImage(size: canvas, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            if build == .development {
                NSColor.black.setFill()
                NSBezierPath(roundedRect: rect, xRadius: tileRadius, yRadius: tileRadius).fill()
                // The mark drawn as one layer that takes away from the tile.
                context.saveGState()
                context.setBlendMode(.destinationOut)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                context.setBlendMode(.normal)
            }
            switch state {
            case .idle, .working:
                StatusMarkDrawing.draw(state == .idle ? .idle : .working, in: context)
            case .waitingForGoAhead:
                if let hand {
                    let size = hand.size
                    hand.draw(in: CGRect(
                        x: ((rect.width - size.width) / 2).rounded(), y: ((rect.height - size.height) / 2).rounded(),
                        width: size.width, height: size.height))
                }
            }
            if build == .development {
                context.endTransparencyLayer()
                context.restoreGState()
            }
            if unread {
                let dot = CGRect(x: rect.maxX - dotSize, y: rect.maxY - dotSize, width: dotSize, height: dotSize)
                // A clear ring first, so the dot stands apart from the mark under it.
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: dot.insetBy(dx: -ringWidth, dy: -ringWidth)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSColor.black.setFill()
                NSBezierPath(ovalIn: dot).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = unread ? "\(description), with unread replies" : description
        return image
    }
}
