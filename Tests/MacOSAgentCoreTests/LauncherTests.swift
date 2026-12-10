import CoreGraphics
import Foundation
import Testing
@testable import MacOSAgentCore

@Suite struct LauncherLayoutTests {
    @Test func piecesSitWhereTheMockupsPutThem() {
        #expect(LauncherLayout.barFrame == CGRect(x: 0, y: 0, width: 760, height: 108))
        let results = LauncherLayout.resultsFrame(rows: 4)
        #expect(results.origin == CGPoint(x: 0, y: 122))
        #expect(results.width == 760)
        #expect(results.height == 4 * LauncherLayout.rowHeight + 2 * LauncherLayout.panelPadding)
    }

    @Test func oneLevelFitsWithinTheBarsWidth() {
        // Its right edge lines up with the bar's, 12 lower than the results, and the results
        // show at least the minimum at its left.
        let level = LauncherLayout.levelFrame(1, depth: 1, rows: 3)
        #expect(level.origin == CGPoint(x: 140, y: 134))
        #expect(level.width == 620)
        #expect(level.maxX == LauncherLayout.barSize.width)
        #expect(level.minX >= LauncherLayout.minimumPeek)
        #expect(LauncherLayout.stackRight(depth: 1) == LauncherLayout.barSize.width)
    }

    @Test func aDeeperStackReachesPastTheBarOnlyByWhatItNeeds() {
        // Two levels: the results and the older level each show exactly the minimum, which
        // does not fit inside 760 beside a 620 level, so the newest reaches past the bar by
        // the difference.
        let older = LauncherLayout.levelFrame(1, depth: 2, rows: 5)
        let newest = LauncherLayout.levelFrame(2, depth: 2, rows: 3)
        let peek = LauncherLayout.minimumPeek
        #expect(older.origin == CGPoint(x: peek, y: 134))
        #expect(newest.origin == CGPoint(x: 2 * peek, y: 146))
        #expect(newest.maxX == 2 * peek + 620)
        #expect(newest.maxX - LauncherLayout.barSize.width == 2 * peek + 620 - 760)
        #expect(LauncherLayout.stackRight(depth: 2) == newest.maxX)
        // The older level slid left under the newest, and covered panels keep their width.
        #expect(older.minX < LauncherLayout.levelFrame(1, depth: 1, rows: 5).minX)
        #expect(older.width == 620)
        #expect(newest.width == 620)
    }

    @Test func everyCoveredPanelShowsAtLeastTheMinimum() {
        for depth in 1...LauncherLayout.maximumDepth {
            var left: CGFloat = 0
            for level in 1...depth {
                let x = LauncherLayout.levelFrame(level, depth: depth, rows: 3).minX
                #expect(x - left >= LauncherLayout.minimumPeek, "level \(level) of \(depth)")
                left = x
            }
            // And no further right than that needs, or the bar's edge.
            let newest = LauncherLayout.levelFrame(depth, depth: depth, rows: 3)
            #expect(newest.maxX == max(760, LauncherLayout.minimumPeek * CGFloat(depth) + 620))
        }
        #expect(LauncherLayout.stackRight(depth: 0) == CGFloat(760))
    }

    @Test func aPanelGrowsWithItsRowsUpToALimit() {
        #expect(LauncherLayout.panelHeight(rows: 0) == LauncherLayout.panelHeight(rows: 1))
        #expect(LauncherLayout.panelHeight(rows: 3) < LauncherLayout.panelHeight(rows: 4))
        #expect(LauncherLayout.panelHeight(rows: 30) == LauncherLayout.panelHeight(rows: LauncherLayout.maximumVisibleRows))
    }

    @Test func theWindowHoldsTheDeepestTallestStack() {
        let size = LauncherLayout.windowSize
        let deepest = LauncherLayout.levelFrame(2, depth: 2, rows: 100)
        #expect(size.width == LauncherLayout.widestStackRight + LauncherLayout.margin * 2)
        #expect(LauncherLayout.widestStackRight == LauncherLayout.stackRight(depth: LauncherLayout.maximumDepth))
        #expect(size.height == deepest.maxY + LauncherLayout.margin * 2)
    }

    @Test func theBarIsCenteredInTheUpperPartOfTheScreen() {
        let visible = CGRect(x: 0, y: 0, width: 1800, height: 1100)
        let corner = LauncherLayout.barTopLeft(in: visible)
        #expect(corner.x == CGFloat(520))
        #expect(corner.y == CGFloat(880))
        // The window puts the bar's corner at its margin.
        let window = LauncherLayout.windowFrame(barTopLeft: corner)
        #expect(window.minX == corner.x - LauncherLayout.margin)
        #expect(window.maxY == corner.y + LauncherLayout.margin)
    }

    @Test func aNarrowScreenMovesTheBarLeftSoTheStackFits() {
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 900)
        let corner = LauncherLayout.barTopLeft(in: visible)
        #expect(corner.x + LauncherLayout.widestStackRight <= visible.maxX - LauncherLayout.screenInset)
        #expect(corner.x >= visible.minX)
    }

    @Test func aShortScreenMovesTheBarUpSoTheDeepestLevelFits() {
        let visible = CGRect(x: 100, y: 50, width: 1600, height: 600)
        let corner = LauncherLayout.barTopLeft(in: visible)
        let stackHeight = LauncherLayout.windowSize.height - LauncherLayout.margin * 2
        #expect(corner.y - stackHeight >= visible.minY + LauncherLayout.screenInset)
        #expect(corner.y <= visible.maxY)
    }

    @Test func aSecondScreenToTheLeftIsUsedInItsOwnCoordinates() {
        let visible = CGRect(x: -1440, y: 0, width: 1440, height: 875)
        let corner = LauncherLayout.barTopLeft(in: visible)
        #expect(corner.x >= visible.minX)
        #expect(corner.x + LauncherLayout.widestStackRight <= visible.maxX)
    }
}

@MainActor
@Suite struct LauncherNavigationTests {
    static let safari = InstalledApplication(
        name: "Safari", bundleIdentifier: "com.example.safari", url: URL(filePath: "/Applications/Safari.app"))
    static let calendar = InstalledApplication(
        name: "Calendar", bundleIdentifier: "com.example.calendar", url: URL(filePath: "/Applications/Calendar.app"))

    final class Source: LauncherSource {
        var windows: LauncherWindowList = .listed([
            LauncherWindow(index: 0, title: "Example Domain"),
            LauncherWindow(index: 1, title: "Project notes"),
            LauncherWindow(index: 2, title: "Release checklist", isMinimized: true),
        ])
        var running: Set<String> = ["Safari"]
        var asked: [String] = []

        func matches(for text: String) -> [InstantActionCandidate] {
            asked.append(text)
            let all: [InstantActionCandidate] = [
                .init(id: "application:safari", title: "Safari", strength: .prefix, score: 10, target: .application(safari)),
                .init(id: "application:calendar", title: "Calendar", strength: .prefix, score: 9, target: .application(calendar)),
                .init(id: "action:dark", title: "Dark Mode", detail: "Turn on dark mode", strength: .prefix, score: 8,
                      target: .quickAction(id: "dark")),
            ]
            let query = text.lowercased()
            guard !query.isEmpty else { return [] }
            return all.filter { $0.title.lowercased().hasPrefix(query) }
        }

        func state(of application: InstalledApplication) -> LauncherApplicationState {
            running.contains(application.name) ? .running(isHidden: false) : .notRunning
        }

        func windows(of application: InstalledApplication) -> LauncherWindowList {
            running.contains(application.name) ? windows : .notRunning
        }
    }

    @Test func startsWithNothingTypedAndNoResults() {
        let source = Source()
        let navigation = LauncherNavigation(source: source)
        #expect(navigation.depth == 0)
        #expect(navigation.top.rows.isEmpty)
        #expect(navigation.breadcrumbs.isEmpty)
    }

    /// With no agents, as this source has none, a last row searches the web for the text. The
    /// agents' rows are `LauncherAgentsTests`.
    @Test func typingListsTheMatchesAndALastRowThatSearches() {
        let source = Source()
        var navigation = LauncherNavigation(source: source)
        navigation.type("sa")
        #expect(navigation.top.rows.map(\.title) == ["Safari", "Search the Web for \u{201C}sa\u{201D}"])
        #expect(navigation.top.rows.last?.action == .searchWeb("sa"))
        // A request that matches nothing can only be searched.
        navigation.type("what's on today")
        #expect(navigation.top.rows.map(\.action) == [.searchWeb("what's on today"), .searchWikipedia("what's on today"), .addAgent])
        // Only spaces is nothing typed.
        navigation.type("   ")
        #expect(navigation.top.rows.isEmpty)
    }

    /// Google Chrome opens as a new window while it runs, so its level says so and has a row
    /// that only brings it forward.
    @Test func chromesLevelOffersANewWindowWhileItRuns() {
        let chrome = InstalledApplication(
            name: "Google Chrome", bundleIdentifier: "com.google.Chrome", url: URL(filePath: "/Applications/Google Chrome.app"))
        let running = LauncherNavigation.actions(for: chrome, state: .running(isHidden: false))
        #expect(running.map(\.title) == ["New Window", "Bring to Front", "Show Windows", "Hide", "Quit", "Show in Finder"])
        #expect(running.map(\.action).prefix(2) == [.open(chrome), .bringToFront(chrome)])
        #expect(LauncherNavigation.actions(for: chrome, state: .notRunning).map(\.title) == ["Open", "Show in Finder"])
        #expect(LauncherNavigation.actions(for: Self.safari, state: .running(isHidden: false)).map(\.title)
            == ["Open", "Show Windows", "Hide", "Quit", "Show in Finder"])
    }

    @Test func returnOnAResultTakesItWithTheTypedText() {
        let source = Source()
        var navigation = LauncherNavigation(source: source)
        navigation.type("d")
        guard case .takeInstant(let candidate, let typed)? = navigation.submit() else {
            Issue.record("Return should take the quick action")
            return
        }
        #expect(candidate.id == "action:dark")
        #expect(typed == "d")
    }

    @Test func upAndDownMoveTheSelectionAndStopAtTheEnds() {
        let source = Source()
        var navigation = LauncherNavigation(source: source)
        navigation.type("ca")
        #expect(navigation.top.rows.count == 2)
        #expect(navigation.top.selection == 0)
        navigation.move(by: -1)
        #expect(navigation.top.selection == 0)
        navigation.move(by: 1)
        navigation.move(by: 1)
        #expect(navigation.top.selection == 1)
        // A change to the text starts at the top again.
        navigation.type("c")
        #expect(navigation.top.selection == 0)
    }

    @Test func rightOnAnAppOpensItsLevelAndLeftComesBack() {
        let source = Source()
        var navigation = LauncherNavigation(source: source)
        navigation.type("saf")
        let result1 = navigation.openSelected()
        #expect(result1)
        #expect(navigation.depth == 1)
        #expect(navigation.breadcrumbs == ["Safari"])
        #expect(navigation.top.rows.map(\.title) == [
            "Open", "Show Windows", "Hide", "Quit", "Show in Finder", "Ask the Agent About Safari",
        ])
        // The new level starts with nothing typed, and the results keep theirs.
        #expect(navigation.text == "")
        #expect(navigation.levels[0].query == "saf")
        let result2 = navigation.goBack()
        #expect(result2)
        #expect(navigation.depth == 0)
        #expect(navigation.text == "saf")
        #expect(navigation.top.rows.first?.title == "Safari")
        // Nothing more to close.
        let result3 = navigation.goBack()
        #expect(!result3)
    }

    @Test func anAppThatIsNotRunningOffersOnlyWhatItCanDo() {
        let source = Source()
        var navigation = LauncherNavigation(source: source)
        navigation.type("cal")
        navigation.openSelected()
        #expect(navigation.top.rows.map(\.title) == ["Open", "Show in Finder", "Ask the Agent About Calendar"])
    }

    @Test func aQuickActionHasNoLevel() {
        let source = Source()
        var navigation = LauncherNavigation(source: source)
        navigation.type("dark")
        let result4 = navigation.openSelected()
        #expect(!result4)
        #expect(navigation.depth == 0)
    }

    @Test func theAppsWindowsAreTheThirdLevel() {
        let source = Source()
        var navigation = LauncherNavigation(source: source)
        navigation.type("saf")
        navigation.openSelected()
        navigation.move(by: 1)
        #expect(navigation.top.selectedRow?.title == "Show Windows")
        let result5 = navigation.openSelected()
        #expect(result5)
        #expect(navigation.depth == 2)
        #expect(navigation.breadcrumbs == ["Safari", "Windows"])
        #expect(navigation.top.rows.map(\.title) == ["Example Domain", "Project notes", "Release checklist"])
        #expect(navigation.top.rows[2].detail == "Minimized")
        navigation.move(by: 1)
        let result6 = navigation.submit()
        #expect(result6 == .raise(LauncherWindow(index: 1, title: "Project notes"), of: Self.safari))
        // The deepest level opens nothing more.
        let result7 = navigation.openSelected()
        #expect(!result7)
        // Escape goes back one level at a time, and closes with only the results open.
        let result8 = navigation.escape()
        #expect(result8 == .wentBack)
        #expect(navigation.top.selectedRow?.title == "Show Windows")
        let result9 = navigation.escape()
        #expect(result9 == .wentBack)
        let result10 = navigation.escape()
        #expect(result10 == .close)
    }

    @Test func returnOnShowWindowsOpensItsLevel() {
        let source = Source()
        var navigation = LauncherNavigation(source: source)
        navigation.type("saf")
        navigation.openSelected()
        navigation.move(by: 1)
        let result11 = navigation.submit()
        #expect(result11 == nil)
        #expect(navigation.depth == 2)
    }

    @Test func typingAtADeeperLevelFiltersItsRowsAndKeepsTheAskRow() {
        let source = Source()
        var navigation = LauncherNavigation(source: source)
        navigation.type("saf")
        navigation.openSelected()
        let asked = source.asked.count
        navigation.type("qu")
        #expect(navigation.top.rows.map(\.title) == ["Quit", "Ask the Agent About Safari"])
        // The results are not matched again for text typed at a deeper level.
        #expect(source.asked.count == asked)
        #expect(navigation.levels[0].query == "saf")
        navigation.type("is it up to date")
        #expect(navigation.top.rows.map(\.title) == ["Ask the Agent About Safari"])
        let result12 = navigation.submit()
        #expect(result12 == .askAgent(LauncherNavigation.requestAbout(Self.safari, query: "is it up to date")))
        // The question names the app, so the agent knows which.
        #expect(LauncherNavigation.requestAbout(Self.safari, query: "is it up to date").contains("Safari"))
        navigation.type("")
        #expect(navigation.top.rows.count == 6)
    }

    @Test func askingAboutAnAppWithNothingTypedSaysWhereTheWordsGo() {
        let source = Source()
        var navigation = LauncherNavigation(source: source)
        navigation.type("saf")
        navigation.openSelected()
        navigation.move(by: 10)
        let ask = navigation.top.selectedRow
        #expect(ask?.title == "Ask the Agent About Safari")
        #expect(ask?.detail == "Type a question in the bar")
        let result13 = navigation.submit()
        #expect(result13 == nil)
        #expect(navigation.depth == 1)
    }

    @Test func filteringTheWindowsMatchesWordsInTheirTitles() {
        let source = Source()
        var navigation = LauncherNavigation(source: source)
        navigation.type("saf")
        navigation.openSelected()
        navigation.move(by: 1)
        navigation.openSelected()
        navigation.type("check")
        #expect(navigation.top.rows.map(\.title) == ["Release checklist"])
        navigation.type("pro no")
        #expect(navigation.top.rows.map(\.title) == ["Project notes"])
    }

    @Test func windowsThatCannotBeListedSayWhy() {
        let source = Source()
        source.windows = .needsAccessibility
        var navigation = LauncherNavigation(source: source)
        navigation.type("saf")
        navigation.openSelected()
        navigation.move(by: 1)
        navigation.openSelected()
        #expect(navigation.top.rows.count == 1)
        #expect(navigation.top.rows[0].isNotice)
        let result14 = navigation.submit()
        #expect(result14 == .openAccessibilitySettings)
        // The plain row stays whatever is typed.
        navigation.type("zzz")
        #expect(navigation.top.rows.count == 1)

        source.windows = .listed([])
        navigation.goBack()
        navigation.openSelected()
        #expect(navigation.top.rows.map(\.title) == ["Safari has no open windows"])
        let result15 = navigation.submit()
        #expect(result15 == nil)
    }

    @Test func commandAndADigitTakesAResultOnlyAtTheResults() {
        let source = Source()
        var navigation = LauncherNavigation(source: source)
        navigation.type("sa")
        #expect(navigation.action(atResult: 2) == .searchWeb("sa"))
        #expect(navigation.action(atResult: 3) == nil)
        #expect(navigation.action(atResult: 0) == nil)
        navigation.openSelected()
        #expect(navigation.action(atResult: 1) == nil)
    }

    @Test func resetStartsOver() {
        let source = Source()
        var navigation = LauncherNavigation(source: source)
        navigation.type("saf")
        navigation.openSelected()
        navigation.reset()
        #expect(navigation.depth == 0)
        #expect(navigation.text == "")
        #expect(navigation.top.rows.isEmpty)
    }

    // MARK: - The arrow keys and the caret

    /// The launcher as typing leaves it, with the caret showing.
    private func navigation(typing text: String) -> (LauncherNavigation, Source) {
        let source = Source()
        var navigation = LauncherNavigation(source: source)
        navigation.type(text)
        return (navigation, source)
    }

    @Test func theFirstDownMovesTheSelectionAndHidesTheCaret() {
        var (navigation, source) = navigation(typing: "ca")
        #expect(navigation.showsCaret)
        #expect(navigation.top.selection == 0)
        navigation.move(by: 1)
        #expect(navigation.top.selection == 1)
        #expect(!navigation.showsCaret)
        // It stops at the last row.
        navigation.move(by: 1)
        #expect(navigation.top.selection == 1)
        #expect(!navigation.showsCaret)
        #expect(navigation.text == "ca")
        _ = source
    }

    @Test func downWithNowhereToGoKeepsTheCaret() {
        // Nothing listed, then one row.
        var (navigation, source) = navigation(typing: "")
        navigation.move(by: 1)
        #expect(navigation.showsCaret)
        navigation.type("saf")
        navigation.openSelected()
        navigation.type("is it up to date")
        #expect(navigation.top.rows.count == 1)
        navigation.move(by: 1)
        #expect(navigation.top.selection == 0)
        #expect(navigation.showsCaret)
        _ = source
    }

    @Test func upToTheFirstRowBringsTheCaretBack() {
        var (navigation, source) = navigation(typing: "saf")
        navigation.openSelected()
        navigation.move(by: 1)
        navigation.move(by: 1)
        navigation.move(by: -1)
        #expect(navigation.top.selection == 1)
        #expect(!navigation.showsCaret)
        navigation.move(by: -1)
        #expect(navigation.top.selection == 0)
        #expect(navigation.showsCaret)
        navigation.move(by: -1)
        #expect(navigation.top.selection == 0)
        #expect(navigation.showsCaret)
        _ = source
    }

    /// A level opens on its first row with the caret hidden, so there is no row to move up to.
    @Test func upOnTheFirstRowOfANewLevelBringsTheCaretBack() {
        var (navigation, source) = navigation(typing: "saf")
        navigation.openSelected()
        #expect(!navigation.showsCaret)
        navigation.move(by: -1)
        #expect(navigation.showsCaret)
        #expect(navigation.depth == 1)
        _ = source
    }

    @Test func rightOpensTheLevelFromTheEndOfTheTextOrWithTheCaretHidden() {
        var (navigation, source) = navigation(typing: "saf")
        // Inside the text, → is the caret's.
        let inside = navigation.arrowRight(caretAtEnd: false)
        #expect(!inside)
        #expect(navigation.depth == 0)
        let atEnd = navigation.arrowRight(caretAtEnd: true)
        #expect(atEnd)
        #expect(navigation.breadcrumbs == ["Safari"])
        #expect(!navigation.showsCaret)
        // With the caret hidden, where it is in the text does not matter.
        navigation.move(by: 1)
        let hidden = navigation.arrowRight(caretAtEnd: false)
        #expect(hidden)
        #expect(navigation.breadcrumbs == ["Safari", "Windows"])
        _ = source
    }

    @Test func rightOnARowWithNoLevelDoesNothing() {
        var (navigation, source) = navigation(typing: "dark")
        // At the end of the text the field has the key, and nowhere to move the caret.
        let shown = navigation.arrowRight(caretAtEnd: true)
        #expect(!shown)
        navigation.move(by: 1)
        let hidden = navigation.arrowRight(caretAtEnd: false)
        #expect(hidden, "a hidden caret does not move")
        #expect(navigation.depth == 0)
        #expect(!navigation.showsCaret)
        _ = source
    }

    @Test func leftGoesBackFromTheStartOfTheTextOrWithTheCaretHidden() {
        var (navigation, source) = navigation(typing: "saf")
        navigation.openSelected()
        let hidden = navigation.arrowLeft(caretAtStart: false)
        #expect(hidden)
        #expect(navigation.depth == 0)
        navigation.openSelected()
        navigation.type("q")
        // Inside the text, ← is the caret's.
        let inside = navigation.arrowLeft(caretAtStart: false)
        #expect(!inside)
        #expect(navigation.depth == 1)
        let atStart = navigation.arrowLeft(caretAtStart: true)
        #expect(atStart)
        #expect(navigation.depth == 0)
        #expect(navigation.text == "saf")
        _ = source
    }

    @Test func leftAtTheResultsIsAlwaysTheTexts() {
        var (navigation, source) = navigation(typing: "ca")
        let shown = navigation.arrowLeft(caretAtStart: true)
        #expect(!shown)
        navigation.move(by: 1)
        let hidden = navigation.arrowLeft(caretAtStart: false)
        #expect(!hidden)
        #expect(navigation.showsCaret)
        #expect(navigation.top.selection == 1)
        _ = source
    }

    @Test func goingBackShowsTheCaretOnlyOnTheFirstRow() {
        var (navigation, source) = navigation(typing: "saf")
        navigation.openSelected()
        navigation.move(by: 1)
        navigation.openSelected()
        // To Show Windows, the second row, and then to Safari, the first.
        navigation.goBack()
        #expect(navigation.top.selection == 1)
        #expect(!navigation.showsCaret)
        _ = navigation.escape()
        #expect(navigation.top.selection == 0)
        #expect(navigation.showsCaret)
        _ = source
    }

    @Test func typingBringsTheCaretBackOnTheFirstRow() {
        var (navigation, source) = navigation(typing: "saf")
        navigation.openSelected()
        navigation.move(by: 1)
        navigation.type("q")
        #expect(navigation.showsCaret)
        #expect(navigation.top.rows.map(\.title) == ["Quit", "Ask the Agent About Safari"])
        let quit = navigation.submit()
        #expect(quit == .quit(Self.safari))
        // So does deleting, and any other key the text takes.
        navigation.move(by: 1)
        navigation.type("")
        #expect(navigation.showsCaret)
        #expect(navigation.top.selection == 0)
        navigation.move(by: 1)
        navigation.showCaret()
        #expect(navigation.showsCaret)
        #expect(navigation.top.selection == 1)
        _ = source
    }

    @Test func startingOverShowsTheCaret() {
        var (navigation, source) = navigation(typing: "saf")
        navigation.openSelected()
        navigation.reset()
        #expect(navigation.showsCaret)
        _ = source
    }

    @Test func aClickedRowHidesTheCaret() {
        var (navigation, source) = navigation(typing: "sa")
        navigation.select(1)
        #expect(!navigation.showsCaret)
        #expect(navigation.top.selection == 1)
        _ = source
    }

    @Test func longTypedWordsAreQuotedAndCutAtTheEnd() {
        let quoted = LauncherNavigation.quoted(String(repeating: "a", count: 100), limit: 10)
        #expect(quoted == "\u{201C}aaaaaaaaa…\u{201D}")
    }

    @Test func theFilterIgnoresCaseAndAccents() {
        #expect(LauncherFilter.matches("Show in Finder", query: "fin"))
        #expect(LauncherFilter.matches("Show in Finder", query: "SHOW fi"))
        #expect(LauncherFilter.matches("Café notes", query: "cafe"))
        #expect(!LauncherFilter.matches("Quit", query: "hide"))
        #expect(LauncherFilter.matches("Quit", query: ""))
    }
}
