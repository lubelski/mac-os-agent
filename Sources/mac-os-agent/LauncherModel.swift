import AppKit
import MacOSAgentCore
import Observation
import SwiftUI

/// What the launcher asks of the agents, with named agents on: who they are, and showing,
/// sending to, and describing each. `AgentChats` is the app's.
@MainActor
protocol LauncherAgentActions: AnyObject {
    /// The agents in the roster's order, with what each is doing now.
    func launcherAgents() -> [LauncherAgent]
    @discardableResult func showChat(agentID: String) -> Bool
    @discardableResult func send(_ text: String, toAgent agentID: String) -> Bool
    /// Sends images, with text when there is some, and shows the chat.
    @discardableResult func send(images: [ImagePaste.Source], text: String, toAgent agentID: String) -> Bool
    func showAbout(agentID: String)
    /// Opens Settings at the agent, or at Agents for nil, as far as Settings can.
    func openSettings(agentID: String?)
}

/// The launcher's state as its window draws it, and what its rows do. The rules for moving
/// through the levels are `LauncherNavigation`'s, in the core. This holds that value, gives it
/// the instant matches and the running apps, and carries out what Return picks.
///
/// The summon shortcut shows it. See `planning/launcher-with-stacked-panels.md`.
@MainActor
@Observable
final class LauncherModel: LauncherSource {
    private(set) var navigation: LauncherNavigation!
    /// Changes every time the launcher is shown, so the field takes focus again.
    private(set) var focusRequest = 0

    @ObservationIgnored let instantActions: InstantActions
    @ObservationIgnored let applications: any LauncherApplications
    /// Hides the launcher. Set by its window.
    @ObservationIgnored var close: () -> Void = {}
    /// Takes an app or quick action from the results. The app sets it to the session's.
    @ObservationIgnored var takeInstant: (InstantActionCandidate, String) -> Void = { _, _ in }
    /// Hands a question about an app, from its level, to the default agent. Set by the app.
    @ObservationIgnored var askAgent: (String) -> Void = { _ in }
    /// The agents, which the app gives it. Nil, as in a test, lists none.
    @ObservationIgnored var agentActions: (any LauncherAgentActions)?
    /// The clipboard "Send the Clipboard" reads. Tests and previews stand in their own.
    @ObservationIgnored var clipboard: () -> any ImagePasteboard = { NSPasteboard.general }
    /// Asks for a file to send, with the open panel. Tests stand in their own.
    @ObservationIgnored var chooseFile: () -> URL? = {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Send"
        NSApp.activate()
        return panel.runModal() == .OK ? panel.url : nil
    }
    /// Opens a search in the default browser. Tests stand in their own.
    @ObservationIgnored var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Opens System Settings at Accessibility. Previews and tests stand in their own.
    @ObservationIgnored var openAccessibilitySettings: () -> Void = {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    init(instantActions: InstantActions, applications: any LauncherApplications) {
        self.instantActions = instantActions
        self.applications = applications
        navigation = LauncherNavigation(source: self)
    }

    // MARK: - LauncherSource

    func matches(for text: String) -> [InstantActionCandidate] {
        instantActions.launcherMatches(for: text)
    }

    func state(of application: InstalledApplication) -> LauncherApplicationState {
        applications.state(of: application)
    }

    func windows(of application: InstalledApplication) -> LauncherWindowList {
        applications.windows(of: application)
    }

    func agents() -> [LauncherAgent] {
        agentActions?.launcherAgents() ?? []
    }

    func clipboardSummary() -> String? {
        let pasteboard = clipboard()
        var names: [String] = []
        var count = 0
        if case .images(let sources) = pasteboard.imageChoice {
            count = sources.count
            names = sources.compactMap { if case .file(let url) = $0 { url.lastPathComponent } else { nil } }
        }
        return LauncherClipboard.summary(imageFileNames: names, imageCount: count, text: pasteboard.plainText)
    }

    // MARK: - Keys

    var text: String { navigation.text }

    /// Whether levels fade instead of sliding. Defaults to the Reduce Motion setting.
    @ObservationIgnored var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Starts over when the launcher is shown: nothing typed, only the results, and the list
    /// of apps read again.
    func prepareToShow() {
        instantActions.refresh()
        startOver()
        focusRequest += 1
    }

    /// Back to nothing typed and only the results, at once, with no level sliding out. The
    /// window does this as it hides, so the next show finds it already empty, and again as it
    /// shows. Only going back with ← or Escape animates.
    func startOver() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { navigation.reset() }
    }

    /// The motion of a level opening or closing: the Settings pane stack's spring, so the two
    /// stacks move alike, or a short fade with Reduce Motion on. See `PaneStackMotion`.
    var levelAnimation: Animation {
        let motion = PaneStackMotion.standard
        return reduceMotion()
            ? .easeInOut(duration: motion.reduceMotionFadeDuration)
            : .spring(duration: motion.slideDuration, bounce: motion.slideBounce)
    }

    /// A change that may open or close a level, animated with `levelAnimation`.
    private func movingLevels<Result>(_ change: () -> Result) -> Result {
        withAnimation(levelAnimation, change)
    }

    func type(_ text: String) { navigation.type(text) }

    /// Reads the top level's rows again, such as when an agent was renamed or the default changed.
    func refresh() { navigation.refresh() }

    @discardableResult
    func move(by offset: Int) -> Bool { navigation.move(by: offset) }

    func select(_ index: Int) { navigation.select(index) }

    /// Opens the selected row's level, whatever has focus.
    @discardableResult
    func openSelected() -> Bool { movingLevels { navigation.openSelected() } }

    /// →. False with focus in the field, so the key moves the caret.
    func arrowRight() -> Bool { movingLevels { navigation.arrowRight() } }

    /// ←. False with focus in the field, so the key moves the caret.
    func arrowLeft() -> Bool { movingLevels { navigation.arrowLeft() } }

    /// ←. False with only the results open.
    @discardableResult
    func goBack() -> Bool { movingLevels { navigation.goBack() } }

    /// Escape: back one level, or closes the launcher with only the results open.
    func escape() {
        if movingLevels({ navigation.escape() }) == .close { close() }
    }

    /// Return.
    func submit() {
        // Return on a row that only opens its level slides it in. A row's action runs outside
        // the animation, so the launcher closing after it starts over at once.
        if let action = movingLevels({ navigation.submit() }) { perform(action) }
    }

    /// Command and a digit, on the results.
    func performResult(_ number: Int) -> Bool {
        guard let action = navigation.action(atResult: number) else { return false }
        perform(action)
        return true
    }

    /// A click on a row of the top panel: selects it and does what Return does.
    func click(_ index: Int) {
        navigation.select(index)
        submit()
    }

    /// An app's own level opens it as a result does, so it is kept in the thread the same way.
    private static func candidate(for application: InstalledApplication) -> InstantActionCandidate {
        InstantActionCandidate(
            id: "application:\(application.path)", title: application.name, strength: .exact, score: 0,
            target: .application(application))
    }

    func perform(_ action: LauncherAction) {
        switch action {
        case .takeInstant(let candidate, let typed):
            close()
            instantActions.learnFromLauncher(candidate, typed: typed)
            takeInstant(candidate, typed)
        case .askAgent(let text):
            close()
            askAgent(text)
        case .open(let application):
            close()
            takeInstant(Self.candidate(for: application), "")
        case .bringToFront(let application):
            close()
            var candidate = Self.candidate(for: application)
            candidate.opensAsUsual = true
            takeInstant(candidate, "")
        case .hide(let application):
            close()
            applications.hide(application)
        case .quit(let application):
            close()
            applications.quit(application)
        case .showInFinder(let application):
            close()
            NSWorkspace.shared.activateFileViewerSelecting([application.url])
        case .raise(let window, let application):
            close()
            applications.raise(window, of: application)
        case .openAccessibilitySettings:
            close()
            openAccessibilitySettings()
        case .openChat(let id):
            close()
            agentActions?.showChat(agentID: id)
        case .sendToAgent(let text, let id):
            close()
            agentActions?.send(text, toAgent: id)
        case .sendClipboard(let id):
            close()
            sendClipboard(to: id)
        case .sendFile(let id):
            close()
            guard let url = chooseFile() else { return }
            sendFile(url, to: id)
        case .showAbout(let id):
            close()
            agentActions?.showAbout(agentID: id)
        case .openAgentSettings(let id):
            close()
            agentActions?.openSettings(agentID: id)
        case .addAgent:
            close()
            agentActions?.openSettings(agentID: nil)
        case .searchWeb(let text):
            close()
            LauncherSearch.webSearch(text).map(openURL)
        case .searchWikipedia(let text):
            close()
            LauncherSearch.wikipedia(text).map(openURL)
        }
    }

    /// What the clipboard holds: its images, or its text, as a message.
    private func sendClipboard(to id: String) {
        let pasteboard = clipboard()
        if case .images(let sources) = pasteboard.imageChoice {
            agentActions?.send(images: sources, text: "", toAgent: id)
        } else if let text = pasteboard.plainText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            agentActions?.send(text, toAgent: id)
        }
    }

    /// The message a file that is not an image is sent as: its path, for the agent to read with
    /// its tools.
    static func fileMessage(_ url: URL) -> String {
        "Take a look at this file: \(url.path(percentEncoded: false))"
    }

    /// An image is attached, as a paste would. Any other file is sent as its path.
    private func sendFile(_ url: URL, to id: String) {
        if ImagePreparation.isImageFile(url) {
            agentActions?.send(images: [.file(url)], text: "", toAgent: id)
        } else {
            agentActions?.send(Self.fileMessage(url), toAgent: id)
        }
    }
}
