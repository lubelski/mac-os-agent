import AppKit
import MacOSAgentCore
import SwiftUI

/// The chat surface's content, the same in the popover and in the window it breaks out into.
/// From the top: a header, a dividing line, the thread, the go-ahead card when one is waiting,
/// a dividing line that runs the full width, then the slash commands and attached images when
/// there are any, the text field, and its line of key hints. Drawn in the system's own styling,
/// with nothing from the theme system. See `planning/menu-bar-popover.md`.
struct ChatSurfaceView: View {
    @Bindable var model: ChatSurfaceModel
    let container: Container

    /// Where the content is drawn. The header's button breaks the popover out, and docks the
    /// window back.
    enum Container: Equatable {
        case popover
        case window
    }

    /// The popover's first size. It never grows or shrinks with the conversation, only when
    /// the owner drags its edge. See `ChatSurfaceSize`.
    static let popoverSize = ChatSurfaceSize.standard
    /// The smallest the popover and the broken out window go.
    static let windowMinimumSize = ChatSurfaceSize.minimum

    var body: some View {
        Group {
            if let session = model.session {
                ChatSurfaceContent(session: session, model: model, container: container)
                    // Another agent's chat starts its own scroll position and focus.
                    .id(model.agentID)
            } else {
                Text("No agent")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ChatSurfaceContent: View {
    @Bindable var session: AgentSession
    @Bindable var model: ChatSurfaceModel
    let container: ChatSurfaceView.Container
    /// The reference time for the thread's time labels, refreshed each time the surface shows.
    @State private var now = Date()

    var body: some View {
        VStack(spacing: 0) {
            ChatSurfaceHeader(session: session, model: model, container: container)
            Divider()
            NativeThread(session: session, now: now, openCalls: $model.openCalls, startsAtTop: model.previewStartsAtTop)
            if let request = session.pendingConfirmation {
                NativeGoAheadCard(request: request, session: session)
                    .padding(.horizontal, NativeThreadMetrics.threadMargin)
                    .padding(.bottom, 10)
            }
            // Where the thread stops scrolling is never in doubt: a line across the full width,
            // in every state.
            Divider()
            ChatSurfaceComposer(
                session: session, model: model,
                placeholder: "Message \(session.chatTitle?.name ?? AppName.display())",
                recipient: session.chatTitle?.name ?? AppName.display())
        }
        .environment(\.pendingGoAhead, session.pendingConfirmation)
        .environment(\.imageData) { [session] in session.imageData(for: $0) }
        .onDrop(of: [.fileURL, .image], isTargeted: nil) { providers in
            ImageDrop.attach(providers, to: session)
        }
        .onChange(of: session.focusRequest, initial: true) { now = Date() }
    }
}

/// Everything under the thread's bottom line: the slash commands and attached images when there
/// are any, the text field, and its line of key hints. The chat surface and the incognito window
/// both draw it. With the "Open apps from the chat's field" switch on, the draft completes to an
/// app's name, and Return opens the app. See `ChatFieldAppOpening.swift`.
struct ChatSurfaceComposer: View {
    @Bindable var session: AgentSession
    @Bindable var model: ChatSurfaceModel
    let placeholder: String
    /// Who a message goes to, for what VoiceOver says when Return would open an app instead.
    let recipient: String
    /// Changes whenever the text field should take keyboard focus.
    @State private var focusRequest = 0
    /// Read here so the key hints redraw when the switch changes in Settings.
    @AppStorage(HarnessBehavior.recallEarlierMessages.key) private var recallSwitch = HarnessBehavior.recallEarlierMessages.defaultValue
    /// Read here so the field stops or starts matching apps when the switch changes.
    @AppStorage(Experiment.openAppsFromChatField.key) private var opensApps = Experiment.openAppsFromChatField.defaultValue

    var body: some View {
        VStack(spacing: 0) {
            NativeCommandList(session: session)
            NativeAttachmentRow(session: session)
            fieldBox
                .padding(.horizontal, NativeThreadMetrics.threadMargin)
                .padding(.top, 10)
            hints
        }
        .onChange(of: session.focusRequest, initial: true) { focusRequest += 1 }
        .onChange(of: session.isRunning) { _, running in
            if !running { focusRequest += 1 }
        }
        .onChange(of: session.draft) { _, draft in model.draftChanged(draft) }
        .onChange(of: appMatch?.application.path) { _, _ in
            // VoiceOver hears what Return will do whenever that changes.
            NSAccessibility.post(
                element: NSApp as Any, notification: .announcementRequested,
                userInfo: [
                    .announcement: ChatSurfaceModel.announcement(for: appMatch, agentName: recipient),
                    .priority: NSAccessibilityPriorityLevel.high.rawValue,
                ])
        }
    }

    /// The app Return opens for the draft now, if any.
    private var appMatch: ChatFieldAppMatch? { model.appMatch(for: session, isOn: opensAppsNow) }

    /// Whether the field matches apps: the switch, or a preview's stand-in for it.
    private var opensAppsNow: Bool { model.previewOpensApps ?? opensApps }

    // MARK: The field

    /// The text field in a rounded box: one icon at its left, and the text. Nothing else goes
    /// in it.
    private var fieldBox: some View {
        HStack(alignment: .top, spacing: 8) {
            fieldMark
                .frame(width: 12, height: 12)
                .frame(height: ChatSurfaceField.metrics.rowHeight)
                .accessibilityHidden(true)
            field
        }
        .padding(.horizontal, 10)
        .background(ChatSurfaceField.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
    }

    /// The app's mark, in the system's accent color. While the draft completes to an app, that
    /// app's icon takes its place, in the same 12 point room, so nothing moves. It is drawn at 16
    /// points over that room, since an app icon's art stops short of its edges, so it looks the
    /// triangle's size.
    private var fieldMark: some View {
        Color.clear.overlay {
            if let match = appMatch {
                Image(nsImage: ChatSurfaceModel.fieldIcon(for: match.application))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 16, height: 16)
            } else {
                LogoTriangle()
                    .fill(Color.accentColor)
            }
        }
    }

    private var field: some View {
        // The app's own text field, for its keys: Return sends, Up recalls, Tab completes a
        // command, Control-C and Delete twice when they are on. It reads its colors from
        // `\.panelPalette`, which nothing here sets, so it gets the default: the system's label
        // colors and its accent.
        InputField(
            text: $session.draft,
            placeholder: placeholder,
            focusRequest: focusRequest,
            onSubmit: {
                if let match = appMatch { model.open(match, in: session) } else { session.submit() }
            },
            onCancel: {
                if !model.dismissCompletion(for: session, isOn: opensAppsNow) { model.escape() }
            },
            onSubmitToAgent: session.submitToAgent,
            onChoose: session.chooseInFooter(by:),
            onComplete: { model.acceptCompletion(for: session, isOn: opensAppsNow) || session.completeHint() },
            onAcceptCompletion: { model.acceptCompletion(for: session, isOn: opensAppsNow) },
            onRecall: session.recallMessage(by:),
            onInterrupt: session.interrupt,
            onDoubleDelete: session.startNewEpisodeFromKeys,
            inlineCompletion: appMatch.map { InlineCompletion(rest: $0.rest) } ?? session.inlineCompletion,
            metrics: ChatSurfaceField.metrics,
            onAttachImages: { sources in
                session.attach(sources)
                return true
            })
            .overlay(alignment: .topLeading) {
                if session.draft.isEmpty {
                    Text(placeholder)
                        .font(.body)
                        .foregroundStyle(.tertiary)
                        .padding(.top, ChatSurfaceField.metrics.verticalInset)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }

    /// What the keys do now, in one quiet line under the field. It is always there, so the
    /// field never moves when it changes.
    private var hints: some View {
        _ = recallSwitch
        let state = appMatch.map { InputFooterContent.State.appCompletion(name: $0.application.name) } ?? session.footerState
        let content = InputFooterContent.make(
            state, recallsMessages: HarnessBehavior.recallEarlierMessages.isOn(session.preferences))
        return HStack(spacing: 12) {
            ForEach(Array(content.leading.enumerated()), id: \.offset) { _, hint in
                Text(verbatim: hint.text).lineLimit(1).fixedSize()
            }
            Spacer(minLength: 8)
            if let trailing = content.trailing {
                Text(verbatim: trailing.text).lineLimit(1).truncationMode(.tail)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, NativeThreadMetrics.threadMargin + 2)
        .frame(height: 28)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.spoken)
    }
}

/// The text field's font and line height: the system's body text. And its fill.
enum ChatSurfaceField {
    static let metrics = InputFieldMetrics(font: .systemFont(ofSize: NSFont.systemFontSize), rowHeight: 30)

    /// How strongly the field's box is filled with the text background color: partly, so the
    /// popover's material shows through, and not a black slab on it in dark mode. The text
    /// background is white in light mode and near black in dark mode, so the tint always
    /// pushes away from the text's color, toward contrast, whatever is behind the popover. The
    /// system's faint fills (`quaternarySystemFill` and the like) are gray at either
    /// appearance, so over a bright wallpaper behind a dark popover they would let the field
    /// go light under light text. At 0.6 the field still leads over anything behind it. Below
    /// about half, a bright wallpaper starts to show through a dark popover's field enough to
    /// gray its text. In the broken-out window, on the opaque window background, the same fill
    /// reads as a field: a little lighter than the window in light mode, darker in dark mode,
    /// with its outline.
    static let fillStrength = 0.6

    static var fill: Color { Color(nsColor: .textBackgroundColor).opacity(fillStrength) }
}

// MARK: - The header

/// The agent's name with its subtitle beside it in the secondary color, and at the right the
/// button that breaks out or docks, and a menu of what else there is to do. With more than one
/// agent, the name is a menu of the agents, each with its unread count.
struct ChatSurfaceHeader: View {
    let session: AgentSession
    let model: ChatSurfaceModel
    let container: ChatSurfaceView.Container

    static let height: CGFloat = 44

    var body: some View {
        HStack(spacing: 6) {
            agentMenu
                .layoutPriority(1)
            Spacer(minLength: 8)
            DevelopmentMark()
                .padding(.trailing, 4)
            shapeButton
            moreMenu
        }
        .padding(.leading, NativeThreadMetrics.threadMargin + 2)
        .padding(.trailing, NativeThreadMetrics.threadMargin - 2)
        .frame(height: Self.height)
    }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: session.chatTitle?.name ?? AppName.display())
                .font(.headline)
                .lineLimit(1)
            if let subtitle = session.chatTitle?.subtitle, !subtitle.isEmpty {
                Text(verbatim: subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    @ViewBuilder private var agentMenu: some View {
        let _ = model.agentsVersion
        let agents = model.agents()
        if agents.count > 1 {
            Menu {
                ForEach(agents) { agent in
                    Button {
                        model.choose(agent.id)
                    } label: {
                        if agent.id == model.agentID {
                            Label(agent.name, systemImage: "checkmark")
                        } else {
                            Text(verbatim: agent.name)
                        }
                    }
                    .badge(agent.unread)
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    title
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    // Unread replies in the other agents, so they are not missed behind the menu.
                    let others = agents.filter { $0.id != model.agentID }.map(\.unread).reduce(0, +)
                    if others > 0 {
                        Text(verbatim: "\(others)")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color(nsColor: .controlAccentColor), in: Capsule())
                            .accessibilityLabel("\(others) unread in other agents")
                    }
                }
                .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize(horizontal: false, vertical: true)
            .help("Show another agent's chat")
            .accessibilityLabel("Agent: \(session.chatTitle?.name ?? "")")
        } else {
            title
        }
    }

    private var shapeButton: some View {
        let breaksOut = container == .popover
        let label = breaksOut ? "Open in a Window" : "Put Back in the Menu Bar"
        return Button(action: model.toggleShape) {
            Image(systemName: breaksOut ? "macwindow" : "menubar.arrow.up.rectangle")
                .font(.system(size: 14))
                .frame(width: 26, height: 26)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }

    private var moreMenu: some View {
        Menu {
            Button("New Episode") { session.perform(.new) }
                .disabled(session.isRunning)
            if let name = session.chatTitle?.name, session.showAbout != nil {
                Button("About \(name)") { session.showAbout?() }
            }
            Button("Open Incognito Window") { session.openIncognito?() }
            // Only in the window. A popover closes on a click outside it, so there is nothing
            // to keep on top, and the item is left out there rather than greyed.
            if ChatSurfaceWindowLevel.offersKeepOnTop(in: container == .window ? .brokenOut : .docked) {
                Divider()
                Toggle("Keep on Top", isOn: Binding(get: { model.keepsOnTop }, set: { model.setKeepsOnTop($0) }))
            }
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

// MARK: - The thread

/// The line an empty thread shows, the only thing a thread ever says about itself.
enum FreshStartHint {
    static let thread = "Everything you ask stays in this one thread."
    static let incognito = "This window opens apps and answers questions, and keeps nothing."
}

/// The whole thread, oldest at the top, in plain order: a new episode is the next thing in it,
/// under its date line, with no page of its own. It opens at the latest row and follows new
/// rows while the owner is at the bottom.
struct NativeThread: View {
    let session: AgentSession
    let now: Date
    @Binding var openCalls: Set<String>
    let startsAtTop: Bool
    @State private var position: ScrollPosition
    @State private var followsLatest: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(session: AgentSession, now: Date, openCalls: Binding<Set<String>>, startsAtTop: Bool = false) {
        self.session = session
        self.now = now
        _openCalls = openCalls
        self.startsAtTop = startsAtTop
        _position = State(initialValue: ScrollPosition(edge: startsAtTop ? .top : .bottom))
        _followsLatest = State(initialValue: !startsAtTop)
    }

    static let topPadding: CGFloat = 8
    static let bottomPadding: CGFloat = 14
    private static let bottomTolerance: CGFloat = 24

    private struct Metrics: Equatable {
        var visibleBottom: CGFloat
        var contentHeight: CGFloat
        var containerHeight: CGFloat
    }

    var body: some View {
        let transcript = session.transcript
        let rows = transcript.rows
        let isEmptyThread = rows.allSatisfy(\.isEpisodeStart) && session.streamingText.isEmpty
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows.indices, id: \.self) { index in
                    row(index, in: rows)
                }
                // Only a thread with nothing in it says anything about itself.
                if isEmptyThread, !session.isRunning {
                    Text(verbatim: session.isIncognito ? FreshStartHint.incognito : FreshStartHint.thread)
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, rows.isEmpty ? 0 : NativeThreadMetrics.spacing(.belowEpisode))
                }
                if !session.streamingText.isEmpty {
                    NativeReply(text: session.streamingText, streaming: true)
                        .padding(.top, NativeThreadMetrics.spacing(TranscriptRow.gap(
                            after: rows.last, before: TranscriptRow(id: "streaming", kind: .assistant("")))))
                }
                if session.isRunning {
                    NativeWorkingRow(stop: session.stop)
                        .padding(.top, NativeThreadMetrics.spacing(.regular))
                }
                if !session.queue.isEmpty {
                    NativeQueuedMessages(session: session)
                        .padding(.top, NativeThreadMetrics.spacing(.regular))
                }
            }
            .padding(.horizontal, NativeThreadMetrics.threadMargin)
            .padding(.top, Self.topPadding)
            .padding(.bottom, Self.bottomPadding)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(startsAtTop ? .top : .bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .alignment)
        .onScrollGeometryChange(for: Metrics.self) { geometry in
            Metrics(
                visibleBottom: geometry.visibleRect.maxY,
                contentHeight: geometry.contentSize.height,
                containerHeight: geometry.containerSize.height)
        } action: { old, new in
            if old.contentHeight != new.contentHeight || old.containerHeight != new.containerHeight {
                if followsLatest { position.scrollTo(edge: .bottom) }
            } else if old.visibleBottom != new.visibleBottom {
                followsLatest = new.contentHeight - new.visibleBottom <= Self.bottomTolerance
            }
        }
        .onChange(of: session.focusRequest) { jumpToLatest(animated: false) }
        .onChange(of: rows.count) {
            if rows.last?.isUser == true { jumpToLatest(animated: false) }
        }
        .onChange(of: transcript.currentEpisodeStartRow) { jumpToLatest(animated: false) }
        .overlay(alignment: .bottomTrailing) {
            if !followsLatest {
                Button {
                    jumpToLatest(animated: true)
                } label: {
                    Image(systemName: "arrow.down")
                }
                .buttonBorderShape(.circle)
                .help("Jump to the latest")
                .accessibilityLabel("Jump to the latest")
                .padding(12)
            }
        }
    }

    private func row(_ index: Int, in rows: [TranscriptRow]) -> some View {
        let row = rows[index]
        return NativeRowView(row: row, now: now, session: session, openCalls: $openCalls)
            .padding(.top, NativeThreadMetrics.spacing(TranscriptRow.gap(after: index > 0 ? rows[index - 1] : nil, before: row)))
    }

    private func jumpToLatest(animated: Bool) {
        followsLatest = true
        if animated && !reduceMotion {
            withAnimation(.smooth(duration: 0.3)) { position.scrollTo(edge: .bottom) }
        } else {
            position.scrollTo(edge: .bottom)
        }
    }
}

// MARK: - The go-ahead card

/// The go-ahead card: the question, what would run, then the answers as system buttons, with
/// Allow Once the default. A command keeps to three lines in a monospaced box, and a longer one
/// offers the whole script in a window of its own.
struct NativeGoAheadCard: View {
    let request: ConfirmationRequest
    let session: AgentSession

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: request.prompt)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                requestBody
                if let note = request.alwaysNote {
                    Text(verbatim: note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // From the strongest no to the plainest yes. Return allows once and Escape denies.
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button(request.declineTitle) { session.resolveConfirmation(.deny) }
                        .keyboardShortcut(.cancelAction)
                    if request.offersAlways {
                        Button(ConfirmationRequest.alwaysDenyTitle) { session.resolveConfirmation(.alwaysDeny) }
                        Button(ConfirmationRequest.alwaysAllowTitle) { session.resolveConfirmation(.alwaysAllow) }
                    }
                    Button(request.approveTitle) { session.resolveConfirmation(.allowOnce) }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(4)
        }
    }

    @ViewBuilder private var requestBody: some View {
        switch request.body {
        case .command(let command):
            commandBox(command)
        case .changes(let changes):
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(changes.prefix(6).enumerated()), id: \.offset) { _, change in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: change.action.rawValue)
                            .frame(minWidth: 48, alignment: .leading)
                        Text(verbatim: change.subject)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                if changes.count > 6 {
                    Text(verbatim: "\(changes.count - 6) more")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
        case .item(let name, let detail):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: name)
                if let detail {
                    Text(verbatim: detail).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .font(.callout)
        case .toolCall(let server, let tool, let arguments):
            let names = request.toolCallDisplayNames(server: server, tool: tool)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: names.tool)
                    Text(verbatim: "on \(names.server)").foregroundStyle(.secondary)
                }
                .font(.callout)
                commandBox(arguments)
            }
        case .setting(let change, let notes):
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: change)
                ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                    Text(verbatim: note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.callout)
        }
    }

    /// At most three lines, each cut at the box's edge, with how many more there are and Show
    /// All for the rest.
    private func commandBox(_ text: String) -> some View {
        let preview = GoAheadScriptPreview(text)
        let shown = Array(preview.lines.prefix(GoAheadScriptPreview.shownLines))
        let hidden = max(0, preview.lines.count - shown.count) + (preview.faded == nil ? 0 : 1) + preview.remaining
        return VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line.isEmpty ? " " : line)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .font(.system(.callout, design: .monospaced))
            .textSelection(.enabled)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .quaternarySystemFill), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            if hidden > 0 || preview.offersWindow {
                HStack(spacing: 8) {
                    if hidden > 0 {
                        Text(verbatim: hidden == 1 ? "1 more line" : "\(hidden) more lines")
                            .foregroundStyle(.secondary)
                    }
                    if case .command(let command) = request.body {
                        Button("Show All") {
                            GoAheadScriptWindow.show(request: request, command: command, session: session)
                        }
                        .buttonStyle(.link)
                    }
                }
                .font(.caption)
            }
        }
    }
}

// MARK: - Above the field

/// The slash commands for the draft, listed directly above the field, the chosen one
/// highlighted with the system's selection color. A click runs or completes it, as Return does.
struct NativeCommandList: View {
    let session: AgentSession

    static let rowHeight: CGFloat = 24
    static let visibleRows = 6

    var body: some View {
        let rows = session.suggestionRows
        if case .command = rows.first {
            let highlighted = session.highlightedRowIndex
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                            if case .command(let item) = row {
                                Button { session.activateSuggestionRow(index) } label: {
                                    HStack(spacing: 10) {
                                        Text(verbatim: item.name)
                                            .font(.system(.body, design: .monospaced))
                                        Text(verbatim: item.summary())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 8)
                                    .frame(height: Self.rowHeight)
                                    .background(
                                        index == highlighted ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor) : .clear,
                                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .id(index)
                                .accessibilityAddTraits(index == highlighted ? .isSelected : [])
                            }
                        }
                    }
                }
                .frame(height: CGFloat(min(rows.count, Self.visibleRows)) * Self.rowHeight)
                .onChange(of: highlighted) { proxy.scrollTo(highlighted) }
            }
            .padding(.horizontal, NativeThreadMetrics.threadMargin)
            .padding(.top, 8)
        }
    }
}

/// The images attached to the next message, as thumbnails above the field, each with a
/// control to remove it, and a line that says why an image was left out.
struct NativeAttachmentRow: View {
    let session: AgentSession

    var body: some View {
        if !session.attachments.isEmpty || session.attachmentNotice != nil {
            VStack(alignment: .leading, spacing: 6) {
                if !session.attachments.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(session.attachments, id: \.id) { image in
                            NativeThumbnail(attachment: image.attachment, size: 44)
                                .environment(\.imageData) { $0.id == image.id ? image.data : nil }
                                .overlay(alignment: .topTrailing) {
                                    Button { session.removeAttachment(image.id) } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .symbolRenderingMode(.hierarchical)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Remove this image")
                                    .offset(x: 5, y: -5)
                                    .accessibilityLabel("Remove image")
                                }
                                .padding(.top, 5)
                                .padding(.trailing, 5)
                        }
                        Spacer(minLength: 0)
                    }
                }
                if let notice = session.attachmentNotice {
                    Text(verbatim: notice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, NativeThreadMetrics.threadMargin)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
