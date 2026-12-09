import Foundation

// Tool bundles: what an agent is given, in place of single tools. A bundle is a few tools that
// go together, the way an MCP server delivers its tools. The app's built-in tools are grouped
// into bundles here, and each MCP server is one bundle of its own.
//
// Some tools are part of every agent and belong to no bundle: what reads its own chat history
// and loads skills, `set_links`, `find_tools` and `use_tool`, and `run_script`. The memory tools
// follow the agent's memory switch instead.

/// One bundle as Settings lists it and the factory filters by.
public struct ToolBundle: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Built into the app.
        case app
        /// One MCP server's tools.
        case mcpServer
    }

    /// One tool in a bundle: the name the model calls it by, and what Settings shows.
    public struct Tool: Identifiable, Equatable, Sendable {
        public var id: String { name }
        /// The tool's name in requests. An MCP tool's has its server's prefix.
        public var name: String
        /// Its name within the bundle: an MCP tool's without the server's prefix.
        public var title: String
        /// The first line of its description.
        public var summary: String

        public init(name: String, title: String? = nil, summary: String = "") {
            self.name = name
            self.title = title ?? name
            self.summary = summary
        }
    }

    /// `app:<name>` for a built-in bundle, `mcp:<server>` for an MCP server's.
    public var id: String
    public var title: String
    public var kind: Kind
    /// An SF Symbol for the bundle's row.
    public var symbolName: String
    public var tools: [Tool]

    public init(id: String, title: String, kind: Kind, symbolName: String, tools: [Tool]) {
        self.id = id
        self.title = title
        self.kind = kind
        self.symbolName = symbolName
        self.tools = tools
    }

    /// The id of an MCP server's bundle.
    public static func mcpID(_ server: String) -> String { "mcp:\(server)" }

    /// "Built into the app" or "MCP server", for the bundle's second line.
    public var kindTitle: String {
        switch kind {
        case .app: "Built into the app"
        case .mcpServer: "MCP server"
        }
    }

    /// The bundle's second line: "Built into the app · 6 tools", or "MCP server · 4 of 52 tools"
    /// when it is narrowed.
    public func detail(_ setting: AgentBundleSetting) -> String {
        let count = tools.count
        if case .narrowed(let names) = setting {
            let kept = tools.filter { names.contains($0.name) }.count
            return "\(kindTitle) · \(kept) of \(count) tools"
        }
        return "\(kindTitle) · \(count == 1 ? "1 tool" : "\(count) tools")"
    }
}

/// How one agent has one bundle.
public enum AgentBundleSetting: Equatable, Hashable, Sendable {
    /// Every tool in it. What an agent has for a bundle it has no record of.
    case on
    /// In the agent's list, switched off: none of its tools.
    case off
    /// Only these of its tools, by their names in requests.
    case narrowed(Set<String>)
    /// Not in the agent's list. Add Bundle… brings it back.
    case removed

    /// True when the bundle shows in the agent's list of bundles, on or off.
    public var isListed: Bool { self != .removed }

    /// True when any of its tools reach the agent.
    public var isOn: Bool {
        switch self {
        case .on, .narrowed: true
        case .off, .removed: false
        }
    }

    /// Whether the tool named `name` reaches the agent.
    public func includes(_ name: String) -> Bool {
        switch self {
        case .on: true
        case .narrowed(let names): names.contains(name)
        case .off, .removed: false
        }
    }


    init?(json: JSONValue) {
        switch json {
        case .string("on"): self = .on
        case .string("off"): self = .off
        case .string("removed"): self = .removed
        case .array(let items):
            let names = items.compactMap(\.stringValue)
            guard names.count == items.count else { return nil }
            self = .narrowed(Set(names))
        default: return nil
        }
    }
}

/// As `agents.json` keeps it: "on", "off", "removed", or the sorted list of tools kept.
extension AgentBundleSetting: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let names = try? container.decode([String].self) {
            self = .narrowed(Set(names))
            return
        }
        switch try container.decode(String.self) {
        case "on": self = .on
        case "off": self = .off
        case "removed": self = .removed
        case let other:
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown bundle setting \(other)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .on: try container.encode("on")
        case .off: try container.encode("off")
        case .removed: try container.encode("removed")
        case .narrowed(let names): try container.encode(names.sorted())
        }
    }
}

/// One agent's bundles, by bundle id. A bundle with no record is on, so a file from before
/// bundles, a new agent, and an MCP server added later all give the agent every bundle.
public struct AgentToolBundles: Equatable, Hashable, Sendable, Codable {
    public var settings: [String: AgentBundleSetting]

    public init(_ settings: [String: AgentBundleSetting] = [:]) {
        self.settings = settings
    }

    public subscript(bundleID: String) -> AgentBundleSetting {
        get { settings[bundleID] ?? .on }
        set { settings[bundleID] = newValue == .on ? nil : newValue }
    }

    /// True when the agent has every bundle whole, as before bundles.
    public var isEveryBundleOn: Bool { settings.isEmpty }

    /// Sets the tools kept from a bundle: all of them is on, none is off.
    public mutating func keep(_ names: Set<String>, of bundle: ToolBundle) {
        let all = Set(bundle.tools.map(\.name))
        let kept = names.intersection(all)
        self[bundle.id] = kept == all ? .on : kept.isEmpty ? .off : .narrowed(kept)
    }

    /// The names of the tools that reach the agent, from the catalog's bundles. Tools that
    /// belong to no bundle are not in it, and reach every agent.
    public func excludedToolNames(in catalog: [ToolBundle]) -> Set<String> {
        var excluded = Set<String>()
        for bundle in catalog {
            let setting = self[bundle.id]
            for tool in bundle.tools where !setting.includes(tool.name) { excluded.insert(tool.name) }
        }
        return excluded
    }

    /// The bundles in the agent's list, on or off, in the catalog's order.
    public func listed(in catalog: [ToolBundle]) -> [ToolBundle] {
        catalog.filter { self[$0.id].isListed }
    }

    /// The bundles that are on, and the tools they give, as "4 bundles · 20 tools".
    public func describe(in catalog: [ToolBundle]) -> String {
        let on = catalog.filter { self[$0.id].isOn }
        let tools = on.reduce(0) { total, bundle in total + bundle.tools.filter { self[bundle.id].includes($0.name) }.count }
        return "\(on.count == 1 ? "1 bundle" : "\(on.count) bundles") · \(tools == 1 ? "1 tool" : "\(tools) tools")"
    }

    public init(from decoder: any Decoder) throws {
        settings = try decoder.singleValueContainer().decode([String: AgentBundleSetting].self).filter { $0.value != .on }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(settings)
    }

    /// Reads the record, leaving out any entry it cannot read, with a line for each.
    static func parse(_ value: JSONValue?, agent: String) -> (bundles: AgentToolBundles, problems: [String]) {
        guard let value else { return (AgentToolBundles(), []) }
        guard case .object(let object) = value else {
            return (AgentToolBundles(), ["\(agent)'s bundles are not an object, so every bundle is on."])
        }
        var bundles = AgentToolBundles()
        var problems: [String] = []
        for (id, entry) in object.sorted(by: { $0.key < $1.key }) {
            if let setting = AgentBundleSetting(json: entry) {
                bundles[id] = setting
            } else {
                problems.append("\(agent)'s bundle \(id) is not on, off, removed, or a list of tools, so it is on.")
            }
        }
        return (bundles, problems)
    }
}

/// The bundles there are: the app's, then one per MCP server, from the tools a run has.
public enum ToolBundleCatalog {
    /// A built-in bundle: its id, title, symbol, and its tools' names.
    struct AppBundle {
        var name: String
        var title: String
        var symbolName: String
        var tools: [String]
    }

    /// The app's bundles, in the order Settings lists them.
    static let appBundles: [AppBundle] = [
        AppBundle(name: "apps", title: "Apps", symbolName: "app.badge", tools: [
            SearchApplicationsTool.name, OpenApplicationTool.name, ListRunningApplicationsTool.name,
            QuitOrHideApplicationTool.name,
        ]),
        AppBundle(name: "shell", title: "Shell Commands", symbolName: "terminal", tools: [ShellCommandTool.name]),
        AppBundle(name: "files", title: "Files and Folders", symbolName: "folder", tools: [OpenItemTool.name, FindFilesTool.name]),
        AppBundle(name: "system", title: "System", symbolName: "desktopcomputer", tools: [
            ReadClipboardTool.name, WriteClipboardTool.name, SetDesktopPictureTool.name,
        ]),
        AppBundle(name: "reminders", title: "Reminders", symbolName: "checklist", tools: [ReadRemindersTool.name, ChangeRemindersTool.name]),
        AppBundle(name: "calendar", title: "Calendar", symbolName: "calendar", tools: [ReadEventsTool.name, ChangeEventsTool.name]),
        AppBundle(name: "themes", title: "Themes", symbolName: "paintpalette", tools: [ReadThemesTool.name, ChangeThemeTool.name]),
        AppBundle(name: "quick-actions", title: "Quick Actions", symbolName: "bolt", tools: [
            ReadQuickActionsTool.name, ChangeQuickActionTool.name,
        ]),
        AppBundle(name: "web-search", title: "Web Search", symbolName: "globe", tools: [SearchWebTool.name, hostedWebSearch]),
        AppBundle(name: "settings", title: "Settings", symbolName: "gearshape", tools: []),
    ]

    /// The provider's own web search, which the app turns on in a request rather than sending
    /// as a tool. It stands in the Web Search bundle as a tool of that name.
    public static let hostedWebSearch = "web_search"

    /// The id of the bundle that holds the settings group, behind `find_tools` and `use_tool`.
    public static let settingsID = "app:settings"
    /// The id of the Web Search bundle.
    public static let webSearchID = "app:web-search"

    /// The tools every agent has, which belong to no bundle. The memory tools follow the
    /// memory switch and are not here.
    public static let everyAgentHas: Set<String> = [
        LoadSkillTool.name, SearchHistoryTool.name, ReadEpisodeTool.name, SetLinksTool.name,
        FindToolsTool.name, UseToolTool.name, RunScriptTool.name,
    ]

    /// The bundles for a run's tools. A bundle with no tools in this run is left out, such as
    /// Web Search with web search off.
    ///
    /// - Parameters:
    ///   - tools: Every tool an agent could have: the built-in ones and the MCP servers'.
    ///   - onDemandGroups: The groups behind `find_tools` and `use_tool`. The settings group's
    ///     tools are the Settings bundle.
    ///   - offersHostedWebSearch: Whether requests offer the provider's web search.
    public static func make(
        tools: [any AgentTool], onDemandGroups: [OnDemandToolGroup], offersHostedWebSearch: Bool
    ) -> [ToolBundle] {
        let byName = Dictionary(tools.map { ($0.definition.name, $0) }, uniquingKeysWith: { first, _ in first })
        func entry(_ tool: any AgentTool) -> ToolBundle.Tool {
            let summary = ToolSummary(tool)
            return ToolBundle.Tool(name: summary.name, title: summary.nameInGroup, summary: summary.shortDescription)
        }
        var bundles: [ToolBundle] = []
        for app in appBundles {
            var members: [ToolBundle.Tool] = app.tools.compactMap { name in
                if name == hostedWebSearch {
                    return offersHostedWebSearch ? ToolBundle.Tool(name: name, title: name, summary: "The model provider's own web search.") : nil
                }
                return byName[name].map(entry)
            }
            if "app:\(app.name)" == settingsID {
                members = onDemandGroups.first { $0.name == SettingsToolGroup.name }?.tools.map(entry) ?? []
            }
            guard !members.isEmpty else { continue }
            bundles.append(ToolBundle(id: "app:\(app.name)", title: app.title, kind: .app, symbolName: app.symbolName, tools: members))
        }
        var servers: [String: [ToolBundle.Tool]] = [:]
        var titles: [String: String] = [:]
        for tool in tools {
            guard let mcp = tool as? MCPTool else { continue }
            servers[mcp.server, default: []].append(entry(mcp))
            // The server's name as people know it: the owner's, or its own made readable.
            if titles[mcp.server] == nil { titles[mcp.server] = mcp.displayNames.server }
        }
        for server in servers.keys.sorted() {
            bundles.append(ToolBundle(
                id: ToolBundle.mcpID(server), title: titles[server] ?? server, kind: .mcpServer, symbolName: "server.rack",
                tools: servers[server, default: []].sorted { $0.name < $1.name }))
        }
        return bundles
    }
}
