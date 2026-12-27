import AppKit
import MacOSAgentCore
import Observation
import SwiftUI

/// What the chat surface's content reads, shared by the popover and the window so breaking
/// out keeps what was open: the agent it shows, its shape, and the tool calls opened in place.
@MainActor
@Observable
final class ChatSurfaceModel {
    /// The shown agent's session. Nil before the surface has shown an agent.
    var session: AgentSession?
    var agentID: String?
    var shape: ChatSurfaceShape = .docked
    /// The tool calls opened in place, by call id. Kept while the surface shows the same agent.
    var openCalls: Set<String> = []
    /// Changes when an agent is added, removed, or renamed, so the header's menu is read again.
    var agentsVersion = 0
    /// For a preview: the thread opens at its top.
    @ObservationIgnored var previewStartsAtTop = false

    /// Every agent, in the roster's order, with its unread count. Set by the app.
    @ObservationIgnored var agents: () -> [LauncherAgent] = { [] }
    /// Shows another agent's chat, from the header's menu.
    @ObservationIgnored var choose: (String) -> Void = { _ in }
    /// The header's button: breaks the popover out, or docks the window.
    @ObservationIgnored var toggleShape: () -> Void = {}
    @ObservationIgnored var openSettings: () -> Void = {}
    /// Escape in the field, once the field has nothing of its own to dismiss.
    @ObservationIgnored var escape: () -> Void = {}
}

/// The chat surface of the "Chat in a menu bar popover" experiment: one agent's chat at a time,
/// docked as a popover under the menu bar icon or broken out into an ordinary window. It
/// carries out what `ChatSurfaceRouting` decides, and keeps its shape and its last agent with
/// `ChatSurfaceMemory`. See `planning/menu-bar-popover.md`.
///
/// The popover and the window each have a hosting controller of their own over one model, since
/// a view can be in only one window. The draft, the thread, and the go-ahead are the session's,
/// so they are the same in both.
@MainActor
final class ChatSurfaceController: NSObject, NSPopoverDelegate, NSWindowDelegate {
    let model = ChatSurfaceModel()
    private let memory: ChatSurfaceMemory
    private let popover = NSPopover()
    private var window: ChatSurfaceWindow?
    /// Whether the window keeps its size and place across launches. Off for previews.
    private let remembersFrame: Bool
    /// When the popover last closed. A click on the menu bar icon closes a transient popover on
    /// the press, before the icon's action runs on the release, so a click that closed it must
    /// not open it again.
    private var popoverClosedAt: Date?

    /// The menu bar icon's button, which the popover hangs from. Set by the app.
    var anchor: () -> NSView? = { nil }
    /// An agent's session by id, or nil for an agent that is gone. Set by the app.
    var session: (String) -> AgentSession? = { _ in nil }
    /// The default agent's id. Set by the app.
    var defaultAgentID: () -> String? = { nil }

    init(memory: ChatSurfaceMemory, remembersFrame: Bool = true) {
        self.memory = memory
        self.remembersFrame = remembersFrame
        super.init()
        model.shape = memory.shape
        model.agentID = memory.agentID
        model.toggleShape = { [weak self] in self?.toggleShape() }
        model.choose = { [weak self] id in self?.perform(.show(agentID: id)) }
        model.escape = { [weak self] in self?.escape() }
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentSize = ChatSurfaceView.popoverSize
        let host = ChatSurfaceHostingController(rootView: ChatSurfaceView(model: model, container: .popover), model: model)
        host.sizingOptions = []
        host.view.frame = NSRect(origin: .zero, size: ChatSurfaceView.popoverSize)
        popover.contentViewController = host
    }

    // MARK: - Requests

    /// The surface as a request finds it.
    var state: ChatSurfaceState {
        switch model.shape {
        case .docked:
            // Closed by the press of the same click, it still counts as open.
            let closedJustNow = popoverClosedAt.map { Date().timeIntervalSince($0) < 0.3 } ?? false
            return ChatSurfaceState(shape: .docked, isShown: popover.isShown || closedJustNow, hasFocus: true, agentID: model.agentID)
        case .brokenOut:
            let window = window
            return ChatSurfaceState(
                shape: .brokenOut, isShown: window?.isVisible == true,
                hasFocus: window?.isKeyWindow == true && NSApp.isActive, agentID: model.agentID)
        }
    }

    /// Carries out a request to show an agent's chat. False when there is no agent to show,
    /// so the menu bar icon shows the launcher instead.
    @discardableResult
    func handle(_ request: ChatSurfaceRequest, agents: [String]) -> Bool {
        guard let action = ChatSurfaceRouting.action(for: request, given: state, agents: agents, defaultAgentID: defaultAgentID())
        else { return true }
        if action == .showLauncher { return false }
        perform(action)
        return true
    }

    private func perform(_ action: ChatSurfaceAction) {
        switch action {
        case .show(let id): show(agentID: id)
        case .hide: hide()
        case .showLauncher: break
        }
    }

    /// Shows the surface on the agent with its field ready, in the shape it has.
    func show(agentID id: String) {
        guard let session = session(id) else { return }
        select(id, session: session)
        switch model.shape {
        case .docked: showPopover()
        case .brokenOut: showWindow()
        }
        session.panelDidAppear()
    }

    /// Puts the agent's chat in the surface without showing it.
    private func select(_ id: String, session: AgentSession) {
        if model.agentID != id { model.openCalls = [] }
        model.agentID = id
        memory.agentID = id
        if model.session !== session { model.session = session }
    }

    /// Closes the popover, or orders the window out. A window ordered out stays broken out.
    func hide() {
        switch model.shape {
        case .docked: popover.performClose(nil)
        case .brokenOut: window?.orderOut(nil)
        }
    }

    /// Closes the popover and orders the window out, keeping the shape, as when the switch is
    /// turned off.
    func hideEverything() {
        if popover.isShown { popover.close() }
        window?.orderOut(nil)
    }

    /// Whether the owner has this agent's chat in front: shown, and focused. Read when a reply
    /// arrives, to tell whether it is unread.
    func isAttending(_ id: String) -> Bool {
        guard model.agentID == id, NSApp.isActive else { return false }
        switch model.shape {
        case .docked: return popover.isShown
        case .brokenOut: return window?.isKeyWindow == true
        }
    }

    /// An agent was deleted. A surface showing it goes to the default agent, or closes.
    func agentRemoved(_ id: String) {
        guard model.agentID == id else { return }
        if let next = defaultAgentID(), next != id, let session = session(next) {
            select(next, session: session)
        } else {
            hideEverything()
            model.session = nil
            model.agentID = nil
        }
    }

    /// Escape in the field: closes the slash command list first, then the popover. The window
    /// stays, as an ordinary window does.
    private func escape() {
        if model.session?.dismissSuggestionOrHint() == true { return }
        if model.shape == .docked { hide() }
    }

    // MARK: - The two shapes

    private func showPopover() {
        guard let anchor = anchor() else { return }
        NSApp.activate()
        if !popover.isShown {
            popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        }
        popover.contentViewController?.view.window?.makeKey()
    }

    private func showWindow() {
        let window = window ?? makeWindow()
        // On the Space in front: the window moves to the active Space as it is ordered in.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// The header's button: the popover breaks out into the window where it was, and the window
    /// docks back into the menu bar, opening the popover there.
    func toggleShape() {
        switch model.shape {
        case .docked: breakOut()
        case .brokenOut: dock(opensPopover: true)
        }
    }

    private func breakOut() {
        let popoverFrame = popover.contentViewController?.view.window?.frame
        setShape(.brokenOut)
        let window = window ?? makeWindow(placedAt: popoverFrame)
        if popover.isShown { popover.close() }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        model.session?.panelDidAppear()
    }

    private func dock(opensPopover: Bool) {
        setShape(.docked)
        window?.orderOut(nil)
        if opensPopover, let id = model.agentID {
            show(agentID: id)
        }
    }

    private func setShape(_ shape: ChatSurfaceShape) {
        model.shape = shape
        memory.shape = shape
    }

    /// The window the surface breaks out into: titled, resizable, with the app's name centered
    /// in its title bar. The first time, without a size and place of its own, it opens where
    /// the popover was.
    private func makeWindow(placedAt frame: CGRect? = nil) -> ChatSurfaceWindow {
        let host = ChatSurfaceHostingController(rootView: ChatSurfaceView(model: model, container: .window), model: model)
        let window = ChatSurfaceWindow(content: host, remembersFrame: remembersFrame)
        window.delegate = self
        if !window.hasSavedFrame {
            if let frame {
                window.setFrame(window.frameRect(forContentRect: frame), display: false)
            } else {
                window.center()
            }
        }
        self.window = window
        return window
    }

    // MARK: - NSPopoverDelegate

    func popoverDidClose(_ notification: Notification) {
        popoverClosedAt = Date()
    }

    /// Dragging the popover away from the menu bar breaks it out, as a popover on macOS does.
    func popoverShouldDetach(_ popover: NSPopover) -> Bool { true }

    /// The window a dragged-away popover becomes: the surface's own, so it is the same window
    /// the header's button breaks out into.
    func detachableWindow(for popover: NSPopover) -> NSWindow? {
        setShape(.brokenOut)
        let window = window ?? makeWindow(placedAt: popover.contentViewController?.view.window?.frame)
        DispatchQueue.main.async { [weak self] in self?.model.session?.panelDidAppear() }
        return window
    }

    // MARK: - NSWindowDelegate

    /// Closing the window docks the surface again. The chat is not lost: the next click on the
    /// menu bar icon opens it in the popover.
    func windowWillClose(_ notification: Notification) {
        guard model.shape == .brokenOut else { return }
        setShape(.docked)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model.session?.windowAttended()
    }
}

/// The surface's hosting controller, in the responder chain of the popover and of the window,
/// so the main menu's Stop, Command-Period, stops the shown agent's task.
final class ChatSurfaceHostingController: NSHostingController<ChatSurfaceView>, NSMenuItemValidation {
    private weak var model: ChatSurfaceModel?

    init(rootView: ChatSurfaceView, model: ChatSurfaceModel) {
        self.model = model
        super.init(rootView: rootView)
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc func stopTask(_ sender: Any?) {
        model?.session?.stop()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == MainMenu.stopTaskAction { return model?.session?.isRunning == true }
        return true
    }
}

/// The ordinary window the surface breaks out into: a plain title bar with the app's name
/// centered in it, the same on every window, the three window buttons, and a size and place it
/// remembers. Current macOS puts a window's title beside its buttons, so the title bar's own is
/// hidden and a label in the middle says it instead.
final class ChatSurfaceWindow: NSWindow {
    static let frameName = "ChatSurfaceWindow"
    /// Whether a size and place were read back from an earlier launch.
    private(set) var hasSavedFrame = false

    init(content: NSViewController, remembersFrame: Bool) {
        super.init(
            contentRect: NSRect(origin: .zero, size: ChatSurfaceView.popoverSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        // Brought forward, it comes to the Space in front, as the popover opens there.
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        title = AppName.display()
        titleVisibility = .hidden
        titlebarAppearsTransparent = false
        titlebarSeparatorStyle = .line
        if let host = content as? NSHostingController<ChatSurfaceView> { host.sizingOptions = [] }
        contentViewController = content
        setContentSize(ChatSurfaceView.popoverSize)
        contentMinSize = ChatSurfaceView.windowMinimumSize
        if remembersFrame {
            hasSavedFrame = setFrameUsingName(Self.frameName)
            setFrameAutosaveName(Self.frameName)
        }
        addCenteredTitle()
    }

    /// The app's name in the middle of the title bar, in the title bar's font and the secondary
    /// label color.
    private func addCenteredTitle() {
        guard let bar = standardWindowButton(.closeButton)?.superview else { return }
        let label = NSTextField(labelWithString: AppName.display())
        label.font = .titleBarFont(ofSize: NSFont.systemFontSize)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setAccessibilityElement(false)
        bar.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: bar.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ])
    }

    /// Command-Period goes to the main menu's Stop before the window's views, so the go-ahead
    /// card's Deny, whose shortcut is Escape, never takes it.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if MainMenu.isStopShortcut(event), let menu = NSApp.mainMenu {
            return menu.performKeyEquivalent(with: event)
        }
        return super.performKeyEquivalent(with: event)
    }
}
