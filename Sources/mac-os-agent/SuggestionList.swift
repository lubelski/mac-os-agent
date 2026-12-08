import AppKit
import MacOSAgentCore
import Observation

/// One row of the match card's list.
enum SuggestionRow: Equatable, Identifiable {
    /// An app or a quick action, which Return takes without the model.
    case candidate(InstantActionCandidate)
    /// The last row of an instant action list: Return sends the typed text to the agent.
    case ask(String)
    /// A slash command, which Return completes or runs as it does today.
    case command(SlashCommandItem)

    var id: String {
        switch self {
        case .candidate(let candidate): "candidate:" + candidate.id
        case .ask: "ask"
        case .command(let item): "command:" + item.name
        }
    }
}

/// The state of the match card's list, which opens the pill downward. One per window. See
/// `MatchCard`.
///
/// Instant action matches are listed as soon as there is one, with no key to open the list,
/// and Escape closes it and dismisses the suggestion for the draft. Slash commands are listed
/// whenever the text starts with a slash, as the owner asked for a list by typing one.
@MainActor
@Observable
final class SuggestionListState {
    /// True while the owner has the instant action list open.
    private(set) var isOpen = false
    /// The highlighted row of the instant action list.
    private(set) var highlight = 0
    /// True while an input method composes in the field. See `AgentSession.composingChanged(_:)`.
    var isComposing = false
    /// How far the match card may reach below the panel's bottom edge, on the panel's screen, less a margin. The card is shortened to fit it. Where it holds
    /// less than two rows and a part, the panel makes room first, so this is the room after that.
    /// Zero while hidden or sliding. Set by the window only.
    var roomBelow: CGFloat = 0
    /// The pill's frame in the panel's content, top-left origin.
    /// Set by the view, read by the window to put the card's lower part under it.
    @ObservationIgnored var pillFrame: CGRect = .zero
    /// For previews: the room below the panel the match card has, wherever the panel is, in
    /// place of the room on the screen it is drawn on.
    @ObservationIgnored var previewRoomBelow: CGFloat?
    /// Called after a key opened, moved, or closed the list, so the window follows in the same
    /// turn. Changes from typing reach the window through observation instead.
    @ObservationIgnored var layoutNeedsUpdate: (() -> Void)?
    /// The matches listed, by id, so typing can keep the highlight on the same one.
    @ObservationIgnored fileprivate var listedIDs: [String] = []

    fileprivate func open(listing ids: [String]) {
        isOpen = true
        highlight = 0
        listedIDs = ids
    }

    fileprivate func close() {
        isOpen = false
        highlight = 0
        listedIDs = []
    }

    fileprivate func setHighlight(_ index: Int) {
        if highlight != index { highlight = index }
    }
}

extension AgentSession {
    /// True while the panel shows a suggestion for the draft: slash commands, the gray
    /// completion, or the match card. Up and Down never recall an earlier message then. See
    /// `recallMessage(by:)`.
    var isShowingSuggestion: Bool {
        if !commandSuggestions.isEmpty { return true }
        return suggestionList.isOpen || listedMatches != nil
    }

    /// The rows the list shows now, or none when it is closed. Slash commands come first: a
    /// slash rules out an instant action.
    var suggestionRows: [SuggestionRow] {
        let commands = commandSuggestions
        if !commands.isEmpty { return commands.map(SuggestionRow.command) }
        guard suggestionList.isOpen, let matches = listedMatches else { return [] }
        return matches.map(SuggestionRow.candidate) + [.ask(draft)]
    }

    /// An input method started or stopped composing in the field. While it composes, the
    /// draft holds what is being composed, so nothing is suggested for it: no mark, no gray
    /// text, no list, and the footer says what it says for typing.
    func composingChanged(_ composing: Bool) {
        guard composing != suggestionList.isComposing else { return }
        suggestionList.isComposing = composing
        if composing { _ = closeSuggestionList() }
    }

    /// The instant action matches for the draft as it is, when Return could take one.
    private var listedMatches: [InstantActionCandidate]? {
        guard !isRunning, !suggestionList.isComposing, let suggestion = instantActions.suggestion, suggestion.input == draft,
              !suggestion.matches.isEmpty else { return nil }
        return suggestion.matches
    }

    /// Which row is highlighted: the chosen command, or the instant action list's highlight.
    var highlightedRowIndex: Int {
        let rows = suggestionRows
        guard !rows.isEmpty else { return 0 }
        if case .command = rows[0] { return min(hintSelection, rows.count - 1) }
        return min(suggestionList.highlight, rows.count - 1)
    }

    var highlightedRow: SuggestionRow? {
        let rows = suggestionRows
        return rows.isEmpty ? nil : rows[highlightedRowIndex]
    }

    /// The app or quick action Return will act on now, which the gray text names. Nil when
    /// Return sends the text as a message, completes a command, or does nothing.
    var returnTarget: InstantActionCandidate? {
        guard commandSuggestions.isEmpty, let matches = listedMatches else { return nil }
        if suggestionList.isOpen {
            if case .candidate(let candidate) = highlightedRow { return candidate }
            return nil
        }
        // What Return takes with the list closed, as `InstantActions.take(for:)` takes it.
        return matches[0]
    }

    /// The gray text after the insertion point: the rest of the highlighted command's name, or
    /// the rest of the word and the name of what Return will act on. The field decides whether
    /// the insertion point is where it can show.
    var inlineCompletion: InlineCompletion? {
        if case .command(let item) = highlightedRow { return InlineCompletion.forCommand(item.name, typed: draft) }
        guard let target = returnTarget else { return nil }
        return InlineCompletion.forName(target.title, typed: draft)
    }

    /// Up (-1) or Down (1), and Shift-Tab or Tab, while the field has text. Returns true when it
    /// used the key.
    /// - The slash command list keeps its keys as they are.
    /// - While Up and Down move through earlier messages, they belong to that.
    /// - With the card open, they move the highlight, and stop at the first and the last row:
    ///   the card has no closed state to go back to while there is a match.
    /// - With the card closed, Down opens it when there is at least one match.
    func chooseInFooter(by offset: Int) -> Bool {
        if !commandSuggestions.isEmpty { return moveHintSelection(by: offset) }
        guard !isRecallingMessage else { return false }
        if suggestionList.isOpen {
            let count = suggestionRows.count
            guard count > 0 else {
                _ = closeSuggestionList()
                return false
            }
            let next = suggestionList.highlight + (offset < 0 ? -1 : 1)
            // Up stops at the first row, as Down stops at the last.
            guard next >= 0 else { return true }
            suggestionList.setHighlight(min(next, count - 1))
            suggestionList.layoutNeedsUpdate?()
            return true
        }
        guard offset > 0, let matches = listedMatches else { return false }
        suggestionList.open(listing: matches.map(\.id))
        suggestionList.layoutNeedsUpdate?()
        return true
    }

    /// Closes the instant action list. Returns true when it was open, so Escape stops there.
    @discardableResult
    func closeSuggestionList() -> Bool {
        guard suggestionList.isOpen else { return false }
        suggestionList.close()
        suggestionList.layoutNeedsUpdate?()
        return true
    }

    /// The card is there as soon as there is a match: no key opens it. Typing keeps it open and
    /// filters it again. The highlight stays on the same match when it is still listed, and
    /// goes back to the first otherwise. With nothing matching, the card closes.
    func suggestionListFollowsDraft() {
        if !suggestionList.isOpen, let matches = listedMatches {
            suggestionList.open(listing: matches.map(\.id))
            return
        }
        guard suggestionList.isOpen else { return }
        guard let matches = listedMatches else {
            suggestionList.close()
            return
        }
        // The highlight before the change, by the match it was on. On the Ask row it stays
        // on the Ask row.
        let previous = suggestionList.highlight
        let listed = suggestionList.listedIDs
        let index: Int
        if previous >= listed.count {
            index = matches.count
        } else {
            index = matches.firstIndex { $0.id == listed[previous] } ?? 0
        }
        suggestionList.setHighlight(index)
        suggestionList.listedIDs = matches.map(\.id)
    }

    /// Return with the card open: acts on the highlighted row. A match is taken as Return
    /// takes the suggestion, and the Ask row sends the text to the agent. Returns false when
    /// the list is not open, so Return does what it always does.
    func submitFromSuggestionList() -> Bool {
        guard suggestionList.isOpen, !isRunning else { return false }
        switch highlightedRow {
        case .candidate(let candidate):
            guard let taken = instantActions.take(candidate, for: draft) else { return false }
            suggestionList.close()
            perform(taken)
            suggestionList.layoutNeedsUpdate?()
            return true
        case .ask:
            suggestionList.close()
            submitToAgent()
            suggestionList.layoutNeedsUpdate?()
            return true
        case .command, nil:
            return false
        }
    }

    /// A click on a row: the same as Return on it.
    func activateSuggestionRow(_ index: Int) {
        let rows = suggestionRows
        guard index >= 0, index < rows.count else { return }
        switch rows[index] {
        case .command(let item):
            complete(item)
        case .candidate, .ask:
            suggestionList.setHighlight(index)
            submit()
        }
    }
}
