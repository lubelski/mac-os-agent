import AppKit
import MacOSAgentCore

/// Stand-in agents and their chats, for the chat surface's previews, an agent's About window,
/// and the go-ahead's script window. Placeholder agents and data only.
@MainActor
enum NamedAgentsPreview {
    static let mac = AgentEntry(.first, model: OpenAIModel.defaultID)
    static let bob = AgentEntry(
        id: "bob", name: "Bob", subtitle: "Files and folders", model: "gpt-6.2-sol", thinking: .medium)

    static func chatTitle(_ agent: AgentEntry) -> AgentSession.ChatTitle {
        AgentSession.ChatTitle(name: agent.name, subtitle: agent.subtitle)
    }

    /// Bob partway through a task, waiting for a go-ahead.
    static func bobWorking() -> AgentSession {
        var thread = StandInConversations.StandInThread(now: Date())
        thread.user("tidy my Downloads", minutesAgo: 12)
        thread.tool("find ~/Downloads -maxdepth 1 -name '*.dmg' -o -name '*.pkg' | wc -l", output: "31\n[exit status 0]")
        thread.reply("Done. 31 installers are in the Trash and 52 screenshots are in Pictures › Screenshots.")
        thread.user("also sort the screenshots by month", minutesAgo: 1)
        let command = "mkdir -p ~/Pictures/Screenshots/{2026-01,2026-02,2026-03,2026-04,2026-05,2026-06,2026-07,2026-08,2026-09,2026-10,2026-11,2026-12}"
        let waiting = thread.tool(command, output: nil)
        return AgentSession(
            previewEntries: thread.entries,
            pendingConfirmation: ConfirmationRequest(callID: waiting, command: command, reason: "makes 12 folders"),
            isRunning: true, chatTitle: chatTitle(bob))
    }

    /// A script of seven lines, longer than the card shows.
    static let longScript = """
        cd ~/Downloads
        for f in *.dmg *.pkg; do
          case "$f" in zoom*) continue;; esac
          mv "$f" ~/.Trash/
          echo "moved $f"
        done
        ls ~/.Trash | wc -l
        """

    /// Bob waiting for a go-ahead on a script longer than the card shows.
    static func bobLongScript() -> (session: AgentSession, request: ConfirmationRequest) {
        var thread = StandInConversations.StandInThread(now: Date())
        thread.user("clear out the installers in Downloads", minutesAgo: 3)
        thread.tool("ls ~/Downloads", output: "31 installers, 4.1 GB in all\n[exit status 0]")
        thread.reply("Found 31 installers, 4.1 GB in all.")
        thread.user("yes, but keep the Zoom one", minutesAgo: 1)
        let waiting = thread.tool(longScript, output: nil)
        let request = ConfirmationRequest(callID: waiting, command: longScript, reason: "moves files to the Trash")
        let session = AgentSession(
            previewEntries: thread.entries, pendingConfirmation: request, isRunning: true, chatTitle: chatTitle(bob))
        return (session, request)
    }

    /// The go-ahead's whole script, in its window.
    static func goAheadWindow(named name: String) -> GoAheadScriptWindow? {
        guard name == "go-ahead-window-bob" else { return nil }
        let (session, request) = bobLongScript()
        return GoAheadScriptWindow.preview(
            request: request, command: longScript, session: session,
            asked: Calendar.current.date(bySettingHour: 12, minute: 42, second: 0, of: Date()) ?? Date())
    }

    /// The About window's states, drawn as a window of their own.
    static func aboutModel(named name: String) -> AgentAboutModel? {
        switch name {
        case "about-bob":
            let model = AgentAboutModel(
                agentID: bob.id, session: bobWorking(), roster: .inMemory([mac, bob], defaultAgentID: mac.id),
                tools: { "4 bundles · 20 tools" }, memory: { "On, with shared memory" },
                figures: AgentChatFigures(messages: 312, tokens: 1_240_000, requests: 410))
            // Bob is second in the list, so his default is ⌥⇧2.
            model.shortcut = { AgentShortcuts.defaultChord(at: 1)?.displayName(keys: USKeyboardLayout()) }
            return model
        default:
            return nil
        }
    }
}
