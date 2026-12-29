import Foundation

/// Where the app keeps what it owns: `~/Library/Application Support/mac-os-agent/`, or
/// `mac-os-agent-dev/` beside it for a development build, which never opens the release's. Each
/// agent's own files are in its `AgentFolder` inside it.
public enum AgentPaths {

    /// The launch argument that points the app at another folder, for checking a build by hand
    /// without touching the real thread: `--data-folder /tmp/somewhere`.
    public static let dataFolderArgument = "--data-folder"

    public static var applicationSupport: URL {
        applicationSupport(arguments: CommandLine.arguments, build: .forThisRun())
    }

    static func applicationSupport(arguments: [String], build: AppBuild) -> URL {
        if let folder = dataFolder(from: arguments) { return folder }
        return URL.applicationSupportDirectory.appending(path: build.dataFolderName, directoryHint: .isDirectory)
    }

    static func dataFolder(from arguments: [String]) -> URL? {
        guard let index = arguments.firstIndex(of: dataFolderArgument), index + 1 < arguments.count else { return nil }
        return URL(filePath: (arguments[index + 1] as NSString).expandingTildeInPath, directoryHint: .isDirectory)
    }

    /// The first agent's thread. Each agent's own files (the thread and its search index, the
    /// instructions, memory, and task links) are named by `AgentFolder`. These read the first
    /// agent's, for the places that have only ever had one agent.
    public static var threadFile: URL {
        AgentFolder.first.threadFile
    }

    /// The first agent's search index. See `AgentFolder.historyIndexFile`.
    public static var historyIndexFile: URL {
        AgentFolder.first.historyIndexFile
    }

    /// The images the owner attached to messages, one file each, named by the SHA-256 of its
    /// bytes, such as `images/3f9a…c1.png`. The thread's entries point to them. Missing until
    /// the first image. An incognito window never writes here. See `ImageFolder`.
    public static var imagesFolder: URL {
        applicationSupport.appending(path: "images", directoryHint: .isDirectory)
    }

    /// The first agent's edited instructions. See `AgentFolder.instructionsFile`.
    public static var instructionsFile: URL {
        AgentFolder.first.instructionsFile
    }

    /// The first agent's memory. See `AgentFolder.memoryFolder`. Private: never logged, and
    /// Debugging shows only counts and sizes.
    public static var memoryFolder: URL {
        AgentFolder.first.memoryFolder
    }

    /// The memory every agent with shared memory on reads and adds to, laid out as an agent's
    /// own memory is (see `MemoryLayout`), with its own journal. Missing until the first change.
    public static var sharedMemoryFolder: URL {
        applicationSupport.appending(path: sharedMemoryFolderName, directoryHint: .isDirectory)
    }

    public static let sharedMemoryFolderName = "memory-shared"

    /// One folder per skill, each with a `SKILL.md`.
    public static var skillsFolder: URL {
        applicationSupport.appending(path: "skills", directoryHint: .isDirectory)
    }

    /// One JSON file per theme the owner or the agent made. Built-in themes are not here.
    public static var themesFolder: URL {
        applicationSupport.appending(path: "themes", directoryHint: .isDirectory)
    }

    /// One JSON file per quick action: a stored tool call, or a few, that the instant row runs.
    public static var quickActionsFolder: URL {
        applicationSupport.appending(path: quickActionsFolderName, directoryHint: .isDirectory)
    }

    public static let quickActionsFolderName = "quick-actions"
    /// What the quick actions folder was called before. See `QuickActionLibrary.moveFolderFromOldName`.
    public static let oldActionsFolderName = "actions"

    /// The agents, in order, with each one's model and thinking, and which is the default. See
    /// `AgentRoster`.
    public static var agentsFile: URL {
        applicationSupport.appending(path: "agents.json")
    }

    /// Token counts for each model request, one JSON line per request. No message content.
    public static var usageLogFile: URL {
        applicationSupport.appending(path: "usage.jsonl")
    }

    /// Which skills are turned off.
    public static var skillSettingsFile: URL {
        applicationSupport.appending(path: "skill-settings.json")
    }

    /// The MCP servers the owner listed, in the `mcpServers` shape. The owner edits it. It can
    /// hold tokens, so the app keeps it readable only by the owner. See `MCPServerConfig`.
    public static var mcpServersFile: URL {
        applicationSupport.appending(path: "mcp-servers.json")
    }

    /// What the app decides about each MCP server: whether it is on, and each tool's go-ahead.
    public static var mcpSettingsFile: URL {
        applicationSupport.appending(path: "mcp-settings.json")
    }

    /// Each MCP server's last tool list, which the tool list is built from at launch.
    public static var mcpToolsCacheFile: URL {
        applicationSupport.appending(path: "mcp-tools-cache.json")
    }

    /// What the owner has opened through instant actions, for ranking. Never written from an
    /// incognito window.
    public static var instantActionHistoryFile: URL {
        applicationSupport.appending(path: "instant-actions.json")
    }

    /// The first agent's task links. See `AgentFolder.taskLinksFile`.
    public static var taskLinksFile: URL {
        AgentFolder.first.taskLinksFile
    }

    public static var installationIDFile: URL {
        applicationSupport.appending(path: "installation-id")
    }

    /// A random UUID made the first time the app runs on this Mac and kept afterwards.
    /// OpenAI uses it to tell installations apart at sign-in.
    public static func installationID(file: URL = installationIDFile) -> UUID {
        if let text = try? String(contentsOf: file, encoding: .utf8),
           let id = UUID(uuidString: text.trimmingCharacters(in: .whitespacesAndNewlines))
        {
            return id
        }
        let id = UUID()
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? id.uuidString.lowercased().write(to: file, atomically: true, encoding: .utf8)
        return id
    }
}
