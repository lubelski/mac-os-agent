import AppKit
import MacOSAgentCore
import Observation
import SwiftUI

@MainActor
@Observable
final class SkillsSettingsModel {
    private(set) var skills: [Skill] = []
    var selection: Skill.ID? {
        didSet { if selection != oldValue { readContents() } }
    }
    private(set) var contents: SkillContents?
    var errorMessage: String?
    @ObservationIgnored let library: SkillLibrary

    init(library: SkillLibrary) {
        self.library = library
        reload()
    }

    func reload() {
        skills = library.skills()
        if let selection, !skills.contains(where: { $0.id == selection }) { self.selection = nil }
        if selection == nil { selection = skills.first?.id }
        readContents()
    }

    var selectedSkill: Skill? { skills.first { $0.id == selection } }

    private func readContents() {
        contents = selectedSkill.map(library.contents(of:))
    }

    func setEnabled(_ enabled: Bool, _ skill: Skill) {
        do {
            try library.setEnabled(enabled, folderName: skill.folderName)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        reload()
    }

    /// Makes the skill and opens its SKILL.md for writing. Returns why it could not, or nil.
    func create(name: String, description: String) -> String? {
        do {
            let skill = try library.create(name: name, description: description)
            reload()
            selection = skill.id
            if let fileURL = skill.fileURL { NSWorkspace.shared.open(fileURL) }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func openSelected() {
        guard let skill = selectedSkill, let folderURL = skill.folderURL, let fileURL = skill.fileURL else { return }
        NSWorkspace.shared.open(FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : folderURL)
    }

    func revealInFinder() {
        if let folderURL = selectedSkill?.folderURL {
            NSWorkspace.shared.activateFileViewerSelecting([folderURL])
            return
        }
        revealFolder()
    }

    /// Opens the skills folder in Finder, making it first if there is none.
    func revealFolder() {
        try? FileManager.default.createDirectory(at: library.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(library.folder)
    }
}

/// A search-looking text field for filtering a list inside a section.
struct FilterField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
            if !text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.quaternary.opacity(0.6), in: .capsule)
    }
}

struct SkillDetailView: View {
    let skill: Skill
    let contents: SkillContents?
    let model: SkillsSettingsModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(skill.name).font(.title2)
                        if let folderURL = skill.folderURL {
                            Text(folderURL.path(percentEncoded: false))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } else {
                            Label("Part of the app", systemImage: "lock.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if !skill.isPartOfApp {
                        Toggle("Use \(skill.name)", isOn: Binding(
                            get: { skill.isEnabled }, set: { model.setEnabled($0, skill) }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .help(skill.isEnabled ? "On: listed in the agent's instructions" : "Off: the agent does not see it")
                    }
                }
                if let problem = skill.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.orange.opacity(0.12), in: .rect(cornerRadius: 8))
                } else {
                    Text(skill.description)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let status = SlashCommandMenu.commandStatus(for: skill) {
                    Text(status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if skill.isPartOfApp {
                    Text("This skill comes with the app and is always on. It is not in the skills folder, so it cannot be edited, turned off, or replaced. A skill folder with the same name is not used.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let error = model.errorMessage {
                    Text(error).font(.callout).foregroundStyle(.red)
                }
                if !skill.isPartOfApp {
                    HStack {
                        Button("Open SKILL.md") { model.openSelected() }
                        Button("Show in Finder") { model.revealInFinder() }
                    }
                }
                if let contents, skill.isPartOfApp {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Instructions").font(.headline)
                        MarkdownText(text: contents.instructions)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.background.secondary, in: .rect(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
                    }
                } else if let contents {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Files").font(.headline)
                        if contents.files.isEmpty {
                            Text(contents.hasFile ? "Only SKILL.md." : "There is no SKILL.md in this folder.")
                                .foregroundStyle(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(["SKILL.md"] + contents.files, id: \.self) { file in
                                    Label(file, systemImage: file.hasSuffix(".sh") ? "terminal" : "doc")
                                        .font(.callout.monospaced())
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("SKILL.md").font(.headline)
                        MarkdownText(text: contents.instructions.isEmpty ? "(empty)" : contents.instructions)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.background.secondary, in: .rect(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Shows Markdown for reading: headings larger, and inline styles such as code and emphasis.
/// Line breaks are kept as written.
struct MarkdownText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                if let heading = Self.heading(paragraph) {
                    Text(Self.inline(heading)).font(.headline).padding(.top, 4)
                } else {
                    Text(Self.inline(paragraph))
                }
            }
        }
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var paragraphs: [String] {
        text.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .newlines) }.filter { !$0.isEmpty }
    }

    private static func heading(_ paragraph: String) -> String? {
        guard !paragraph.contains("\n"), paragraph.hasPrefix("#") else { return nil }
        return paragraph.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
    }

    private static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}
