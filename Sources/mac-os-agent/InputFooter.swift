import AppKit
import MacOSAgentCore
import SwiftUI
import UniformTypeIdentifiers

// The line of key hints under the chat surface's field: a quiet line that always says what the
// keys do now. See `ChatSurfaceView`.

/// One key and what it does, such as "↵ open". The keys are drawn as marks and spoken in words.
struct FooterHint: Equatable {
    var keys: String
    var words: String
    /// The keys as VoiceOver reads them, such as "Return".
    var spokenKeys: String

    var text: String { keys.isEmpty ? words : "\(keys) \(words)" }
    var spoken: String { spokenKeys.isEmpty ? words : "\(spokenKeys), \(words)" }
}

/// What the footer says, worked out from the state of the window and the settings.
struct InputFooterContent: Equatable {
    var leading: [FooterHint]
    var trailing: FooterHint?

    /// What the window is doing, from the footer's point of view.
    enum State: Equatable {
        /// An empty field and nothing running.
        case idle
        /// Text that Return sends to the agent.
        case typing
        /// A task is running.
        case running(queuedCount: Int)
        /// The slash command list. `completes` is true when Return completes a partly typed
        /// name rather than running the command.
        case commands(count: Int, completes: Bool)
        /// The chat surface's field completes an app's name, and Return opens it. See
        /// `ChatFieldAppCompletion`.
        case appCompletion(name: String)
    }

    /// The model's name is in the title bar, so the line leaves it out.
    static func make(_ state: State, recallsMessages: Bool) -> InputFooterContent {
        switch state {
        case .idle:
            var hints: [FooterHint] = []
            if recallsMessages { hints.append(FooterHint(keys: Mark.up, words: "earlier messages", spokenKeys: "Up Arrow")) }
            hints.append(FooterHint(keys: "/", words: "commands", spokenKeys: "Slash"))
            return InputFooterContent(leading: hints, trailing: nil)
        case .typing:
            return InputFooterContent(leading: [
                FooterHint(keys: Mark.returnKey, words: "send", spokenKeys: "Return"),
                FooterHint(keys: "⇧↵", words: "new line", spokenKeys: "Shift-Return"),
            ], trailing: nil)
        case .running(let queued):
            // How to stop at the left, how to queue at the right. Steering is not built, so
            // there is no hint for it.
            var hints = [FooterHint(keys: "⌘.", words: "stop", spokenKeys: "Command-Period")]
            if queued > 0 { hints.append(FooterHint(keys: Mark.up, words: "edit queued", spokenKeys: "Up Arrow")) }
            return InputFooterContent(
                leading: hints, trailing: FooterHint(keys: Mark.returnKey, words: "queue", spokenKeys: "Return"))
        case .appCompletion(let name):
            return InputFooterContent(leading: [
                FooterHint(keys: Mark.returnKey, words: "open \(name)", spokenKeys: "Return"),
                FooterHint(keys: "esc", words: "dismiss", spokenKeys: "Escape"),
            ], trailing: nil)
        case .commands(let count, let completes):
            var hints = [FooterHint(keys: Mark.returnKey, words: completes ? "complete" : "run", spokenKeys: "Return")]
            if count > 1 { hints.append(FooterHint(keys: Mark.up + Mark.down, words: "choose", spokenKeys: "Up and Down Arrow")) }
            hints.append(FooterHint(keys: "esc", words: "close", spokenKeys: "Escape"))
            return InputFooterContent(leading: hints, trailing: nil)
        }
    }

    /// The model's name as the menu bar menu shows it, or its id for one the app does not list.
    static func modelName(id: String) -> String {
        ModelSetting.displayName(id: id)
    }

    var spoken: String {
        (leading + [trailing].compactMap { $0 }).map(\.spoken).joined(separator: ". ")
    }
}

extension AgentSession {
    /// The footer's state for this window now.
    var footerState: InputFooterContent.State {
        let rows = suggestionRows
        if case .command = rows.first {
            let completes = slashMenu.parse(draft) == nil && !draft.contains(where: \.isWhitespace)
            return .commands(count: rows.count, completes: completes)
        }
        if isRunning { return .running(queuedCount: queue.items.count) }
        return draft.isEmpty ? .idle : .typing
    }
}

/// An app's own icon, or a symbol for a quick action.
struct SuggestionIcon: View {
    let target: InstantActionTarget
    let size: CGFloat

    var body: some View {
        switch target {
        case .application(let application):
            Image(nsImage: Self.icon(for: application.url))
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        case .quickAction:
            Image(systemName: "bolt.fill")
                .font(.system(size: size * 0.72))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }

    /// Icons by path. Reading one asks Launch Services, which is fast but not free on every
    /// keystroke. Each is kept until its bundle folder's date changes, the same date Launch
    /// Services goes by, so an app that is updated shows its new icon.
    @MainActor private static var icons = ModificationDateCache<NSImage>()

    /// The app's icon, drawn once into a small sRGB bitmap: enough for the mark and the rows at
    /// any scale, and with none of the extended range some icons carry, which made an
    /// offscreen render of the panel read as dimmed.
    @MainActor static func icon(for url: URL) -> NSImage {
        let path = url.path(percentEncoded: false)
        return icons.value(for: path) { drawIcon(atPath: path) }
    }

    @MainActor private static func drawIcon(atPath path: String) -> NSImage {
        // An app that is gone since the list was read gets the generic app icon, not a
        // document's.
        let source = FileManager.default.fileExists(atPath: path)
            ? NSWorkspace.shared.icon(forFile: path) : NSWorkspace.shared.icon(for: .applicationBundle)
        let pixels = 64
        var icon = source
        if let space = CGColorSpace(name: CGColorSpace.sRGB),
           let context = CGContext(
               data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            source.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
            NSGraphicsContext.restoreGraphicsState()
            if let image = context.makeImage() { icon = NSImage(cgImage: image, size: NSSize(width: 32, height: 32)) }
        }
        return icon
    }
}
