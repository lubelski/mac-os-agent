import Foundation

// What Settings, Agents changes in the roster: adding an agent, its name, subtitle, and memory
// switch, which agent is the default, and removing one. Each change is saved at once, as every
// roster change is (see `AgentRoster.update(_:)`).

extension AgentRoster.Contents {
    /// True when the roster holds as many agents as the app runs, so no more can be added.
    public var isFull: Bool { agents.count >= AgentRoster.limit }

    /// The default agent once `id` is removed: the same one when another agent is removed. When
    /// the default agent itself is removed, the agent after it in the list, or the first one
    /// when it was last. Nil when no agent would be left.
    public func defaultAfterRemoving(_ id: String) -> String? {
        let remaining = agents.filter { $0.id != id }
        guard !remaining.isEmpty else { return nil }
        if let current = defaultAgentID, current != id, remaining.contains(where: { $0.id == current }) {
            return current
        }
        guard let index = agents.firstIndex(where: { $0.id == id }) else { return remaining.first?.id }
        return agents[(index + 1)...].first?.id ?? remaining.first?.id
    }

    /// The name a new agent gets: "New Agent", or "New Agent 2", "New Agent 3", and so on when
    /// that name is taken. Names are compared as typed, ignoring case and spaces around them.
    public var nameForNewAgent: String {
        let taken = Set(agents.map { $0.name.trimmingCharacters(in: .whitespaces).lowercased() })
        let base = "New Agent"
        if !taken.contains(base.lowercased()) { return base }
        var number = 2
        while taken.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }
}

extension AgentRoster {
    /// Why an agent could not be added.
    public enum AddError: Error, Equatable {
        /// The roster already holds `limit` agents.
        case full
        /// The id cannot name a folder. See `AgentDefinition.isValidID(_:)`.
        case invalidID
        /// Another agent has the id.
        case takenID
        /// The name is empty, or only spaces.
        case noName
    }

    /// Adds an agent at the end of the list, and makes it the default when there was none.
    /// Nothing changes when it cannot be added.
    @discardableResult
    public func add(_ agent: AgentEntry) -> Result<AgentEntry, AddError> {
        guard AgentDefinition.isValidID(agent.id) else { return .failure(.invalidID) }
        guard !agent.name.trimmingCharacters(in: .whitespaces).isEmpty else { return .failure(.noName) }
        var outcome: Result<AgentEntry, AddError> = .success(agent)
        update { contents in
            if contents.isFull {
                outcome = .failure(.full)
            } else if contents.agents.contains(where: { $0.id == agent.id }) {
                outcome = .failure(.takenID)
            } else {
                contents.agents.append(agent)
                if contents.defaultAgent == nil { contents.defaultAgentID = agent.id }
            }
        }
        return outcome
    }

    /// Adds an agent as Add Agent… in Settings makes it: a new lower-case UUID for its id,
    /// "New Agent" (or "New Agent 2" when that is taken), no subtitle, the default agent's
    /// model, low thinking, and memory on.
    ///
    /// - Parameters:
    ///   - id: The new agent's id. A fresh lower-case UUID unless a test gives one.
    ///   - fallbackModel: The model when there is no default agent to take one from.
    @discardableResult
    public func addNewAgent(
        id: String = UUID().uuidString.lowercased(), fallbackModel: @autoclosure () -> String
    ) -> Result<AgentEntry, AddError> {
        let contents = contents
        let agent = AgentEntry(
            id: id, name: contents.nameForNewAgent, subtitle: "",
            model: contents.defaultAgent?.model ?? fallbackModel(), thinking: .low)
        return add(agent)
    }

    /// Renames an agent. A name that is empty, or only spaces, is not saved, since an agent
    /// without a name would be left out the next time the file is read.
    public func rename(_ id: String, to name: String) {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        change(id) { $0.name = name }
    }

    /// Sets the one line under an agent's name. It may be empty.
    public func setSubtitle(_ subtitle: String, for id: String) {
        change(id) { $0.subtitle = subtitle }
    }

    /// Turns an agent's memory on or off. The agent's runtime is rebuilt to apply it, since
    /// memory changes its tool list and its instructions.
    public func setMemory(_ memory: Bool, for id: String) {
        change(id) { $0.memory = memory }
    }

    /// Turns the agent's shared memory on or off. It takes effect only with the agent's own
    /// memory on. The runtime is rebuilt to apply it.
    public func setSharedMemory(_ shared: Bool, for id: String) {
        change(id) { $0.sharedMemory = shared }
    }

    /// Sets how the agent has one bundle. The runtime is rebuilt to apply it.
    public func setBundle(_ setting: AgentBundleSetting, _ bundleID: String, for id: String) {
        change(id) { $0.bundles[bundleID] = setting }
    }

    /// Sets the agent's own shortcut: one recorded, none, or the default for its place.
    public func setShortcut(_ shortcut: AgentShortcut, for id: String) {
        change(id) { $0.shortcut = shortcut }
    }

    /// Makes a listed agent the default. Does nothing for one that is not listed.
    public func setDefault(_ id: String) {
        update { contents in
            guard contents.agents.contains(where: { $0.id == id }) else { return }
            contents.defaultAgentID = id
        }
    }

    /// Removes an agent from the list and, when it was the default, makes the next one the
    /// default (see `Contents.defaultAfterRemoving(_:)`). Returns the entry removed, or nil
    /// when it was not listed. Its files are not touched here.
    @discardableResult
    public func remove(_ id: String) -> AgentEntry? {
        var removed: AgentEntry?
        update { contents in
            guard let index = contents.agents.firstIndex(where: { $0.id == id }) else { return }
            let nextDefault = contents.defaultAfterRemoving(id)
            removed = contents.agents.remove(at: index)
            contents.defaultAgentID = nextDefault
        }
        return removed
    }

    private func change(_ id: String, _ edit: (inout AgentEntry) -> Void) {
        update { contents in
            guard let index = contents.agents.firstIndex(where: { $0.id == id }) else { return }
            edit(&contents.agents[index])
        }
    }
}

/// What the sheet that asks before deleting an agent says. Which of three it is depends on
/// whether the agent is the default and whether it is the last one.
public struct AgentDeletion: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Another agent, not the default, while others remain.
        case other
        /// The default agent while others remain. The next one in the list becomes the default.
        case defaultAgent(next: AgentEntry)
        /// The only agent.
        case last
    }

    public let agent: AgentEntry
    public let kind: Kind

    /// The sheet for deleting `id` from the roster as it is, or nil when it is not listed.
    public init?(_ id: String, in contents: AgentRoster.Contents) {
        guard let agent = contents.agents.first(where: { $0.id == id }) else { return nil }
        self.agent = agent
        if contents.agents.count == 1 {
            kind = .last
        } else if contents.defaultAgentID == id,
                  let nextID = contents.defaultAfterRemoving(id),
                  let next = contents.agents.first(where: { $0.id == nextID })
        {
            kind = .defaultAgent(next: next)
        } else {
            kind = .other
        }
    }

    public var title: String {
        switch kind {
        case .last: "Delete \(agent.name), the last agent?"
        case .other, .defaultAgent: "Delete \(agent.name)?"
        }
    }

    public var message: String {
        let chat = "\(agent.name)'s chat is deleted with it, and its files go to the Trash."
        switch kind {
        case .other:
            return chat
        case .defaultAgent(let next):
            return "\(chat) \(next.name) becomes the default agent, since it is next in the list."
        case .last:
            return "With no agents, the launcher still opens apps and runs actions, but a request that matches nothing can only be searched on the web. \(chat)"
        }
    }
}
