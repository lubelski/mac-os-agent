import AppKit
import MacOSAgentCore
import SwiftUI

// Settings as one pane stack.
//
// The window is one `PaneStackView` over `SettingsNavigation.stack`. Its path is the section's
// id at depth 1 followed by the section's own levels (`SettingsPaneStack`):
//
// - depth 0: the section list, `SettingsSectionListPane`, 200 points wide.
// - depth 1: the section. Tools and History give their first level, and every other section
//   its whole view.
// - depth 2 and deeper: Tools', History's, and Agents' own levels, from `ToolsStackPanes`,
//   `HistoryStackPanes`, and `AgentsStackPanes`, asked with their depth less one, so each counts
//   its first level as depth 0. MCP Servers keeps its tool's pane as a stack of its own inside the section.
//
// The search field sits at the top of the section list, as the base pane's header, so it takes
// clicks under any pane. While it has text, its results take the list's place, and the list
// keeps its width and takes clicks though a section covers it (`SettingsSearchViews.swift`).
//
// The section models still hold each section's own path, so leaving a section and coming back
// finds it as it was, and the window's path is kept in step with them both ways. Each pane's
// scroll place is kept in the window's stack, by its path, which starts with the section.

/// The whole Settings window as one stack of panes. See the top of this file.
struct SettingsOneStackView: View {
    let models: SettingsModels
    @Bindable var navigation: SettingsNavigation

    var body: some View {
        let tools = ToolsStackPanes(model: models.tools)
        let history = HistoryStackPanes(model: models.history, panes: models.history.panes)
        let agents = AgentsStackPanes(model: models.agents)
        let search = models.search
        PaneStackView(
            state: navigation.stack,
            stripWidth: { strip in stripWidth(strip, tools: tools, history: history, agents: agents) },
            title: { level in title(level, tools: tools, history: history, agents: agents) },
            rows: { path in rows(path, tools: tools, history: history, agents: agents) },
            // While a search shows results, Escape is the field's, and clears it.
            escape: { path in search.isSearching ? nil : SettingsPaneStack.escape(from: path) },
            resolve: { requested, current in SettingsPaneStack.resolve(requested, from: current, kept: kept) },
            keepsBase: search.isSearching || search.isFocused,
            baseIsLive: search.isSearching,
            baseHeader: { _ in AnyView(SettingsSearchHeader(model: search)) }
        ) { level in
            pane(level, tools: tools, history: history, agents: agents)
        }
        .environment(\.imageData) { [images = models.history.images] in images.data(for: $0) }
        .environment(search)
        .background {
            // Command-F puts the cursor in the search field.
            Button("Search Settings") { search.focus() }
                .keyboardShortcut("f")
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        // The section models are where each section's place is kept. A change there, such as a
        // preview opening a tool, a section shown from the menu, or a path that fell back,
        // moves the window's stack. A change the stack makes is written back to them.
        .onChange(of: keptPath, initial: true) { _, path in
            if navigation.stack.path != path { navigation.stack.path = path }
        }
        .onChange(of: navigation.stack.path) { _, path in keep(path) }
        .onChange(of: models.tools.stack.path, initial: true) { _, _ in models.tools.fallBack() }
        .onChange(of: models.history.stack.path, initial: true) { _, _ in models.history.fallBack() }
        .onChange(of: models.history.panes) { _, _ in models.history.fallBack() }
        .onChange(of: models.agents.agents, initial: true) { _, _ in models.agents.fallBack() }
        .onChange(of: models.agents.stack.path) { _, _ in models.agents.fallBack() }
    }

    // MARK: - The section's own place

    /// The window's path as the section models keep it: the chosen section and its own levels.
    private var keptPath: PaneStackPath {
        SettingsPaneStack.path(section: navigation.section.rawValue, within: kept(navigation.section.rawValue))
    }

    /// A section's own levels, as it was last left, by its id. A section that is not a stack has
    /// none.
    private func kept(_ id: String) -> PaneStackPath {
        switch SettingsSection(rawValue: id) {
        case .tools: models.tools.stack.path
        case .history: models.history.stack.path
        case .agents: models.agents.stack.path
        default: PaneStackPath()
        }
    }

    /// Writes a path the stack moved to back to the section models: the section's own levels
    /// first, then the section, so the kept path matches the window's when both are done.
    private func keep(_ path: PaneStackPath) {
        guard let id = SettingsPaneStack.section(of: path), let section = SettingsSection(rawValue: id) else { return }
        let within = SettingsPaneStack.sectionPath(of: path)
        switch section {
        case .tools: if models.tools.stack.path != within { models.tools.stack.path = within }
        case .history: if models.history.stack.path != within { models.history.stack.path = within }
        case .agents: if models.agents.stack.path != within { models.agents.stack.path = within }
        default: break
        }
        if navigation.section != section { navigation.section = section }
    }

    // MARK: - What the stack asks for

    /// The section a level or strip belongs to: the one the window's path shows.
    private var shownSection: SettingsSection? {
        SettingsPaneStack.section(of: navigation.stack.path).flatMap(SettingsSection.init(rawValue:))
    }

    /// A level as its section counts it: its first level at depth 0.
    private func inSection(_ level: PaneLevel) -> PaneLevel {
        PaneLevel(
            depth: SettingsPaneStack.depthInSection(level.depth), path: SettingsPaneStack.sectionPath(of: level.path),
            topDepth: SettingsPaneStack.depthInSection(level.topDepth))
    }

    private func stripWidth(
        _ strip: PaneStrip, tools: ToolsStackPanes, history: HistoryStackPanes, agents: AgentsStackPanes
    ) -> CGFloat {
        // The section list asks for its whole width. The stack's layout narrows it, and then
        // covers it, as the window narrows.
        guard strip.depth > 0 else { return SettingsSectionListPane.width }
        let strip = PaneStrip(
            depth: SettingsPaneStack.depthInSection(strip.depth), topDepth: SettingsPaneStack.depthInSection(strip.topDepth))
        switch shownSection {
        case .tools: return tools.stripWidth(strip)
        case .history: return history.stripWidth(strip)
        case .agents: return agents.stripWidth(strip)
        default: return 0
        }
    }

    private func title(_ level: PaneLevel, tools: ToolsStackPanes, history: HistoryStackPanes, agents: AgentsStackPanes) -> String {
        guard let id = SettingsPaneStack.section(of: level.path), let section = SettingsSection(rawValue: id) else {
            return SettingsSectionListPane.title
        }
        guard level.depth > SettingsPaneStack.sectionDepth else { return section.title }
        switch section {
        case .tools: return tools.title(inSection(level))
        case .history: return history.title(inSection(level))
        case .agents: return agents.title(inSection(level))
        default: return section.title
        }
    }

    private func rows(_ path: PaneStackPath, tools: ToolsStackPanes, history: HistoryStackPanes, agents: AgentsStackPanes) -> [String] {
        guard let id = SettingsPaneStack.section(of: path) else { return navigation.sections.map(\.rawValue) }
        let within = SettingsPaneStack.sectionPath(of: path)
        switch SettingsSection(rawValue: id) {
        case .tools: return tools.rows(within)
        case .history: return history.rows(within)
        case .agents: return agents.rows(within)
        default: return []
        }
    }

    @ViewBuilder
    private func pane(_ level: PaneLevel, tools: ToolsStackPanes, history: HistoryStackPanes, agents: AgentsStackPanes) -> some View {
        if let id = SettingsPaneStack.section(of: level.path), let section = SettingsSection(rawValue: id) {
            switch section {
            case .tools:
                tools.pane(inSection(level))
            case .history:
                history.pane(inSection(level))
                    .onAppear { if level.depth == SettingsPaneStack.sectionDepth { models.history.reload() } }
            case .agents:
                agents.pane(inSection(level))
            default:
                // A minimum of zero keeps a section's ideal size, such as a long line in the
                // instructions editor, from pushing the window or the panes around.
                SettingsSearchScroller(section: section) {
                    SettingsSectionContent(section: section, models: models)
                }
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            }
        } else if models.search.isSearching {
            SettingsSearchResults(model: models.search)
                .frame(width: SettingsSectionListPane.width)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            SettingsSectionListPane(navigation: navigation)
        }
    }
}

/// The base of Settings as one stack: the sections, each with its icon and name, the chosen one
/// marked. It is always under the chosen section, so it is a covered pane, and a click on a
/// section in the part that shows picks it.
struct SettingsSectionListPane: View {
    /// The pane's name, for its "Back to" button.
    static let title = "Sections"
    /// The list's width. It is fixed: it cannot be dragged wider or collapsed.
    static let width: CGFloat = 200

    @Bindable var navigation: SettingsNavigation
    @Environment(\.paneStack) private var stack

    var body: some View {
        // A render draws offscreen, where the sidebar's selection material comes out as a solid
        // block over the row. It selects nothing there and draws the highlight itself, as
        // meeting-agenda-clock does. See `PreviewRender`.
        List(selection: Binding<SettingsSection?>(
            get: { PreviewRender.isRendering ? nil : navigation.section },
            set: { if let section = $0, section != navigation.section { stack.open(section.rawValue) } }
        )) {
            ForEach(navigation.sections) { section in
                // The sidebar style draws the selected row's title in a heavier weight, which
                // widens it. A weight set on the title's own Text overrides that, so the row keeps
                // one weight across hover and selection. On the Label it has no effect.
                Label {
                    Text(section.title).fontWeight(.regular)
                } icon: {
                    Image(systemName: section.symbolName)
                }
                // The row's whole width and height, so a click anywhere on it in the strip finds
                // it. The List's rows are about 32 points apart, and a label is 17 to 24 tall by
                // its icon, so each reaches 8 points up and down, and the rows' places meet.
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    Color.clear
                        .anchorPreference(key: PaneItemAnchors.self, value: .bounds) { [section.rawValue: $0] }
                        .padding(.vertical, -8)
                }
                .tag(section)
                .listRowBackground(
                    PreviewRender.isRendering && navigation.section == section
                        ? RoundedRectangle(cornerRadius: 8)
                            .fill(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                            .padding(.horizontal, 10)
                        : nil)
            }
        }
        .listStyle(.sidebar)
        .frame(width: Self.width)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
