import AppKit
import MacOSAgentCore

/// The "Open apps from the chat's field" experiment, on the chat surface: the draft completes
/// to an app's name as an autocomplete, and Return opens the app without asking the agent. The
/// rule is `ChatFieldAppCompletion`. See `planning/menu-bar-popover.md`.
///
/// Matching reads only the instant actions' list in memory and runs as the draft changes, so
/// it never holds up typing and is never left over from text that has since changed.
@MainActor
extension ChatSurfaceModel {
    /// The app Return opens for the session's draft now, or nil when Return sends it.
    /// - Parameter isOn: whether the experiment is on. The view passes the value it watches.
    func appMatch(for session: AgentSession, isOn: Bool = Experiment.openAppsFromChatField.isOn()) -> ChatFieldAppMatch? {
        guard isOn else { return nil }
        let draft = session.draft
        if let dismissed = dismissedCompletionDraft, draft.hasPrefix(dismissed) { return nil }
        // Most drafts are messages: these are settled before anything is matched.
        guard draft.count >= ChatFieldAppCompletion.minimumLength, session.attachments.isEmpty,
              !draft.contains(where: \.isNewline)
        else { return nil }
        return ChatFieldAppCompletion.match(
            draft: draft, hasAttachments: false, suggestion: session.instantActions.applicationSuggestion(for: draft))
    }

    /// Return with an app matched: opens it through the instant actions, with no model
    /// request, empties the field, and closes the popover. The opening is kept in the agent's
    /// thread as the launcher keeps it, and a chat shows no line for it. See
    /// `AgentSession.performFromLauncher(_:typed:)`.
    func open(_ match: ChatFieldAppMatch, in session: AgentSession) {
        let typed = session.draft
        session.instantActions.learnFromLauncher(match.candidate, typed: typed)
        dismissedCompletionDraft = nil
        session.draft = ""
        session.performFromLauncher(match.candidate, typed: typed)
        closeAfterOpeningApp()
    }

    /// Escape with an app matched: puts the completion away for this draft, and for what is
    /// typed after it, so Return sends the text. False when nothing was matched.
    func dismissCompletion(for session: AgentSession, isOn: Bool = Experiment.openAppsFromChatField.isOn()) -> Bool {
        guard appMatch(for: session, isOn: isOn) != nil else { return false }
        dismissedCompletionDraft = session.draft
        return true
    }

    /// Tab or Right Arrow at the end: the rest of the name becomes typed text. The app stays
    /// matched, so Return still opens it. False when there is nothing to add.
    func acceptCompletion(for session: AgentSession, isOn: Bool = Experiment.openAppsFromChatField.isOn()) -> Bool {
        guard let match = appMatch(for: session, isOn: isOn), !match.rest.isEmpty else { return false }
        session.draft += match.rest
        return true
    }

    /// Lets go of a put-away completion once the draft no longer starts with the text it was
    /// put away for, so typing it again offers it again.
    func draftChanged(_ draft: String) {
        if let dismissed = dismissedCompletionDraft, !draft.hasPrefix(dismissed) || draft.isEmpty {
            dismissedCompletionDraft = nil
        }
    }

    /// An app's icon for the field, kept by path for the life of the app, so a keystroke never
    /// asks Launch Services. The first time an app matches, its icon is read once.
    static func fieldIcon(for application: InstalledApplication) -> NSImage {
        if let icon = fieldIcons[application.path] { return icon }
        let icon = SuggestionIcon.icon(for: application.url)
        fieldIcons[application.path] = icon
        return icon
    }

    private static var fieldIcons: [String: NSImage] = [:]

    /// What VoiceOver says when what Return does changes.
    static func announcement(for match: ChatFieldAppMatch?, agentName: String) -> String {
        if let match { return "Return opens \(match.application.name)" }
        return "Return sends to \(agentName)"
    }
}
