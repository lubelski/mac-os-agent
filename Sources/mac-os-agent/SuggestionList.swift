import AppKit
import MacOSAgentCore

/// One row of the slash command list above the chat surface's field. See `NativeCommandList`.
enum SuggestionRow: Equatable, Identifiable {
    /// A slash command, which Return completes or runs.
    case command(SlashCommandItem)

    var id: String {
        switch self {
        case .command(let item): "command:" + item.name
        }
    }
}

extension AgentSession {
    /// True while the field lists slash commands. Up and Down never recall an earlier message
    /// then. See `recallMessage(by:)`.
    var isShowingSuggestion: Bool { !commandSuggestions.isEmpty }

    /// The rows the list shows now, or none.
    var suggestionRows: [SuggestionRow] { commandSuggestions.map(SuggestionRow.command) }

    /// Which row is highlighted: the chosen command.
    var highlightedRowIndex: Int {
        let rows = suggestionRows
        return rows.isEmpty ? 0 : min(hintSelection, rows.count - 1)
    }

    var highlightedRow: SuggestionRow? {
        let rows = suggestionRows
        return rows.isEmpty ? nil : rows[highlightedRowIndex]
    }

    /// The gray text after the insertion point: the rest of the highlighted command's name. The
    /// field decides whether the insertion point is where it can show.
    var inlineCompletion: InlineCompletion? {
        guard case .command(let item) = highlightedRow else { return nil }
        return InlineCompletion.forCommand(item.name, typed: draft)
    }

    /// Up (-1) or Down (1), and Shift-Tab or Tab, while the field has text. Returns true when it
    /// used the key, which it does only while commands are listed.
    func chooseInFooter(by offset: Int) -> Bool {
        guard !commandSuggestions.isEmpty else { return false }
        return moveHintSelection(by: offset)
    }

    /// A click on a row: the same as Return on it.
    func activateSuggestionRow(_ index: Int) {
        let rows = suggestionRows
        guard index >= 0, index < rows.count else { return }
        switch rows[index] {
        case .command(let item):
            complete(item)
        }
    }
}
