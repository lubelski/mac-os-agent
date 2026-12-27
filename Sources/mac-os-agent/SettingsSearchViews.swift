import AppKit
import MacOSAgentCore
import Observation
import SwiftUI

// The search over Settings: a field at the top of the section list, and while it has text,
// the matching settings in the list's place. The index and its matching rule are
// `SettingsSearch` in the core library. This file holds the field, the results, opening a
// result, and the mark a setting gets when a result opens it.

/// What the search field holds, its results, and the setting a result last opened.
@MainActor
@Observable
final class SettingsSearchModel {
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            // The index is made when a search starts, from what each section has then, and
            // kept while it goes on, so a keystroke does only string work.
            if index == nil || !isSearching { index = isSearching ? SettingsSearch(entries()) : nil }
            results = index?.results(for: query) ?? []
            highlighted = results.isEmpty ? nil : 0
        }
    }

    private(set) var results: [SettingsSearchEntry] = []
    /// The result Up and Down move to and Return opens.
    private(set) var highlighted: Int?
    /// Goes up to put the cursor in the field, as Command-F does.
    private(set) var focusRequests = 0
    /// True while the field has the cursor. The section list keeps its width meanwhile, so the
    /// field shows at any window width.
    var isFocused = false
    /// The setting a result opened, which its row marks for a moment. A new token each time,
    /// so opening the same setting twice marks it twice.
    private(set) var revealed: (entry: SettingsSearchEntry, token: UUID)?

    var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    @ObservationIgnored private var index: SettingsSearch?
    @ObservationIgnored private var models: SettingsModels?
    @ObservationIgnored private var clearsMark: Task<Void, Never>?

    /// Gives the search the sections it finds things in and opens.
    func connect(_ models: SettingsModels) {
        self.models = models
    }

    /// Puts the cursor in the field.
    func focus() {
        isFocused = true
        focusRequests += 1
    }

    /// Moves the highlight by one result, stopping at either end.
    func move(_ step: Int) {
        guard !results.isEmpty else { return }
        highlighted = min(max((highlighted ?? -1) + step, 0), results.count - 1)
    }

    func openHighlighted() {
        guard let highlighted, results.indices.contains(highlighted) else { return }
        open(results[highlighted])
    }

    func clear() {
        query = ""
    }

    /// Every entry there is now: the fixed ones and the named things each section lists.
    func entries() -> [SettingsSearchEntry] {
        guard let models else { return SettingsSearchEntry.fixed }
        var named: [SettingsSearchEntry] = []
        for agent in models.roster.agents {
            named.append(SettingsSearchEntry(.agents, agent.name, words: [agent.subtitle, "agent"], item: agent.id))
        }
        // A skill or quick action's item is its row's id, `skill:<id>` or `quick-action:<id>`.
        for row in models.skillsAndQuickActions.rows {
            let words: [String]
            switch row {
            case .skill(let skill): words = [skill.description, "skill"]
            case .quickAction(let entry): words = [entry.action?.description ?? "", "quick action"] + (entry.action?.phrases ?? [])
            }
            named.append(SettingsSearchEntry(.skillsAndQuickActions, row.name, words: words, item: row.id))
        }
        for group in models.tools.groups {
            let groupTitle = models.tools.title(of: group)
            for tool in group.tools {
                let display = models.tools.displayName(of: tool)
                named.append(SettingsSearchEntry(
                    .tools, display ?? tool.name, words: [tool.name, groupTitle, "tool"], item: tool.name))
            }
        }
        for status in models.mcpServers.statuses {
            let name = status.entry.name
            named.append(SettingsSearchEntry(
                .mcpServers, models.mcpServers.displayName(of: name), words: [name, "mcp", "server"], item: name))
        }
        // Each section's named things after its fixed entries, so the pane's own settings
        // come first.
        return SettingsSearchEntry.fixed + named
    }

    /// Opens a result: its section, and in it the named thing or deeper pane it is about,
    /// with the setting scrolled into view and marked for a moment. The search ends, and the
    /// section list comes back.
    func open(_ entry: SettingsSearchEntry) {
        query = ""
        guard let models else { return }
        let words = (entry.item ?? "").split(separator: ".").map(String.init)
        switch entry.section {
        case .agents:
            if !words.isEmpty {
                let defaultID = models.roster.defaultAgent?.id ?? AgentDefinition.firstID
                models.agents.showInStack(words.map { $0 == SettingsSearchEntry.defaultAgent ? defaultID : $0 })
            }
            if entry.anchor == AgentPane.keyboardID { models.agents.previewScrollTarget = AgentPane.keyboardID }
        case .tools:
            if let item = entry.item { models.tools.showInStack(item) }
        case .skillsAndQuickActions:
            if let item = entry.item, let row = models.skillsAndQuickActions.rows.first(where: { $0.id == item }) {
                models.skillsAndQuickActions.choose(row.kind, id: row.itemID)
            }
        case .mcpServers:
            if let item = entry.item { models.mcpServers.selection = item }
        default:
            break
        }
        models.navigation.section = entry.section
        guard entry.anchor != nil else { return }
        revealed = (entry, UUID())
        clearsMark?.cancel()
        clearsMark = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.revealed = nil
        }
    }

    /// For previews: a search as if typed, without the field.
    func showPreviewSearch(_ text: String) {
        query = text
    }

    /// For previews: the setting a result opened, marked as it is just after opening.
    func showPreviewReveal(_ entry: SettingsSearchEntry) {
        revealed = (entry, UUID())
    }
}

// MARK: - The field

/// The search field at the top of the section list: the system's own search field, with Up,
/// Down, Return, and Escape for the results.
struct SettingsSearchField: NSViewRepresentable {
    let model: SettingsSearchModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "Search"
        field.delegate = context.coordinator
        field.sendsSearchStringImmediately = true
        field.setAccessibilityLabel("Search settings")
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.model = model
        if field.stringValue != model.query { field.stringValue = model.query }
        if context.coordinator.focusRequests != model.focusRequests {
            context.coordinator.focusRequests = model.focusRequests
            // After the section list has widened to show the field.
            DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var model: SettingsSearchModel
        var focusRequests: Int

        init(model: SettingsSearchModel) {
            self.model = model
            focusRequests = model.focusRequests
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            model.query = field.stringValue
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            model.isFocused = true
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            model.isFocused = false
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveDown(_:)):
                model.move(1)
                return model.isSearching
            case #selector(NSResponder.moveUp(_:)):
                model.move(-1)
                return model.isSearching
            case #selector(NSResponder.insertNewline(_:)):
                model.openHighlighted()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                // Escape clears the search and gives the section list back. In an empty field it
                // does what it did before.
                guard model.isSearching else { return false }
                model.clear()
                return true
            default:
                return false
            }
        }
    }
}

/// The field as the section list's header, with the list's own margins.
struct SettingsSearchHeader: View {
    let model: SettingsSearchModel

    var body: some View {
        SettingsSearchField(model: model)
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 4)
    }
}

// MARK: - The results

/// The matching settings, in the section list's place: each one's label, and its section's
/// name in the secondary color, in the sections' order. A click opens one.
struct SettingsSearchResults: View {
    let model: SettingsSearchModel

    var body: some View {
        if model.results.isEmpty {
            Text("No settings match")
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollViewReader { proxy in
                List(selection: Binding<String?>(
                    // A render draws offscreen, where the sidebar's selection material comes
                    // out as a solid block. It selects nothing there and draws the highlight
                    // itself, as the section list does. See `PreviewRender`.
                    get: { PreviewRender.isRendering ? nil : highlightedID },
                    set: { id in
                        if let entry = model.results.first(where: { $0.id == id }) { model.open(entry) }
                    }
                )) {
                    ForEach(model.results) { entry in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.label)
                                .fontWeight(.regular)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(entry.section.title)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .tag(entry.id)
                        .id(entry.id)
                        .listRowBackground(
                            PreviewRender.isRendering && entry.id == highlightedID
                                ? RoundedRectangle(cornerRadius: 8)
                                    .fill(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                                    .padding(.horizontal, 10)
                                : nil)
                        .accessibilityElement(children: .combine)
                    }
                }
                .listStyle(.sidebar)
                .onChange(of: model.highlighted) { _, _ in
                    if let highlightedID { proxy.scrollTo(highlightedID) }
                }
            }
        }
    }

    private var highlightedID: String? {
        model.highlighted.flatMap { model.results.indices.contains($0) ? model.results[$0].id : nil }
    }
}

// MARK: - Marking a setting a result opened

extension View {
    /// Marks a row for a moment, with a tint that fades, when a search result for one of its
    /// entries opens it. The entries are the row's own, from `SettingsSearchEntry`, so the row
    /// and the index name it alike.
    func settingsSearchMark(_ entries: SettingsSearchEntry...) -> some View {
        modifier(SettingsSearchMark(ids: Set(entries.map(\.id))))
    }

    /// Makes a group of rows, a form's `Section`, a place a result scrolls to, by the anchor its
    /// entries share. It goes on the group, not a row: a form finds a group it has not drawn
    /// yet, but not a row inside one.
    func settingsSearchGroup(_ entry: SettingsSearchEntry) -> some View {
        id(entry.anchor ?? entry.id)
    }
}

private struct SettingsSearchMark: ViewModifier {
    let ids: Set<String>
    @Environment(SettingsSearchModel.self) private var search: SettingsSearchModel?
    @State private var tint = 0.0

    func body(content: Content) -> some View {
        content
            .background {
                // The mark History gives a line a search found, so a found thing looks the same
                // everywhere. Never a change of font weight.
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.yellow.opacity(0.3 * tint))
                    .padding(.horizontal, -6)
                    .padding(.vertical, -3)
                    .allowsHitTesting(false)
            }
            .onAppear { markIfRevealed() }
            .onChange(of: search?.revealed?.token) { _, _ in markIfRevealed() }
    }

    private func markIfRevealed() {
        guard let revealed = search?.revealed, ids.contains(revealed.entry.id) else { return }
        tint = 1
        // A render draws the mark at its strongest.
        guard !PreviewRender.isRendering else { return }
        withAnimation(.easeOut(duration: 1.2).delay(0.9)) { tint = 0 }
    }
}

/// Scrolls a section's pane to the setting a result opened, when the pane shows and whenever
/// a result opens another setting in it.
struct SettingsSearchScroller<Content: View>: View {
    let section: SettingsSection
    @ViewBuilder let content: Content
    @Environment(SettingsSearchModel.self) private var search: SettingsSearchModel?

    var body: some View {
        ScrollViewReader { proxy in
            content
                .task(id: search?.revealed?.token) {
                    guard let revealed = search?.revealed, revealed.entry.section == section,
                          let anchor = revealed.entry.anchor
                    else { return }
                    // After the pane has slid in and laid out its rows, and once more for a pane
                    // that reads what it shows after it appears, such as Debugging.
                    for delay in [150, 350] {
                        try? await Task.sleep(for: .milliseconds(delay))
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(anchor, anchor: .center)
                    }
                }
        }
    }
}
