import AppKit
import MacOSAgentCore
import SwiftUI

// The thread as the chat surface draws it: the
// same `Transcript` rows the incognito window draws, in the system's own styling. Nothing here reads the
// theme system (`ThemeModel`, `PanelTheme`, `panelPalette`, "Use glass", or the message
// layout). Fonts are the system's text styles, colors are its semantic ones, and controls are
// its own. See `planning/menu-bar-popover.md`, "What is in it" and "The styling".
//
// Every message starts its text at one left edge: the owner's inside a tinted box, the agent's
// replies with no box, and the tool calls' marks, all at `NativeThreadMetrics.textInset` from
// the thread's edge.

/// Sizes the native thread shares, so every row starts its text at the same left edge.
enum NativeThreadMetrics {
    /// From the thread's edge to the text of every row: inside the owner's box, a reply, a tool
    /// call's mark.
    static let textInset: CGFloat = 10
    /// Above and below the text in the owner's box.
    static let boxVerticalPadding: CGFloat = 7
    static let boxCornerRadius: CGFloat = 8
    /// The thread's own margin, from the surface's edge to a box's edge.
    static let threadMargin: CGFloat = 12
    /// The column a tool call's mark sits in, before its text.
    static let markColumn: CGFloat = 18
    /// The working row's height, kept whether Stop shows or not.
    static let workingRowHeight: CGFloat = 22

    /// The room above a row, by the kind of break. Rows of one exchange sit close, exchanges
    /// sit apart, and an episode's date line a little further, so it still reads as a break.
    static func spacing(_ gap: TranscriptRow.Gap) -> CGFloat {
        switch gap {
        case .none: 0
        case .tight: 2
        case .betweenLines: 6
        case .regular: 10
        case .exchange: 24
        case .episode: 32
        case .belowEpisode: 18
        }
    }
}

/// The faint accent tint of the owner's messages. The system's accent, as the owner picked it
/// in System Settings, which stays in color while the app is in the background.
private var ownerTint: Color { Color(nsColor: .controlAccentColor).opacity(0.14) }

/// One row of the thread.
struct NativeRowView: View {
    let row: TranscriptRow
    let now: Date
    let session: AgentSession
    /// The tool calls opened in place, by call id.
    @Binding var openCalls: Set<String>

    var body: some View {
        switch row.kind {
        case .episodeStart(let date):
            NativeEpisodeSeparator(date: date, now: now)
        case .user(let text, let date, let showsTime):
            NativeOwnerMessage(text: text, date: date, showsTime: showsTime, now: now, images: row.images)
        case .assistant(let text):
            NativeReply(text: text)
        case .tool(let command, let status, let output):
            NativeToolLine(
                callID: row.id, summary: command, lead: session.transcript.summaryLead(row.id),
                state: ToolCallState(status: status, output: output), output: output,
                call: { session.transcript.toolCall(row.id) },
                isOpen: openCalls.contains(row.id),
                toggle: {
                    if openCalls.contains(row.id) { openCalls.remove(row.id) } else { openCalls.insert(row.id) }
                })
        case .notice(let text):
            NativeStatusLine(text: text, isError: false)
        case .error(let text):
            NativeStatusLine(text: text, isError: true)
        case .line(let line):
            // A chat shows nothing for what the owner did without a message. Should a line
            // reach here, it is one quiet line.
            Text(verbatim: line.spokenText)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.leading, NativeThreadMetrics.textInset)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Messages

/// What the owner typed: across the full width, its text at the left, in a box with a faint
/// tint of the accent color. A time label sits above the first message of a stretch.
struct NativeOwnerMessage: View {
    let text: String
    let date: Date
    let showsTime: Bool
    let now: Date
    var images: [ImageAttachment] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsTime {
                Text(TranscriptTimeLabel.text(for: date, now: now))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, NativeThreadMetrics.textInset)
            }
            if !images.isEmpty {
                NativeMessageImages(images: images)
            }
            if !text.isEmpty {
                Text(verbatim: text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, NativeThreadMetrics.textInset)
                    .padding(.vertical, NativeThreadMetrics.boxVerticalPadding)
                    .background(ownerTint, in: RoundedRectangle(cornerRadius: NativeThreadMetrics.boxCornerRadius, style: .continuous))
                    .help(TranscriptTimeLabel.fullText(for: date))
                    .contextMenu { MessageMenu(source: text, plainText: nil) }
                    .accessibilityAction(named: "Copy") { MessageActions.copy(text) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What the agent said, as Markdown: plain text with no box, starting at the same left edge as
/// the text in the owner's messages. While it streams it is parsed with its unfinished end
/// completed, so it keeps its shape as the rest arrives.
struct NativeReply: View {
    let text: String
    var streaming = false

    var body: some View {
        let document = MarkdownCache.document(for: text, streaming: streaming)
        NativeMarkdown(document: document)
            .padding(.horizontal, NativeThreadMetrics.textInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contextMenu { MessageMenu(source: text, plainText: document.plainText) }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: "Copy as Markdown") { MessageActions.copy(text) }
            .accessibilityAction(named: "Copy as plain text") { MessageActions.copy(document.plainText) }
    }
}

/// The images sent with one of the owner's messages, as thumbnails at the left. A click shows
/// one larger in a popover beside it.
struct NativeMessageImages: View {
    let images: [ImageAttachment]
    static let size: CGFloat = 72

    var body: some View {
        HStack(spacing: 6) {
            ForEach(images, id: \.self) { image in
                NativeMessageImage(image: image)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct NativeMessageImage: View {
    let image: ImageAttachment
    @State private var showsLarger = false
    @Environment(\.imageData) private var imageData

    var body: some View {
        Button { showsLarger = true } label: {
            NativeThumbnail(attachment: image, size: NativeMessageImages.size)
        }
        .buttonStyle(.plain)
        .help("Show this image larger")
        .accessibilityLabel(ImageThumbnails.spokenText(image))
        .popover(isPresented: $showsLarger, arrowEdge: .trailing) {
            if let data = imageData(image), let full = ImageThumbnails.fullImage(data: data) {
                Image(nsImage: full)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 480, maxHeight: 480)
                    .padding(8)
            } else {
                Text("This image is no longer on this Mac.")
                    .foregroundStyle(.secondary)
                    .padding(20)
            }
        }
    }
}

/// One image as a small square, filled edge to edge, with rounded corners and a hairline edge
/// in the separator color. An image whose bytes are gone shows a symbol that says so.
struct NativeThumbnail: View {
    let attachment: ImageAttachment
    var size: CGFloat = 48
    @Environment(\.imageData) private var imageData

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Group {
            if let image = ImageThumbnails.image(for: attachment, points: size, data: { imageData(attachment) }) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    shape.fill(Color(nsColor: .quaternarySystemFill))
                    Image(systemName: "photo.badge.exclamationmark")
                        .foregroundStyle(.secondary)
                }
                .help("This image is no longer on this Mac.")
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
    }
}

// MARK: - Tool calls

/// A tool call: one line, set smaller and in the secondary color. A mark at the left turns
/// while the call runs and says so when it failed, then the tool's name, then the short
/// description of the call, cut at the end of the line. A click opens its input and output in
/// place, under the line, and a second click closes them.
struct NativeToolLine: View {
    let callID: String
    /// The tool's one-line summary of the call. Empty while the model is still writing it.
    let summary: String
    var lead: String?
    let state: ToolCallState
    let output: String?
    /// Everything known about the call, read only when it is opened.
    let call: () -> InspectedToolCall?
    let isOpen: Bool
    let toggle: () -> Void
    @Environment(\.pendingGoAhead) private var pendingGoAhead

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: toggle) {
                HStack(alignment: .center, spacing: 0) {
                    mark
                        .frame(width: NativeThreadMetrics.markColumn, alignment: .leading)
                    summaryText
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.callout)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(helpText)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summary.isEmpty ? "Preparing a command" : ToolSignal.cleanSummary(summary))
            .accessibilityValue(state.accessibilityText(pendingGoAhead: pendingGoAhead, callID: callID))
            .accessibilityHint(isOpen ? "Hides the call's input and output" : "Shows the call's input and output")
            .contextMenu {
                if !summary.isEmpty {
                    Button("Copy Command") { MessageActions.copy(call()?.command ?? summary) }
                }
                if let output {
                    Button("Copy Output") { MessageActions.copy(output) }
                }
            }
            if isOpen, let call = call() {
                NativeToolDetails(call: call)
                    .padding(.leading, NativeThreadMetrics.markColumn)
            }
        }
        .padding(.leading, NativeThreadMetrics.textInset)
    }

    private var helpText: String {
        if let branch = state.branchText(pendingGoAhead: pendingGoAhead, callID: callID), case .failed = state {
            return "Failed: \(branch)"
        }
        return isOpen ? "Hide the input and output" : "Show the input and output"
    }

    /// Turns while the call is written or runs. A failed call's mark is the system red.
    @ViewBuilder private var mark: some View {
        switch state {
        case .preparing, .running:
            ProgressView()
                .controlSize(.mini)
                .accessibilityHidden(true)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .accessibilityHidden(true)
        case .waitingForConfirmation:
            Image(systemName: "hand.raised.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        case .declined, .stopped:
            Image(systemName: "minus.circle")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        case .succeeded:
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var summaryText: some View {
        if summary.isEmpty {
            Text("Preparing a command…").foregroundStyle(.tertiary)
        } else if state == .declined || state == .stopped {
            // It never ran, so it reads as struck out.
            Text(verbatim: ToolSignal.cleanSummary(summary)).strikethrough().foregroundStyle(.tertiary)
        } else {
            // The tool's name in the secondary color, and what it acted on a rank below.
            ToolSignal.summary(summary, lead: lead).reduce(Text(verbatim: "")) { text, segment in
                Text("\(text)\(Text(verbatim: segment.text).foregroundStyle(segment.tone == .text ? HierarchicalShapeStyle.secondary : .tertiary))")
            }
        }
    }
}

/// A tool call's input and output, opened in place under its line: each under a small label,
/// in the system's monospaced face, on a faint fill. Long output scrolls within the box.
struct NativeToolDetails: View {
    let call: InspectedToolCall

    static let outputHeight: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            section("Input", text: inputText)
            if let output = outputText {
                VStack(alignment: .leading, spacing: 3) {
                    label("Output")
                    ViewThatFits(in: .vertical) {
                        code(output)
                        ScrollView { code(output) }
                            .frame(height: Self.outputHeight)
                    }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .quaternarySystemFill), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    /// The command for a shell call, broken at its pipes, or each argument as `name: value`.
    private var inputText: String {
        if let command = call.command {
            return (ToolCallInput.commandLines(command) ?? [command]).joined(separator: "\n")
        }
        if let arguments = call.arguments, let fields = ToolCallInput.fields(arguments) {
            if fields.isEmpty { return "No arguments" }
            return fields.map { field in
                switch field.value {
                case .text(let text): "\(field.name): \(text)"
                case .literal(let text): "\(field.name): \(text)"
                case .structured(let node): "\(field.name): \(node.prettyText())"
                case .records(let records):
                    "\(field.name):\n" + records.map { record in
                        "  " + record.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
                    }.joined(separator: "\n")
                }
            }.joined(separator: "\n")
        }
        return call.arguments ?? (call.summary.isEmpty ? "The model is still writing the call." : call.summary)
    }

    /// The output without the notes the shell tool appends, or what the call is doing while it
    /// has none.
    private var outputText: String? {
        guard let output = call.output else {
            return call.status == .waitingForGoAhead ? nil : "Running…"
        }
        let body = call.trailer.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.isEmpty { return call.status == .failed ? ToolSignal.failureSummary(output) : "No output" }
        return body
    }

    private func section(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            label(title)
            code(text)
        }
    }

    private func label(_ title: String) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func code(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(.primary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Other rows

/// The line between episodes: the date and time the episode started, between two hairlines.
struct NativeEpisodeSeparator: View {
    let date: Date
    let now: Date

    var body: some View {
        HStack(spacing: 10) {
            hairline
            Text(TranscriptTimeLabel.episodeText(for: date, now: now))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize()
            hairline
        }
        .padding(.vertical, 12)
        .help(TranscriptTimeLabel.fullText(for: date))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Episode started \(TranscriptTimeLabel.fullText(for: date))")
        .accessibilityAddTraits(.isHeader)
    }

    private var hairline: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 1)
            .frame(maxWidth: .infinity)
    }
}

/// A line the app adds itself: "Stopped.", or an error, which has the system red's mark.
struct NativeStatusLine: View {
    let text: String
    let isError: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if isError {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(width: NativeThreadMetrics.markColumn, alignment: .leading)
                    .accessibilityHidden(true)
            }
            Text(verbatim: text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, NativeThreadMetrics.textInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isError ? "Error: \(text)" : text)
    }
}

/// The last row of the thread while a task runs: a small system progress mark, "Working…",
/// and Stop.
struct NativeWorkingRow: View {
    let stop: () -> Void

    static let title = "Working…"
    static let spokenTitle = "Working"
    static let stopTitle = "Stop"
    static let stopHelp = "Stop the task (Command-Period)"

    var body: some View {
        // The progress mark in the tool calls' mark column, so "Working…" starts where their
        // text does.
        HStack(spacing: 0) {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.8, anchor: .leading)
                .frame(width: NativeThreadMetrics.markColumn, alignment: .leading)
            Text(verbatim: Self.title)
                .foregroundStyle(.secondary)
            Button(Self.stopTitle, action: stop)
                .controlSize(.small)
                .help(Self.stopHelp)
                .padding(.leading, 10)
            Spacer(minLength: 0)
        }
        .font(.callout)
        .frame(height: NativeThreadMetrics.workingRowHeight)
        .padding(.leading, NativeThreadMetrics.textInset)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.spokenTitle)
        .accessibilityAction(named: Self.stopTitle, stop)
    }
}

/// The messages waiting for the turn after the running one: each the owner's box, faded, with
/// "Queued" and Edit and Remove under it. A paused queue says why, with Send Next and Clear.
struct NativeQueuedMessages: View {
    let session: AgentSession

    var body: some View {
        let queue = session.queue
        VStack(alignment: .leading, spacing: 10) {
            if let reason = queue.pauseReason {
                HStack(spacing: 8) {
                    Text(verbatim: reason == .stopped
                         ? "Queue paused because the task was stopped."
                         : "Queue paused because the task ended with an error.")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Send Next", action: session.resumeQueue)
                        .disabled(session.isRunning)
                    Button("Clear", action: session.clearQueue)
                }
                .font(.callout)
                .controlSize(.small)
                .padding(.leading, NativeThreadMetrics.textInset)
            }
            ForEach(Array(queue.items.enumerated()), id: \.element.id) { index, item in
                let canEdit = session.draft.isEmpty && session.attachments.isEmpty
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: item.shownText)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, NativeThreadMetrics.textInset)
                        .padding(.vertical, NativeThreadMetrics.boxVerticalPadding)
                        .background(ownerTint.opacity(0.6), in: RoundedRectangle(cornerRadius: NativeThreadMetrics.boxCornerRadius, style: .continuous))
                    HStack(spacing: 8) {
                        Text("Queued").foregroundStyle(.tertiary)
                        Button("Edit") { session.editQueued(item.id) }
                            .disabled(!canEdit)
                            .help(canEdit ? "Take this message back into the field to edit it" : "Empty the field first to edit this message")
                        Button("Remove") { session.removeQueued(item.id) }
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                    .padding(.leading, NativeThreadMetrics.textInset)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Queued message \(index + 1), not sent yet")
            }
        }
    }
}

// MARK: - Markdown

/// A reply's Markdown in the system's text styles: each block a selectable `Text`, code in the
/// system's monospaced face on a faint fill, and rules in the separator color.
struct NativeMarkdown: View {
    let document: MarkdownDocument

    var body: some View {
        NativeMarkdownBlocks(blocks: document.blocks, depth: 0)
    }
}

private struct NativeMarkdownBlocks: View {
    let blocks: [MarkdownBlock]
    let depth: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                NativeMarkdownBlock(block: block, depth: depth)
            }
        }
    }
}

private struct NativeMarkdownBlock: View {
    let block: MarkdownBlock
    let depth: Int

    var body: some View {
        switch block {
        case .paragraph(let text):
            selectable(text)
        case .heading(let level, let text):
            selectable(text)
                .font(level <= 1 ? .title3 : .headline)
                .padding(.top, level <= 2 ? 2 : 0)
                .accessibilityAddTraits(.isHeader)
        case .codeBlock(let language, let code):
            NativeCodeBlock(language: language, code: code)
        case .blockQuote(let inner):
            NativeMarkdownBlocks(blocks: inner, depth: depth)
                .foregroundStyle(.secondary)
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 2)
                }
        case .list(let list):
            NativeMarkdownList(list: list, depth: depth)
        case .table(let table):
            NativeMarkdownTable(table: table)
        case .thematicBreak:
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .accessibilityHidden(true)
        }
    }

    private func selectable(_ text: AttributedString) -> some View {
        Text(text)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct NativeMarkdownList: View {
    let list: MarkdownList
    let depth: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(list.items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    marker(for: item)
                        .frame(minWidth: list.isOrdered ? 18 : 10, alignment: .trailing)
                    NativeMarkdownBlocks(blocks: item.blocks, depth: depth + 1)
                }
            }
        }
    }

    @ViewBuilder private func marker(for item: MarkdownListItem) -> some View {
        if let task = item.task {
            Image(systemName: task == .done ? "checkmark.square" : "square")
                .foregroundStyle(.secondary)
                .accessibilityLabel(task == .done ? "Done" : "Not done")
        } else if list.isOrdered {
            Text(verbatim: "\(item.ordinal).")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        } else {
            Text(verbatim: depth.isMultiple(of: 2) ? "•" : "◦")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }
}

/// A fenced code block on a faint fill, its language above it in the secondary color. Its
/// lines keep their shape and scroll sideways when wider than the reply.
private struct NativeCodeBlock: View {
    let language: String?
    let code: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let language, !language.isEmpty {
                Text(verbatim: language)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                codeText
                ScrollView(.horizontal) { codeText.padding(.bottom, 4) }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .quaternarySystemFill), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contextMenu { Button("Copy Code") { MessageActions.copy(code) } }
    }

    private var codeText: some View {
        Text(verbatim: code)
            .font(.system(.callout, design: .monospaced))
            .textSelection(.enabled)
            .fixedSize()
    }
}

/// A table with its columns aligned as the source says and a rule under the header. A table
/// wider than the reply scrolls sideways.
private struct NativeMarkdownTable: View {
    let table: MarkdownTable
    /// A long column wraps at this width, narrow enough that a table of three columns fits
    /// the popover.
    static let wrappingWidth: CGFloat = 150

    var body: some View {
        ViewThatFits(in: .horizontal) {
            grid
            ScrollView(.horizontal) { grid.padding(.bottom, 6) }
        }
    }

    private var grid: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
            GridRow {
                ForEach(0..<table.columnCount, id: \.self) { column in
                    cell(table.header[column], column: column)
                        .fontWeight(.semibold)
                        .gridColumnAlignment(Self.alignment(table.alignments[column]))
                }
            }
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 1)
                .gridCellUnsizedAxes(.horizontal)
            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    ForEach(0..<table.columnCount, id: \.self) { column in
                        cell(row[column], column: column)
                    }
                }
            }
        }
        .fixedSize()
    }

    @ViewBuilder private func cell(_ text: AttributedString, column: Int) -> some View {
        if table.wrapsColumn(column) {
            Text(text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: Self.wrappingWidth, alignment: .leading)
        } else {
            Text(text)
                .textSelection(.enabled)
                .fixedSize()
        }
    }

    static func alignment(_ alignment: MarkdownTable.Alignment) -> HorizontalAlignment {
        switch alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

extension EnvironmentValues {
    /// The go-ahead the task is waiting on, so its tool line can say what it waits for.
    @Entry var pendingGoAhead: ConfirmationRequest? = nil
}
