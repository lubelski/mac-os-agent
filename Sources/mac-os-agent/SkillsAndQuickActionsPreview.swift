import Foundation
import MacOSAgentCore

/// What `--preview-settings skills-and-quick-actions --preview-item <words>` shows, and the
/// stand-in quick actions it shows them with.
///
/// The words are separated by dots. `all`, `skills`, or `quick-actions` first picks the kind
/// filter, and `empty` leaves the stand-in quick actions out. What is left is the id of a
/// skill or quick action to choose, such as `rename-photos` or `quick-actions.spotify-focus`,
/// or a row's id, `skill:<id>` or `quick-action:<id>`. The former names `skills` and `actions`
/// take an id alone, and pick their own kind's filter.
@MainActor
struct SkillsAndQuickActionsPreview {
    var filter: SkillsAndQuickActionsFilter?
    var empty = false
    var id: String?

    static func words(_ item: String?) -> SkillsAndQuickActionsPreview {
        var preview = SkillsAndQuickActionsPreview()
        var words = (item ?? "").split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        while let word = words.first {
            if let filter = SkillsAndQuickActionsFilter(rawValue: word) {
                preview.filter = filter
            } else if word == "empty" {
                preview.empty = true
            } else {
                break
            }
            words.removeFirst()
        }
        // An id may hold a dot, as a skill that is part of the app's does.
        let id = words.joined(separator: ".")
        preview.id = id.isEmpty ? nil : id
        return preview
    }

    func show(in model: SkillsAndQuickActionsModel, formerFilter: SkillsAndQuickActionsFilter?) {
        if let id {
            let row = model.rows.first { $0.id == id }
                ?? model.rows.first { $0.itemID == id && (formerFilter ?? filter ?? .all).includes($0.kind) }
            if let row { model.choose(row.kind, id: row.itemID) }
        }
        if let chosen = filter ?? formerFilter { model.filter = chosen }
    }

    /// The panel's stand-in quick actions, one turned off, and a file that does not read, in a
    /// temporary folder, or none for `empty`.
    static func standInQuickActions(empty: Bool) -> QuickActionLibrary {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "mac-os-agent-preview-quick-actions-\(UUID().uuidString)", directoryHint: .isDirectory)
        let library = QuickActionLibrary(folder: folder)
        guard !empty else { return library }
        for action in InstantActionPreview.actions { _ = try? library.save(action) }
        var off = QuickAction(
            id: "focus-music", name: "Focus Music", description: "Opens Music for a work session.",
            steps: [.init(tool: "open_application", arguments: ["bundle_identifier_or_path": "com.apple.Music"])])
        off.isEnabled = false
        _ = try? library.save(off)
        try? Data("{ \"format\": 1, \"name\": \"Half Written\"".utf8).write(to: folder.appending(path: "half-written.json"))
        return library
    }
}
