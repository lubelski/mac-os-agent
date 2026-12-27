import AppKit
import MacOSAgentCore
import SwiftUI

/// The one incognito window, and the conversation in it.
///
/// `/incognito` in an agent's chat, Open Incognito Window in the chat's menu, and the item in the
/// menu bar menu call `open()`. It makes a new session and window when none is open, and
/// otherwise brings the open one forward with its text field focused. No agent's chat changes.
///
/// It is an ordinary titled window, "Incognito" in its title bar, drawn by the chat surface's own
/// views in the system's styling (`IncognitoView`). It is never the popover, and it has no Keep
/// on Top. The window lasts until the owner closes it. Closing it, with its close button,
/// Command-W, or Close and Discard in its menu, ends its session: the controller lets go of the
/// window and the session, and with them the loop, its in-memory store, and every row. Nothing
/// about it was written anywhere, so nothing is left, and the window keeps no size or place.
/// Quitting the app does the same.
@MainActor
final class IncognitoWindowController: NSObject, NSWindowDelegate {
    private(set) var session: AgentSession?
    private(set) var window: ChatSurfaceWindow?
    /// The window's model: its field's app completion, Escape, and Settings.
    private(set) var model: ChatSurfaceModel?
    /// Makes the session for a new window.
    private let makeSession: () -> AgentSession
    /// Puts the window in front and gives it keyboard focus. Tests record it instead, so no
    /// window goes on screen.
    var orderIn: (NSWindow) -> Void = { window in
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
    /// Takes the window off screen.
    var orderAway: (NSWindow) -> Void = { $0.orderOut(nil) }
    /// Called when the window opens or closes, and when its task starts or stops.
    var onChange: () -> Void = {}
    /// Opens Settings, from the window's menu. Set by the app.
    var openSettings: () -> Void = {}

    /// The window's first size: the popover's.
    static let size = ChatSurfaceView.popoverSize

    init(makeSession: @escaping () -> AgentSession) {
        self.makeSession = makeSession
    }

    var isOpen: Bool { window != nil }

    /// Opens the window, or brings the open one forward and focuses it.
    func open() {
        if let window, let session {
            orderIn(window)
            session.panelDidAppear()
            return
        }
        let session = makeSession()
        session.closeWindow = { [weak self] in self?.close() }
        session.onStatusChange = { [weak self] in self?.onChange() }
        let model = Self.makeModel(for: session, openSettings: { [weak self] in self?.openSettings() })
        let window = Self.makeWindow(for: session, model: model)
        window.delegate = self
        self.session = session
        self.model = model
        self.window = window
        window.center()
        orderIn(window)
        session.panelDidAppear()
        onChange()
    }

    /// The model for a session's window. Opening an app from the field leaves the window up.
    static func makeModel(for session: AgentSession, openSettings: @escaping () -> Void = {}) -> ChatSurfaceModel {
        let model = ChatSurfaceModel()
        model.session = session
        model.openSettings = openSettings
        // Escape never closes the window, since closing it discards the conversation. It answers
        // no to the card that asks before discarding a running task, as Keep does.
        model.escape = { [weak session] in session?.cancelDiscard() }
        return model
    }

    /// The window for a session, not yet on screen. It keeps no size or place, since nothing
    /// about an incognito conversation is written anywhere.
    static func makeWindow(for session: AgentSession, model: ChatSurfaceModel) -> ChatSurfaceWindow {
        let host = IncognitoHostingController(rootView: IncognitoView(session: session, model: model), session: session)
        host.sizingOptions = []
        return ChatSurfaceWindow(
            content: host, size: size, remembersFrame: false, title: IncognitoView.title, frameName: "IncognitoWindow")
    }

    /// The close button and Command-W ask the session, which closes at once with no task
    /// running and asks first with one. The session closes the window once it has discarded
    /// its conversation.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        session?.requestDiscard(.close)
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        session?.windowAttended()
    }

    /// Takes the window off screen and lets go of everything in it. The session calls this
    /// once it has discarded its conversation.
    private func close() {
        guard let window else { return }
        window.delegate = nil
        orderAway(window)
        self.window = nil
        model = nil
        session = nil
        onChange()
    }

    /// The loop for one incognito conversation. It runs over a store that lives only in memory,
    /// with only the application tools, and with instructions read once here, so they stay the
    /// same for the whole conversation and its prompt cache holds. The usage log still gets its
    /// token counts, which hold no content. It never ends on the episode timeout.
    nonisolated static func makeLoop(
        provider: any ModelProvider, prompt: AgentPrompt, usageLog: UsageLog?,
        applicationWorkspace: any ApplicationWorkspace = SystemApplicationWorkspace()
    ) -> AgentLoop {
        let instructions = prompt.currentIncognito()
        return AgentLoop(
            provider: provider, thread: InMemoryThreadStore(),
            tools: BuiltInTools.makeIncognito(applicationWorkspace: applicationWorkspace),
            instructionsForEpisode: { _ in instructions },
            usageLog: usageLog,
            episodeTimeout: { .infinity },
            // Its lines in the usage log are kept out of every agent's figures.
            agentID: AgentDefinition.incognitoUsageID)
    }

    /// Asks the open window to close, as Close and Discard in its menu does: at once with no
    /// task running, and after the owner confirms with one.
    func requestClose() {
        session?.requestDiscard(.close)
    }
}

/// The incognito window's content, so the main menu's Stop reaches its session.
final class IncognitoHostingController: NSHostingController<IncognitoView>, NSMenuItemValidation {
    private weak var session: AgentSession?

    init(rootView: IncognitoView, session: AgentSession) {
        self.session = session
        super.init(rootView: rootView)
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc func stopTask(_ sender: Any?) {
        session?.stop()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == MainMenu.stopTaskAction { return session?.isRunning == true }
        return true
    }
}
