import Carbon.HIToolbox
import Foundation
import Testing
@testable import MacOSAgentCore

private func chord(_ key: Int, _ modifiers: KeyChord.Modifiers) -> KeyChord {
    KeyChord(keyCode: UInt16(key), modifiers: modifiers)
}

private let defaultChord1 = chord(kVK_ANSI_1, AppBuild.shown.shortcutModifiers)
private let defaultChord2 = chord(kVK_ANSI_2, AppBuild.shown.shortcutModifiers)
private let defaultChord3 = chord(kVK_ANSI_3, AppBuild.shown.shortcutModifiers)
private let controlOptionK = chord(kVK_ANSI_K, [.control, .option])
private let launcher = chord(kVK_Space, AppBuild.shown.shortcutModifiers)

@Suite struct AgentShortcutRosterTests {
    let folder = FileManager.default.temporaryDirectory
        .appending(path: "mac-os-agent-shortcuts-\(UUID().uuidString)", directoryHint: .isDirectory)
    var file: URL { folder.appending(path: "agents.json") }

    /// A file from before shortcuts reads as the default, and writing it back adds nothing.
    @Test func anOldFileHasTheDefaultAndWritesNoShortcut() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let roster = AgentRoster.load(file: file, legacyModel: "gpt-6-luna")
        #expect(roster.defaultAgent?.shortcut == .standard)
        #expect(!(try String(contentsOf: file, encoding: .utf8)).contains("shortcut"))
        roster.setSubtitle("Everything", for: "first")
        #expect(!(try String(contentsOf: file, encoding: .utf8)).contains("shortcut"))
    }

    @Test func noneAndACustomChordAreKept() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let roster = AgentRoster.load(file: file, legacyModel: "gpt-6-luna")
        roster.setShortcut(.none, for: "first")
        #expect(AgentRoster.load(file: file, legacyModel: "unused").defaultAgent?.shortcut == AgentShortcut.none)
        #expect((try String(contentsOf: file, encoding: .utf8)).contains(#""kind" : "none""#))
        roster.setShortcut(.chord(controlOptionK), for: "first")
        #expect(AgentRoster.load(file: file, legacyModel: "unused").defaultAgent?.shortcut == .chord(controlOptionK))
        roster.setShortcut(.standard, for: "first")
        #expect(AgentRoster.load(file: file, legacyModel: "unused").defaultAgent?.shortcut == .standard)
        #expect(!(try String(contentsOf: file, encoding: .utf8)).contains("shortcut"))
    }

    @Test func aShortcutThatCannotBeReadIsTheDefaultWithAProblem() throws {
        let parsed = try AgentRoster.parse(Data(#"""
            {"format": 1, "agents": [{"id": "first", "name": "Mac", "model": "m", "shortcut": {"kind": "tapTwice"}}]}
            """#.utf8)).get()
        #expect(parsed.contents.agents.first?.shortcut == .standard)
        #expect(parsed.problems.count == 1)
    }
}

@Suite struct AgentShortcutsResolveTests {
    private func agents(_ shortcuts: [AgentShortcut]) -> AgentRoster.Contents {
        let names = ["Mac", "Bob", "Jane"]
        let ids = ["first", "bob", "jane"]
        let entries = shortcuts.enumerated().map { index, shortcut in
            AgentEntry(id: ids[index], name: names[index], subtitle: "", model: "m", shortcut: shortcut)
        }
        return AgentRoster.Contents(agents: entries, defaultAgentID: entries.first?.id)
    }

    @Test func defaultsFollowThePlaceInTheList() {
        let resolved = AgentShortcuts.resolve(agents([.standard, .standard, .standard]), launcher: launcher)
        #expect(resolved["first"] == .chord(defaultChord1, isDefault: true))
        #expect(resolved["bob"] == .chord(defaultChord2, isDefault: true))
        #expect(resolved["jane"] == .chord(defaultChord3, isDefault: true))
        #expect(AgentShortcuts.defaultChord(at: 3) == nil)
    }

    /// Deleting the first agent moves the next one up, and its default with it.
    @Test func aDefaultFollowsADeletion() {
        var contents = agents([.standard, .standard])
        contents.agents.removeFirst()
        #expect(AgentShortcuts.resolve(contents, launcher: launcher)["bob"] == .chord(defaultChord1, isDefault: true))
    }

    @Test func noneAndARecordedChord() {
        let resolved = AgentShortcuts.resolve(agents([.none, .chord(controlOptionK)]), launcher: launcher)
        #expect(resolved["first"] == AgentShortcuts.Resolved.none)
        #expect(resolved["bob"] == .chord(controlOptionK, isDefault: false))
    }

    /// A recorded chord wins over a default, and the launcher's over both.
    @Test func aDefaultAnotherHoldsIsSetAside() {
        let resolved = AgentShortcuts.resolve(agents([.standard, .chord(defaultChord1)]), launcher: launcher)
        #expect(resolved["bob"] == .chord(defaultChord1, isDefault: false))
        #expect(resolved["first"] == .setAside(defaultChord1, heldBy: .agent(id: "bob", name: "Bob")))
        let byLauncher = AgentShortcuts.resolve(agents([.standard]), launcher: defaultChord1)
        #expect(byLauncher["first"] == .setAside(defaultChord1, heldBy: .launcher))
        #expect(byLauncher["first"]?.chord == nil)
    }

    @Test func refusalsNameWhatHoldsTheChord() {
        let contents = agents([.standard, .standard])
        let keys = USKeyboardLayout()
        let bobTakingMacs = AgentShortcuts.rejection(for: defaultChord1, agentID: "bob", in: contents, launcher: launcher, keys: keys)
        #expect(bobTakingMacs == "⌃⌥⇧1 shows or hides Mac's chat. Choose another.")
        let bobTakingLaunchers = AgentShortcuts.rejection(for: launcher, agentID: "bob", in: contents, launcher: launcher, keys: keys)
        #expect(bobTakingLaunchers == "⌃⌥⇧Space shows the launcher. Choose another.")
        // Its own chord, a free default, and a free chord are allowed.
        #expect(AgentShortcuts.rejection(for: defaultChord2, agentID: "bob", in: contents, launcher: launcher, keys: keys) == nil)
        #expect(AgentShortcuts.rejection(for: defaultChord3, agentID: "bob", in: contents, launcher: launcher, keys: keys) == nil)
        #expect(AgentShortcuts.rejection(for: controlOptionK, agentID: "bob", in: contents, launcher: launcher, keys: keys) == nil)
        // The launcher's rules still apply to anything else.
        #expect(AgentShortcuts.rejection(for: chord(kVK_ANSI_W, .command), agentID: "bob", in: contents, launcher: launcher, keys: keys) != nil)
        #expect(AgentShortcuts.rejection(for: chord(kVK_ANSI_4, [.option, .shift]), agentID: "bob", in: contents, launcher: launcher, keys: keys) != nil)
    }

    @Test func theSetAsideNoteSaysWhy() {
        let note = AgentShortcuts.setAsideNote(defaultChord1, heldBy: .agent(id: "bob", name: "Bob"), agentName: "Mac", keys: USKeyboardLayout())
        #expect(note == "⌃⌥⇧1 is Bob's shortcut, so Mac has none. Record another.")
    }
}
