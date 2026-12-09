import AppKit
import MacOSAgentCore

/// Stand-in states for the named agents experiment: an agent's chat window, and its About
/// window. Placeholder agents and data only.
@MainActor
enum NamedAgentsPreview {
    static let mac = AgentEntry(.first, model: OpenAIModel.defaultID)
    static let bob = AgentEntry(
        id: "bob", name: "Bob", subtitle: "Files and folders", model: "gpt-6.2-sol", thinking: .medium)

    static func session(named name: String) -> AgentSession? {
        switch name {
        case "chat-mac":
            // Mac's chat, idle, with an app opened in it that a chat does not show.
            var thread = PanelPreview.StandInThread(now: Date())
            thread.user("what's eating my disk space", minutesAgo: 110)
            thread.tool("du -sh ~/Downloads ~/Movies ~/Library/Caches 2>/dev/null | sort -hr",
                        output: "8.3G\t/Users/owner/Downloads\n2.1G\t/Users/owner/Movies\n1.4G\t/Users/owner/Library/Caches\n[exit status 0]")
            thread.reply("Mostly Downloads: 8.3 GB, a third of it installers. Want me to clear them out?")
            var entries = thread.entries
            entries.append(ThreadEntry(
                date: Date().addingTimeInterval(-30 * 60), item: .appOpened(ThreadItem.AppOpening(
                    name: "Calendar", bundleIdentifier: "com.apple.iCal", path: "/System/Applications/Calendar.app",
                    message: "The owner opened Calendar."))))
            var later = PanelPreview.StandInThread(now: Date())
            later.user("hello", minutesAgo: 4)
            later.reply("Hi! What can I help you with?")
            entries += later.entries
            return AgentSession(previewEntries: entries, chatTitle: chatTitle(mac))
        case "chat-bob-working":
            return bobWorking()
        default:
            return nil
        }
    }

    static func chatTitle(_ agent: AgentEntry) -> AgentSession.ChatTitle {
        AgentSession.ChatTitle(name: agent.name, subtitle: agent.subtitle)
    }

    /// Bob partway through a task, waiting for a go-ahead.
    static func bobWorking() -> AgentSession {
        var thread = PanelPreview.StandInThread(now: Date())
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

    /// The About window's states, drawn as a window of their own.
    static func aboutModel(named name: String) -> AgentAboutModel? {
        switch name {
        case "about-bob":
            return AgentAboutModel(
                agentID: bob.id, session: bobWorking(), roster: .inMemory([mac, bob], defaultAgentID: mac.id),
                toolCount: 27, hasMemory: true,
                figures: AgentChatFigures(messages: 312, tokens: 1_240_000, requests: 410))
        default:
            return nil
        }
    }
}
