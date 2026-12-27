import Foundation
import Testing
@testable import MacOSAgentCore

@Suite struct ChatFieldAppCompletionTests {
    /// The stand-in Mac without Safari Technology Preview, which would tie with Safari on "saf".
    static let applications = standInApplications.filter { $0.name != "Safari Technology Preview" }

    private func match(
        _ draft: String, applications: [InstalledApplication] = Self.applications, attached: Bool = false,
        history: InstantActionHistory = InstantActionHistory()
    ) -> ChatFieldAppMatch? {
        let engine = InstantActionEngine(providers: [ApplicationInstantActions(applications: applications)])
        return ChatFieldAppCompletion.match(
            draft: draft, hasAttachments: attached, suggestion: engine.suggestion(for: draft, history: history))
    }

    @Test func theStartOfAnAppsNameCompletesIt() {
        let safari = match("saf")
        #expect(safari?.application.name == "Safari")
        #expect(safari?.rest == "ari")
        #expect(match("Saf")?.rest == "ari")
        #expect(match("SAFARI")?.rest == "")
        #expect(match("xc")?.application.name == "Xcode")
        #expect(match("spot")?.rest == "ify")
    }

    @Test func theStartOfAWordInTheNameCompletesThatWord() {
        let chrome = match("chr")
        #expect(chrome?.application.name == "Google Chrome")
        #expect(chrome?.rest == "ome")
        #expect(match("google d")?.application.name == "Google Drive")
        #expect(match("google d")?.rest == "rive")
        // Google Chrome and Google Chrome Canary are a close pair on "google c".
        #expect(match("google c") == nil)
        #expect(match("excel")?.application.name == "Microsoft Excel")
        #expect(match("zoom")?.rest == ".us")
    }

    @Test func accentsAndCaseAreIgnoredAndTheNameKeepsItsOwn() {
        let apps = Self.applications + [InstalledApplication(
            name: "Éclair", bundleIdentifier: "com.example.eclair", url: URL(filePath: "/Applications/Éclair.app"))]
        #expect(match("ecl", applications: apps)?.rest == "air")
    }

    /// Messages to the agent, which must never complete to an app. Many start with an app's name.
    static let sentences: [String] = [
        "open safari", "open safari and find my tabs", "safari is slow", "safari.", "safari?", "what is safari",
        "launch xcode", "switch to slack", "chrome to github", "is xcode running", "quit slack",
        "spotify play something", "notes from yesterday", "mail bob about lunch", "calendar for tomorrow",
        "find", "help", "word", "code", "photo", "the", "it", "s", "x", "i", "hi", "ok", "no",
        "how much disk space do I have", "summarize this page", "/new", "ls -la", "~/Desktop",
        " safari", "safari ",
    ]

    @Test func sentencesNeverComplete() {
        for sentence in Self.sentences {
            #expect(match(sentence) == nil, "\(sentence) completed to \(match(sentence)?.application.name ?? "")")
        }
        // The panel's launch corpus of messages, too.
        for message in InstantActionRuleTests.messages {
            #expect(match(message) == nil, "\(message) completed to \(match(message)?.application.name ?? "")")
        }
    }

    @Test func aDraftOfMoreThanOneLineOrWithAnImageGoesToTheAgent() {
        #expect(match("saf\nari") == nil)
        #expect(match("saf", attached: true) == nil)
    }

    @Test func oneCharacterIsNotEnough() {
        #expect(match("x") == nil)
        #expect(match("xc") != nil)
    }

    @Test func aCloseSecondMeansNoCompletion() {
        // With Safari Technology Preview installed too, "saf" is a choice between two, and the
        // field completes neither. The whole name still completes.
        #expect(match("saf", applications: standInApplications) == nil)
        #expect(match("safari", applications: standInApplications)?.application.name == "Safari")
        // Once the owner has taken Safari for "saf", it leads, and completes.
        var history = InstantActionHistory()
        let safari = try! #require(standInApplications.first(where: { $0.name == "Safari" }))
        history.record(ApplicationInstantActions.id(for: safari), subject: "saf", at: Date())
        #expect(match("saf", applications: standInApplications, history: history)?.application.name == "Safari")
    }

    @Test func initialsAndLooseMatchesDoNotComplete() {
        // The instant row offers Visual Studio Code for "vsc", but it is not the start of the name.
        #expect(match("vsc") == nil)
        #expect(match("vs code") == nil)
    }

    @Test func aQuickActionIsNeverCompleted() {
        let engine = InstantActionEngine(providers: [
            QuickActionInstantActions(actions: [QuickAction(id: "dark-mode", name: "Dark mode", description: "Turns on dark mode", steps: [])], summaries: .builtIn),
        ])
        #expect(ChatFieldAppCompletion.match(draft: "dark", hasAttachments: false, suggestion: engine.suggestion(for: "dark")) == nil)
    }

    @Test func aSuggestionForOtherTextIsNotUsed() {
        let engine = InstantActionEngine(providers: [ApplicationInstantActions(applications: Self.applications)])
        #expect(ChatFieldAppCompletion.match(draft: "safa", hasAttachments: false, suggestion: engine.suggestion(for: "saf")) == nil)
    }

    @Test func theRestFollowsWordStarts() {
        #expect(ChatFieldAppCompletion.rest(of: "Google Chrome", after: "oo") == nil)
        #expect(ChatFieldAppCompletion.rest(of: "zoom.us", after: "us") == "")
        #expect(ChatFieldAppCompletion.rest(of: "Things 3", after: "3") == "")
        #expect(ChatFieldAppCompletion.rest(of: "Safari", after: "") == nil)
    }
}
