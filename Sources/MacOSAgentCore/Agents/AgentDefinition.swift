import Foundation

/// One agent the app runs: who it is, apart from what it keeps. Each agent has a chat of its
/// own, kept in its own folder (see `AgentFolder`).
///
/// The app ships with one agent, `first`. Later ones are added in Settings. The `id` never
/// changes once made, so the agent's folder and its prompt cache key stay put through a
/// rename.
public struct AgentDefinition: Identifiable, Equatable, Hashable, Sendable {
    /// Stable for the agent's life. Lower-case letters, digits, and hyphens, so it can name a
    /// folder (see `isValidID`).
    public let id: String
    /// What the agent is called, as the owner set it. Shown as it is typed.
    public var name: String
    /// One line under the name, such as what the agent is for. Plain text.
    public var subtitle: String

    public init(id: String, name: String, subtitle: String) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
    }

    /// The id of the agent the app shipped with. Its files are the ones at the top of the data
    /// folder, which were there before an app could have more than one agent.
    public static let firstID = "first"

    /// What the incognito window's lines in the usage log carry in place of an agent id, so
    /// per-agent figures leave them out. No agent can take it as its id.
    public static let incognitoUsageID = "incognito"

    /// The agent the app ships with.
    public static let first = AgentDefinition(id: firstID, name: "Mac", subtitle: "Anything on this Mac")

    /// True for the agent the app shipped with, whose files sit at the top of the data folder.
    public var isFirst: Bool { id == Self.firstID }

    /// True when `id` can name a folder under `agents/`: 1 to 64 lower-case ASCII letters,
    /// digits, and hyphens, not starting with a hyphen, so no id can reach outside its folder,
    /// and not `incognitoUsageID`.
    public static func isValidID(_ id: String) -> Bool {
        guard (1...64).contains(id.count), id.first != "-", id != incognitoUsageID else { return false }
        return id.allSatisfy(idCharacters.contains)
    }

    private static let idCharacters = Set("abcdefghijklmnopqrstuvwxyz0123456789-")

    /// The key that keeps this agent's requests one cached prefix at the provider, apart from
    /// every other agent's. The first agent's is the key the app used before it had agents, so
    /// its cache carries over.
    public func promptCacheKey(installationID: UUID) -> String {
        let installation = installationID.uuidString.lowercased()
        return isFirst ? "mac-os-agent-\(installation)" : "mac-os-agent-agent-\(id)-\(installation)"
    }
}
