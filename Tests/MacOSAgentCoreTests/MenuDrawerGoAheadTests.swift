import Foundation
import Testing
@testable import MacOSAgentCore

@Suite struct ChatsOpenInTests {
    let suiteName = "mac-os-agent-chats-open-in-\(UUID().uuidString)"

    @Test func aWindowEachUntilChangedAndTheChoicesNamed() throws {
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        #expect(ChatsOpenIn.current(defaults) == .windowEach)
        ChatsOpenIn.set(.drawer, defaults)
        #expect(ChatsOpenIn.current(defaults) == .drawer)
        defaults.set("nonsense", forKey: ChatsOpenIn.key)
        #expect(ChatsOpenIn.current(defaults) == .windowEach)
        #expect(ChatsOpenIn.allCases.map(\.title) == ["A Window Each", "One Window with a Drawer"])
    }
}

@Suite struct GoAheadScriptPreviewTests {
    @Test func aScriptThatFitsShowsWholeWithNoWindow() {
        let preview = GoAheadScriptPreview("cd ~/Downloads\nls\nrm a.dmg\necho done")
        #expect(preview.lines == ["cd ~/Downloads", "ls", "rm a.dmg", "echo done"])
        #expect(preview.faded == nil)
        #expect(preview.remainingText == nil)
        #expect(!preview.offersWindow)
        #expect(!GoAheadScriptPreview("ls -la").offersWindow)
    }

    /// The card is the same height for any script: three lines, the fourth fading, and a count.
    @Test func aLongerScriptShowsThreeLinesTheFourthFadingAndACount() {
        let script = (1...7).map { "line \($0)" }.joined(separator: "\n")
        let preview = GoAheadScriptPreview(script)
        #expect(preview.lines == ["line 1", "line 2", "line 3"])
        #expect(preview.faded == "line 4")
        #expect(preview.remaining == 3)
        #expect(preview.remainingText == "3 more lines")
        #expect(preview.offersWindow)
        #expect(GoAheadScriptPreview((1...5).map { "l\($0)" }.joined(separator: "\n")).remainingText == "1 more line")
        let hundred = GoAheadScriptPreview((1...100).map { "l\($0)" }.joined(separator: "\n"))
        #expect(hundred.lines.count == 3)
    }

    @Test func aLineTooLongForTheCardOffersTheWindow() {
        #expect(GoAheadScriptPreview(String(repeating: "x", count: 81)).offersWindow)
        #expect(!GoAheadScriptPreview(String(repeating: "x", count: 80)).offersWindow)
    }

    @Test func trailingBlankLinesAreNotCounted() {
        let preview = GoAheadScriptPreview("a\nb\nc\nd\n\n\n")
        #expect(!preview.offersWindow)
        #expect(preview.lines == ["a", "b", "c", "d"])
    }

    @Test func theWindowNumbersEveryLine() {
        let numbered = GoAheadScriptPreview.numbered("cd ~\n\nls")
        #expect(numbered.map(\.number) == [1, 2, 3])
        #expect(numbered.map(\.text) == ["cd ~", "", "ls"])
    }
}

@Suite struct AppMenuAgentItemTests {
    @Test func eachAgentHasItsNameSubtitleMarkAndShortcut() {
        let items = AppMenuAgentItem.items([
            LauncherAgent(id: "first", name: "Mac", subtitle: "Anything on this Mac", isDefault: true),
            LauncherAgent(id: "bob", name: "Bob", subtitle: "Files and folders", isWorking: true),
            LauncherAgent(id: "jane", name: "Jane", subtitle: "Research and writing", isWorking: true, unread: 2),
        ])
        #expect(items.map(\.title) == ["Mac", "Bob", "Jane"])
        #expect(items.map(\.subtitle) == ["Anything on this Mac", "Files and folders", "Research and writing"])
        // An unread count wins over the working dot.
        #expect(items.map(\.mark) == [.none, .working, .unread(2)])
        #expect(items.allSatisfy { $0.shortcut == nil }, "no shortcuts given, none shown")
    }

    /// Each item shows the agent's own global shortcut, and one with none shows none.
    @Test func eachItemShowsItsAgentsOwnShortcut() {
        let one = KeyChord(keyCode: 18, modifiers: [.option, .shift])
        let custom = KeyChord(keyCode: 40, modifiers: [.control, .option])
        let items = AppMenuAgentItem.items(
            [LauncherAgent(id: "first", name: "Mac", subtitle: ""), LauncherAgent(id: "bob", name: "Bob", subtitle: ""),
             LauncherAgent(id: "jane", name: "Jane", subtitle: "")],
            shortcuts: ["first": one, "jane": custom])
        #expect(items.map(\.shortcut) == [one, nil, custom])
    }
}
