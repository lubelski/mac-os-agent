import Foundation
import Observation
import Testing
@testable import MacOSAgentCore

private func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory
        .appending(path: "mac-os-agent-roster-\(UUID().uuidString)", directoryHint: .isDirectory)
}

private func write(_ text: String, to file: URL) throws {
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
}

private func agentJSON(_ id: String, name: String? = nil, model: String = "gpt-6-luna", thinking: String? = "low") -> String {
    var fields = [#""id": "\#(id)""#, #""name": "\#(name ?? id.capitalized)""#, #""subtitle": """#, #""model": "\#(model)""#]
    if let thinking { fields.append(#""thinking": "\#(thinking)""#) }
    return "{" + fields.joined(separator: ", ") + "}"
}

/// Counts how often the legacy model is read, which should be only on a first launch.
private final class Reads: @unchecked Sendable {
    var count = 0
    func model(_ id: String) -> String {
        count += 1
        return id
    }
}

@Suite struct AgentRosterFirstLaunchTests {
    let folder = temporaryFolder()
    var file: URL { folder.appending(path: "agents.json") }

    @Test func aFirstLaunchMakesTheFirstAgentFromTheModelSetting() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let problems = ProblemLog()
        let roster = AgentRoster.load(file: file, legacyModel: "gpt-6.2-sol", problems: problems)
        let expected = AgentEntry(
            id: "first", name: "Mac", subtitle: "Anything on this Mac", model: "gpt-6.2-sol", thinking: .low)
        #expect(roster.agents == [expected])
        #expect(roster.defaultAgent == expected)
        #expect(roster.savesChanges)
        #expect(problems.problems.isEmpty)
        // It is on disk, and reads back the same.
        let reread = AgentRoster.load(file: file, legacyModel: "unused")
        #expect(reread.contents == roster.contents)
    }

    /// The step runs unattended after an automatic update, on every launch. Only the first one
    /// changes anything, and later ones never read the old setting again.
    @Test func aLaterLaunchChangesNothing() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let reads = Reads()
        _ = AgentRoster.load(file: file, legacyModel: reads.model("gpt-6.2-sol"))
        #expect(reads.count == 1)
        let bytes = try Data(contentsOf: file)
        let modified = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        for _ in 0..<3 {
            let roster = AgentRoster.load(file: file, legacyModel: reads.model("gpt-6.1-terra"))
            #expect(roster.defaultAgent?.model == "gpt-6.2-sol")
        }
        #expect(reads.count == 1)
        #expect(try Data(contentsOf: file) == bytes)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date == modified)
    }

    @Test func theFileReadsWellByHand() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = AgentRoster.load(file: file, legacyModel: "gpt-6-luna")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text == """
            {
              "agents" : [
                {
                  "id" : "first",
                  "memory" : true,
                  "model" : "gpt-6-luna",
                  "name" : "Mac",
                  "sharedMemory" : false,
                  "subtitle" : "Anything on this Mac",
                  "thinking" : "low"
                }
              ],
              "defaultAgent" : "first",
              "format" : 1
            }

            """)
    }
}

@Suite struct AgentRosterReadingTests {
    let folder = temporaryFolder()
    var file: URL { folder.appending(path: "agents.json") }

    @Test func twoAgentsInOrderWithTheirOwnModelsAndThinking() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write("""
            {"format": 1, "defaultAgent": "helper", "agents": [
              \(agentJSON("first", name: "Mac")),
              \(agentJSON("helper", model: "ollama/inkling-2-mini", thinking: "high"))
            ]}
            """, to: file)
        let problems = ProblemLog()
        let roster = AgentRoster.load(file: file, legacyModel: "unused", problems: problems)
        #expect(roster.agents.map(\.id) == ["first", "helper"])
        #expect(roster.defaultAgent?.id == "helper")
        #expect(roster.agent("helper")?.model == "ollama/inkling-2-mini")
        #expect(roster.agent("helper")?.thinking == .high)
        #expect(roster.thinking(for: "first") == .low)
        #expect(problems.problems.isEmpty)
    }

    /// With no agents, a request that matches nothing can only be searched. The roster holds
    /// none and has no default, and the file stays as the owner left it.
    @Test func noAgentsIsAllowed() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(#"{"format": 1, "agents": []}"#, to: file)
        let problems = ProblemLog()
        let roster = AgentRoster.load(file: file, legacyModel: "unused", problems: problems)
        #expect(roster.agents.isEmpty)
        #expect(roster.defaultAgent == nil)
        #expect(roster.savesChanges)
        #expect(problems.problems.isEmpty)
        #expect(try String(contentsOf: file, encoding: .utf8) == #"{"format": 1, "agents": []}"#)
    }

    @Test func entriesThatCannotBeUsedAreLeftOutWithAProblemEach() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write("""
            {"format": 1, "defaultAgent": "gone", "agents": [
              \(agentJSON("../memory")),
              \(agentJSON("Helper")),
              "not an agent",
              {"id": "noname", "model": "gpt-6-luna"},
              {"id": "nomodel", "name": "No Model"},
              \(agentJSON("first")),
              \(agentJSON("first", name: "Again")),
              \(agentJSON("odd", thinking: "extreme")),
              \(agentJSON("third", thinking: nil)),
              \(agentJSON("fourth"))
            ]}
            """, to: file)
        let problems = ProblemLog()
        let roster = AgentRoster.load(file: file, legacyModel: "unused", problems: problems)
        // At most three, in the file's order.
        #expect(roster.agents.map(\.id) == ["first", "odd", "third"])
        // Thinking it does not know, or none, is the standard one.
        #expect(roster.agent("odd")?.thinking == .low)
        #expect(roster.agent("third")?.thinking == .low)
        // A default that is not listed falls to the first agent.
        #expect(roster.defaultAgent?.id == "first")
        let lines = problems.problems.map(\.message)
        #expect(lines.count == 9)
        #expect(problems.problems.allSatisfy { $0.area == "Agents" })
        #expect(lines.contains { $0.contains("fourth") && $0.contains("limit of 3") })
        #expect(lines.contains { $0.contains("repeats the id first") })
        #expect(lines.contains { $0.contains("extreme") })
        #expect(lines.contains { $0.contains("gone") })
        // A bad entry never stops the rest being read, and the file is left alone.
        #expect(roster.savesChanges)
    }

    @Test(arguments: [
        "not json at all",
        "[1, 2, 3]",
        #"{"format": 1}"#,
        #"{"format": 2, "agents": []}"#,
    ])
    func aFileThatCannotBeReadIsLeftAloneAndTheFirstAgentRuns(_ text: String) throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(text, to: file)
        let problems = ProblemLog()
        let roster = AgentRoster.load(file: file, legacyModel: "gpt-6.1-terra", problems: problems)
        #expect(roster.agents.map(\.id) == ["first"])
        #expect(roster.defaultAgent?.model == "gpt-6.1-terra")
        #expect(!roster.savesChanges)
        #expect(problems.problems.count == 1)
        // A change runs in memory and never overwrites what the owner may want back.
        roster.setModel("gpt-6.2-sol", for: "first")
        #expect(roster.defaultAgent?.model == "gpt-6.2-sol")
        #expect(try String(contentsOf: file, encoding: .utf8) == text)
    }
}

@Suite struct AgentRosterChangeTests {
    let folder = temporaryFolder()
    var file: URL { folder.appending(path: "agents.json") }

    @Test func aChangeIsWrittenAtOnceAndNothingIsLeftBeside() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let roster = AgentRoster.load(file: file, legacyModel: "gpt-6-luna")
        roster.setModel("gpt-6.2-sol", for: "first")
        roster.setThinking(.medium, for: "first")
        let reread = AgentRoster.load(file: file, legacyModel: "unused")
        #expect(reread.defaultAgent?.model == "gpt-6.2-sol")
        #expect(reread.defaultAgent?.thinking == .medium)
        // An atomic write leaves no temporary file in the folder.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["agents.json"])
    }

    @Test func aChangeToAnAgentThatIsNotListedWritesNothing() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let roster = AgentRoster.load(file: file, legacyModel: "gpt-6-luna")
        try FileManager.default.removeItem(at: file)
        roster.setModel("gpt-6.2-sol", for: "nobody")
        roster.setModel("gpt-6-luna", for: "first")
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// Settings and the top bar redraw when the default agent's model changes.
    @Test func aChangeIsObserved() {
        let roster = AgentRoster.inMemory([AgentEntry(.first, model: "gpt-6-luna")])
        final class Flag: @unchecked Sendable { var changed = false }
        let flag = Flag()
        withObservationTracking {
            _ = roster.defaultAgent?.model
        } onChange: {
            flag.changed = true
        }
        roster.setModel("gpt-6.2-sol", for: "first")
        #expect(flag.changed)
    }
}

@Suite struct AgentRosterMemoryTests {
    let folder = temporaryFolder()
    var file: URL { folder.appending(path: "agents.json") }

    /// A file written before the switch has no `memory`, and every agent in it remembers.
    @Test func aFileFromBeforeTheSwitchReadsAsMemoryOn() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(#"{"format": 1, "agents": [\#(agentJSON("first")), \#(agentJSON("helper"))]}"#, to: file)
        let roster = AgentRoster.load(file: file, legacyModel: "unused")
        #expect(roster.agents.map(\.memory) == [true, true])
    }

    @Test func memoryOffIsKept() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(#"{"format": 1, "agents": [{"id": "first", "name": "Mac", "model": "gpt-6-luna", "memory": false}]}"#, to: file)
        let roster = AgentRoster.load(file: file, legacyModel: "unused")
        #expect(roster.defaultAgent?.memory == false)
        roster.setMemory(true, for: "first")
        #expect(AgentRoster.load(file: file, legacyModel: "unused").defaultAgent?.memory == true)
        roster.setMemory(false, for: "first")
        #expect(AgentRoster.load(file: file, legacyModel: "unused").defaultAgent?.memory == false)
    }

    @Test func anEntryDecodedWithoutMemoryHasItOn() throws {
        let entry = try JSONDecoder().decode(AgentEntry.self, from: Data(#"{"id": "first", "name": "Mac", "model": "gpt-6-luna"}"#.utf8))
        #expect(entry.memory)
        #expect(entry.thinking == .standard)
        #expect(entry.subtitle == "")
    }
}

@Suite struct AgentRosterSettingsChangeTests {
    let folder = temporaryFolder()
    var file: URL { folder.appending(path: "agents.json") }

    private static let mac = AgentEntry(.first, model: "gpt-6.2-sol", thinking: .high)
    private static let bob = AgentEntry(id: "bob", name: "Bob", subtitle: "Files and folders", model: "gpt-6-luna")
    private static let jane = AgentEntry(id: "jane", name: "Jane", subtitle: "Research and writing", model: "gpt-6-luna")

    @Test func aNewAgentTakesTheDefaultAgentsModelWithLowThinking() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let roster = AgentRoster.load(file: file, legacyModel: "gpt-6.2-sol")
        roster.setThinking(.high, for: "first")
        let added = try roster.addNewAgent(fallbackModel: "unused").get()
        #expect(added.name == "New Agent")
        #expect(added.subtitle == "")
        #expect(added.model == "gpt-6.2-sol")
        #expect(added.thinking == .low)
        #expect(added.memory)
        // A lower-case UUID, which can name its folder.
        #expect(UUID(uuidString: added.id) != nil)
        #expect(added.id == added.id.lowercased())
        #expect(AgentDefinition.isValidID(added.id))
        // Added at the end, saved, and the default stays where it was.
        let reread = AgentRoster.load(file: file, legacyModel: "unused")
        #expect(reread.agents.map(\.id) == ["first", added.id])
        #expect(reread.defaultAgent?.id == "first")
    }

    @Test func aNewAgentsNameIsNotOneThatIsTaken() throws {
        let roster = AgentRoster.inMemory([Self.mac])
        let one = try roster.addNewAgent(id: "one", fallbackModel: "unused").get()
        let two = try roster.addNewAgent(id: "two", fallbackModel: "unused").get()
        #expect(one.name == "New Agent")
        #expect(two.name == "New Agent 2")
        roster.rename("one", to: "Bob")
        #expect(roster.contents.nameForNewAgent == "New Agent")
        roster.rename("one", to: "new agent ")
        #expect(roster.contents.nameForNewAgent == "New Agent 3")
    }

    @Test func noMoreThanThreeAgents() throws {
        let roster = AgentRoster.inMemory([Self.mac, Self.bob])
        #expect(!roster.contents.isFull)
        #expect((try? roster.addNewAgent(id: "third", fallbackModel: "unused").get()) != nil)
        #expect(roster.contents.isFull)
        #expect(roster.addNewAgent(id: "fourth", fallbackModel: "unused") == .failure(.full))
        #expect(roster.agents.count == 3)
    }

    @Test func anAgentNeedsAnIdThatCanNameAFolderAndIsNotTaken() {
        let roster = AgentRoster.inMemory([Self.mac])
        #expect(roster.add(AgentEntry(id: "../memory", name: "Sneaky", subtitle: "", model: "m")) == .failure(.invalidID))
        #expect(roster.add(AgentEntry(id: "Bob", name: "Bob", subtitle: "", model: "m")) == .failure(.invalidID))
        #expect(roster.add(AgentEntry(id: "first", name: "Again", subtitle: "", model: "m")) == .failure(.takenID))
        #expect(roster.add(AgentEntry(id: "blank", name: "  ", subtitle: "", model: "m")) == .failure(.noName))
        #expect(roster.agents == [Self.mac])
    }

    /// With no agents, the new one takes the fallback model and becomes the default.
    @Test func theFirstAgentAddedToAnEmptyRosterIsTheDefault() throws {
        let roster = AgentRoster.inMemory([])
        let added = try roster.addNewAgent(id: "fresh", fallbackModel: "gpt-6-luna").get()
        #expect(added.model == "gpt-6-luna")
        #expect(roster.defaultAgent?.id == "fresh")
    }

    @Test func renameAndSubtitle() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let roster = AgentRoster.load(file: file, legacyModel: "gpt-6-luna")
        roster.rename("first", to: "Computer")
        roster.setSubtitle("", for: "first")
        // A name that is only spaces is not saved, since the file would drop the agent.
        roster.rename("first", to: "   ")
        roster.rename("nobody", to: "Ghost")
        let reread = AgentRoster.load(file: file, legacyModel: "unused")
        #expect(reread.defaultAgent?.name == "Computer")
        #expect(reread.defaultAgent?.subtitle == "")
        #expect(reread.agents.count == 1)
    }

    @Test func setDefault() {
        let roster = AgentRoster.inMemory([Self.mac, Self.bob])
        roster.setDefault("bob")
        #expect(roster.defaultAgent?.id == "bob")
        roster.setDefault("nobody")
        #expect(roster.defaultAgent?.id == "bob")
    }

    @Test func removingAnotherAgentKeepsTheDefault() {
        let roster = AgentRoster.inMemory([Self.mac, Self.bob, Self.jane])
        #expect(roster.remove("bob") == Self.bob)
        #expect(roster.agents.map(\.id) == ["first", "jane"])
        #expect(roster.defaultAgent?.id == "first")
        #expect(roster.remove("nobody") == nil)
    }

    /// The next agent in the list takes over, or the first when the default was last.
    @Test func removingTheDefaultMakesTheNextOneTheDefault() {
        let roster = AgentRoster.inMemory([Self.mac, Self.bob, Self.jane])
        roster.remove("first")
        #expect(roster.defaultAgent?.id == "bob")
        let other = AgentRoster.inMemory([Self.mac, Self.bob, Self.jane], defaultAgentID: "jane")
        other.remove("jane")
        #expect(other.defaultAgent?.id == "first")
        let middle = AgentRoster.inMemory([Self.mac, Self.bob, Self.jane], defaultAgentID: "bob")
        middle.remove("bob")
        #expect(middle.defaultAgent?.id == "jane")
    }

    @Test func removingTheLastAgentLeavesNoDefault() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let roster = AgentRoster.load(file: file, legacyModel: "gpt-6-luna")
        roster.remove("first")
        let reread = AgentRoster.load(file: file, legacyModel: "unused")
        #expect(reread.agents.isEmpty)
        #expect(reread.defaultAgent == nil)
    }
}

@Suite struct AgentDeletionTests {
    private static let mac = AgentEntry(.first, model: "gpt-6-luna")
    private static let bob = AgentEntry(id: "bob", name: "Bob", subtitle: "", model: "gpt-6-luna")

    @Test func theDefaultAgentNamesWhoTakesOver() throws {
        let contents = AgentRoster.Contents(agents: [Self.mac, Self.bob], defaultAgentID: "first")
        let deletion = try #require(AgentDeletion("first", in: contents))
        #expect(deletion.kind == .defaultAgent(next: Self.bob))
        #expect(deletion.title == "Delete Mac?")
        #expect(deletion.message.contains("Mac's chat is deleted with it"))
        #expect(deletion.message.contains("Bob becomes the default agent"))
    }

    @Test func theLastAgentSaysWhatIsLeft() throws {
        let contents = AgentRoster.Contents(agents: [Self.mac], defaultAgentID: "first")
        let deletion = try #require(AgentDeletion("first", in: contents))
        #expect(deletion.kind == .last)
        #expect(deletion.title == "Delete Mac, the last agent?")
        #expect(deletion.message.hasPrefix("With no agents, the launcher still opens apps and runs actions, but a request that matches nothing can only be searched on the web."))
        #expect(deletion.message.contains("Mac's chat is deleted with it"))
    }

    @Test func anyOtherAgent() throws {
        let contents = AgentRoster.Contents(agents: [Self.mac, Self.bob], defaultAgentID: "first")
        let deletion = try #require(AgentDeletion("bob", in: contents))
        #expect(deletion.kind == .other)
        #expect(deletion.title == "Delete Bob?")
        #expect(deletion.message.hasPrefix("Bob's chat is deleted with it"))
        #expect(AgentDeletion("nobody", in: contents) == nil)
    }
}
