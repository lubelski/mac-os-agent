import AppKit
import MacOSAgentCore
import SwiftUI
import Testing
@testable import mac_os_agent

/// The search over Settings in the window: what a result opens, Escape while results show, and
/// Command-F. Checked on the window's models and key handling, offscreen.
@MainActor
@Suite(.serialized) struct SettingsSearchAppTests {
    private func harness(_ section: SettingsSection = .general) throws -> SettingsWindowHarness {
        try SettingsWindowHarness(
            section: section, additionalTools: ToolsSettingsStandIns.mcpTools, privacyAccess: ToolsSettingsStandIns.Access())
    }

    private func key(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
    }

    @Test func aResultOpensItsSectionAndMarksTheSetting() throws {
        let harness = try harness()
        defer { harness.tearDown() }
        let search = harness.controller.models.search
        harness.layOut()
        search.query = "brave"
        #expect(search.isSearching)
        #expect(search.results.map(\.label).starts(with: ["Web search", "API key"]))
        #expect(search.highlighted == 0)
        search.move(1)
        #expect(search.highlighted == 1)
        search.move(5)
        #expect(search.highlighted == search.results.count - 1, "stops at the last result")
        search.move(-9)
        #expect(search.highlighted == 0, "stops at the first")

        search.openHighlighted()
        harness.layOut()
        #expect(!search.isSearching, "the section list comes back")
        #expect(harness.controller.models.navigation.section == .coreTools)
        #expect(harness.controller.titleBar.title == "Core Tools")
        #expect(search.revealed?.entry == SettingsSearchEntry.CoreTools.webSearch)
    }

    @Test func namedThingsOpenTheirOwnPanes() throws {
        let harness = try harness()
        defer { harness.tearDown() }
        let models = harness.controller.models
        let search = models.search
        harness.layOut()

        search.query = "add alert"
        let tool = try #require(search.results.first { $0.section == .tools })
        search.open(tool)
        harness.layOut()
        #expect(models.navigation.stack.path.entries == ["tools", "mcp:weather", "weather__add_alert"])

        search.query = "mac"
        let agent = try #require(search.results.first { $0.section == .agents && $0.item == AgentDefinition.firstID })
        search.open(agent)
        harness.layOut()
        #expect(models.navigation.stack.path.entries == ["agents", AgentDefinition.firstID])

        search.query = "battery report"
        let skill = try #require(search.results.first { $0.section == .skillsAndQuickActions && $0.item != nil })
        models.skillsAndQuickActions.filter = .quickActions
        search.open(skill)
        harness.layOut()
        #expect(models.navigation.section == .skillsAndQuickActions)
        // A kind filter that hides the result's kind widens to All.
        #expect(models.skillsAndQuickActions.filter == .all)
        #expect(models.skillsAndQuickActions.selection == "skill:battery-report")
        #expect(models.skills.selection == "battery-report")

        search.query = "instructions"
        let instructions = try #require(search.results.first { $0 == SettingsSearchEntry.Agents.instructions })
        search.open(instructions)
        harness.layOut()
        #expect(models.navigation.stack.path.entries == ["agents", AgentDefinition.firstID, AgentsPaneStack.instructions])
    }

    @Test func escapeIsTheSearchsWhileResultsShow() throws {
        let harness = try harness(.tools)
        defer { harness.tearDown() }
        let models = harness.controller.models
        models.tools.showInStack("find_files")
        harness.layOut()
        let escape = try key("\u{1b}", keyCode: 53)

        models.search.query = "glass"
        harness.layOut()
        #expect(!harness.window.performKeyEquivalent(with: escape), "the stack leaves Escape to the field")
        #expect(models.navigation.stack.path.entries == ["tools", "system", "find_files"])

        models.search.clear()
        harness.layOut()
        #expect(harness.window.performKeyEquivalent(with: escape), "with no search, Escape closes a pane again")
        harness.layOut()
        #expect(models.navigation.stack.path.entries == ["tools", "system"])
    }

    @Test func commandFAsksForTheField() throws {
        let harness = try harness()
        defer { harness.tearDown() }
        let search = harness.controller.models.search
        harness.layOut()
        #expect(!search.isFocused)
        #expect(harness.window.performKeyEquivalent(with: try key("f", keyCode: 3, modifiers: .command)))
        #expect(search.isFocused, "the section list keeps its width so the field shows")
    }

    @Test func theFieldIsInTheWindow() throws {
        let harness = try harness()
        defer { harness.tearDown() }
        harness.layOut()
        var fields: [NSSearchField] = []
        func walk(_ view: NSView) {
            if let field = view as? NSSearchField { fields.append(field) }
            view.subviews.forEach(walk)
        }
        walk(try #require(harness.window.contentView))
        #expect(fields.count == 1)
        #expect(fields.first?.placeholderString == "Search")
    }

    @Test func everyFixedEntrysSectionHasAView() throws {
        // Every section the index can open is a section the window shows.
        let harness = try harness()
        defer { harness.tearDown() }
        let sections = Set(harness.controller.models.navigation.sections)
        for entry in harness.controller.models.search.entries() {
            #expect(sections.contains(entry.section))
        }
    }
}
