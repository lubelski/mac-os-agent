import MacOSAgentCore
import SwiftUI

// A tool call's facts, input, and output, laid out for reading. Settings, History shows them
// for a call in a past conversation. The tool call inspector window that also showed them went
// with the themed panel.

// MARK: - Metadata

struct InspectorMetadata: View {
    let call: InspectedToolCall
    let sourceLookup: (String) -> String?

    var body: some View {
        // A running call counts its time each second. A finished one never redraws for it.
        TimelineView(.periodic(from: .now, by: call.status.isFinished ? 3600 : 1)) { context in
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 3) {
                ForEach(call.metadata(now: context.date, sourceLookup: sourceLookup, timeText: Self.time)) { item in
                    GridRow {
                        Text(verbatim: item.label)
                            .foregroundStyle(.tertiary)
                            .gridColumnAlignment(.trailing)
                        Text(verbatim: item.value)
                            .foregroundStyle(item.label == "Status" ? HierarchicalShapeStyle.primary : .secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(.system(size: 11))
        }
        .padding(.top, 2)
    }

    static func time(_ date: Date) -> String {
        // To the second, with the day when it was not today: "10:24:34 PM", "Nov 3, 10:24:34 PM".
        let time = date.formatted(.dateTime.hour().minute().second())
        if Calendar.current.isDateInToday(date) { return time }
        return "\(date.formatted(.dateTime.month(.abbreviated).day().year())), \(time)"
    }
}

// MARK: - Input

struct InspectorInput: View {
    let call: InspectedToolCall
    @State private var raw = false

    var body: some View {
        CodeBracket(label: "input") {
            Group {
                if raw {
                    selectable(call.arguments ?? "")
                } else if let command = call.command {
                    selectable((ToolCallInput.commandLines(command) ?? [command]).joined(separator: "\n"))
                } else if let arguments = call.arguments, let fields = ToolCallInput.fields(arguments) {
                    if fields.isEmpty {
                        Text("No arguments").foregroundStyle(.tertiary)
                    } else {
                        ArgumentFields(fields: fields)
                    }
                } else if let arguments = call.arguments {
                    selectable(arguments)
                } else {
                    Text(verbatim: call.summary.isEmpty ? "The model is still writing the call." : call.summary)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 2)
        } accessory: {
            HStack(spacing: 10) {
                TextToggle(label: "raw", isOn: $raw, help: "Show the arguments exactly as the model wrote them")
                CopyControl(help: "Copy the input") { call.command ?? call.arguments ?? call.summary }
            }
        }
    }

    private func selectable(_ text: String) -> some View {
        Text(verbatim: text)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Each argument as its name above its value. Strings read as text, and objects and arrays
/// as indented JSON.
private struct ArgumentFields: View {
    let fields: [ToolCallInput.Field]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(fields) { field in
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: field.name).foregroundStyle(.tertiary)
                    if case .records(let records) = field.value {
                        RecordList(records: records)
                    } else {
                        value(field.value)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func value(_ value: ToolCallInput.Field.Value) -> Text {
        switch value {
        case .text(let text): Text(verbatim: text.isEmpty ? "(empty)" : text)
        case .literal(let text): Text(verbatim: text)
        case .structured(let node): Text(verbatim: node.prettyText())
        case .records: Text(verbatim: "")
        }
    }
}

/// An array of flat objects, such as a change tool's changes: each one numbered, with its
/// fields that are set. Fields left null are left out here, and the raw view has them.
private struct RecordList: View {
    let records: [[ToolCallInput.Pair]]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(records.enumerated()), id: \.offset) { index, record in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(verbatim: "\(index + 1)")
                        .foregroundStyle(.tertiary)
                        .frame(width: 22, alignment: .leading)
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 1) {
                        ForEach(Array(record.enumerated()), id: \.offset) { _, pair in
                            GridRow {
                                Text(verbatim: pair.key).foregroundStyle(.tertiary)
                                Text(verbatim: pair.value)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Output

struct InspectorOutput: View {
    let call: InspectedToolCall
    @State private var raw = false
    @State private var wraps = true
    @State private var lineNumbers = true
    @State private var formatted: ToolOutputFormat.Formatted?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            controls
                .padding(.horizontal, 16)
                .padding(.top, 10)
            if let note = !raw ? formatted?.note : nil {
                Text(verbatim: note)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 16)
            }
            content
        }
        .task(id: FormatKey(callID: call.callID, output: call.output)) {
            formatted = nil
            guard let output = call.output else { return }
            // Detection reads a bounded prefix, and the layout runs off the main thread, so a
            // large output never holds up the conversation.
            let result = await Task.detached(priority: .userInitiated) {
                ToolOutputFormat.format(ToolOutputTrailer(output).body)
            }.value
            if !Task.isCancelled { formatted = result }
        }
    }

    /// Changes when the call or its output does. Counting the output's bytes is enough to tell
    /// a result from none, and a result never changes once it is in.
    private struct FormatKey: Hashable {
        var callID: String
        var length: Int?
        init(callID: String, output: String?) {
            self.callID = callID
            length = output?.utf8.count
        }
    }

    private var showsText: Bool {
        raw || formatted.map { $0.blocks.count == 1 && Self.isText($0.blocks[0]) } ?? false
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Text(verbatim: call.output == nil ? "output" : "output · \(raw ? "raw" : formatted?.shape.rawValue.lowercased() ?? "reading")")
                .foregroundStyle(.tertiary)
            Spacer(minLength: 8)
            if call.output != nil {
                TextToggle(label: "raw", isOn: $raw, help: "Show the output exactly as it was stored")
                if showsText {
                    TextToggle(label: "wrap", isOn: $wraps, help: "Wrap long lines")
                    TextToggle(label: "numbers", isOn: $lineNumbers, help: "Show line numbers")
                }
                CopyControl(help: "Copy the output exactly as it was stored") { call.output ?? "" }
                CopyControl(label: "copy all", help: "Copy the whole call: its tool, input, and output") { Self.wholeCall(call) }
            }
        }
        .font(Mark.rowFont)
    }

    @ViewBuilder private var content: some View {
        if let output = call.output {
            if raw {
                OutputTextView(text: output, wraps: wraps, showsLineNumbers: lineNumbers)
            } else if let formatted {
                FormattedOutputView(formatted: formatted, wraps: wraps, lineNumbers: lineNumbers)
            } else {
                Text("Reading the output…")
                    .font(Mark.rowFont)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 16)
                Spacer()
            }
        } else {
            BranchLine(text: Self.waitingText(call.status))
                .padding(.horizontal, 16)
                .padding(.leading, -Mark.rowColumn)
            Spacer()
        }
    }

    static func isText(_ block: ToolOutputFormat.Block) -> Bool {
        if case .text = block { true } else { false }
    }

    static func waitingText(_ status: InspectedToolCall.Status) -> String {
        switch status {
        case .preparing: "the model is still writing the call"
        case .running: "running, the output shows here when it finishes"
        case .waitingForGoAhead: "waiting for your go-ahead"
        default: "no output was kept"
        }
    }

    static func wholeCall(_ call: InspectedToolCall) -> String {
        var parts = ["Tool: \(call.name ?? call.summary)", "Call ID: \(call.callID)"]
        if let command = call.command {
            parts.append("Command:\n\(command)")
        } else if let arguments = call.arguments {
            parts.append("Arguments:\n\(arguments)")
        }
        if let output = call.output { parts.append("Output:\n\(output)") }
        return parts.joined(separator: "\n\n")
    }
}

/// A quiet word that turns something on and off, in the scheme of `CopyControl`: tertiary
/// when off, secondary when on or under the pointer, never a change of weight.
struct TextToggle: View {
    let label: String
    @Binding var isOn: Bool
    let help: String
    @State private var hovering = false

    var body: some View {
        Button { isOn.toggle() } label: {
            Text(verbatim: label)
                .font(Mark.rowFont)
                .underline(isOn, color: .secondary)
                .foregroundStyle(isOn || hovering ? HierarchicalShapeStyle.secondary : .tertiary)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
