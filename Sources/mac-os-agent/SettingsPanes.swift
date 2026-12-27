import AppKit
import MacOSAgentCore
import Observation
import SwiftUI

// MARK: - General

/// What is app-wide and nothing else: what the app is, its version and updates, and the
/// launcher's shortcut, which works from every app. The sign-in, the episode timeout, and web
/// search are in Inference and Core Tools.
struct GeneralSettingsView: View {
    typealias Entry = SettingsSearchEntry.General

    @Bindable var shortcut: ShortcutRecorderModel
    let updater: AppUpdater
    /// Read from Sparkle when the section appears. Sparkle keeps it in its own preferences.
    @State private var updatesAutomatically = false

    /// The README's opening, in a sentence or two.
    static let description = "An agent for this Mac that lives in the menu bar. Summon it with a shortcut, say what you want done, and it acts on the system."

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Entry.about.label)
                        .font(.title3.weight(.semibold))
                    Text(Self.description)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .settingsSearchMark(Entry.about)
            }
            .settingsSearchGroup(Entry.about)
            Section {
                LabeledContent(Entry.version.label) {
                    HStack {
                        Text(AppUpdates.version(Bundle.main.infoDictionary))
                            .textSelection(.enabled)
                        if updater.isAvailable {
                            Button(AppUpdater.checkTitle) { updater.checkForUpdates() }
                        }
                    }
                }
                .settingsSearchMark(Entry.version, Entry.checkForUpdates)
                if updater.isAvailable {
                    Toggle(Entry.updateAutomatically.label, isOn: Binding(
                        get: { updatesAutomatically },
                        set: {
                            updater.updatesAutomatically = $0
                            updatesAutomatically = $0
                        }
                    ))
                    .settingsSearchMark(Entry.updateAutomatically)
                }
            } header: {
                Text("Updates")
            } footer: {
                Text(updater.isAvailable
                     ? "Checks about once a day, and a relaunch into a new release waits until a running task ends."
                     : "This build does not update itself. Only a release build does.")
                    .foregroundStyle(.secondary)
            }
            .settingsSearchGroup(Entry.version)
            Section {
                LabeledContent(Entry.launcherShortcut.label) {
                    HStack {
                        ShortcutRecorderView(model: shortcut)
                        Button("Restore Default") { shortcut.restoreDefault() }
                            .disabled(shortcut.controller.isDefault && shortcut.controller.problem == nil)
                    }
                }
                .settingsSearchMark(Entry.launcherShortcut)
            } header: {
                Text("Keyboard")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let status = shortcut.status {
                        Text(status.text)
                            .foregroundStyle(status.kind == .problem ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Click the shortcut and press a new one. Escape cancels and Delete removes it. Clicking the menu bar icon shows or hides the chat in a popover under it, on the agent it showed last.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .settingsSearchGroup(Entry.launcherShortcut)
        }
        .formStyle(.grouped)
        .onAppear { updatesAutomatically = updater.updatesAutomatically }
    }
}

// MARK: - Instructions

@MainActor
@Observable
final class InstructionsSettingsModel {
    var draft: String
    private(set) var saved: String
    private(set) var isCustomized: Bool
    var errorMessage: String?
    @ObservationIgnored let prompt: AgentPrompt

    init(prompt: AgentPrompt) {
        self.prompt = prompt
        let text = prompt.instructions.load()
        saved = text
        draft = text
        isCustomized = prompt.instructions.isCustomized
    }

    var hasChanges: Bool { draft != saved }
    var isDefault: Bool { draft == AgentInstructions.defaultEditable }

    /// Picks up changes made outside the window, unless there are edits that are not saved yet.
    func reloadIfUnchanged() {
        guard !hasChanges else { return }
        saved = prompt.instructions.load()
        draft = saved
        isCustomized = prompt.instructions.isCustomized
    }

    func save() {
        do {
            try prompt.instructions.save(draft)
            saved = draft
            isCustomized = prompt.instructions.isCustomized
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func revert() {
        draft = saved
    }

    func restoreDefault() {
        draft = AgentInstructions.defaultEditable
        save()
    }

    /// What the agent receives, for showing in the window.
    var fullPrompt: String {
        AgentInstructions.assemble(
            editable: draft,
            skills: prompt.skills.skills().filter(\.isAvailable).map(AgentInstructions.SkillSummary.init),
            skillsFolder: prompt.skills.folder,
            memoryBlock: prompt.latestMemoryContents().map(MemoryBlock.placeholder))
    }
}

struct InstructionsSettingsView: View {
    @Bindable var model: InstructionsSettingsModel
    @State private var confirmingRestore = false
    @State private var showingFullPrompt = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What the agent is told before every instruction. Changes apply from your next instruction.")
                .foregroundStyle(.secondary)
            PromptEditor(text: $model.draft)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)
                .padding(8)
                .background(.background.secondary, in: .rect(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
            Text("""
                The app always adds its own rules after this text: how the go-ahead for destructive \
                commands works, the time, the list of skills, and memory.
                """)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error = model.errorMessage {
                Text(error).font(.callout).foregroundStyle(.red)
            }
            HStack {
                Button("Restore Default…") { confirmingRestore = true }
                    .disabled(model.isDefault && !model.isCustomized)
                Button("Show Full Prompt…") { showingFullPrompt = true }
                Spacer()
                Button("Revert") { model.revert() }
                    .disabled(!model.hasChanges)
                Button("Save") { model.save() }
                    .keyboardShortcut("s")
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.hasChanges)
            }
        }
        .padding(20)
        .confirmationDialog("Restore the default instructions?", isPresented: $confirmingRestore) {
            Button("Restore Default", role: .destructive) { model.restoreDefault() }
        } message: {
            Text("Your edits to the instructions will be replaced.")
        }
        .sheet(isPresented: $showingFullPrompt) {
            FullPromptView(text: model.fullPrompt)
        }
    }
}

struct FullPromptView: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("The full prompt").font(.headline)
            ScrollView {
                Text(text)
                    .font(PromptText.font)
                    .lineSpacing(PromptText.lineSpacing)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640, height: 480)
    }
}

// MARK: - Skills: see SkillsSettings.swift

struct NewSkillView: View {
    let create: (String, String) -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var description = ""
    @State private var error: String?

    private var skillName: String { SkillLibrary.suggestedName(from: name) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Skill").font(.headline)
            Form {
                TextField("Name", text: $name, prompt: Text("rename-photos"))
                TextField("Description", text: $description, prompt: Text("What it does and when to use it"), axis: .vertical)
                    .lineLimit(2...4)
            }
            .formStyle(.columns)
            Text(skillName.isEmpty
                 ? "The folder and the name use lowercase letters, digits, and hyphens."
                 : "Makes the folder \(skillName) with a SKILL.md to fill in, and opens it.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create") {
                    error = create(skillName, description)
                    if error == nil { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(skillName.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
