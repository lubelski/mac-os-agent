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
    /// Opens the app as any other, with no new window, for one that otherwise opens one.
    case bringToFront(InstalledApplication)
    case hide(InstalledApplication)
    case quit(InstalledApplication)
    case showInFinder(InstalledApplication)
    /// Brings one of the app's windows forward.
    case raise(LauncherWindow, of: InstalledApplication)
    /// Opens Privacy & Security, Accessibility, in System Settings. It grants nothing itself.
    case openAccessibilitySettings
    /// With named agents: brings the agent's chat forward.
    case openChat(agentID: String)
    /// Sends the text to the agent and brings its chat forward, as sending always does.
    case sendToAgent(String, agentID: String)
    /// Sends what the clipboard holds, text or images, to the agent.
    case sendClipboard(agentID: String)
    /// Asks for a file with the open panel and sends it to the agent.
    case sendFile(agentID: String)
    /// Opens the agent's About window.
    case showAbout(agentID: String)
    /// Opens Settings, at the agent when Settings can show one.
    case openAgentSettings(agentID: String)
    /// Opens the default browser at a web search for the text. See `LauncherSearch`.
    case searchWeb(String)
    /// Opens the default browser at a Wikipedia search for the text.
    case searchWikipedia(String)
    /// Opens Settings, at Agents when Settings can show it, to add one.
    case addAgent
}

/// An agent as the launcher lists it, with named agents on: who it is and what it is doing now.
public struct LauncherAgent: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var subtitle: String
    public var isWorking: Bool
    /// Its replies that arrived while its chat was away.
    public var unread: Int
    /// The agent a request that names no other goes to.
    public var isDefault: Bool

    public init(id: String, name: String, subtitle: String, isWorking: Bool = false, unread: Int = 0, isDefault: Bool = false) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.isWorking = isWorking
        self.unread = unread
        self.isDefault = isDefault
    }

    /// Its subtitle, with " · working" after it while a task runs.
    public var status: String {
        guard isWorking else { return subtitle }
        return subtitle.isEmpty ? "Working" : "\(subtitle) · working"
    }

    /// "Bob's", for a row such as "Open Bob's Chat". Agents have no pronouns in the app.
    public var possessive: String { "\(name)'s" }
}

/// Where the launcher sends a search. One constant each, so the engine is easy to change.
public enum LauncherSearch {
    /// DuckDuckGo: no account, no tracking, and the same results whatever browser opens it.
    public static let webSearchURL = "https://duckduckgo.com/?q="
    public static let wikipediaSearchURL = "https://en.wikipedia.org/wiki/Special:Search?search="

    public static func webSearch(_ text: String) -> URL? { url(webSearchURL, text) }
    public static func wikipedia(_ text: String) -> URL? { url(wikipediaSearchURL, text) }

    private static func url(_ base: String, _ text: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines).addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return URL(string: base + query)
    }
}

/// The one line "Send the Clipboard" shows under it: what the clipboard holds.
public enum LauncherClipboard {
    /// An image file's name, "An image", "3 images", or the text's first line, cut short. Nil
    /// when the clipboard holds neither text nor an image, so the row is left out.
    public static func summary(imageFileNames: [String], imageCount: Int, text: String?) -> String? {
        if imageCount == 1, let name = imageFileNames.first { return name }
        if imageCount == 1 { return "An image" }
        if imageCount > 1 { return "\(imageCount) images" }
        let line = (text ?? "").split(whereSeparator: \.isNewline).first.map {
            $0.trimmingCharacters(in: .whitespaces)
        } ?? ""
        guard !line.isEmpty else { return nil }
        return line.count > 60 ? String(line.prefix(59)) + "…" : line
    }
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
    /// The agents, in the roster's order, and possibly none.
    func agents() -> [LauncherAgent]
    /// What "Send the Clipboard" says it would send, or nil to leave the row out.
    func clipboardSummary() -> String?
}

extension LauncherSource {
    public func agents() -> [LauncherAgent] { [] }
    public func clipboardSummary() -> String? { nil }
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
    /// A quiet line under the title, such as an agent's subtitle.
    public var subtitle: String?
    /// A small count before the ›, such as an agent's unread replies. Nil or 0 shows none.
    public var badge: Int?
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
        id: String, title: String, detail: String? = nil, subtitle: String? = nil, badge: Int? = nil,
        icon: LauncherRow.Icon, opens: LauncherLevel.Kind? = nil,
        action: LauncherAction? = nil, isPinned: Bool = false, isNotice: Bool = false
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.subtitle = subtitle
        self.badge = badge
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
        /// With named agents: what can be done with an agent, by its id.
        case agent(String)
        /// A message to the agent, typed in the bar.
        case message(String)
        /// The agents other than the default one, to send this text to.
        case sendTo(String)
    }

    /// A level's name over a quiet line, at the top of its panel, such as an agent's name over
    /// its subtitle and status.
    public struct Header: Equatable, Sendable {
        public var title: String
        public var subtitle: String
    }

    public var kind: Kind
    /// Its name in the path, such as the app's name.
    public var title: String
    public var header: Header?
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
/// Keyboard focus is in one of two places, and only one shows at a time (`LauncherFocus`):
///
/// - In the field, when the launcher opens and after typing. The caret shows, ← and → move it,
///   and the row Return runs is marked quietly as the default. ↓ or Tab moves focus to the list,
///   on that row.
/// - In the list. The caret is hidden, the row is fully marked, ↑ and ↓ move it and stop at the
///   ends, and ↑ on the first row gives focus back to the field. → opens the row's level and ←
///   goes back one. Typing gives focus back to the field.
///
/// - A level opened with → or Return starts with focus in its list, and going back to a level
///   finds focus in its list, where it was when the level above opened.
/// - Return runs the selected row in either place, or opens its level when that is all it does.
/// - Escape closes the top level. Escape with only the results open closes the launcher.
/// - Typing changes the top level's text. At the results it matches apps and quick actions,
///   with a last row that sends the text to the agent. At a deeper level it filters the rows,
///   and a pinned row, such as asking the agent about the app, stays.
@MainActor
public struct LauncherNavigation {
    public private(set) var levels: [LauncherLevel]
    /// Where keyboard focus is: the field with its caret, or the top panel's list.
    public private(set) var focus = LauncherFocus.field
    /// Held weakly, since the window's model is usually both the source and the navigation's
    /// owner.
    public private(set) weak var source: (any LauncherSource)?

    /// The agents as last read.
    public private(set) var agents: [LauncherAgent] = []

    public init(source: any LauncherSource) {
        self.source = source
        levels = [LauncherLevel(kind: .results, title: "Results")]
    }

    public func agent(_ id: String) -> LauncherAgent? {
        agents.first { $0.id == id }
    }

    /// The field's placeholder at the top level, or nil for the launcher's own.
    public var placeholder: String? {
        switch top.kind {
        case .agent(let id): agent(id).map { "Filter, or type a message to \($0.name)" }
        case .message(let id): agent(id).map { "Type a message to \($0.name)" }
        case .sendTo: "Filter the agents"
        default: nil
        }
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
        focus = .field
    }

    /// The text in the bar changed. Focus goes to the field, which is where the typing went.
    public mutating func type(_ text: String) {
        guard text != top.query else { return }
        focus = .field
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
            let matches = (source?.matches(for: level.query) ?? []).map { Self.row(for: $0, typed: level.query) }
            agents = source?.agents() ?? []
            levels[index].setRows(Self.results(matches: matches, agents: agents, query: query))
        case .agent(let id):
            let rows = level.items.filter { LauncherFilter.matches($0.title, query: query) }
            if rows.isEmpty, !query.isEmpty, let agent = agent(id) {
                levels[index].setRows([Self.sendRow(query, to: agent)])
            } else {
                levels[index].setRows(rows)
            }
        case .message(let id):
            guard let agent = agent(id) else { levels[index].setRows([]); break }
            levels[index].setRows([query.isEmpty
                ? LauncherRow(
                    id: "message:\(id)", title: "Type a message to \(agent.name)", icon: .symbol("arrow.right"), isNotice: true)
                : Self.sendRow(query, to: agent)])
        case .sendTo:
            levels[index].setRows(level.items.filter { LauncherFilter.matches($0.title, query: query) })
        case .application(let application):
            var rows = level.items.filter { LauncherFilter.matches($0.title, query: query) }
            rows.append(Self.askAboutRow(application, query: query))
            levels[index].setRows(rows)
        case .windows:
            let filtered = level.items.filter { $0.isNotice || LauncherFilter.matches($0.title, query: query) }
            levels[index].setRows(filtered)
        }
    }

    /// ↓ or Tab (1), ↑ or Shift-Tab (-1). From the field, ↓ moves focus to the list on the
    /// default row, and ↑ is the field's. In the list they move the selection and stop at the
    /// ends, and ↑ on the first row gives focus back to the field. False when the key is not the
    /// launcher's, so the field handles it.
    @discardableResult
    public mutating func move(by offset: Int) -> Bool {
        let count = top.rows.count
        guard count > 0, offset != 0 else { return false }
        switch focus {
        case .field:
            guard offset > 0 else { return false }
            focus = .list
        case .list:
            if offset < 0, top.selection == 0 {
                focus = .field
            } else {
                levels[depth].selection = min(max(0, top.selection + offset), count - 1)
            }
        }
        return true
    }

    /// →. With focus in the list, opens the selected row's level, and does nothing more on a row
    /// without one. True then, since the key is the launcher's. False with focus in the field, so
    /// the key moves the caret.
    public mutating func arrowRight() -> Bool {
        guard focus == .list else { return false }
        openSelected()
        return true
    }

    /// ←. With focus in the list, goes back one level, and does nothing at the results. True
    /// then. False with focus in the field, so the key moves the caret.
    public mutating func arrowLeft() -> Bool {
        guard focus == .list else { return false }
        goBack()
        return true
    }

    /// Selects a row of the top panel, such as one the pointer clicked, with focus in the list.
    public mutating func select(_ index: Int) {
        guard top.rows.indices.contains(index) else { return }
        levels[depth].selection = index
        focus = .list
    }

    /// Opens the selected row's level, whatever has focus. False when the row has none, or the
    /// stack is as deep as it goes.
    @discardableResult
    public mutating func openSelected() -> Bool {
        guard depth < LauncherLayout.maximumDepth, let kind = top.selectedRow?.opens else { return false }
        open(kind)
        return true
    }

    /// Opens a level over the top one, with nothing typed in it and focus in its list.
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
        case .agent(let id):
            guard let agent = agent(id) else { return }
            level = LauncherLevel(kind: kind, title: agent.name)
            level.header = LauncherLevel.Header(title: agent.name, subtitle: agent.status)
            level.items = Self.agentRows(agent, clipboard: source?.clipboardSummary())
        case .message(let id):
            guard let agent = agent(id) else { return }
            level = LauncherLevel(kind: kind, title: "Message")
            level.header = LauncherLevel.Header(title: agent.name, subtitle: agent.status)
        case .sendTo(let text):
            level = LauncherLevel(kind: kind, title: "Send to…")
            level.items = agents.filter { !$0.isDefault }.map { agent in
                LauncherRow(
                    id: "send-to:\(agent.id)", title: agent.name, subtitle: agent.status, icon: .agent,
                    action: .sendToAgent(text, agentID: agent.id))
            }
        }
        levels.append(level)
        refresh(depth)
        focus = .list
    }

    /// Closes the top level, leaving focus in the list of the level under it. False with only the
    /// results open.
    @discardableResult
    public mutating func goBack() -> Bool {
        guard depth > 0 else { return false }
        levels.removeLast()
        focus = .list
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
    /// hide it, and quit it. Opening an app that opens as a new window says so while it runs,
    /// with a row under it that only brings the app forward.
    static func actions(for application: InstalledApplication, state: LauncherApplicationState) -> [LauncherRow] {
        let id = application.path
        let isRunning = state != .notRunning
        let opensNewWindow = isRunning && NewWindowBrowser(application) != nil
        var rows = [
            LauncherRow(
                id: "open:\(id)", title: opensNewWindow ? "New Window" : "Open",
                detail: isRunning && !opensNewWindow ? "Running" : nil,
                icon: .application(application), action: .open(application)),
        ]
        if opensNewWindow {
            rows.append(LauncherRow(
                id: "front:\(id)", title: "Bring to Front", icon: .symbol("macwindow.stack"), action: .bringToFront(application)))
        }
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

    // MARK: - Agents

    /// The results with named agents on.
    ///
    /// - The agents whose names the text matches come first, as contacts: Return opens the
    ///   agent's chat, and → its level.
    /// - Then the apps and quick actions it matches.
    /// - When anything matched, a last row sends the text to the default agent, pinned as
    ///   a request always has been. With no agents it searches the web instead.
    /// - When nothing matched, the default agent's row comes first, so Return sends to it, then
    ///   "Send to…" with the other agents, then a web search. With no agents, the text can only
    ///   be searched: the web first, then Wikipedia, then a quiet way to add an agent.
    static func results(matches: [LauncherRow], agents: [LauncherAgent], query: String) -> [LauncherRow] {
        guard !query.isEmpty else { return matches }
        let agentRows = agents.filter { LauncherFilter.matches($0.name, query: query) }.map(agentRow)
        let matched = agentRows + matches
        let defaultAgent = agents.first(where: \.isDefault) ?? agents.first
        let search = LauncherRow(
            id: "search-web", title: "Search the Web for \(quoted(query))", subtitle: "Opens in your browser",
            icon: .symbol("arrow.up.right"), action: .searchWeb(query), isPinned: true)
        guard let defaultAgent else {
            if !matched.isEmpty { return matched + [search] }
            return [
                search,
                LauncherRow(
                    id: "search-wikipedia", title: "Search Wikipedia", subtitle: "Opens in your browser",
                    icon: .symbol("book.closed"), action: .searchWikipedia(query), isPinned: true),
                LauncherRow(
                    id: "add-agent", title: "Add an Agent…", subtitle: "Opens Settings › Agents", icon: .symbol("plus"),
                    action: .addAgent, isPinned: true, isNotice: true),
            ]
        }
        if !matched.isEmpty {
            return matched + [LauncherRow(
                id: "send-default", title: "Send \(quoted(query)) to \(defaultAgent.name)", subtitle: defaultAgent.status,
                icon: .agent, action: .sendToAgent(query, agentID: defaultAgent.id), isPinned: true)]
        }
        var rows = [LauncherRow(
            id: "send-default", title: "Send to \(defaultAgent.name)", subtitle: "Default agent · \(defaultAgent.status)",
            icon: .agent, action: .sendToAgent(query, agentID: defaultAgent.id), isPinned: true)]
        let others = agents.filter { $0.id != defaultAgent.id }
        if !others.isEmpty {
            rows.append(LauncherRow(
                id: "send-to", title: "Send to…", subtitle: others.map(\.name).joined(separator: ", "), icon: .agent,
                opens: .sendTo(query), isPinned: true))
        }
        rows.append(search)
        return rows
    }

    /// An agent as a contact in the results: its name over its subtitle and status, its unread
    /// count, Return to open its chat, and → to its level.
    static func agentRow(_ agent: LauncherAgent) -> LauncherRow {
        LauncherRow(
            id: "agent:\(agent.id)", title: agent.name, subtitle: agent.status, badge: agent.unread, icon: .agent,
            opens: .agent(agent.id), action: .openChat(agentID: agent.id))
    }

    /// What can be done with an agent. Opening its chat comes first, so Return does it. Sending
    /// the clipboard is there only when it holds text or an image.
    static func agentRows(_ agent: LauncherAgent, clipboard: String?) -> [LauncherRow] {
        let id = agent.id
        var rows = [
            LauncherRow(
                id: "chat:\(id)", title: "Open \(agent.possessive) Chat", icon: .symbol("macwindow"), action: .openChat(agentID: id)),
            LauncherRow(id: "message:\(id)", title: "Message \(agent.name)", icon: .symbol("arrow.right"), opens: .message(id)),
        ]
        if let clipboard {
            rows.append(LauncherRow(
                id: "clipboard:\(id)", title: "Send the Clipboard", subtitle: clipboard, icon: .symbol("list.clipboard"),
                action: .sendClipboard(agentID: id)))
        }
        rows += [
            LauncherRow(id: "file:\(id)", title: "Send a File…", icon: .symbol("doc"), action: .sendFile(agentID: id)),
            LauncherRow(id: "about:\(id)", title: "About \(agent.name)", icon: .symbol("info.circle"), action: .showAbout(agentID: id)),
            LauncherRow(
                id: "settings:\(id)", title: "Settings for \(agent.name)", icon: .symbol("gearshape"),
                action: .openAgentSettings(agentID: id)),
        ]
        return rows
    }

    /// The row that sends typed text to an agent.
    static func sendRow(_ query: String, to agent: LauncherAgent) -> LauncherRow {
        LauncherRow(
            id: "send:\(agent.id)", title: "Send \(quoted(query)) to \(agent.name)", icon: .agent,
            action: .sendToAgent(query, agentID: agent.id), isPinned: true)
    }

    /// Typed words in the path or a row: quoted, and cut at the end when long.
    public static func quoted(_ text: String, limit: Int = 60) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cut = text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
        return "\u{201C}\(cut)\u{201D}"
    }
}

/// Where the launcher's keyboard focus is. Only one shows at a time: the caret in the field, or
/// the fully marked row in the list.
public enum LauncherFocus: Equatable, Sendable {
    /// The caret shows and ← and → move it. The row Return runs is marked as the default.
    case field
    /// The caret is hidden, the row is marked as selected, and ← and → move through levels.
    case list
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
