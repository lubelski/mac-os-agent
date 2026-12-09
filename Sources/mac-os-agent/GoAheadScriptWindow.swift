import AppKit
import MacOSAgentCore
import Observation
import SwiftUI

/// A shell script in a chat's go-ahead card, with named agents on. The card stays the same
/// height for any script: a script that fits shows whole, and a longer one shows its first
/// lines, the next one fading, and how many are left. An expand mark in its corner, or a click
/// anywhere on it, opens the whole script in a window of its own (`GoAheadScriptWindow`).
struct GoAheadScriptCard: View {
    let command: String
    let open: () -> Void
    @State private var isHovered = false

    static let expandSymbol = "arrow.up.left.and.arrow.down.right"

    var body: some View {
        let preview = GoAheadScriptPreview(command)
        CodeBracket(font: .system(size: 12, design: .monospaced)) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(preview.lines.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line.isEmpty ? " " : line)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                if let faded = preview.faded {
                    Text(verbatim: faded.isEmpty ? " " : faded)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .mask(LinearGradient(colors: [.black.opacity(0.6), .black.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } accessory: {
            EmptyView()
        }
        .overlay(alignment: .topTrailing) {
            if preview.offersWindow {
                Image(systemName: Self.expandSymbol)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .opacity(isHovered ? 0.95 : 0.6)
                    .padding(6)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let remaining = preview.remainingText {
                Text(verbatim: remaining)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.trailing, 6)
                    .padding(.bottom, 2)
            }
        }
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture { if preview.offersWindow { open() } }
        .help(preview.offersWindow ? "Show the whole script" : "")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(preview.offersWindow ? .isButton : [])
        .accessibilityAction(named: "Show the Whole Script") { if preview.offersWindow { open() } }
    }
}

/// The whole script of a go-ahead, with line numbers, and the card's answers. Answering here
/// or in the card answers both, and the window closes once the go-ahead is answered.
struct GoAheadScriptWindowView: View {
    let request: ConfirmationRequest
    let command: String
    let session: AgentSession
    let close: () -> Void

    var body: some View {
        let lines = GoAheadScriptPreview.numbered(command)
        let digits = String(lines.count).count
        VStack(spacing: 0) {
            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(lines, id: \.number) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(verbatim: String(line.number))
                                .foregroundStyle(.tertiary)
                                .frame(minWidth: CGFloat(digits) * 8, alignment: .trailing)
                                .accessibilityHidden(true)
                            Text(verbatim: line.text.isEmpty ? " " : line.text)
                                .textSelection(.enabled)
                                .fixedSize()
                        }
                    }
                }
                .font(.system(size: 12, design: .monospaced))
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Spacer()
                // As in the card: Return allows once, the prominent default, and Escape denies.
                Button(request.declineTitle) { session.resolveConfirmation(.deny) }
                    .panelGlassButton()
                    .keyboardShortcut(.cancelAction)
                if request.offersAlways {
                    Button(ConfirmationRequest.alwaysDenyTitle) { session.resolveConfirmation(.alwaysDeny) }
                        .panelGlassButton()
                    Button(ConfirmationRequest.alwaysAllowTitle) { session.resolveConfirmation(.alwaysAllow) }
                        .panelGlassButton()
                }
                Button(request.approveTitle) { session.resolveConfirmation(.allowOnce) }
                    .panelGlassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(minWidth: 420, minHeight: 220)
        // Answered here or in the card, or the task stopped: the window has nothing left to ask.
        .onChange(of: session.pendingConfirmation?.id, initial: true) { _, id in
            if id != request.id { close() }
        }
    }
}

/// The window a go-ahead's whole script opens in, one per go-ahead. Asking for it again
/// brings it forward.
@MainActor
final class GoAheadScriptWindow {
    private static var open: [String: GoAheadScriptWindow] = [:]
    let window: NSWindow

    /// The title, as "Bob wants to run a shell script".
    static func title(agent: String) -> String { "\(agent) wants to run a shell script" }

    private init(request: ConfirmationRequest, command: String, session: AgentSession, asked: Date, remembers: Bool) {
        let name = session.chatTitle?.name ?? "The agent"
        var close: () -> Void = {}
        let hosting = NSHostingController(rootView: GoAheadScriptWindowView(
            request: request, command: command, session: session, close: { close() }))
        window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .resizable]
        window.title = Self.title(agent: name)
        window.subtitle = "From \(name)'s chat · \(asked.formatted(date: .omitted, time: .shortened))"
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 560, height: 320))
        window.center()
        let id = request.id
        close = { [weak window] in
            window?.close()
            Self.open[id] = nil
        }
        if remembers { Self.open[id] = self }
    }

    /// Opens the window for a go-ahead, or brings its window forward.
    static func show(request: ConfirmationRequest, command: String, session: AgentSession, asked: Date = Date()) {
        let window = open[request.id] ?? GoAheadScriptWindow(
            request: request, command: command, session: session, asked: asked, remembers: true)
        NSApp.activate()
        window.window.makeKeyAndOrderFront(nil)
    }

    /// A window for a preview, never shown or kept.
    static func preview(request: ConfirmationRequest, command: String, session: AgentSession, asked: Date) -> GoAheadScriptWindow {
        GoAheadScriptWindow(request: request, command: command, session: session, asked: asked, remembers: false)
    }
}
