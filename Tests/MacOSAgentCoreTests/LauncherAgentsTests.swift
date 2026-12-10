import Foundation
import Testing
@testable import MacOSAgentCore

/// The launcher with named agents on: agents as contacts, an agent's level, and where a
/// request that matches nothing goes.
@MainActor
@Suite struct LauncherAgentsTests {
    static let safari = InstalledApplication(
        name: "Safari", bundleIdentifier: "com.example.safari", url: URL(filePath: "/Applications/Safari.app"))

    static let mac = LauncherAgent(id: "first", name: "Mac", subtitle: "Anything on this Mac", isDefault: true)
    static let bob = LauncherAgent(id: "bob", name: "Bob", subtitle: "Files and folders", isWorking: true)
    static let jane = LauncherAgent(id: "jane", name: "Jane", subtitle: "Research and writing", unread: 2)

    final class Source: LauncherSource {
        var agentList: [LauncherAgent]
        var clipboard: String?

        init(agents: [LauncherAgent], clipboard: String? = nil) {
            agentList = agents
            self.clipboard = clipboard
        }

        func matches(for text: String) -> [InstantActionCandidate] {
            guard !text.isEmpty, "safari".hasPrefix(text.lowercased()) else { return [] }
            return [.init(id: "application:safari", title: "Safari", strength: .prefix, score: 10, target: .application(safari))]
        }

        func state(of application: InstalledApplication) -> LauncherApplicationState { .notRunning }
        func windows(of application: InstalledApplication) -> LauncherWindowList { .notRunning }
        func agents() -> [LauncherAgent] { agentList }
        func clipboardSummary() -> String? { clipboard }
    }

    private func navigation(_ agents: [LauncherAgent], clipboard: String? = nil) -> (LauncherNavigation, Source) {
        let source = Source(agents: agents, clipboard: clipboard)
        return (LauncherNavigation(source: source), source)
    }

    // MARK: - The results

    @Test func typingAnAgentsNameListsItAsAContact() {
        var (navigation, source) = navigation([Self.mac, Self.bob, Self.jane])
        navigation.type("bo")
        #expect(navigation.top.rows.map(\.title) == ["Bob", "Send \u{201C}bo\u{201D} to Mac"])
        let bob = navigation.top.rows[0]
        #expect(bob.subtitle == "Files and folders · working")
        #expect(bob.icon == .agent)
        #expect(bob.opens == .agent("bob"))
        #expect(bob.action == .openChat(agentID: "bob"))
        // Return opens its chat.
        let result1 = navigation.submit()
        #expect(result1 == .openChat(agentID: "bob"))
        navigation.type("ja")
        #expect(navigation.top.rows.first?.badge == 2)
        #expect(navigation.top.rows.first?.subtitle == "Research and writing")
        _ = source
    }

    /// When an app matches, the default agent's row is pinned last, as Ask the Agent was.
    @Test func withOtherMatchesTheDefaultAgentIsLast() {
        var (navigation, source) = navigation([Self.mac, Self.bob])
        navigation.type("saf")
        #expect(navigation.top.rows.map(\.title) == ["Safari", "Send \u{201C}saf\u{201D} to Mac"])
        #expect(navigation.top.rows.last?.action == .sendToAgent("saf", agentID: "first"))
        #expect(navigation.top.rows.last?.subtitle == "Anything on this Mac")
        _ = source
    }

    @Test func aRequestThatMatchesNothingGoesToTheDefaultAgentFirst() {
        var (navigation, source) = navigation([Self.mac, Self.bob, Self.jane])
        navigation.type("flights to lisbon in may")
        let rows = navigation.top.rows
        #expect(rows.map(\.title) == ["Send to Mac", "Send to…", "Search the Web for \u{201C}flights to lisbon in may\u{201D}"])
        #expect(rows[0].subtitle == "Default agent · Anything on this Mac")
        #expect(rows[1].subtitle == "Bob, Jane")
        #expect(rows[2].subtitle == "Opens in your browser")
        #expect(rows[2].action == .searchWeb("flights to lisbon in may"))
        // Return sends to the default agent.
        let result2 = navigation.submit()
        #expect(result2 == .sendToAgent("flights to lisbon in may", agentID: "first"))

        // "Send to…" lists the other agents, and choosing one sends to it.
        navigation.select(1)
        let result3 = navigation.openSelected()
        #expect(result3)
        #expect(navigation.top.rows.map(\.title) == ["Bob", "Jane"])
        #expect(navigation.top.rows.map(\.subtitle) == ["Files and folders · working", "Research and writing"])
        navigation.move(by: 1)
        let result4 = navigation.submit()
        #expect(result4 == .sendToAgent("flights to lisbon in may", agentID: "jane"))
        _ = source
    }

    @Test func withOnlyOneAgentThereIsNoSendTo() {
        var (navigation, source) = navigation([Self.mac])
        navigation.type("flights")
        #expect(navigation.top.rows.map(\.title) == ["Send to Mac", "Search the Web for \u{201C}flights\u{201D}"])
        _ = source
    }

    /// With no agents a request can only be searched, and no row sends to a session no
    /// window shows.
    @Test func withNoAgentsARequestIsSearched() {
        var (navigation, source) = navigation([])
        navigation.type("flights to lisbon")
        let rows = navigation.top.rows
        #expect(rows.map(\.title) == ["Search the Web for \u{201C}flights to lisbon\u{201D}", "Search Wikipedia", "Add an Agent…"])
        #expect(rows.map(\.action) == [.searchWeb("flights to lisbon"), .searchWikipedia("flights to lisbon"), .addAgent])
        #expect(rows[2].isNotice)
        #expect(rows[2].subtitle == "Opens Settings › Agents")
        #expect(!rows.contains { if case .askAgent = $0.action { true } else { false } })
        // An app that matches comes first, with the web search after it.
        navigation.type("saf")
        #expect(navigation.top.rows.map(\.title) == ["Safari", "Search the Web for \u{201C}saf\u{201D}"])
        _ = source
    }

    // MARK: - An agent's level

    private func bobsLevel(clipboard: String? = "Screenshot 12.02.png") -> (LauncherNavigation, Source) {
        var (navigation, source) = navigation([Self.mac, Self.bob, Self.jane], clipboard: clipboard)
        navigation.type("bo")
        navigation.openSelected()
        return (navigation, source)
    }

    @Test func anAgentsLevelOffersItsChatFirst() {
        var (navigation, source) = bobsLevel()
        #expect(navigation.depth == 1)
        #expect(navigation.breadcrumbs == ["Bob"])
        #expect(navigation.top.header == LauncherLevel.Header(title: "Bob", subtitle: "Files and folders · working"))
        #expect(navigation.top.rows.map(\.title) == [
            "Open Bob's Chat", "Message Bob", "Send the Clipboard", "Send a File…", "About Bob", "Settings for Bob",
        ])
        #expect(navigation.top.rows[2].subtitle == "Screenshot 12.02.png")
        #expect(navigation.top.rows.map(\.action) == [
            .openChat(agentID: "bob"), nil, .sendClipboard(agentID: "bob"), .sendFile(agentID: "bob"),
            .showAbout(agentID: "bob"), .openAgentSettings(agentID: "bob"),
        ])
        #expect(navigation.top.rows[1].opens == .message("bob"))
        #expect(navigation.placeholder == "Filter, or type a message to Bob")
        let result5 = navigation.submit()
        #expect(result5 == .openChat(agentID: "bob"))
        _ = source
    }

    @Test func withNothingOnTheClipboardItsRowIsLeftOut() {
        let (navigation, source) = bobsLevel(clipboard: nil)
        #expect(!navigation.top.rows.map(\.title).contains("Send the Clipboard"))
        _ = source
    }

    @Test func typingInAnAgentsLevelFiltersItOrBecomesAMessage() {
        var (navigation, source) = bobsLevel()
        navigation.type("abo")
        #expect(navigation.top.rows.map(\.title) == ["About Bob"])
        navigation.type("tidy my downloads")
        #expect(navigation.top.rows.map(\.title) == ["Send \u{201C}tidy my downloads\u{201D} to Bob"])
        let result6 = navigation.submit()
        #expect(result6 == .sendToAgent("tidy my downloads", agentID: "bob"))
        _ = source
    }

    @Test func messageOpensALevelForTheMessage() {
        var (navigation, source) = bobsLevel()
        navigation.move(by: 1)
        let result7 = navigation.openSelected()
        #expect(result7)
        #expect(navigation.depth == 2)
        #expect(navigation.placeholder == "Type a message to Bob")
        #expect(navigation.top.rows.map(\.title) == ["Type a message to Bob"])
        let result8 = navigation.submit()
        #expect(result8 == nil)
        navigation.type("sort the screenshots")
        let result9 = navigation.submit()
        #expect(result9 == .sendToAgent("sort the screenshots", agentID: "bob"))
        _ = source
    }

    /// Typing is all there is to do there, so the caret shows, and ← still goes back.
    @Test func theMessageLevelOpensWithTheCaretShowing() {
        var (navigation, source) = bobsLevel()
        navigation.move(by: 1)
        #expect(!navigation.showsCaret)
        let opened = navigation.arrowRight(caretAtEnd: true)
        #expect(opened)
        #expect(navigation.top.kind == .message("bob"))
        #expect(navigation.showsCaret)
        let back = navigation.arrowLeft(caretAtStart: true)
        #expect(back)
        #expect(navigation.depth == 1)
        #expect(!navigation.showsCaret)
        _ = source
    }

    @Test func anAgentsLevelLeavesRoomForItsHeader() {
        let withHeader = LauncherLayout.panelHeight(rows: 6, hasHeader: true)
        #expect(withHeader <= LauncherLayout.panelHeight(rows: LauncherLayout.maximumVisibleRows))
        #expect(LauncherLayout.panelHeight(rows: 3, hasHeader: true)
            == LauncherLayout.panelHeight(rows: 3) + LauncherLayout.levelHeaderHeight)
    }

    // MARK: - Small rules

    @Test func anAgentsStatusAndPossessive() {
        #expect(Self.bob.status == "Files and folders · working")
        #expect(Self.mac.status == "Anything on this Mac")
        #expect(LauncherAgent(id: "x", name: "X", subtitle: "", isWorking: true).status == "Working")
        #expect(Self.bob.possessive == "Bob's")
    }

    @Test func searchesGoToOneEngineEach() throws {
        let web = try #require(LauncherSearch.webSearch(" flights to lisbon & porto? "))
        #expect(web.absoluteString == "https://duckduckgo.com/?q=flights%20to%20lisbon%20%26%20porto%3F")
        let wikipedia = try #require(LauncherSearch.wikipedia("Lisbon"))
        #expect(wikipedia.absoluteString == "https://en.wikipedia.org/wiki/Special:Search?search=Lisbon")
    }

    @Test func theClipboardInOneLine() {
        #expect(LauncherClipboard.summary(imageFileNames: ["Screenshot 12.02.png"], imageCount: 1, text: nil) == "Screenshot 12.02.png")
        #expect(LauncherClipboard.summary(imageFileNames: [], imageCount: 1, text: nil) == "An image")
        #expect(LauncherClipboard.summary(imageFileNames: [], imageCount: 3, text: nil) == "3 images")
        #expect(LauncherClipboard.summary(imageFileNames: [], imageCount: 0, text: "  first line\nsecond") == "first line")
        #expect(LauncherClipboard.summary(imageFileNames: [], imageCount: 0, text: String(repeating: "a", count: 80))?.count == 60)
        #expect(LauncherClipboard.summary(imageFileNames: [], imageCount: 0, text: " \n ") == nil)
        #expect(LauncherClipboard.summary(imageFileNames: [], imageCount: 0, text: nil) == nil)
    }
}
