import Foundation

/// Where one agent's own files are: its thread and the thread's search index, its edited
/// instructions, its memory, and its task links.
///
/// The first agent's files are at the top of the data folder, where they were before the app
/// could have more than one agent, so nothing moves. Any other agent's are in
/// `agents/<id>/`. Everything else in the data folder is the app's and every agent shares it:
/// the images attached to messages, skills, quick actions, themes, the MCP files, the usage
/// log, the instant action history, and the installation id.
public struct AgentFolder: Equatable, Sendable {
    /// The folder under the data folder that holds every agent's folder but the first's.
    public static let agentsFolderName = "agents"

    /// The folder the agent's files are in: the data folder for the first agent,
    /// `agents/<id>/` under it for any other.
    public let folder: URL
    /// True for the first agent, whose folder is the data folder and so holds the files every
    /// agent shares as well as its own.
    public let isDataFolder: Bool

    /// - Parameters:
    ///   - agentID: The agent's `AgentDefinition.id`. It has to be valid (see
    ///     `AgentDefinition.isValidID`) for any agent but the first.
    ///   - dataFolder: The app's data folder, `AgentPaths.applicationSupport` unless a test
    ///     gives another.
    public init(agentID: String, dataFolder: URL = AgentPaths.applicationSupport) {
        precondition(
            agentID == AgentDefinition.firstID || AgentDefinition.isValidID(agentID),
            "An agent id has to be able to name a folder")
        isDataFolder = agentID == AgentDefinition.firstID
        folder = agentID == AgentDefinition.firstID
            ? dataFolder
            : dataFolder
                .appending(path: Self.agentsFolderName, directoryHint: .isDirectory)
                .appending(path: agentID, directoryHint: .isDirectory)
    }

    public init(_ agent: AgentDefinition, dataFolder: URL = AgentPaths.applicationSupport) {
        self.init(agentID: agent.id, dataFolder: dataFolder)
    }

    /// The first agent's folder: the top of the data folder.
    public static var first: AgentFolder { AgentFolder(agentID: AgentDefinition.firstID) }

    /// The agent's conversation, one JSON line per entry, only ever added to.
    public var threadFile: URL {
        folder.appending(path: "thread.jsonl")
    }

    /// The full text index that search over past episodes reads. A copy of the thread that is
    /// rebuilt from it whenever it is missing or out of step, so it is always safe to delete.
    public var historyIndexFile: URL {
        folder.appending(path: "history-index.sqlite")
    }

    /// The agent's standing instructions as the owner edited them. Missing until the first edit.
    public var instructionsFile: URL {
        folder.appending(path: "instructions.md")
    }

    /// The agent's memory: `core.md`, topic files, `archive/`, and `journal.jsonl`. See
    /// `MemoryLayout`. Missing until the first change.
    public var memoryFolder: URL {
        folder.appending(path: "memory", directoryHint: .isDirectory)
    }

    /// The task links the model set with `set_links`, with the id of the episode they belong
    /// to. Missing when there are none.
    public var taskLinksFile: URL {
        folder.appending(path: "task-links.json")
    }

    /// The files SQLite may keep beside the search index while it is open or after a crash.
    public var historyIndexSidecarFiles: [URL] {
        ["-journal", "-wal", "-shm"].map { folder.appending(path: historyIndexFile.lastPathComponent + $0) }
    }

    /// Everything that is this agent's alone, which goes with it when it is deleted. For any
    /// agent but the first, its whole `agents/<id>/` folder. For the first, whose files are at
    /// the top of the data folder beside the shared ones, each of its own: the thread, the
    /// search index and what SQLite keeps beside it, the edited instructions, the memory
    /// folder, and the task links. Some may not exist.
    public var ownedItems: [URL] {
        guard isDataFolder else { return [folder] }
        return [threadFile, historyIndexFile] + historyIndexSidecarFiles + [instructionsFile, memoryFolder, taskLinksFile]
    }

    /// Moves everything the agent owns (`ownedItems`) to the Trash as one folder named for the
    /// agent, such as "Bob (deleted agent)", so it can be found and put back. Nothing shared is
    /// moved. Items that do not exist are skipped, and with none there is nothing to move.
    ///
    /// The items are gathered into that folder beside them first, then the folder goes to the
    /// Trash, so the first agent's loose files at the top of the data folder stay together.
    ///
    /// - Parameters:
    ///   - agentName: The agent's name, for the folder's name.
    ///   - trash: Moves one item to the Trash. Tests stand in one that moves it to a folder.
    /// - Returns: The folder that went to the Trash, as named before it went, or nil when the
    ///   agent had no files.
    @discardableResult
    public func moveToTrash(
        agentName: String,
        trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) throws -> URL? {
        let manager = FileManager.default
        let items = ownedItems.filter { manager.fileExists(atPath: $0.path) }
        guard !items.isEmpty else { return nil }
        let parent = folder.deletingLastPathComponent()
        let base = Self.deletedFolderName(agentName)
        var gathered = (isDataFolder ? folder : parent).appending(path: base, directoryHint: .isDirectory)
        var number = 2
        while manager.fileExists(atPath: gathered.path) {
            gathered = gathered.deletingLastPathComponent().appending(path: "\(base) \(number)", directoryHint: .isDirectory)
            number += 1
        }
        if isDataFolder {
            try manager.createDirectory(at: gathered, withIntermediateDirectories: false)
            for item in items {
                try manager.moveItem(at: item, to: gathered.appending(path: item.lastPathComponent))
            }
        } else {
            // The agent's own folder is the whole of it, so it is renamed, not gathered.
            try manager.moveItem(at: folder, to: gathered)
        }
        try trash(gathered)
        return gathered
    }

    /// "Bob (deleted agent)", with any character a folder's name cannot hold replaced.
    static func deletedFolderName(_ agentName: String) -> String {
        let name = agentName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safe = name.hasPrefix(".") ? "-" + name.dropFirst() : Substring(name)
        return "\(safe.isEmpty ? "Agent" : String(safe)) (deleted agent)"
    }
}
