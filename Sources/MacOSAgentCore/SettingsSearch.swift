import Foundation

/// One thing the search over Settings can find: a labeled control or group heading in a
/// section, a section itself, or a named thing a section lists, such as an agent or a tool.
///
/// The fixed entries are declared below, one list per section in the order its pane shows
/// them. Each row in the app takes its label from its entry and is marked by it
/// (`settingsSearchMark` in the app), and each group of rows takes its entries' anchor
/// (`settingsSearchGroup`), so the label a person sees and the label the search finds are one
/// string. The named things are made by the app from what each section has at
/// hand when the search runs.
public struct SettingsSearchEntry: Hashable, Sendable, Identifiable {
    public var section: SettingsSection
    /// The setting's own label, as its row shows it.
    public var label: String
    /// Other words a person might type for it, such as "hotkey" for a shortcut.
    public var words: [String]
    /// The group in the section's pane to scroll to, whose row for this entry is marked, or nil
    /// to open the pane at its top. Entries in one group of rows share it.
    public var anchor: String?
    /// What the section opens, for a named thing or a setting deeper than the section's first
    /// pane: dot-separated words in the form `--preview-item` takes for that section, such as
    /// an agent's id and `instructions`. `SettingsSearchEntry.defaultAgent` stands for the
    /// default agent's id. Nil for a setting in the section's first pane.
    public var item: String?

    public var id: String { [section.rawValue, item ?? "", anchor ?? "", label].joined(separator: "|") }

    public init(_ section: SettingsSection, _ label: String, words: [String] = [], anchor: String? = nil, item: String? = nil) {
        self.section = section
        self.label = label
        self.words = words
        self.anchor = anchor
        self.item = item
    }

    /// A section by its own name. It opens the section at its top.
    public static func section(_ section: SettingsSection, words: [String] = []) -> SettingsSearchEntry {
        SettingsSearchEntry(section, section.title, words: words)
    }

    /// The word in `item` that stands for the default agent's id, which only the app knows.
    public static let defaultAgent = "default"
}

/// The search over Settings: which entries match what was typed, and in what order.
///
/// It runs on every keystroke, so it does only string work over a list made ahead of time.
public struct SettingsSearch: Sendable {
    private struct Indexed: Sendable {
        let entry: SettingsSearchEntry
        let labelWords: [String]
        let otherWords: [String]
        let sectionOrder: Int
        let declared: Int
    }

    private let indexed: [Indexed]

    /// - Parameter entries: Every entry, the fixed ones and the named things. Entries with the
    ///   same section keep the order they are given in, which is the order their pane shows.
    public init(_ entries: [SettingsSearchEntry]) {
        let order = Dictionary(uniqueKeysWithValues: SettingsSection.allCases.enumerated().map { ($1, $0) })
        indexed = entries.enumerated().map { index, entry in
            Indexed(
                entry: entry,
                labelWords: Self.words(in: entry.label),
                otherWords: entry.words.flatMap(Self.words(in:)),
                sectionOrder: order[entry.section] ?? order.count,
                declared: index)
        }
    }

    /// The entries that match, ordered by section in the list's order. Within a section, an
    /// entry whose own label matches every typed word comes before one found by its other
    /// words, and otherwise entries keep their pane's order.
    ///
    /// Matching ignores case and accents, and each typed word must be the start of a word in
    /// the entry's label or its other words. "api k" finds "API key", "hot" finds the launcher
    /// shortcut by its word "hotkey", and an empty query finds nothing.
    public func results(for query: String) -> [SettingsSearchEntry] {
        let typed = Self.words(in: query)
        guard !typed.isEmpty else { return [] }
        return indexed.compactMap { item -> (Indexed, Int)? in
            let byLabel = typed.allSatisfy { word in item.labelWords.contains { $0.hasPrefix(word) } }
            if byLabel { return (item, 0) }
            let all = item.labelWords + item.otherWords
            return typed.allSatisfy { word in all.contains { $0.hasPrefix(word) } } ? (item, 1) : nil
        }
        .sorted { ($0.0.sectionOrder, $0.1, $0.0.declared) < ($1.0.sectionOrder, $1.1, $1.0.declared) }
        .map(\.0.entry)
    }

    /// Lower case, without accents, split at anything that is not a letter or a digit, so
    /// `run_shell_command` is three words and "Wi-Fi" two.
    static func words(in text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }
}

// MARK: - The fixed entries

extension SettingsSearchEntry {
    /// Every fixed entry, section by section in the list's order. The named things (agents,
    /// skills, quick actions, tools, MCP servers) are added by the app.
    public static var fixed: [SettingsSearchEntry] {
        General.all + Inference.all + CoreTools.all + Appearance.all + Agents.all + Skills.all + QuickActions.all
            + Tools.all + MCPServers.all + History.all + Behaviors.all + experiments + Debugging.all
    }

    public enum General {
        public static let about = SettingsSearchEntry(
            .general, "mac-os-agent", words: ["about", "description", "what"], anchor: "about")
        public static let version = SettingsSearchEntry(
            .general, "Version", words: ["build", "release", "about"], anchor: "updates")
        public static let checkForUpdates = SettingsSearchEntry(
            .general, "Check for Updates", words: ["upgrade", "sparkle", "new version"], anchor: "updates")
        public static let updateAutomatically = SettingsSearchEntry(
            .general, "Update automatically", words: ["updates", "auto", "sparkle", "relaunch"], anchor: "updates")
        public static let launcherShortcut = SettingsSearchEntry(
            .general, "Show or hide the launcher",
            words: ["shortcut", "hotkey", "hot key", "keyboard", "summon", "key", "restore default"], anchor: "launcher-shortcut")

        public static let all: [SettingsSearchEntry] = [
            .section(.general, words: ["about", "app"]), about, version, checkForUpdates, updateAutomatically,
            launcherShortcut,
        ]
    }

    public enum Inference {
        public static let chatGPT = SettingsSearchEntry(
            .inference, "ChatGPT", words: ["openai", "gateway", "inference-gateway", "proxy", "development build"],
            anchor: "account")
        public static let account = SettingsSearchEntry(
            .inference, "Account",
            words: ["chatgpt", "openai", "sign in", "sign out", "log in", "login", "different account", "gateway", "proxy"],
            anchor: "account")
        public static let modelAndThinking = SettingsSearchEntry(
            .inference, "Model and thinking", words: ["reasoning", "effort", "gpt", "agents", "llm"], anchor: "models")
        public static let ollama = SettingsSearchEntry(
            .inference, "Ollama", words: ["local", "models", "offline", "llama"], anchor: "models")
        public static let episodeTimeout = SettingsSearchEntry(
            .inference, "Start a new episode after",
            words: ["episodes", "timeout", "idle", "inactive", "fresh", "context"], anchor: "episode-timeout")

        public static let all: [SettingsSearchEntry] = [
            .section(.inference, words: ["model", "llm", "ai"]), chatGPT, account, modelAndThinking, ollama, episodeTimeout,
        ]
    }

    public enum CoreTools {
        public static let webSearch = SettingsSearchEntry(
            .coreTools, "Web search", words: ["brave", "openai", "internet", "google", "provider", "hosted"],
            anchor: "web-search")
        public static let braveKey = SettingsSearchEntry(
            .coreTools, "API key", words: ["brave", "search", "token", "secret"], anchor: "web-search")
        public static let calendars = SettingsSearchEntry(
            .coreTools, "Calendars", words: ["calendar", "events", "privacy", "permission", "access"], anchor: "privacy")
        public static let reminders = SettingsSearchEntry(
            .coreTools, "Reminders", words: ["todo", "to-do", "privacy", "permission", "access"], anchor: "privacy")

        public static let all: [SettingsSearchEntry] = [
            .section(.coreTools, words: ["basic tools", "web", "privacy"]), webSearch, braveKey, calendars, reminders,
        ]
    }

    public enum Appearance {
        public static let builtInThemes = SettingsSearchEntry(
            .appearance, "Built-in Themes", words: ["theme", "colors", "look", "panel"], anchor: "built-in-themes")
        public static let yourThemes = SettingsSearchEntry(
            .appearance, "Your Themes", words: ["theme", "custom", "json", "file"], anchor: "your-themes")
        public static let showThemesFolder = SettingsSearchEntry(
            .appearance, "Show Themes Folder", words: ["finder", "theme", "duplicate", "delete"], anchor: "theme-actions")
        public static let useGlass = SettingsSearchEntry(
            .appearance, "Use glass", words: ["liquid glass", "transparency", "blur"], anchor: "glass")
        public static let messageLayout = SettingsSearchEntry(
            .appearance, "Message layout", words: ["messages", "full width", "left", "right", "alignment"], anchor: "messages")

        public static let all: [SettingsSearchEntry] = [
            .section(.appearance, words: ["theme", "look", "dark", "light"]), builtInThemes, yourThemes, showThemesFolder,
            useGlass, messageLayout,
        ]
    }

    public enum Agents {
        public static let addAgent = SettingsSearchEntry(.agents, "Add Agent…", words: ["new agent", "create"])
        public static let model = SettingsSearchEntry(
            .agents, "Model", words: ["agent", "gpt", "ollama", "llm"], item: defaultAgent)
        public static let thinking = SettingsSearchEntry(
            .agents, "Thinking", words: ["reasoning", "effort", "agent"], item: defaultAgent)
        public static let instructions = SettingsSearchEntry(
            .agents, "Instructions", words: ["prompt", "system prompt", "agent"], item: "\(defaultAgent).instructions")
        public static let toolBundles = SettingsSearchEntry(
            .agents, "Tool Bundles", words: ["tools", "agent"], item: "\(defaultAgent).bundles")
        public static let memory = SettingsSearchEntry(
            .agents, "Memory", words: ["remember", "agent"], item: "\(defaultAgent).memory")
        public static let sharedMemory = SettingsSearchEntry(
            .agents, "Shared memory", words: ["remember", "agent"], item: defaultAgent)
        public static let agentShortcut = SettingsSearchEntry(
            .agents, "Show or hide an agent's chat", words: ["shortcut", "hotkey", "keyboard", "agent"],
            anchor: "keyboard", item: defaultAgent)

        public static let all: [SettingsSearchEntry] = [
            .section(.agents, words: ["agent", "assistant"]), addAgent, model, thinking, instructions, toolBundles, memory,
            sharedMemory, agentShortcut,
        ]
    }

    public enum Skills {
        public static let newSkill = SettingsSearchEntry(.skills, "New Skill…", words: ["create", "add", "skill.md"])

        public static let all: [SettingsSearchEntry] = [.section(.skills, words: ["skill", "skill.md"]), newSkill]
    }

    public enum QuickActions {
        public static let all: [SettingsSearchEntry] = [
            .section(.quickActions, words: ["instant", "quick action", "actions", "steps"]),
        ]
    }

    public enum Tools {
        public static let all: [SettingsSearchEntry] = [
            .section(.tools, words: ["tool", "go-ahead", "permission", "ask"]),
        ]
    }

    public enum MCPServers {
        public static let all: [SettingsSearchEntry] = [
            .section(.mcpServers, words: ["mcp", "server", "model context protocol", "mcp-servers.json"]),
        ]
    }

    public enum History {
        public static let all: [SettingsSearchEntry] = [
            .section(.history, words: ["episodes", "past", "conversations", "thread", "transcript"]),
        ]
    }

    public enum Behaviors {
        /// The one group of switches.
        static let habits = "habits"
        public static let recallEarlierMessages = SettingsSearchEntry(
            .behaviors, "Up Arrow recalls earlier messages", words: ["history", "previous", "recall"],
            anchor: habits)
        public static let controlCStopsOrClears = SettingsSearchEntry(
            .behaviors, "Control-C stops or clears", words: ["ctrl", "interrupt", "cancel"],
            anchor: habits)
        public static let doubleDeleteStartsNewEpisode = SettingsSearchEntry(
            .behaviors, "Delete twice starts a new episode", words: ["backspace", "double", "new"],
            anchor: habits)

        public static let all: [SettingsSearchEntry] = [
            .section(.behaviors, words: ["habits", "keys", "terminal", "claude code"]), recallEarlierMessages,
            controlCStopsOrClears, doubleDeleteStartsNewEpisode,
        ]
    }

    /// Experiments, the section and each experiment being tried, by its switch's title.
    public static var experiments: [SettingsSearchEntry] {
        [.section(.experiments, words: ["experiment", "trial", "beta"])]
            + Experiment.allCases.map {
                SettingsSearchEntry(.experiments, $0.title, words: ["experiment"], anchor: $0.rawValue)
            }
    }

    public enum Debugging {
        public static let copyDiagnostics = SettingsSearchEntry(
            .debugging, "Copy Diagnostics", words: ["logs", "report", "bug"], anchor: "actions")
        public static let showDataFolder = SettingsSearchEntry(
            .debugging, "Show Data Folder", words: ["application support", "finder", "files"], anchor: "actions")
        public static let modelRequests = SettingsSearchEntry(
            .debugging, "Model requests", words: ["tokens", "usage", "cache", "cost"], anchor: "requests")
        public static let prompt = SettingsSearchEntry(
            .debugging, "Prompt", words: ["instructions", "fingerprint", "size"], anchor: "prompt")
        public static let showFullPrompt = SettingsSearchEntry(
            .debugging, "Show Full Prompt…", words: ["instructions", "system prompt"], anchor: "prompt")
        public static let signIn = SettingsSearchEntry(
            .debugging, "Sign-in", words: ["token", "keychain", "chatgpt", "gateway"], anchor: "sign-in")
        public static let thread = SettingsSearchEntry(
            .debugging, "Thread", words: ["file", "entries", "conversation"], anchor: "thread")
        public static let problems = SettingsSearchEntry(
            .debugging, "Problems since launch", words: ["errors", "failures"], anchor: "problems")
        public static let build = SettingsSearchEntry(
            .debugging, "Build", words: ["version", "commit", "signing", "codesign", "system"], anchor: "build")

        public static let all: [SettingsSearchEntry] = [
            .section(.debugging, words: ["debug", "diagnostics", "logs"]), copyDiagnostics, showDataFolder, modelRequests,
            prompt, showFullPrompt, signIn, thread, problems, build,
        ]
    }
}
