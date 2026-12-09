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
                  "model" : "gpt-6-luna",
                  "name" : "Mac",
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
