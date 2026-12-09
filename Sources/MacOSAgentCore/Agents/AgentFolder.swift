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

    /// - Parameters:
    ///   - agentID: The agent's `AgentDefinition.id`. It has to be valid (see
    ///     `AgentDefinition.isValidID`) for any agent but the first.
    ///   - dataFolder: The app's data folder, `AgentPaths.applicationSupport` unless a test
    ///     gives another.
    public init(agentID: String, dataFolder: URL = AgentPaths.applicationSupport) {
        precondition(
            agentID == AgentDefinition.firstID || AgentDefinition.isValidID(agentID),
            "An agent id has to be able to name a folder")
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
}
