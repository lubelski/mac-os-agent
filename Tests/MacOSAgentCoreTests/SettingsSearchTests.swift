import Foundation
import Testing
@testable import MacOSAgentCore

/// The search over Settings: its fixed entries, and which entries match what is typed.
@Suite struct SettingsSearchTests {
    private let search = SettingsSearch(SettingsSearchEntry.fixed)

    private func labels(_ query: String) -> [String] {
        search.results(for: query).map(\.label)
    }

    // MARK: - The fixed entries

    @Test func everySectionCanBeFoundByItsName() {
        for section in SettingsSection.allCases {
            let found = search.results(for: section.title)
            #expect(found.contains { $0.section == section && $0.label == section.title && $0.anchor == nil && $0.item == nil },
                    "\(section.title) is not found by its name")
        }
    }

    @Test func everyFixedEntryPointsAtASectionInTheList() {
        let sections = Set(SettingsSection.allCases)
        for entry in SettingsSearchEntry.fixed {
            #expect(sections.contains(entry.section))
            #expect(!entry.label.trimmingCharacters(in: .whitespaces).isEmpty)
            #expect(entry.anchor?.isEmpty != true, "\(entry.label) has an empty anchor")
            #expect(entry.item?.isEmpty != true, "\(entry.label) has an empty item")
        }
    }

    @Test func noTwoFixedEntriesAreTheSame() {
        let ids = SettingsSearchEntry.fixed.map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    @Test func theFixedEntriesComeInTheSectionsOrder() {
        let order = SettingsSearchEntry.fixed.map { SettingsSection.allCases.firstIndex(of: $0.section)! }
        #expect(order == order.sorted())
    }

    @Test func eachExperimentBeingTriedCanBeFound() {
        for experiment in Experiment.allCases {
            #expect(search.results(for: experiment.title).contains { $0.section == .experiments && $0.anchor == experiment.rawValue })
        }
    }

    @Test func generalHoldsOnlyWhatIsAppWide() {
        let general = SettingsSearchEntry.fixed.filter { $0.section == .general }.map(\.label)
        #expect(general == ["General", "mac-os-agent", "Version", "Check for Updates", "Update automatically", "Show or hide the launcher"])
    }

    /// Appearance is about the launcher: the message layout went with the themed panel, and
    /// "launcher" finds the section and its themes.
    @Test func appearanceHoldsTheLaunchersLook() {
        let appearance = SettingsSearchEntry.fixed.filter { $0.section == .appearance }.map(\.label)
        #expect(appearance == ["Appearance", "Built-in Themes", "Your Themes", "Show Themes Folder", "Use glass"])
        #expect(search.results(for: "launcher theme").contains { $0.label == "Built-in Themes" })
        #expect(search.results(for: "message layout").allSatisfy { $0.section != .appearance })
    }

    // MARK: - Matching

    @Test func anEmptyQueryFindsNothing() {
        #expect(search.results(for: "").isEmpty)
        #expect(search.results(for: "   ").isEmpty)
        #expect(search.results(for: "-").isEmpty)
    }

    @Test func matchingIgnoresCaseAndAccents() {
        #expect(labels("VERSION").contains("Version"))
        #expect(labels("vérsion").contains("Version"))
    }

    @Test func eachTypedWordMatchesTheStartOfAWord() {
        #expect(labels("api k") == ["API key"])
        #expect(labels("key api") == ["API key"])
        #expect(labels("glas").contains("Use glass"))
        // Not the middle of a word.
        #expect(!labels("lass").contains("Use glass"))
        #expect(!labels("ersion").contains("Version"))
    }

    @Test func otherWordsFindASettingByWhatAPersonMightCallIt() {
        #expect(labels("hotkey").contains("Show or hide the launcher"))
        #expect(labels("brave").starts(with: ["Web search", "API key"]))
        #expect(labels("proxy").contains("ChatGPT"))
        #expect(labels("gateway").contains("Account"))
    }

    @Test func resultsComeInTheSectionsOrder() {
        // "shortcut" is the launcher's in General, an agent's in Agents.
        let found = search.results(for: "shortcut")
        let order = found.map { SettingsSection.allCases.firstIndex(of: $0.section)! }
        #expect(order == order.sorted())
        #expect(found.first?.label == "Show or hide the launcher")
    }

    @Test func withinASectionALabelMatchComesBeforeOneByOtherWords() {
        let entries = [
            SettingsSearchEntry(.debugging, "Build", words: ["prompt"]),
            SettingsSearchEntry(.debugging, "Prompt"),
            SettingsSearchEntry(.general, "Version", words: ["prompt"]),
        ]
        #expect(SettingsSearch(entries).results(for: "prompt").map(\.label) == ["Version", "Prompt", "Build"])
    }

    @Test func namedThingsAreFoundBesideTheFixedEntries() {
        let search = SettingsSearch(SettingsSearchEntry.fixed + [
            SettingsSearchEntry(.tools, "run_shell_command", words: ["Built into the app"], item: "run_shell_command"),
            SettingsSearchEntry(.agents, "Bob", words: ["Files and folders"], item: "bob"),
        ])
        #expect(search.results(for: "shell com").map(\.item) == ["run_shell_command"])
        #expect(search.results(for: "run_sh").map(\.item) == ["run_shell_command"])
        #expect(search.results(for: "folders").contains { $0.item == "bob" })
    }

    @Test func theSameEntriesInAnotherOrderGiveTheSameSections() {
        let found = SettingsSearch(SettingsSearchEntry.fixed.reversed()).results(for: "memory").map(\.section)
        #expect(found == found.sorted { SettingsSection.allCases.firstIndex(of: $0)! < SettingsSection.allCases.firstIndex(of: $1)! })
    }

    // MARK: - The layout while results show

    @Test func theSectionListKeepsItsWidthWhileResultsShow() {
        #expect(PaneStackLayout.stripWidths(preferred: [200], available: 900, keepsBase: true) == [200])
        #expect(PaneStackLayout.stripWidths(preferred: [200], available: 440, keepsBase: true) == [200])
        // The strips above it give way first.
        #expect(PaneStackLayout.stripWidths(preferred: [200, 56, 170], available: 900, keepsBase: true) == [200, 56, 170])
        #expect(PaneStackLayout.stripWidths(preferred: [200, 56, 170], available: 620, keepsBase: true) == [200, 0, 100])
        #expect(PaneStackLayout.stripWidths(preferred: [200, 200], available: 440, keepsBase: true) == [200, 0])
        // Never wider than the window.
        #expect(PaneStackLayout.stripWidths(preferred: [200], available: 150, keepsBase: true) == [150])
    }
}
