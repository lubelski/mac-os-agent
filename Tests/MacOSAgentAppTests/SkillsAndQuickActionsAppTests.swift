import Foundation
import MacOSAgentCore
import Testing
@testable import mac_os_agent

/// Settings' one list of skills and quick actions over each kind's own model, with no window.
@MainActor
@Suite struct SkillsAndQuickActionsAppTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "skills-and-quick-actions-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func model() throws -> SkillsAndQuickActionsModel {
        let skillsFolder = folder.appending(path: "skills", directoryHint: .isDirectory)
        let skillFolder = skillsFolder.appending(path: "rename-photos", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: skillFolder, withIntermediateDirectories: true)
        try Data("---\nname: rename-photos\ndescription: Rename photos by date.\n---\n\nSteps.\n".utf8)
            .write(to: skillFolder.appending(path: SkillLibrary.fileName))
        let library = QuickActionLibrary(folder: folder.appending(path: "quick-actions", directoryHint: .isDirectory))
        for action in InstantActionPreview.actions { try library.save(action) }
        let registry = ToolRegistry(builtIn: BuiltInTools.make())
        let skills = SkillsSettingsModel(library: SkillLibrary(
            folder: skillsFolder, settingsFile: skillsFolder.appending(path: "skill-settings.json")))
        let quickActions = QuickActionsSettingsModel(
            library: library, tools: registry.definitions, summaries: registry.summaries, watches: false)
        return SkillsAndQuickActionsModel(skills: skills, quickActions: quickActions)
    }

    @Test func choosingARowTellsItsKindsModel() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try model()
        #expect(model.rows.contains { $0.id == "skill:rename-photos" })
        #expect(model.rows.contains { $0.id == "quick-action:spotify-focus" })
        model.selection = "quick-action:spotify-focus"
        #expect(model.quickActions.selection == "spotify-focus")
        model.selection = "skill:rename-photos"
        #expect(model.skills.selection == "rename-photos")
        #expect(model.skills.contents?.instructions.contains("Steps.") == true)
    }

    @Test func theKindFilterMovesAChosenRowItHides() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try model()
        model.selection = "skill:rename-photos"
        model.filter = .quickActions
        #expect(model.selectedRow?.kind == .quickAction)
        #expect(model.visibleRows.allSatisfy { $0.kind == .quickAction })
        model.filter = .all
        #expect(model.selectedRow?.kind == .quickAction)
        model.text = "photos"
        model.showAll()
        #expect(model.filter == .all)
        #expect(model.text.isEmpty)
    }

    @Test func choosingAnItemWidensAFilterThatHidesIt() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try model()
        model.filter = .skills
        model.text = "photos"
        model.choose(.quickAction, id: "start-screensaver")
        #expect(model.filter == .all)
        #expect(model.text.isEmpty)
        #expect(model.selection == "quick-action:start-screensaver")
    }

    @Test func previewWordsPickAFilterAndAnItem() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let words = SkillsAndQuickActionsPreview.words("quick-actions.spotify-focus")
        #expect(words.filter == .quickActions)
        #expect(words.id == "spotify-focus")
        #expect(SkillsAndQuickActionsPreview.words("app.file-issue-about-this-app").id == "app.file-issue-about-this-app")
        #expect(SkillsAndQuickActionsPreview.words("quick-actions.empty").empty)
        #expect(SkillsAndQuickActionsPreview.words(nil).id == nil)

        // `--preview-settings actions --preview-item spotify-focus`: the quick action, on Quick Actions.
        let model = try model()
        SkillsAndQuickActionsPreview.words("spotify-focus").show(in: model, formerFilter: .quickActions)
        #expect(model.filter == .quickActions)
        #expect(model.selection == "quick-action:spotify-focus")
        SkillsAndQuickActionsPreview.words("rename-photos").show(in: model, formerFilter: .skills)
        #expect(model.filter == .skills)
        #expect(model.selection == "skill:rename-photos")
    }
}
