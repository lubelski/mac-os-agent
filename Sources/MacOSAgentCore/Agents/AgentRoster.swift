import Foundation
import Observation
import Synchronization

/// How hard an agent's model thinks before it answers: the reasoning effort sent with each of
/// its requests. Every model the app lists accepts all three.
public enum AgentThinking: String, Codable, CaseIterable, Sendable {
    case low, medium, high

    /// What the app sent before agents had a setting of their own. See
    /// `OpenAIModel.defaultReasoningEffort`.
    public static let standard = AgentThinking(rawValue: OpenAIModel.defaultReasoningEffort) ?? .low

    /// The choice's name in Settings: "Low", "Medium", or "High".
    public var title: String {
        switch self {
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        }
    }
}

/// One agent as the roster keeps it: who it is, and the model it runs on.
public struct AgentEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var subtitle: String
    /// The model's id, as `ModelSetting` held it: an OpenAI model such as `gpt-6-luna`, or an
    /// Ollama one such as `ollama/inkling-2-mini`.
    public var model: String
    public var thinking: AgentThinking
    /// Whether the agent remembers things between conversations: its memory folder, the memory
    /// block at the end of its instructions, and the memory tools. True unless the owner turned
    /// it off. A file from before the setting has none, and reads as true.
    public var memory: Bool
    /// Whether the agent also reads and adds to the memory every agent can see, the shared
    /// memory folder. Only with its own memory on. Off unless the owner turned it on.
    public var sharedMemory: Bool
    /// Its tool bundles: which are on, off, narrowed, or removed. A bundle with no record is on,
    /// so a file from before bundles gives every agent every tool. See `AgentToolBundles`.
    public var bundles: AgentToolBundles
    /// Its own global shortcut, which shows or hides its chat. The default for its place in the
    /// list unless the owner recorded one or removed it. See `AgentShortcuts`.
    public var shortcut: AgentShortcut

    public init(
        id: String, name: String, subtitle: String, model: String, thinking: AgentThinking = .standard, memory: Bool = true,
        sharedMemory: Bool = false, bundles: AgentToolBundles = AgentToolBundles(), shortcut: AgentShortcut = .standard
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.model = model
        self.thinking = thinking
        self.memory = memory
        self.sharedMemory = sharedMemory
        self.bundles = bundles
        self.shortcut = shortcut
    }

    public init(
        _ definition: AgentDefinition, model: String, thinking: AgentThinking = .standard, memory: Bool = true,
        sharedMemory: Bool = false, bundles: AgentToolBundles = AgentToolBundles(), shortcut: AgentShortcut = .standard
    ) {
        self.init(
            id: definition.id, name: definition.name, subtitle: definition.subtitle, model: model, thinking: thinking,
            memory: memory, sharedMemory: sharedMemory, bundles: bundles, shortcut: shortcut)
    }

    /// True when the agent reads the shared memory: its switch on, with its own memory on.
    public var usesSharedMemory: Bool { memory && sharedMemory }

    private enum CodingKeys: String, CodingKey {
        case id, name, subtitle, model, thinking, memory, sharedMemory, bundles, shortcut
    }

    /// Writes an entry. Bundles are written only when one differs from on, so a roster with
    /// every bundle on reads as it did before bundles.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(subtitle, forKey: .subtitle)
        try container.encode(model, forKey: .model)
        try container.encode(thinking, forKey: .thinking)
        try container.encode(memory, forKey: .memory)
        try container.encode(sharedMemory, forKey: .sharedMemory)
        if !bundles.isEveryBundleOn { try container.encode(bundles, forKey: .bundles) }
        // The default is not written, so it follows the agent's place in the list.
        if shortcut != .standard { try container.encode(shortcut, forKey: .shortcut) }
    }

    /// Reads an entry, with memory on when the entry has no setting for it. The roster reads its
    /// file through `AgentRoster.parse(_:)`, which takes what it can from a file that is partly
    /// wrong.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        model = try container.decode(String.self, forKey: .model)
        thinking = try container.decodeIfPresent(AgentThinking.self, forKey: .thinking) ?? .standard
        memory = try container.decodeIfPresent(Bool.self, forKey: .memory) ?? true
        sharedMemory = try container.decodeIfPresent(Bool.self, forKey: .sharedMemory) ?? false
        bundles = try container.decodeIfPresent(AgentToolBundles.self, forKey: .bundles) ?? AgentToolBundles()
        shortcut = try container.decodeIfPresent(AgentShortcut.self, forKey: .shortcut) ?? .standard
    }

    public var definition: AgentDefinition {
        AgentDefinition(id: id, name: name, subtitle: subtitle)
    }
}

/// The agents, in order, and which one is the default: `agents.json` in the data folder.
///
/// The roster is read once at launch and kept in memory. Every change is written back at once,
/// atomically. A provider reads its agent's model and thinking from here at each request, so
/// a change applies from the next reply, as the model setting did before agents.
///
/// It holds at most `limit` agents and may hold none. The default agent is the one a request
/// goes to when nothing names another. It is nil only when there are no agents.
///
/// A file it cannot use never stops a launch. An entry it cannot use is dropped and the
/// problem recorded. A file it cannot read at all is left as it is, the problem is recorded,
/// and the roster runs on the one a first launch would make, in memory only, so nothing the
/// owner wrote is overwritten.
public final class AgentRoster: Observable, Sendable {
    /// The most agents the app runs.
    public static let limit = 3
    /// The version of the file's shape. A file with a higher one is from a newer app.
    public static let format = 1

    /// What the file holds.
    public struct Contents: Equatable, Sendable {
        public var agents: [AgentEntry]
        /// The id of the default agent. Nil only when there are no agents.
        public var defaultAgentID: String?

        public init(agents: [AgentEntry], defaultAgentID: String?) {
            self.agents = agents
            self.defaultAgentID = defaultAgentID
        }

        public var defaultAgent: AgentEntry? {
            defaultAgentID.flatMap { id in agents.first { $0.id == id } }
        }
    }

    public let fileURL: URL
    /// False when the file could not be read, so changes stay in memory and the file the
    /// owner may want back is left alone.
    public let savesChanges: Bool
    private let state: Mutex<Contents>
    private let registrar = ObservationRegistrar()
    private let problems: ProblemLog?

    /// A roster held in memory and written to `fileURL` on every change, or never when
    /// `savesChanges` is false. Most callers want `load(file:legacyModel:problems:)`.
    public init(_ contents: Contents, fileURL: URL, savesChanges: Bool = true, problems: ProblemLog? = nil) {
        state = Mutex(contents)
        self.fileURL = fileURL
        self.savesChanges = savesChanges
        self.problems = problems
    }

    /// A roster for previews and tests, never written anywhere.
    public static func inMemory(_ agents: [AgentEntry], defaultAgentID: String? = nil) -> AgentRoster {
        AgentRoster(
            Contents(agents: agents, defaultAgentID: defaultAgentID ?? agents.first?.id),
            fileURL: URL(filePath: "/dev/null"), savesChanges: false)
    }

    // MARK: - Reading

    public var contents: Contents {
        registrar.access(self, keyPath: \.contents)
        return state.withLock { $0 }
    }

    public var agents: [AgentEntry] { contents.agents }

    public var defaultAgent: AgentEntry? { contents.defaultAgent }

    public func agent(_ id: String) -> AgentEntry? {
        contents.agents.first { $0.id == id }
    }

    /// The agent's model as it is now, or `fallback` once the agent is gone. For a provider,
    /// which reads it at each request.
    public func model(for id: String, fallback: String) -> String {
        agent(id)?.model ?? fallback
    }

    /// The agent's thinking as it is now, or the standard one once the agent is gone.
    public func thinking(for id: String) -> AgentThinking {
        agent(id)?.thinking ?? .standard
    }

    // MARK: - Changing

    /// Sets an agent's model and saves the roster. Does nothing for an agent that is not listed.
    public func setModel(_ model: String, for id: String) {
        update { contents in
            guard let index = contents.agents.firstIndex(where: { $0.id == id }) else { return }
            contents.agents[index].model = model
        }
    }

    /// Sets an agent's thinking and saves the roster.
    public func setThinking(_ thinking: AgentThinking, for id: String) {
        update { contents in
            guard let index = contents.agents.firstIndex(where: { $0.id == id }) else { return }
            contents.agents[index].thinking = thinking
        }
    }

    /// Changes the roster and saves it. A change that leaves it the same writes nothing.
    public func update(_ change: (inout Contents) -> Void) {
        var changed = false
        let next: Contents = state.withLock { current in
            var next = current
            change(&next)
            changed = next != current
            return next
        }
        guard changed else { return }
        registrar.withMutation(of: self, keyPath: \.contents) {
            state.withLock { $0 = next }
        }
        guard savesChanges else { return }
        do {
            try Self.write(next, to: fileURL)
        } catch {
            problems?.record("Agents", "Could not save \(fileURL.lastPathComponent): \(error.localizedDescription)")
        }
    }

    // MARK: - The file

    /// The roster a launch with no `agents.json` makes: the first agent, on the model the app
    /// was set to before agents, with the standard thinking, as the default.
    public static func firstLaunch(legacyModel: String) -> Contents {
        Contents(agents: [AgentEntry(.first, model: legacyModel, thinking: .standard)], defaultAgentID: AgentDefinition.firstID)
    }

    /// Reads the roster from `file`, or makes it when there is none.
    ///
    /// - With no file, it writes the first launch's roster (see `firstLaunch(legacyModel:)`).
    ///   A launch after that finds the file and changes nothing, so it is safe to run on every
    ///   launch, including the one after an automatic update.
    /// - With a file it cannot read, it records a problem, leaves the file alone, and runs on
    ///   the first launch's roster in memory.
    /// - Entries it cannot use are dropped, each with a problem recorded.
    ///
    /// - Parameter legacyModel: The model to give the first agent, read from the `model`
    ///   preference that held it before agents. Read only when there is no file.
    public static func load(
        file: URL = AgentPaths.agentsFile, legacyModel: @autoclosure () -> String, problems: ProblemLog? = nil
    ) -> AgentRoster {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            let contents = firstLaunch(legacyModel: legacyModel())
            do {
                try write(contents, to: file)
            } catch {
                problems?.record("Agents", "Could not save \(file.lastPathComponent): \(error.localizedDescription)")
            }
            return AgentRoster(contents, fileURL: file, problems: problems)
        } catch {
            return unreadable(file, error.localizedDescription, legacyModel: legacyModel(), problems: problems)
        }
        switch parse(data) {
        case .success(let parsed):
            for problem in parsed.problems { problems?.record("Agents", problem) }
            return AgentRoster(parsed.contents, fileURL: file, problems: problems)
        case .failure(let failure):
            return unreadable(file, failure.reason, legacyModel: legacyModel(), problems: problems)
        }
    }

    private static func unreadable(_ file: URL, _ reason: String, legacyModel: String, problems: ProblemLog?) -> AgentRoster {
        problems?.record(
            "Agents",
            "\(file.lastPathComponent) could not be read, so the app runs with only the first agent and leaves the file as it is. \(reason)")
        return AgentRoster(firstLaunch(legacyModel: legacyModel), fileURL: file, savesChanges: false, problems: problems)
    }

    /// Why a whole file could not be used.
    public struct Unreadable: Error, Equatable {
        public var reason: String
    }

    /// The roster in a file's bytes, with a line for each entry that was dropped or changed.
    public static func parse(_ data: Data) -> Result<(contents: Contents, problems: [String]), Unreadable> {
        guard let root = JSONValue.parse(String(decoding: data, as: UTF8.self)), case .object(let object) = root else {
            return .failure(Unreadable(reason: "It is not a JSON object."))
        }
        if let format = object["format"]?.numberValue, format > Double(Self.format) {
            return .failure(Unreadable(reason: "It was written by a newer version of the app (format \(Int(format)))."))
        }
        guard let list = object["agents"]?.arrayValue else {
            return .failure(Unreadable(reason: "It has no list of agents."))
        }
        var problems: [String] = []
        var agents: [AgentEntry] = []
        for (index, value) in list.enumerated() {
            let place = "Agent \(index + 1)"
            guard case .object(let fields) = value else {
                problems.append("\(place) is not an object, so it was left out.")
                continue
            }
            guard let id = fields["id"]?.stringValue, AgentDefinition.isValidID(id) else {
                problems.append("\(place) has no usable id, so it was left out. An id is lower-case letters, digits, and hyphens.")
                continue
            }
            guard !agents.contains(where: { $0.id == id }) else {
                problems.append("\(place) repeats the id \(id), so it was left out.")
                continue
            }
            guard let name = fields["name"]?.stringValue, !name.trimmingCharacters(in: .whitespaces).isEmpty else {
                problems.append("\(place), \(id), has no name, so it was left out.")
                continue
            }
            guard let model = fields["model"]?.stringValue, !model.isEmpty else {
                problems.append("\(place), \(id), has no model, so it was left out.")
                continue
            }
            var thinking = AgentThinking.standard
            if let raw = fields["thinking"]?.stringValue {
                if let known = AgentThinking(rawValue: raw) {
                    thinking = known
                } else {
                    problems.append("\(id) has thinking \(raw), which is not low, medium, or high, so it thinks \(thinking.rawValue).")
                }
            }
            guard agents.count < limit else {
                problems.append("\(id) is past the limit of \(limit) agents, so it was left out.")
                continue
            }
            let bundles = AgentToolBundles.parse(fields["bundles"], agent: id)
            problems += bundles.problems
            var shortcut = AgentShortcut.standard
            if let value = fields["shortcut"] {
                if let read = AgentShortcut(json: value) {
                    shortcut = read
                } else {
                    problems.append("\(id)'s shortcut cannot be read, so it has the default for its place.")
                }
            }
            agents.append(AgentEntry(
                id: id, name: name, subtitle: fields["subtitle"]?.stringValue ?? "", model: model, thinking: thinking,
                memory: fields["memory"]?.boolValue ?? true, sharedMemory: fields["sharedMemory"]?.boolValue ?? false,
                bundles: bundles.bundles, shortcut: shortcut))
        }
        var defaultID = object["defaultAgent"]?.stringValue
        if let named = defaultID, !agents.contains(where: { $0.id == named }) {
            if let first = agents.first {
                problems.append("The default agent, \(named), is not listed, so \(first.id) is the default.")
            }
            defaultID = nil
        }
        return .success((Contents(agents: agents, defaultAgentID: defaultID ?? agents.first?.id), problems))
    }

    /// The file's shape, for writing. Reading goes through `parse(_:)`, which takes what it
    /// can from a file that is partly wrong.
    private struct File: Encodable {
        var format: Int
        var defaultAgent: String?
        var agents: [AgentEntry]
    }

    /// The file's bytes: pretty printed with sorted keys, so a hand edit and a diff read well.
    public static func encode(_ contents: Contents) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let file = File(format: format, defaultAgent: contents.defaultAgentID, agents: contents.agents)
        // Encoding plain strings and numbers cannot fail.
        return ((try? encoder.encode(file)) ?? Data()) + Data("\n".utf8)
    }

    /// Writes atomically: a crash leaves the old file or the new one, never half of one.
    static func write(_ contents: Contents, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encode(contents).write(to: file, options: .atomic)
    }
}
