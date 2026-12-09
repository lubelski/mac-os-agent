import AppKit
import MacOSAgentCore

/// Stand-in states for the named agents experiment: an agent's chat window, and its About
/// window. Placeholder agents and data only.
@MainActor
enum NamedAgentsPreview {
    static let mac = AgentEntry(.first, model: OpenAIModel.defaultID)
    static let bob = AgentEntry(
        id: "bob", name: "Bob", subtitle: "Files and folders", model: "gpt-6.2-sol", thinking: .medium)

    /// States drawn with the pointer over the top bar, so its hover controls show.
    static func barIsHovered(named name: String) -> Bool {
        name == "chat-mac-bar-hovered"
    }

    static func session(named name: String) -> AgentSession? {
        switch name {
        case "chat-mac", "chat-mac-bar-hovered":
            // Mac's chat, idle, with an app opened in it that a chat does not show. Hovered,
            // the pointer is over its bar, so the close and minimize controls show.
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
        case "chat-bob-long-script":
            return bobLongScript().session
        case "chats-drawer":
            // Bob's chat in the one window, with the drawer open beside it.
            var thread = PanelPreview.StandInThread(now: Date())
            thread.user("clear out the installers in Downloads", minutesAgo: 6)
            thread.tool("find ~/Downloads -maxdepth 1 \\( -name '*.dmg' -o -name '*.pkg' \\) -print", output: "31 files\n[exit status 0]")
            thread.reply("Done. 30 installers are in the Trash. Zoom's is still in Downloads.")
            thread.user("also sort the screenshots by month", minutesAgo: 1)
            let running = thread.tool("mkdir -p ~/Pictures/Screenshots/2026-12 && mv ~/Desktop/Screenshot*.png ~/Pictures/Screenshots/2026-12/", output: nil)
            let session = AgentSession(previewEntries: thread.entries, isRunning: true, runningCallIDs: [running], chatTitle: chatTitle(bob))
            session.drawerIsOpen = true
            return session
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
        var thread = PanelPreview.StandInThread(now: Date())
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

    /// The drawer beside the chat in `chats-drawer`: Mac, Bob at work, and Jane with two unread.
    static func drawer(named name: String) -> ChatDrawerWindow? {
        guard name == "chats-drawer" else { return nil }
        let model = ChatDrawerModel()
        model.items = [
            .init(id: mac.id, name: mac.name, subtitle: mac.subtitle),
            .init(id: bob.id, name: bob.name, subtitle: bob.subtitle, previewWorking: true),
            .init(id: "jane", name: "Jane", subtitle: "Research and writing", previewUnread: 2),
        ]
        model.selectedID = bob.id
        return ChatDrawerWindow(model: model)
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
