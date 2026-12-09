import AppKit
import MacOSAgentCore
import Observation
import SwiftUI

/// The agents in the chats' drawer, with "Chats open in" set to one window with a drawer: each
/// one's name, subtitle, and unread count or working dot, and which one the window shows.
@MainActor
@Observable
final class ChatDrawerModel {
    @MainActor
    struct Item: Identifiable {
        var id: String
        var name: String
        var subtitle: String
        /// Read in the view, so its unread count and whether it works stay current. Nil in a
        /// preview that gives them.
        var session: AgentSession?
        var previewUnread = 0
        var previewWorking = false

        var unread: Int { session?.unreadReplies.count ?? previewUnread }
        var isWorking: Bool { session?.isRunning ?? previewWorking }
    }

    var items: [Item] = []
    var selectedID: String?
    @ObservationIgnored var choose: (String) -> Void = { _ in }
}

/// The drawer down the left of the chats' one window: the agents, the shown one's highlight
/// running edge to edge, and no Add button, since agents are added in Settings.
struct ChatDrawerView: View {
    let model: ChatDrawerModel
    @Environment(\.panelPalette) private var palette

    static let edge: CGFloat = 3

    var body: some View {
        VStack(spacing: 0) {
            ForEach(model.items) { item in
                row(item)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .themedPanel(incognito: false)
        .overlay {
            // A heavier edge where the drawer meets the chat, all the way round.
            RoundedRectangle(cornerRadius: ChatDrawerWindow.cornerRadius, style: .continuous)
                .strokeBorder(palette.textTint(0.28), lineWidth: Self.edge)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: ChatDrawerWindow.cornerRadius, style: .continuous))
    }

    private func row(_ item: ChatDrawerModel.Item) -> some View {
        let isSelected = item.id == model.selectedID
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if !item.subtitle.isEmpty {
                    Text(verbatim: item.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if item.unread > 0 {
                Text(verbatim: item.unread > 99 ? "99+" : "\(item.unread)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 18, minHeight: 18)
                    .background(Color.accentColor, in: .capsule)
                    .accessibilityLabel(item.unread == 1 ? "1 unread reply" : "\(item.unread) unread replies")
            } else if item.isWorking {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 7, height: 7)
                    .accessibilityLabel("Working")
            }
        }
        // The edge's room on the right, where the chat covers the drawer.
        .padding(.leading, 18)
        .padding(.trailing, 18 + ChatDrawerWindow.underChat)
        .frame(height: 56)
        .frame(maxWidth: .infinity)
        // The shown agent's highlight runs edge to edge.
        .background(palette.textTint(isSelected ? 0.12 : 0))
        .contentShape(.rect)
        .onTapGesture { model.choose(item.id) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Shows this agent's chat")
    }
}

/// The drawer's window: borderless, it never takes keyboard focus, and it rides along as a
/// child of the chat window it is beside, below it, so it moves and hides with it.
@MainActor
final class ChatDrawerWindow: NSPanel {
    static let width: CGFloat = 236
    /// How much of the drawer sits under the chat, so the two read as one piece.
    static let underChat: CGFloat = 14
    /// The drawer's share of the chat's height.
    static let heightShare: CGFloat = 0.9
    static let cornerRadius: CGFloat = 14

    let model: ChatDrawerModel

    init(model: ChatDrawerModel) {
        self.model = model
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 400),
            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let hosting = NSHostingView(rootView: ChatDrawerView(model: model))
        hosting.sizingOptions = []
        contentView = hosting
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Where the drawer sits beside a chat's glass: down its left side, 90% of its height,
    /// centered on it, with its right edge under the chat.
    static func frame(beside glass: CGRect) -> CGRect {
        let height = (glass.height * heightShare).rounded()
        return CGRect(
            x: glass.minX - width + underChat, y: (glass.minY + (glass.height - height) / 2).rounded(),
            width: width, height: height)
    }

    /// Rides along with the chat: placed beside it and made its child, below it.
    func attach(to panel: NSWindow, glass: CGRect) {
        level = panel.level
        if parent !== panel {
            parent?.removeChildWindow(self)
            setFrame(Self.frame(beside: glass), display: false)
            panel.addChildWindow(self, ordered: .below)
        } else {
            setFrame(Self.frame(beside: glass), display: true)
        }
    }

    func detach() {
        parent?.removeChildWindow(self)
        orderOut(nil)
    }
}
