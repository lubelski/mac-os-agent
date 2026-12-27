import AppKit
import MacOSAgentCore
import Observation
import SwiftUI

/// Settings' one list of skills and quick actions, over each kind's own model, which keeps
/// reading and changing its own files as it did. Which rows show and in what order is
/// `SkillsAndQuickActionsList` in the core library.
@MainActor
@Observable
final class SkillsAndQuickActionsModel {
    let skills: SkillsSettingsModel
    let quickActions: QuickActionsSettingsModel
    /// Which kinds the list shows. All each time the window opens (`showAll()`).
    var filter: SkillsAndQuickActionsFilter = .all {
        didSet { if filter != oldValue { settle() } }
    }
    var text = ""
    /// The chosen row. Choosing one tells its kind's model, whose detail view shows it.
    var selection: SkillOrQuickAction.ID? {
        didSet { if selection != oldValue { passSelectionOn() } }
    }

    init(skills: SkillsSettingsModel, quickActions: QuickActionsSettingsModel) {
        self.skills = skills
        self.quickActions = quickActions
        settle()
    }

    var rows: [SkillOrQuickAction] {
        SkillsAndQuickActionsList.rows(skills: skills.skills, quickActions: quickActions.entries)
    }

    var visibleRows: [SkillOrQuickAction] {
        SkillsAndQuickActionsList.visible(rows, filter: filter, text: text)
    }

    var selectedRow: SkillOrQuickAction? { rows.first { $0.id == selection } }

    var countText: String { SkillsAndQuickActionsList.countText(rows, filter: filter) }

    func reload() {
        skills.reload()
        quickActions.reload()
        settle()
    }

    /// Back to All, as each time the window opens.
    func showAll() {
        filter = .all
        text = ""
    }

    /// Keeps the chosen row while it exists and the filter shows its kind, or chooses the first
    /// row the list shows.
    func settle() {
        let settled = SkillsAndQuickActionsList.selection(selection, in: rows, filter: filter, text: text)
        if settled != selection { selection = settled }
    }

    /// Chooses an item by its kind and its own id, clearing the filter text and widening the
    /// kind filter if it hides that kind.
    func choose(_ kind: SkillOrQuickAction.Kind, id: String) {
        text = ""
        if !filter.includes(kind) { filter = .all }
        selection = rows.first { $0.kind == kind && $0.itemID == id }?.id
    }

    /// Makes a skill and chooses it. Returns why it could not, or nil.
    func createSkill(name: String, description: String) -> String? {
        if let error = skills.create(name: name, description: description) { return error }
        if let id = skills.selection { choose(.skill, id: id) }
        return nil
    }

    private func passSelectionOn() {
        switch selectedRow {
        case .skill(let skill)?: skills.selection = skill.id
        case .quickAction(let entry)?: quickActions.selection = entry.id
        case nil: break
        }
    }
}

/// Skills and quick actions as one list beside the chosen row's detail. Each row is drawn the
/// same way, with what its kind has to say at its end, and the detail is that kind's own.
struct SkillsAndQuickActionsView: View {
    @Bindable var model: SkillsAndQuickActionsModel
    @State private var creating = false

    var body: some View {
        VStack(spacing: 0) {
            // The section's description, as Behaviors and Experiments have one, saying what
            // tells the two kinds apart.
            Text("A skill teaches the agent a task it does with its own judgment. A quick action is a fixed tool call, or a few, that runs at once when you type its name and press Return.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            Divider()
            HStack(spacing: 0) {
                listColumn
                    .frame(width: 260)
                Divider()
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { model.reload() }
        .onChange(of: model.rows.map(\.id)) { model.settle() }
        .sheet(isPresented: $creating) {
            NewSkillView { name, description in model.createSkill(name: name, description: description) }
        }
    }

    private var listColumn: some View {
        VStack(spacing: 0) {
            FilterField(prompt: "Filter", text: $model.text)
                .padding([.horizontal, .top], 10)
            // Above the list, so it stays where it is whatever it shows. A pop-up, since three
            // segments with "Quick Actions" in one do not fit the list's 260 points.
            HStack(spacing: 6) {
                Text("Show")
                    .foregroundStyle(.secondary)
                Picker("Show", selection: $model.filter) {
                    ForEach(SkillsAndQuickActionsFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            Group {
                if model.visibleRows.isEmpty {
                    emptyList
                } else {
                    ScrollViewReader { proxy in
                        List(model.visibleRows, selection: $model.selection) { row in
                            SkillOrQuickActionRow(row: row).tag(row.id).id(row.id)
                        }
                        .listStyle(.inset)
                        .scrollContentBackground(.hidden)
                        .task(id: model.selection) {
                            // Waits a moment for the rows, then brings the chosen row into view.
                            try? await Task.sleep(for: .milliseconds(100))
                            if let selection = model.selection { proxy.scrollTo(selection, anchor: .center) }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
            Divider()
            bottomBar
        }
    }

    /// Each old section's empty state, where it applies, and the search one for filter text.
    @ViewBuilder private var emptyList: some View {
        let rows = model.rows.filter { model.filter.includes($0.kind) }
        if !rows.isEmpty {
            ContentUnavailableView.search(text: model.text)
        } else {
            switch model.filter {
            case .skills:
                ContentUnavailableView {
                    Label("No Skills Yet", systemImage: SkillOrQuickAction.Kind.skill.symbolName)
                } description: {
                    Text("Make one with New Skill, or ask the agent to write one.")
                }
            case .quickActions:
                ContentUnavailableView {
                    Label("No Quick Actions Yet", systemImage: SkillOrQuickAction.Kind.quickAction.symbolName)
                } description: {
                    Text("Ask the agent to make something it did instant, and it saves it here.")
                }
            case .all:
                ContentUnavailableView {
                    Label("No Skills or Quick Actions Yet", systemImage: SettingsSection.skillsAndQuickActions.symbolName)
                } description: {
                    Text("Make a skill with New Skill, or ask the agent to write one. Ask it to make something it did instant for a quick action.")
                }
            }
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            Menu {
                Button("New Skill…") { creating = true }
            } label: {
                Label("Add", systemImage: "plus")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Add")
            Menu {
                Button("Show Skills Folder in Finder") { model.skills.revealFolder() }
                Button("Show Quick Actions Folder in Finder") { model.quickActions.revealFolder() }
            } label: {
                Label("Show in Finder", systemImage: "folder")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Show a folder in Finder")
            Button("Reload", systemImage: "arrow.clockwise") { model.reload() }
                .help("Read the skills and quick actions folders again")
            Spacer(minLength: 4)
            Text(model.countText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var detail: some View {
        switch model.selectedRow {
        case .skill(let skill)?:
            SkillDetailView(skill: skill, contents: model.skills.contents, model: model.skills)
        case .quickAction(let entry)?:
            QuickActionDetailView(entry: entry, model: model.quickActions)
        case nil:
            if model.filter == .quickActions {
                VStack(spacing: 12) {
                    ContentUnavailableView("No Quick Action Selected", systemImage: SkillOrQuickAction.Kind.quickAction.symbolName)
                    Button("Show Quick Actions Folder in Finder") { model.quickActions.revealFolder() }
                }
                .padding(.bottom, 40)
            } else {
                VStack(spacing: 12) {
                    ContentUnavailableView(
                        "Nothing Selected", systemImage: SkillOrQuickAction.Kind.skill.symbolName,
                        description: Text("Skills teach the agent particular tasks. It can write new ones itself, and make quick actions of what it did."))
                    Button("Show Skills Folder in Finder") { model.skills.revealFolder() }
                }
                .padding(.bottom, 40)
            }
        }
    }
}

/// One row, the same skeleton for either kind: its kind's mark in a fixed slot, the name, one
/// line under it, and at the end what that kind has to say.
struct SkillOrQuickActionRow: View {
    let row: SkillOrQuickAction

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: row.kind.symbolName)
                .foregroundStyle(.secondary)
                .frame(width: 18)
                .accessibilityLabel(row.kind.title)
            VStack(alignment: .leading, spacing: 2) {
                // One weight whether the row is chosen or not.
                Text(row.name)
                    .fontWeight(.regular)
                    .foregroundStyle(row.isOff ? .secondary : .primary)
                    .lineLimit(1)
                Text(row.line)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            trailing
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var trailing: some View {
        switch row.trailing {
        case .none:
            EmptyView()
        case .partOfApp:
            Image(systemName: "lock.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("Part of the app")
                .accessibilityLabel("Part of the app")
        case .problem:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityLabel("Has a problem")
        case .off:
            Text("Off")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .steps(let count):
            Text(count == 1 ? "1 step" : "\(count) steps")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
