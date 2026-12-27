import Foundation
import Testing
@testable import MacOSAgentCore

/// Settings' one list of skills and quick actions: its rows, their order, the kind filter and
/// the filter text, what each row says at its end, and the names of the two sections it replaced.
@Suite struct SkillsAndQuickActionsTests {
    private func skill(_ name: String, description: String = "Does a thing.", enabled: Bool = true,
                       problem: String? = nil, partOfApp: Bool = false) -> Skill {
        Skill(folderName: name, folderURL: partOfApp ? nil : URL(filePath: "/tmp/skills/\(name)"), name: name,
              description: description, isEnabled: enabled, problem: problem, isPartOfApp: partOfApp)
    }

    private func quickAction(_ id: String, name: String, steps: Int = 1, enabled: Bool = true) -> QuickActionEntry {
        let action = QuickAction(
            id: id, name: name, description: "Runs \(name).", phrases: ["\(name) now"], isEnabled: enabled,
            steps: Array(repeating: .init(tool: "open_application", arguments: ["bundle_identifier_or_path": "com.example.app"]), count: steps))
        return QuickActionEntry(id: id, name: name, action: action, problem: nil, fileURL: URL(filePath: "/tmp/qa/\(id).json"))
    }

    private func broken(_ id: String) -> QuickActionEntry {
        QuickActionEntry(id: id, name: id, action: nil, problem: "The file is not valid JSON.", fileURL: URL(filePath: "/tmp/qa/\(id).json"))
    }

    private var rows: [SkillOrQuickAction] {
        SkillsAndQuickActionsList.rows(
            skills: [skill("rename-photos"), skill("Zip Logs", enabled: false), skill("battery-report")],
            quickActions: [quickAction("start-screensaver", name: "Start Screensaver"), quickAction("spotify-focus", name: "Spotify Focus", steps: 2), broken("half-written")])
    }

    // MARK: - Rows and their order

    @Test func bothKindsAreOneListSortedByNameIgnoringCase() {
        #expect(rows.map(\.name) == ["battery-report", "half-written", "rename-photos", "Spotify Focus", "Start Screensaver", "Zip Logs"])
        #expect(rows.map(\.kind) == [.skill, .quickAction, .skill, .quickAction, .quickAction, .skill])
    }

    @Test func aSkillComesBeforeAQuickActionOfTheSameName() {
        let tied = SkillsAndQuickActionsList.rows(skills: [skill("Focus")], quickActions: [quickAction("focus", name: "Focus")])
        #expect(tied.map(\.kind) == [.skill, .quickAction])
    }

    @Test func aSkillAndAQuickActionWithOneIdAreTwoRows() {
        let both = SkillsAndQuickActionsList.rows(skills: [skill("focus")], quickActions: [quickAction("focus", name: "focus")])
        #expect(Set(both.map(\.id)) == ["skill:focus", "quick-action:focus"])
        #expect(both.map(\.itemID) == ["focus", "focus"])
    }

    // MARK: - The kind filter and the filter text

    @Test func theKindFilterNarrowsToOneKind() {
        #expect(SkillsAndQuickActionsList.visible(rows, filter: .all, text: "").count == 6)
        #expect(SkillsAndQuickActionsList.visible(rows, filter: .skills, text: "").map(\.name) == ["battery-report", "rename-photos", "Zip Logs"])
        #expect(SkillsAndQuickActionsList.visible(rows, filter: .quickActions, text: "").map(\.name)
            == ["half-written", "Spotify Focus", "Start Screensaver"])
    }

    @Test func theFilterTextFindsWhatEachKindsOwnFilterFound() {
        // A quick action's phrases and tools, a skill's description, and a broken file's id.
        #expect(SkillsAndQuickActionsList.visible(rows, filter: .all, text: "screensaver now").map(\.name) == ["Start Screensaver"])
        #expect(SkillsAndQuickActionsList.visible(rows, filter: .all, text: "open_application").map(\.kind) == [.quickAction, .quickAction])
        #expect(SkillsAndQuickActionsList.visible(rows, filter: .all, text: "does a").map(\.kind) == [.skill, .skill, .skill])
        #expect(SkillsAndQuickActionsList.visible(rows, filter: .all, text: "HALF").map(\.name) == ["half-written"])
        #expect(SkillsAndQuickActionsList.visible(rows, filter: .skills, text: "spotify").isEmpty)
    }

    @Test func formerSectionNamesStandForTheirKind() {
        #expect(SkillsAndQuickActionsFilter(formerSectionName: "skills") == .skills)
        #expect(SkillsAndQuickActionsFilter(formerSectionName: "actions") == .quickActions)
        #expect(SkillsAndQuickActionsFilter(formerSectionName: "tools") == nil)
        #expect(SettingsSection.named("skills") == .skillsAndQuickActions)
        #expect(SettingsSection.named("actions") == .skillsAndQuickActions)
        #expect(SettingsSection.named(SettingsSection.skillsAndQuickActions.rawValue) == .skillsAndQuickActions)
        #expect(SettingsSection.named("tools") == .tools)
        #expect(SettingsSection.named("quick-actions") == nil)
    }

    // MARK: - The chosen row

    @Test func theChosenRowStaysWhileItsKindShows() {
        let chosen = "skill:rename-photos"
        #expect(SkillsAndQuickActionsList.selection(chosen, in: rows, filter: .all, text: "") == chosen)
        #expect(SkillsAndQuickActionsList.selection(chosen, in: rows, filter: .skills, text: "") == chosen)
        // Filter text that hides it leaves it chosen, as each kind's own list did.
        #expect(SkillsAndQuickActionsList.selection(chosen, in: rows, filter: .all, text: "spotify") == chosen)
    }

    @Test func aHiddenKindOrAGoneRowMovesToTheFirstRowShown() {
        #expect(SkillsAndQuickActionsList.selection("skill:rename-photos", in: rows, filter: .quickActions, text: "") == "quick-action:half-written")
        #expect(SkillsAndQuickActionsList.selection("skill:gone", in: rows, filter: .all, text: "") == "skill:battery-report")
        #expect(SkillsAndQuickActionsList.selection(nil, in: rows, filter: .skills, text: "zip") == "skill:Zip Logs")
        #expect(SkillsAndQuickActionsList.selection(nil, in: [], filter: .all, text: "") == nil)
    }

    // MARK: - What a row says

    @Test func eachRowSaysWhatItsKindHasToSay() {
        let byName = Dictionary(uniqueKeysWithValues: rows.map { ($0.name, $0) })
        #expect(byName["rename-photos"]?.trailing == SkillOrQuickAction.Trailing.none)
        #expect(byName["Zip Logs"]?.trailing == .off)
        #expect(byName["Zip Logs"]?.isOff == true)
        #expect(byName["Start Screensaver"]?.trailing == .steps(1))
        #expect(byName["Spotify Focus"]?.trailing == .steps(2))
        #expect(byName["half-written"]?.trailing == .problem)
        #expect(byName["half-written"]?.line == "The file is not valid JSON.")
        #expect(byName["Spotify Focus"]?.line == "Runs Spotify Focus.")

        let app = SkillOrQuickAction.skill(skill("file-issue", partOfApp: true))
        #expect(app.trailing == .partOfApp)
        let brokenSkill = SkillOrQuickAction.skill(skill("bad", problem: "The description is missing."))
        #expect(brokenSkill.trailing == .problem)
        #expect(brokenSkill.line == "The description is missing.")
        let offAction = SkillOrQuickAction.quickAction(quickAction("music", name: "Music", enabled: false))
        #expect(offAction.trailing == .off)
        #expect(SkillOrQuickAction.Kind.skill.symbolName == "puzzlepiece.extension")
        #expect(SkillOrQuickAction.Kind.quickAction.symbolName == "bolt")
    }

    @Test func theCountIsForWhatTheFilterShows() {
        #expect(SkillsAndQuickActionsList.countText(rows, filter: .all) == "3 skills, 3 quick actions")
        #expect(SkillsAndQuickActionsList.countText(rows, filter: .skills) == "3 skills, 2 on")
        #expect(SkillsAndQuickActionsList.countText(rows, filter: .quickActions) == "3 quick actions, 2 on")
        let one = SkillsAndQuickActionsList.rows(skills: [skill("a")], quickActions: [quickAction("b", name: "b")])
        #expect(SkillsAndQuickActionsList.countText(one, filter: .all) == "1 skill, 1 quick action")
        #expect(SkillsAndQuickActionsList.countText(one, filter: .quickActions) == "1 quick action, 1 on")
    }
}
