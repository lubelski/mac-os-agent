import Foundation

/// What Return does on a launcher row. The launcher's window carries it out.
public enum LauncherAction: Equatable, Sendable {
    /// Opens the app or runs the quick action the results offered, as the panel's instant row
    /// would, and learns the choice for the typed text.
    case takeInstant(InstantActionCandidate, typed: String)
    /// Hands the text to the agent in the panel, which holds the one conversation.
    case askAgent(String)
    /// Opens the app, or brings it forward when it runs.
    case open(InstalledApplication)
    case hide(InstalledApplication)
    case quit(InstalledApplication)
    case showInFinder(InstalledApplication)
    /// Brings one of the app's windows forward.
    case raise(LauncherWindow, of: InstalledApplication)
    /// Opens Privacy & Security, Accessibility, in System Settings. It grants nothing itself.
    case openAccessibilitySettings
}

/// One of an app's windows, as the launcher lists it.
public struct LauncherWindow: Equatable, Sendable, Identifiable {
    /// Its place in the app's list of windows when it was read, with its title, so it can be
    /// found again to raise it.
    public var index: Int
    public var title: String
    public var isMinimized: Bool

    public init(index: Int, title: String, isMinimized: Bool = false) {
        self.index = index
        self.title = title
        self.isMinimized = isMinimized
    }

    public var id: String { "window:\(index):\(title)" }
}

/// Whether an app runs, as its level needs to know.
public enum LauncherApplicationState: Equatable, Sendable {
    case notRunning
    case running(isHidden: Bool)
}

/// An app's windows, or why they cannot be listed.
public enum LauncherWindowList: Equatable, Sendable {
    case listed([LauncherWindow])
    /// Listing another app's windows needs Accessibility, which the app does not have.
    case needsAccessibility
    case notRunning
}

/// What the launcher reads from the Mac. The app gives it the instant actions and the running
/// apps. Tests stand in their own.
@MainActor
public protocol LauncherSource: AnyObject {
    /// The apps and quick actions the text matches, best first, as the instant path ranks them.
    func matches(for text: String) -> [InstantActionCandidate]
    func state(of application: InstalledApplication) -> LauncherApplicationState
    func windows(of application: InstalledApplication) -> LauncherWindowList
}

/// One row of a launcher panel.
public struct LauncherRow: Equatable, Sendable, Identifiable {
    public enum Icon: Equatable, Sendable {
        case application(InstalledApplication)
        case quickAction
        /// The agent's sparkle, for a row that hands text to it.
        case agent
        /// An SF Symbol, by name.
        case symbol(String)
    }

    public var id: String
    public var title: String
    /// A quiet line beside the title, such as the quoted text a request will send.
    public var detail: String?
    public var icon: Icon
    /// The level → opens, if any.
    public var opens: LauncherLevel.Kind?
    /// What Return does. Nil on a row whose Return opens its level instead, or does nothing.
    public var action: LauncherAction?
    /// Kept whatever is typed, as a row that sends the typed text is.
    public var isPinned = false
    /// Drawn quieter, for a row that says why something is not there.
    public var isNotice = false

    public init(
        id: String, title: String, detail: String? = nil, icon: LauncherRow.Icon, opens: LauncherLevel.Kind? = nil,
        action: LauncherAction? = nil, isPinned: Bool = false, isNotice: Bool = false
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.icon = icon
        self.opens = opens
        self.action = action
        self.isPinned = isPinned
        self.isNotice = isNotice
    }
}

/// One panel of the launcher: the results, or a level opened from a row.
public struct LauncherLevel: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// The first panel, under the bar: what the typed text matches.
        case results
        /// Things to do with an app.
        case application(InstalledApplication)
        /// An app's windows.
        case windows(InstalledApplication)
    }

    public var kind: Kind
    /// Its name in the path, such as the app's name.
    public var title: String
    /// What was typed while this level was on top. Each level keeps its own.
    public var query = ""
    /// The rows as they show for the query.
    public private(set) var rows: [LauncherRow] = []
    public var selection = 0
    /// Every row before filtering, read once when the level opened. The results have none:
    /// they are matched again for each change to the text.
    var items: [LauncherRow] = []

    public var selectedRow: LauncherRow? { rows.indices.contains(selection) ? rows[selection] : nil }

    mutating func setRows(_ rows: [LauncherRow]) {
        self.rows = rows
        selection = min(selection, max(0, rows.count - 1))
    }
}

/// The launcher's levels and the keys that move through them: the results under the bar, and
/// each level opened from a row over the one before. Every rule is here, so it can be tested
/// without a window.
///
/// - ↑ and ↓ move the selection in the top panel, and stop at its ends.
/// - → on a row that has a level opens it. Return runs the selected row, or opens its level
///   when that is all the row does.
/// - ← and Escape close the top level. Escape with only the results open closes the launcher.
/// - Typing changes the top level's text. At the results it matches apps and quick actions,
///   with a last row that sends the text to the agent. At a deeper level it filters the rows,
///   and a pinned row, such as asking the agent about the app, stays.
@MainActor
public struct LauncherNavigation {
    public private(set) var levels: [LauncherLevel]
    /// Held weakly, since the window's model is usually both the source and the navigation's
    /// owner.
    public private(set) weak var source: (any LauncherSource)?

    public init(source: any LauncherSource) {
        self.source = source
        levels = [LauncherLevel(kind: .results, title: "Results")]
    }

    /// How many levels are open over the results.
    public var depth: Int { levels.count - 1 }
    public var top: LauncherLevel { levels[levels.count - 1] }
    public var text: String { top.query }

    /// The path the bar's second row shows deeper than the results: the app, then the action.
    public var breadcrumbs: [String] { levels.dropFirst().map(\.title) }

    /// Starts over, with nothing typed and only the results.
    public mutating func reset() {
        levels = [LauncherLevel(kind: .results, title: "Results")]
    }

    /// The text in the bar changed.
    public mutating func type(_ text: String) {
        guard text != top.query else { return }
        levels[depth].query = text
        levels[depth].selection = 0
        refresh(depth)
    }

    /// Reads the top level's rows again for its text.
    public mutating func refresh() {
        refresh(depth)
    }

    private mutating func refresh(_ index: Int) {
        let level = levels[index]
        let query = level.query.trimmingCharacters(in: .whitespacesAndNewlines)
        switch level.kind {
        case .results:
            var rows = (source?.matches(for: level.query) ?? []).map { Self.row(for: $0, typed: level.query) }
            if !query.isEmpty {
                rows.append(LauncherRow(
                    id: "ask", title: "Ask the Agent", detail: Self.quoted(query), icon: .agent,
                    action: .askAgent(query), isPinned: true))
            }
            levels[index].setRows(rows)
        case .application(let application):
            var rows = level.items.filter { LauncherFilter.matches($0.title, query: query) }
            rows.append(Self.askAboutRow(application, query: query))
            levels[index].setRows(rows)
        case .windows:
            let filtered = level.items.filter { $0.isNotice || LauncherFilter.matches($0.title, query: query) }
            levels[index].setRows(filtered)
        }
    }

    /// ↑ or ↓. False when the top panel has no rows.
    @discardableResult
    public mutating func move(by offset: Int) -> Bool {
        let count = top.rows.count
        guard count > 0 else { return false }
        levels[depth].selection = min(max(0, top.selection + offset), count - 1)
        return true
    }

    /// Selects a row of the top panel, such as one the pointer clicked.
    public mutating func select(_ index: Int) {
        guard top.rows.indices.contains(index) else { return }
        levels[depth].selection = index
    }

    /// →. Opens the selected row's level. False when the row has none, or the stack is as deep
    /// as it goes, so the key moves the caret as usual.
    @discardableResult
    public mutating func openSelected() -> Bool {
        guard depth < LauncherLayout.maximumDepth, let kind = top.selectedRow?.opens else { return false }
        open(kind)
        return true
    }

    /// Opens a level over the top one, with nothing typed in it.
    public mutating func open(_ kind: LauncherLevel.Kind) {
        var level: LauncherLevel
        switch kind {
        case .results:
            return
        case .application(let application):
            level = LauncherLevel(kind: kind, title: application.name)
            level.items = Self.actions(for: application, state: source?.state(of: application) ?? .notRunning)
        case .windows(let application):
            level = LauncherLevel(kind: kind, title: "Windows")
            level.items = Self.windowRows(for: application, list: source?.windows(of: application) ?? .notRunning)
        }
        levels.append(level)
        refresh(depth)
    }

    /// ←. Closes the top level. False with only the results open.
    @discardableResult
    public mutating func goBack() -> Bool {
        guard depth > 0 else { return false }
        levels.removeLast()
        return true
    }

    /// Escape: back one level, or true for "close the launcher" with only the results open.
    public mutating func escape() -> LauncherEscape {
        goBack() ? .wentBack : .close
    }

    /// Return. What the selected row does, or nil when it opened its level or does nothing.
    public mutating func submit() -> LauncherAction? {
        guard let row = top.selectedRow else { return nil }
        if let action = row.action { return action }
        if row.opens != nil { openSelected() }
        return nil
    }

    /// Command and a digit on the results: that row's action, counting from 1.
    public func action(atResult number: Int) -> LauncherAction? {
        guard depth == 0, number >= 1, number <= levels[0].rows.count else { return nil }
        return levels[0].rows[number - 1].action
    }

    // MARK: - Rows

    static func row(for candidate: InstantActionCandidate, typed: String) -> LauncherRow {
        switch candidate.target {
        case .application(let application):
            LauncherRow(
                id: candidate.id, title: candidate.title, icon: .application(application),
                opens: .application(application), action: .takeInstant(candidate, typed: typed))
        case .quickAction:
            LauncherRow(
                id: candidate.id, title: candidate.title, detail: candidate.detail, icon: .quickAction,
                action: .takeInstant(candidate, typed: typed))
        }
    }

    /// What can be done with an app, as it is now: open it, and while it runs, show its windows,
    /// hide it, and quit it.
    static func actions(for application: InstalledApplication, state: LauncherApplicationState) -> [LauncherRow] {
        let id = application.path
        var rows = [
            LauncherRow(
                id: "open:\(id)", title: "Open", detail: state == .notRunning ? nil : "Running",
                icon: .application(application), action: .open(application)),
        ]
        if case .running(let isHidden) = state {
            rows.append(LauncherRow(
                id: "windows:\(id)", title: "Show Windows", icon: .symbol("macwindow.on.rectangle"),
                opens: .windows(application)))
            if !isHidden {
                rows.append(LauncherRow(id: "hide:\(id)", title: "Hide", icon: .symbol("eye.slash"), action: .hide(application)))
            }
            rows.append(LauncherRow(id: "quit:\(id)", title: "Quit", icon: .symbol("xmark.circle"), action: .quit(application)))
        }
        rows.append(LauncherRow(
            id: "finder:\(id)", title: "Show in Finder", icon: .symbol("folder"), action: .showInFinder(application)))
        return rows
    }

    /// The row that asks the agent about an app. With nothing typed it says where the words go,
    /// and Return does nothing.
    static func askAboutRow(_ application: InstalledApplication, query: String) -> LauncherRow {
        LauncherRow(
            id: "ask:\(application.path)", title: "Ask the Agent About \(application.name)",
            detail: query.isEmpty ? "Type a question in the bar" : quoted(query), icon: .agent,
            action: query.isEmpty ? nil : .askAgent(requestAbout(application, query: query)), isPinned: true)
    }

    /// The message the agent gets for a question about an app.
    public static func requestAbout(_ application: InstalledApplication, query: String) -> String {
        let id = application.bundleIdentifier.map { ", \($0)" } ?? ""
        return "About the app \(application.name) (\(application.path)\(id)): \(query)"
    }

    static func windowRows(for application: InstalledApplication, list: LauncherWindowList) -> [LauncherRow] {
        switch list {
        case .listed(let windows) where windows.isEmpty:
            return [LauncherRow(
                id: "no-windows", title: "\(application.name) has no open windows", icon: .symbol("macwindow"),
                isNotice: true)]
        case .listed(let windows):
            return windows.map { window in
                LauncherRow(
                    id: window.id, title: window.title.isEmpty ? "Untitled window" : window.title,
                    detail: window.isMinimized ? "Minimized" : nil, icon: .symbol("macwindow"),
                    action: .raise(window, of: application))
            }
        case .needsAccessibility:
            return [LauncherRow(
                id: "needs-accessibility",
                title: "Listing another app's windows needs Accessibility access",
                detail: "In Privacy & Security", icon: .symbol("lock"),
                action: .openAccessibilitySettings, isNotice: true)]
        case .notRunning:
            return [LauncherRow(
                id: "not-running", title: "\(application.name) is not running", icon: .symbol("macwindow"), isNotice: true)]
        }
    }

    /// Typed words in the path or a row: quoted, and cut at the end when long.
    public static func quoted(_ text: String, limit: Int = 60) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cut = text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
        return "\u{201C}\(cut)\u{201D}"
    }
}

/// What Escape did.
public enum LauncherEscape: Equatable, Sendable {
    case wentBack
    case close
}

/// How typing at a level deeper than the results narrows its rows.
public enum LauncherFilter {
    /// True when every typed word starts a word of the title, or the title contains the text,
    /// ignoring case and accents. Empty text keeps every row.
    public static func matches(_ title: String, query: String) -> Bool {
        let query = fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !query.isEmpty else { return true }
        let title = fold(title)
        if title.contains(query) { return true }
        let words = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return query.split(separator: " ").allSatisfy { part in words.contains { $0.hasPrefix(part) } }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
