import AppKit
import MacOSAgentCore
import Observation
import SwiftUI

/// The quick actions for Settings, kept live: the folder is watched, and the app's own changes
/// post `QuickActionLibrary.didChangeNotification`.
@MainActor
@Observable
final class QuickActionsSettingsModel {
    private(set) var entries: [QuickActionEntry] = []
    var selection: QuickActionEntry.ID?
    var errorMessage: String?
    @ObservationIgnored let library: QuickActionLibrary
    /// The tools a step may call, for showing a step that does not fit its tool.
    @ObservationIgnored private let tools: [ToolDefinition]
    @ObservationIgnored let summaries: ToolCallSummaries
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(library: QuickActionLibrary, tools: [ToolDefinition], summaries: ToolCallSummaries, watches: Bool = true) {
        self.library = library
        self.tools = tools
        self.summaries = summaries
        reload()
        guard watches else { return }
        watcher = FolderWatcher(folder: library.folder) { [weak self] in self?.reload() }
        observer = NotificationCenter.default.addObserver(
            forName: QuickActionLibrary.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func reload() {
        if watcher?.isWatching == false { watcher?.rearm() }
        let fresh = library.entries()
        if fresh != entries { entries = fresh }
        if let selection, !entries.contains(where: { $0.id == selection }) { self.selection = nil }
        if selection == nil { selection = entries.first?.id }
    }

    var selectedEntry: QuickActionEntry? { entries.first { $0.id == selection } }

    /// What is wrong with an action that reads: a step that names no tool, or whose arguments
    /// do not fit it.
    func problems(_ action: QuickAction) -> [String] {
        QuickActionValidation.problems(action, tools: tools)
    }

    func setEnabled(_ enabled: Bool, _ entry: QuickActionEntry) {
        do {
            try library.setEnabled(enabled, id: entry.id)
            errorMessage = nil
        } catch {
            errorMessage = String(describing: error)
        }
        reload()
    }

    func delete(_ entry: QuickActionEntry) {
        do {
            try library.delete(id: entry.id)
            errorMessage = nil
        } catch {
            errorMessage = String(describing: error)
        }
        reload()
    }

    func open(_ entry: QuickActionEntry) {
        NSWorkspace.shared.open(entry.fileURL)
    }

    func revealInFinder() {
        if let entry = selectedEntry {
            NSWorkspace.shared.activateFileViewerSelecting([entry.fileURL])
            return
        }
        revealFolder()
    }

    /// Opens the quick actions folder in Finder, making it first if there is none.
    func revealFolder() {
        try? FileManager.default.createDirectory(at: library.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(library.folder)
    }
}

struct QuickActionDetailView: View {
    let entry: QuickActionEntry
    let model: QuickActionsSettingsModel
    @State private var confirmingDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.name).font(.title2)
                        Text(entry.fileURL.path(percentEncoded: false))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    if let action = entry.action {
                        Toggle("Use \(entry.name)", isOn: Binding(
                            get: { action.isEnabled }, set: { model.setEnabled($0, entry) }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .help(action.isEnabled ? "On: typing its name offers it" : "Off: the panel does not offer it")
                    }
                }
                if let problem = entry.problem {
                    problemBox([problem])
                } else if let action = entry.action {
                    Text(action.description)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    let problems = model.problems(action)
                    if !problems.isEmpty { problemBox(problems) }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Typed as").font(.headline)
                        Text(([action.name] + action.phrases).map { "“\($0)”" }.joined(separator: ", "))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(action.steps.count == 1 ? "Step" : "Steps, in order").font(.headline)
                        ForEach(Array(action.steps.enumerated()), id: \.offset) { index, step in
                            QuickActionStepView(number: index + 1, step: step, summaries: model.summaries)
                        }
                        Text("Return runs every step without asking, since choosing the quick action is the go-ahead. A step that fails stops the rest.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let error = model.errorMessage {
                    Text(error).font(.callout).foregroundStyle(.red)
                }
                HStack {
                    Button("Open File") { model.open(entry) }
                    Button("Show in Finder") { model.revealInFinder() }
                    Spacer()
                    Button("Delete…", role: .destructive) { confirmingDelete = true }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog("Delete \(entry.name)?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) { model.delete(entry) }
        } message: {
            Text("Its file is removed from the quick actions folder.")
        }
    }

    private func problemBox(_ problems: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(problems, id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle.fill")
            }
        }
        .foregroundStyle(.orange)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.12), in: .rect(cornerRadius: 8))
    }
}

/// One step: what it does in the tool's words, the tool's name, and its arguments as JSON.
struct QuickActionStepView: View {
    let number: Int
    let step: QuickAction.Step
    let summaries: ToolCallSummaries

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(number).").foregroundStyle(.secondary).monospacedDigit()
                Text(summaries.summary(name: step.tool, arguments: step.arguments.encodedString()))
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(step.tool)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
            }
            Text(step.arguments.prettyEncodedString())
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.background.secondary, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
            if let reason = QuickActionValidation.goAheadNote(step) {
                Text("When the agent makes this call it asks first, because it \(reason). Here it runs without asking.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
