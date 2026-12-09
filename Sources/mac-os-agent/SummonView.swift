import AppKit
import MacOSAgentCore
import SwiftUI

/// A conversation window's content on Liquid Glass, read as bar, conversation, band: the title
/// bar along the top and its divider, the history, the go-ahead card when one is pending, and a
/// band at the bottom with the text field as a pill and the status line under it. A match opens
/// the pill into the match card, downward. See `PanelFrame` and `MatchCard`.
///
/// The main panel and the incognito window are both this view, over sessions of different
/// kinds. The incognito window adds its label and Clear to the top bar, the theme's incognito
/// tint for its whole life, and a question before closing or clearing while a task runs.
struct SummonView: View {
    @Bindable var session: AgentSession
    var onDismiss: () -> Void = {}
    @Environment(ToolInspector.self) private var inspector: ToolInspector?
    /// Changes whenever the text field should take keyboard focus.
    @State private var focusRequest = 0
    /// The reference time for the history's time labels, refreshed on every summon.
    @State private var now = Date()
    /// Read here so the status line redraws when the switch changes in Settings. The session
    /// reads it from its own preferences.
    @AppStorage(HarnessBehavior.recallEarlierMessages.key) private var recallSwitch = HarnessBehavior.recallEarlierMessages.defaultValue

    var body: some View {
        VStack(spacing: 0) {
            PanelTopBar(
                incognito: session.isIncognito
                    ? .init(canClear: canClear, clear: { session.requestDiscard(.clear) })
                    : nil,
                modelID: session.modelID,
                chat: session.chatTitle.map { title in
                    .init(
                        name: title.name, subtitle: title.subtitle, showAbout: { session.showAbout?() },
                        drawerIsOpen: session.drawerIsOpen, toggleDrawer: { session.toggleDrawer?() })
                })
            PanelDivider()
            HistoryView(session: session, now: now)
            if let discard = session.pendingDiscard {
                DiscardCard(discard: discard, session: session)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
            } else if let request = session.pendingConfirmation {
                ConfirmationCard(request: request, session: session)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
            }
            // The band: the hairline, then the pill on the bars' fill, then the status line.
            // Nothing is added above the hairline. A match opens the pill into the match card,
            // downward in a window of its own.
            VStack(spacing: 0) {
                PanelDivider()
                InputBand {
                    TaskLinksRow(links: session.taskLinks, clear: session.clearTaskLinks)
                    attachmentRow
                } field: {
                    InputPill(opensCard: session.showsMatchCard) { field(metrics: .pill) }
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.panelSpace)) } action: { pill in
                            session.suggestionList.pillFrame = pill
                            let update = session.suggestionList.layoutNeedsUpdate
                            DispatchQueue.main.async { update?() }
                        }
                }
            }
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The conversation's images are read from the session, for every thumbnail in it.
        .environment(\.imageData) { [session] in session.imageData(for: $0) }
        // An image file dropped anywhere on the panel is attached, as one dropped on the field is.
        .onDrop(of: [.fileURL, .image], isTargeted: nil) { providers in
            ImageDrop.attach(providers, to: session)
        }
        .coordinateSpace(.named(Self.panelSpace))
        // A chat lays its messages out full width, with no names or pictures, whatever the
        // setting in Appearance. Set inside the theme, so it wins over the setting.
        .transformEnvironment(\.messageLayout) { layout in
            if session.isChat { layout = .fullWidth }
        }
        // A faint tint on the surface, with the label in the top bar, keeps the incognito window
        // apart from the main panel for its whole life.
        .themedPanel(incognito: session.isIncognito)
        .onChange(of: session.focusRequest, initial: true) {
            now = Date()
            // A theme file edited in place, which the folder watch misses, shows on the next summon.
            ThemeModel.shared.reload()
            focusRequest += 1
        }
        .onChange(of: session.isRunning) { _, running in
            if !running { focusRequest += 1 }
            // A match in the field when a task ends opens the card again.
            session.suggestionListFollowsDraft()
        }
        .onExitCommand(perform: onDismiss)
        // The match card opens by itself for a match already in the field.
        .onAppear { session.suggestionListFollowsDraft() }
        // VoiceOver hears what Return will act on when it changes, since the gray text is drawn
        // only and the mark is beside the field.
        .onChange(of: session.returnTarget?.id) {
            guard let target = session.returnTarget else { return }
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: "Return \(target.target.actionLabel) \(target.title)",
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ])
        }
        // The inspector shows a call from the history in view. Clearing an incognito
        // conversation drops that history, so the inspector closes.
        .onChange(of: session.conversation) { inspector?.close() }
    }

    /// Whether the incognito window has anything to clear: a row past the opening separator,
    /// a reply on its way, or a draft.
    private var canClear: Bool {
        session.transcript.rows.contains { !$0.isEpisodeStart } || session.isRunning || !session.draft.isEmpty
            || !session.attachments.isEmpty
    }

    /// The images attached to the next message, above the field, in the band with it.
    private var attachmentRow: some View {
        AttachmentRow(
            attachments: session.attachments, notice: session.attachmentNotice, remove: session.removeAttachment,
            revealsControls: session.previewRevealsAttachmentControls)
    }

    /// The text field itself, with its placeholder, in the field's font.
    private func field(metrics: InputFieldMetrics) -> some View {
            InputField(
                text: $session.draft,
                placeholder: placeholder,
                focusRequest: focusRequest,
                onSubmit: session.submit,
                onCancel: onDismiss,
                onMove: { offset in inspector?.move(by: offset) ?? false },
                onSubmitToAgent: session.submitToAgent,
                onChoose: session.chooseInFooter(by:),
                onComplete: session.completeHint,
                onCommandNumber: session.runMatchCardRow(number:),
                onRecall: session.recallMessage(by:),
                onInterrupt: session.interrupt,
                onDoubleDelete: session.startNewEpisodeFromKeys,
                onComposingChange: session.composingChanged,
                inlineCompletion: session.inlineCompletion,
                metrics: metrics,
                onAttachImages: { sources in
                    session.attach(sources)
                    return true
                })
                .overlay(alignment: .topLeading) {
                    if session.draft.isEmpty {
                        Text(placeholder)
                            .font(.system(size: metrics.font.pointSize))
                            .foregroundStyle(.tertiary)
                            .padding(.top, metrics.verticalInset)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
    }

    // MARK: The status line

    private var footer: some View {
        // The switch is read through the session, from its preferences. Reading it here too
        // keeps the status line in step when it changes in Settings.
        _ = recallSwitch
        // No hairline above it: the status line continues the band with the pill on the same
        // fill, so the two read as one bar at the bottom of the panel.
        return InputFooter(content: .make(
            session.footerState, recallsMessages: HarnessBehavior.recallEarlierMessages.isOn(session.preferences)))
    }

    // MARK: The match card

    /// The panel's content, in which the pill's frame is measured for the match card's window.
    static let panelSpace = "panel"

    /// The incognito window says what it is for where the owner types, too, and a chat names
    /// who the message goes to.
    private var placeholder: String {
        if let chat = session.chatTitle { return "Message \(chat.name)" }
        return session.isIncognito ? "Open an app or ask a question" : "Tell your Mac what to do"
    }
}

/// Asks before closing or clearing the incognito window while a task runs, since the task
/// stops and the conversation is gone. Escape, or Keep, answers no.
private struct DiscardCard: View {
    let discard: AgentSession.Discard
    let session: AgentSession
    @Environment(\.panelPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(discard == .close
                 ? "A task is still running. Stop it and close this window? Everything in it is discarded."
                 : "A task is still running. Stop it and clear this conversation? Everything in it is discarded.")
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(discard == .close ? "Keep Open" : "Keep") { session.cancelDiscard() }
                    .panelGlassButton()
                    .keyboardShortcut(.cancelAction)
                Button(discard == .close ? "Stop and Close" : "Stop and Clear") { session.confirmDiscard() }
                    .panelGlassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .background(palette.goAheadFill, in: PanelShape.card)
        .overlay(PanelShape.card.strokeBorder(palette.goAheadEdge, lineWidth: 1))
    }
}

struct ConfirmationCard: View {
    let request: ConfirmationRequest
    let session: AgentSession
    @Environment(\.panelPalette) private var palette

    private func selectable(_ text: String) -> some View {
        Text(verbatim: text)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A short body shows whole. A long one scrolls within a few lines.
    private func scrollsWhenLong(_ content: some View) -> some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
                .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxHeight: 120)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// One change per line, its action first in a column of its own.
    private func changeList(_ changes: [ConfirmationRequest.Change]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: change.action.rawValue)
                        .foregroundStyle(.primary)
                        .frame(minWidth: 50, alignment: .leading)
                    selectable(change.subject)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private var requestBody: some View {
        switch request.body {
        case .command(let command) where session.isChat:
            // In a chat the card keeps one height for any script, and offers the whole of a
            // long one in a window of its own.
            GoAheadScriptCard(command: command) {
                GoAheadScriptWindow.show(request: request, command: command, session: session)
            }
        case .command(let command):
            CodeBracket(font: .system(size: 12, design: .monospaced)) {
                scrollsWhenLong(selectable(command))
            }
        case .changes(let changes):
            scrollsWhenLong(changeList(changes))
                .font(.callout)
        case .item(let name, let detail):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: name).foregroundStyle(.primary)
                if let detail { selectable(detail) }
            }
            .font(.callout)
        case .toolCall(let server, let tool, let arguments):
            // The names the owner knows the tool by lead, and the literal call that runs is under
            // them, monospaced, so what is approved is never only a name the owner chose.
            let names = request.toolCallDisplayNames(server: server, tool: tool)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: names.tool).foregroundStyle(.primary)
                        selectable("on \(names.server)")
                    }
                    .font(.callout)
                    Text("\(Text(verbatim: tool).font(.system(size: 11, design: .monospaced))) on \(Text(verbatim: server).font(.system(size: 11, design: .monospaced)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel(Text("Calls \(tool) on the server \(server)"))
                }
                CodeBracket(font: .system(size: 12, design: .monospaced)) {
                    scrollsWhenLong(selectable(arguments))
                }
            }
        case .setting(let change, let notes):
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: change).foregroundStyle(.primary)
                ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                    selectable(note)
                }
            }
            .font(.callout)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: request.prompt)
                .foregroundStyle(.primary)
            requestBody
            if let note = request.alwaysNote {
                Text(verbatim: note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Left to right from the strongest no to the plainest yes: Deny, Always Deny,
            // Always Allow, Allow Once. Return allows once and Escape denies.
            HStack {
                Spacer()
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
        }
        .padding(14)
        .background(palette.goAheadFill, in: PanelShape.card)
        .overlay(PanelShape.card.strokeBorder(palette.goAheadEdge, lineWidth: 1))
    }
}
