import AppKit
import MacOSAgentCore
import SwiftUI

/// The incognito window's content, drawn by the chat surface's own views in the system's
/// styling, with nothing from the theme system. From the top: a header that says what the
/// window is, a dividing line, the thread, the card that asks before discarding a running task
/// or the go-ahead card when one is waiting, a dividing line, then the field and its key hints
/// (`ChatSurfaceComposer`).
///
/// It is a sibling of `ChatSurfaceView`, not a mode of it: the surface's header is an agent's
/// (its name, the menu of agents, the button that breaks out or docks), and this window is no
/// agent's. The thread, the cards, and the field are the same views.
struct IncognitoView: View {
    @Bindable var session: AgentSession
    let model: ChatSurfaceModel
    /// The reference time for the thread's time labels, refreshed each time the window shows.
    @State private var now = Date()
    @State private var openCalls: Set<String> = []

    /// The window's title.
    static let title = "Incognito"
    /// What the header says about the window, where an agent's chat has its subtitle.
    static let subtitle = "Not saved"

    var body: some View {
        VStack(spacing: 0) {
            IncognitoHeader(session: session, model: model)
            Divider()
            NativeThread(session: session, now: now, openCalls: $openCalls)
                // A cleared conversation starts its own scroll position and open calls.
                .id(session.conversation)
            if let discard = session.pendingDiscard {
                NativeDiscardCard(discard: discard, session: session)
                    .padding(.horizontal, NativeThreadMetrics.threadMargin)
                    .padding(.bottom, 10)
            } else if let request = session.pendingConfirmation {
                NativeGoAheadCard(request: request, session: session)
                    .padding(.horizontal, NativeThreadMetrics.threadMargin)
                    .padding(.bottom, 10)
            }
            Divider()
            ChatSurfaceComposer(
                session: session, model: model, placeholder: "Open an app or ask a question", recipient: Self.title)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.pendingGoAhead, session.pendingConfirmation)
        .environment(\.imageData) { [session] in session.imageData(for: $0) }
        .onDrop(of: [.fileURL, .image], isTargeted: nil) { providers in
            ImageDrop.attach(providers, to: session)
        }
        .onChange(of: session.focusRequest, initial: true) { now = Date() }
        .onChange(of: session.conversation) { openCalls = [] }
    }
}

/// The model the conversation goes to, and beside it, where an agent's subtitle sits, "Not
/// saved". At the right, a menu of what else there is to do.
private struct IncognitoHeader: View {
    let session: AgentSession
    let model: ChatSurfaceModel

    var body: some View {
        HStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: InputFooterContent.modelName(id: session.modelID))
                    .font(.headline)
                    .lineLimit(1)
                Text(verbatim: IncognitoView.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .layoutPriority(1)
            Spacer(minLength: 8)
            DevelopmentMark()
                .padding(.trailing, 4)
            moreMenu
        }
        .padding(.leading, NativeThreadMetrics.threadMargin + 2)
        .padding(.trailing, NativeThreadMetrics.threadMargin - 2)
        .frame(height: ChatSurfaceHeader.height)
    }

    private var moreMenu: some View {
        Menu {
            Button("Clear Conversation") { session.requestDiscard(.clear) }
                .disabled(!session.hasSomethingToDiscard)
            Button("Close and Discard") { session.requestDiscard(.close) }
            Divider()
            Button("Settings…", action: model.openSettings)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 14))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
    }
}

/// Asks before closing or clearing the incognito window while a task runs, since the task stops
/// and the conversation is gone. Escape, or Keep, answers no. Laid out as the go-ahead card is.
struct NativeDiscardCard: View {
    let discard: AgentSession.Discard
    let session: AgentSession

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text(discard == .close
                     ? "A task is still running. Stop it and close this window? Everything in it is discarded."
                     : "A task is still running. Stop it and clear this conversation? Everything in it is discarded.")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button(discard == .close ? "Keep Open" : "Keep") { session.cancelDiscard() }
                        .keyboardShortcut(.cancelAction)
                    Button(discard == .close ? "Stop and Close" : "Stop and Clear") { session.confirmDiscard() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(4)
        }
    }
}

extension AgentSession {
    /// Whether the incognito window has anything to clear: a row past the opening date line, a
    /// reply on its way, or a draft.
    var hasSomethingToDiscard: Bool {
        transcript.rows.contains { !$0.isEpisodeStart } || isRunning || !draft.isEmpty || !attachments.isEmpty
    }
}
