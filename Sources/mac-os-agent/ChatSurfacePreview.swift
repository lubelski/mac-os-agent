import AppKit
import MacOSAgentCore
import SwiftUI

/// Stand-in states of the chat surface, the "Chat in a menu bar popover" experiment, for
/// `scripts/render-previews.sh panel:<name>`. Placeholder agents and data only: Mac, Bob, and
/// Jane, and the folders of a stand-in owner.
///
/// A popover's arrow and its material are drawn by the window server, so they do not draw
/// offscreen. A popover state is the surface's content at the popover's size, drawn over the
/// window background. `popover-window` is the window it breaks out into, title bar and all.
@MainActor
enum ChatSurfacePreview {
    static let names = [
        "popover-chat", "popover-working", "popover-go-ahead", "popover-tool-open", "popover-fresh",
        "popover-episodes", "popover-empty", "popover-resized",
        "popover-agents", "popover-commands", "popover-markdown", "popover-window",
        "popover-app-match", "popover-app-off", "popover-app-sentence", "popover-app-dismissed",
    ]

    private static let mac = NamedAgentsPreview.mac
    private static let bob = NamedAgentsPreview.bob
    private static let jane = AgentEntry(id: "jane", name: "Jane", subtitle: "Research and writing", model: OpenAIModel.defaultID)

    /// The window a state is drawn in, never ordered in by a render. Nil for a name that is
    /// not one of these states.
    static func window(named name: String) -> NSWindow? {
        guard names.contains(name), let model = model(named: name) else { return nil }
        if name == "popover-window" {
            model.shape = .brokenOut
            let host = ChatSurfaceHostingController(rootView: ChatSurfaceView(model: model, container: .window), model: model)
            let window = ChatSurfaceWindow(content: host, remembersFrame: false)
            window.setContentSize(CGSize(width: 520, height: 640))
            window.center()
            return window
        }
        let host = ChatSurfaceHostingController(rootView: ChatSurfaceView(model: model, container: .popover), model: model)
        host.sizingOptions = []
        // Drawn in the popover's content, with its resizing edges, at its first size or, for
        // `popover-resized`, dragged wider and taller.
        let size = name == "popover-resized" ? CGSize(width: 600, height: 700) : ChatSurfaceView.popoverSize
        let content = ChatSurfacePopoverContent(host: host, size: size)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .windowBackgroundColor
        window.contentViewController = content
        window.setContentSize(size)
        window.center()
        return window
    }

    static func model(named name: String) -> ChatSurfaceModel? {
        let model = ChatSurfaceModel()
        var agents = [mac, bob, jane].map { LauncherAgent(id: $0.id, name: $0.name, subtitle: $0.subtitle) }
        let session: AgentSession
        let agent: AgentEntry
        switch name {
        case "popover-chat":
            // Mac alone: a short chat with tool calls, the second exchange with two in a row.
            agent = mac
            agents = [agents[0]]
            session = AgentSession(previewEntries: shortChat().entries, chatTitle: chatTitle(mac))
        case "popover-working":
            agent = bob
            var thread = PanelPreview.StandInThread(now: Date())
            thread.user("clear out the installers in Downloads", minutesAgo: 6)
            thread.tool("find ~/Downloads -maxdepth 1 \\( -name '*.dmg' -o -name '*.pkg' \\) -print", output: "31 files\n[exit status 0]")
            thread.reply("Done. 30 installers are in the Trash. Zoom's is still in Downloads.")
            thread.user("also sort the screenshots by month", minutesAgo: 1)
            thread.tool("ls ~/Desktop | grep -c Screenshot", output: "52\n[exit status 0]")
            let running = thread.tool("mkdir -p ~/Pictures/Screenshots/2026-12 && mv ~/Desktop/Screenshot*.png ~/Pictures/Screenshots/2026-12/", output: nil)
            session = AgentSession(previewEntries: thread.entries, isRunning: true, runningCallIDs: [running], chatTitle: chatTitle(bob))
        case "popover-go-ahead":
            agent = bob
            session = NamedAgentsPreview.bobLongScript().session
        case "popover-tool-open":
            agent = mac
            agents = [agents[0]]
            let thread = shortChat()
            session = AgentSession(previewEntries: thread.entries, chatTitle: chatTitle(mac))
            model.openCalls = ["call_2"]
        case "popover-fresh":
            // A just-started episode under the earlier one, with nothing in it yet.
            agent = mac
            agents = [agents[0]]
            session = AgentSession(previewEntries: shortChat().entries, freshStart: true, chatTitle: chatTitle(mac))
        case "popover-resized":
            // The popover dragged out to 600 by 700: the same chat, with room for the
            // earlier episode.
            agent = mac
            agents = [agents[0]]
            var thread = PanelPreview.StandInThread(now: Date())
            thread.earlierExchanges()
            thread.newEpisode(minutesAgo: 9)
            thread.user("what's eating my disk space", minutesAgo: 9)
            thread.tool("du -sh ~/Downloads ~/Movies ~/Library/Caches 2>/dev/null | sort -hr",
                        output: "8.3G\t/Users/owner/Downloads\n2.1G\t/Users/owner/Movies\n1.4G\t/Users/owner/Library/Caches\n[exit status 0]")
            thread.reply("Mostly Downloads: 8.3 GB, a third of it installers. Want me to clear them out?")
            session = AgentSession(previewEntries: thread.entries, chatTitle: chatTitle(mac))
        case "popover-episodes":
            // Two episodes in one view: one from this morning, and the one under way.
            agent = mac
            agents = [agents[0]]
            var thread = PanelPreview.StandInThread(now: Date())
            thread.user("how long until my battery is full", minutesAgo: 190)
            thread.tool("pmset -g batt", output: "Now drawing from 'AC Power'\n -InternalBattery-0 (id=1234)\t81%; charging; 0:42 remaining present: true\n[exit status 0]")
            thread.reply("About 42 minutes. It’s at 81% and charging.")
            thread.newEpisode(minutesAgo: 4)
            thread.user("turn on dark mode", minutesAgo: 4)
            thread.tool("osascript -e 'tell application \"System Events\" to tell appearance preferences to set dark mode to true'", output: "[exit status 0]")
            thread.reply("Dark mode is on.")
            session = AgentSession(previewEntries: thread.entries, chatTitle: chatTitle(mac))
        case "popover-empty":
            // A thread with nothing in it yet.
            agent = mac
            agents = [agents[0]]
            session = AgentSession(previewEntries: [], chatTitle: chatTitle(mac))
        case "popover-agents":
            // Three agents, with replies Jane has that have not been read.
            agent = mac
            agents[2].unread = 2
            agents[1].isWorking = true
            session = AgentSession(previewEntries: shortChat().entries, chatTitle: chatTitle(mac))
        case "popover-commands":
            agent = mac
            agents = [agents[0]]
            session = AgentSession(previewEntries: shortChat().entries, chatTitle: chatTitle(mac))
            session.draft = "/"
        case "popover-markdown":
            agent = jane
            var thread = PanelPreview.StandInThread(now: Date())
            thread.user("where did my disk space go", minutesAgo: 2)
            thread.tool("du -sh ~/Movies ~/Downloads ~/Library/Caches 2>/dev/null | sort -hr",
                        output: " 38G\t/Users/owner/Movies\n 12G\t/Users/owner/Downloads\n4.1G\t/Users/owner/Library/Caches\n[exit status 0]")
            thread.reply(PanelPreview.markdownReply)
            session = AgentSession(previewEntries: thread.entries, chatTitle: chatTitle(jane))
            model.previewStartsAtTop = false
        case "popover-app-match", "popover-app-off", "popover-app-sentence", "popover-app-dismissed":
            // The "Open apps from the chat's field" experiment: "saf" completes to Safari, with
            // the switch on. Off, the same draft is only text. A sentence that starts with an
            // app's name never matches, and Escape puts the completion away.
            agent = mac
            agents = [agents[0]]
            session = AgentSession(previewEntries: shortChat().entries, chatTitle: chatTitle(mac))
            session.instantActions = InstantActions(
                applications: InstantActionPreview.applications.filter { $0.name != "Safari Technology Preview" })
            model.previewOpensApps = name != "popover-app-off"
            session.draft = name == "popover-app-sentence" ? "safari keeps asking for my password" : "saf"
            if name == "popover-app-dismissed" { model.dismissedCompletionDraft = "saf" }
        case "popover-window":
            agent = bob
            var thread = longerChat()
            thread.user("and the screenshots?", minutesAgo: 1)
            thread.reply("52 screenshots are in Pictures › Screenshots, sorted by month.")
            session = AgentSession(previewEntries: thread.entries, chatTitle: chatTitle(bob))
        default:
            return nil
        }
        session.showAbout = {}
        model.session = session
        model.agentID = agent.id
        model.agents = { agents }
        return model
    }

    private static func chatTitle(_ agent: AgentEntry) -> AgentSession.ChatTitle {
        AgentSession.ChatTitle(name: agent.name, subtitle: agent.subtitle)
    }

    /// Two exchanges: one call and a reply, then two calls in a row, the first of them failed,
    /// and a reply.
    private static func shortChat() -> PanelPreview.StandInThread {
        var thread = PanelPreview.StandInThread(now: Date())
        thread.user("what's eating my disk space", minutesAgo: 9)
        thread.tool("du -sh ~/Downloads ~/Movies ~/Library/Caches 2>/dev/null | sort -hr",
                    output: "8.3G\t/Users/owner/Downloads\n2.1G\t/Users/owner/Movies\n1.4G\t/Users/owner/Library/Caches\n[exit status 0]")
        thread.reply("Mostly Downloads: 8.3 GB, a third of it installers. Want me to clear them out?")
        thread.user("yes, but keep anything from this week", minutesAgo: 3)
        thread.tool("find ~/Downloads -maxdepth 1 -name '*.dmg' -mtime +7 -exec mv {} ~/.Trash/ \\;",
                    output: "find: /Users/owner/Downloads/Archive: Permission denied\n[exit status 1]")
        thread.tool("find ~/Downloads -maxdepth 1 \\( -name '*.dmg' -o -name '*.pkg' \\) -mtime +7 -print -exec mv {} ~/.Trash/ \\;",
                    output: "/Users/owner/Downloads/Zoom.pkg\n/Users/owner/Downloads/Figma.dmg\n/Users/owner/Downloads/Slack.dmg\n[exit status 0]")
        thread.reply("Moved 3 installers to the Trash, 2.6 GB in all. The ones from this week are still there.")
        return thread
    }

    /// Earlier exchanges from the past days, then today's, for the window, which has room for more.
    private static func longerChat() -> PanelPreview.StandInThread {
        var thread = PanelPreview.StandInThread(now: Date())
        thread.earlierExchanges()
        thread.newEpisode(minutesAgo: 12)
        thread.user("tidy my Downloads", minutesAgo: 12)
        thread.tool("find ~/Downloads -maxdepth 1 \\( -name '*.dmg' -o -name '*.pkg' \\) | wc -l", output: "31\n[exit status 0]")
        thread.tool("find ~/Downloads -maxdepth 1 \\( -name '*.dmg' -o -name '*.pkg' \\) -exec mv {} ~/.Trash/ \\;", output: "[exit status 0]")
        thread.reply("Done. 31 installers are in the Trash.")
        return thread
    }
}
