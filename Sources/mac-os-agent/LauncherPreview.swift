import AppKit
import MacOSAgentCore

/// Stand-in states for the launcher, for `--preview-panel <name>` and
/// `scripts/render-previews.sh panel:<name>`. They use the made-up apps and quick actions of
/// `InstantActionPreview` and made-up windows, so nothing reads the real apps or asks the
/// Accessibility API anything.
@MainActor
enum LauncherPreview {
    static let names = [
        "launcher-rest", "launcher-results", "launcher-results-list", "launcher-app", "launcher-app-typing", "launcher-app-chrome", "launcher-windows",
        "launcher-windows-no-access", "launcher-agents", "launcher-agents-unread", "launcher-agent-bob", "launcher-unmatched",
        "launcher-unmatched-no-agents",
    ]

    static let chrome = InstalledApplication(
        name: "Google Chrome", bundleIdentifier: "com.google.Chrome",
        url: URL(filePath: "/Applications/Google Chrome.app", directoryHint: .isDirectory))

    /// The launcher in a state, with its keys pressed as the owner would to get there.
    static func model(named name: String) -> LauncherModel? {
        guard names.contains(name) else { return nil }
        let actions = InstantActions(applications: InstantActionPreview.applications + (name == "launcher-app-chrome" ? [chrome] : []))
        actions.setActions(InstantActionPreview.actions)
        let applications = StandInApplications(windowsNeedAccess: name == "launcher-windows-no-access")
        let model = LauncherModel(instantActions: actions, applications: applications)
        // Mac the default, Bob at work, and Jane with two unread replies, as the app has agents.
        model.agentActions = StandInAgents(agents: name == "launcher-unmatched-no-agents" ? [] : StandInAgents.three)
        model.clipboard = { StandInClipboard(fileURLs: [URL(filePath: "/Users/owner/Desktop/Screenshot 12.02.png")]) }
        model.prepareToShow()
        switch name {
        case "launcher-rest":
            break
        case "launcher-results", "launcher-results-list":
            // Focus in the field, then with ↓ in the list.
            model.type("cal")
            if name == "launcher-results-list" { model.move(by: 1) }
        case "launcher-app", "launcher-app-typing":
            model.type("saf")
            model.openSelected()
            if name == "launcher-app-typing" { model.type("qu") }
        case "launcher-app-chrome":
            // Running, so its level has New Window and Bring to Front.
            model.type("chrome")
            model.openSelected()
        case "launcher-agents":
            model.type("bo")
        case "launcher-agents-unread":
            // Jane has two replies Mac's owner has not seen.
            model.type("ja")
        case "launcher-agent-bob":
            model.type("bo")
            model.openSelected()
        case "launcher-unmatched", "launcher-unmatched-no-agents":
            model.type("flights to lisbon in may")
        case "launcher-windows", "launcher-windows-no-access":
            model.type("saf")
            model.openSelected()
            model.move(by: 1)
            model.openSelected()
            if name == "launcher-windows" { model.move(by: 1) }
        default:
            return nil
        }
        return model
    }

    /// Stand-in agents for the named agents states. Nothing is shown or sent.
    final class StandInAgents: LauncherAgentActions {
        static let three = [
            LauncherAgent(id: "first", name: "Mac", subtitle: "Anything on this Mac", isDefault: true),
            LauncherAgent(id: "bob", name: "Bob", subtitle: "Files and folders", isWorking: true),
            LauncherAgent(id: "jane", name: "Jane", subtitle: "Research and writing", unread: 2),
        ]
        let agents: [LauncherAgent]

        init(agents: [LauncherAgent]) {
            self.agents = agents
        }

        func launcherAgents() -> [LauncherAgent] { agents }
        func showChat(agentID: String) -> Bool { true }
        func send(_ text: String, toAgent agentID: String) -> Bool { true }
        func send(images: [ImagePaste.Source], text: String, toAgent agentID: String) -> Bool { true }
        func showAbout(agentID: String) {}
        func openSettings(agentID: String?) {}
    }

    /// A clipboard that holds a screenshot, read by name only.
    struct StandInClipboard: ImagePasteboard {
        var fileURLs: [URL] = []
        var imageData: Data?
        var plainText: String?
    }

    /// Safari runs with three windows, one of them minimized, and Google Chrome. Every other app
    /// is not running.
    final class StandInApplications: LauncherApplications {
        let windowsNeedAccess: Bool

        init(windowsNeedAccess: Bool) {
            self.windowsNeedAccess = windowsNeedAccess
        }

        func state(of application: InstalledApplication) -> LauncherApplicationState {
            ["Safari", chrome.name].contains(application.name) ? .running(isHidden: false) : .notRunning
        }

        func windows(of application: InstalledApplication) -> LauncherWindowList {
            guard application.name == "Safari" else { return .notRunning }
            if windowsNeedAccess { return .needsAccessibility }
            return .listed([
                LauncherWindow(index: 0, title: "Example Domain"),
                LauncherWindow(index: 1, title: "Project notes – Example Wiki"),
                LauncherWindow(index: 2, title: "Release checklist", isMinimized: true),
            ])
        }

        func hide(_ application: InstalledApplication) {}
        func quit(_ application: InstalledApplication) {}
        func raise(_ window: LauncherWindow, of application: InstalledApplication) -> Bool { true }
    }

    /// Shows or renders the launcher in a state, without taking keyboard focus.
    static func show(_ model: LauncherModel) -> LauncherPanel {
        let panel = LauncherPanel(model: model)
        panel.place()
        if PreviewRender.isRendering {
            PreviewRender.render(panel)
        } else {
            panel.orderFrontRegardless()
        }
        return panel
    }
}
