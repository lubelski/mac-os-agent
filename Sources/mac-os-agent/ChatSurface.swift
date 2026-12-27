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
    /// The draft the owner put the app completion away for with Escape. See
    /// `ChatFieldAppOpening.swift`.
    var dismissedCompletionDraft: String?
    /// For a preview: whether the field matches apps, in place of the experiment's switch, so
    /// a render never reads or writes the owner's preferences.
    @ObservationIgnored var previewOpensApps: Bool?
    /// Closes the popover once an app is opened from the field. The window stays.
    @ObservationIgnored var closeAfterOpeningApp: () -> Void = {}
    /// Keep on Top for the broken-out window, checked in the header's menu there.
    var keepsOnTop = false
    /// Turns Keep on Top on or off, and keeps the choice.
    @ObservationIgnored var setKeepsOnTop: (Bool) -> Void = { _ in }
}

/// The chat surface, where every agent's chat shows: one agent's chat at a time,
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
    /// Whether the surface is on screen, in which shape, kept from the controller's own calls and
    /// the delegate calls, never read from `NSPopover.isShown`. See `ChatSurfacePresence`.
    private var presence: ChatSurfacePresence
    /// The popover on screen, or closing. Each showing gets a new one, so a popover that is still
    /// closing, or that was dragged away into the window, can never stand in the way of the next.
    private var popover: NSPopover?
    /// Popovers dragged away into the window. Closed and let go when the surface docks again.
    private var detachedPopovers: [NSPopover] = []
    /// Set while old popovers are closed. A popover dragged away may take its window with it as
    /// it closes, which must not count as the owner closing the window.
    private var isDiscardingPopovers = false
    private var window: ChatSurfaceWindow?
    /// Whether the window keeps its size and place across launches. Off for previews.
    private let remembersFrame: Bool

    /// The menu bar icon's button, which the popover hangs from. Set by the app.
    var anchor: () -> NSView? = { nil }
    /// An agent's session by id, or nil for an agent that is gone. Set by the app.
    var session: (String) -> AgentSession? = { _ in nil }
    /// The default agent's id. Set by the app.
    var defaultAgentID: () -> String? = { nil }

    init(memory: ChatSurfaceMemory, remembersFrame: Bool = true) {
        self.memory = memory
        self.remembersFrame = remembersFrame
        presence = ChatSurfacePresence(shape: memory.shape)
        super.init()
        model.shape = memory.shape
        model.agentID = memory.agentID
        model.toggleShape = { [weak self] in self?.toggleShape() }
        model.choose = { [weak self] id in self?.carryOut(.show(agentID: id)) }
        model.escape = { [weak self] in self?.escape() }
        model.closeAfterOpeningApp = { [weak self] in
            guard let self, presence.shape == .docked else { return }
            hide()
        }
        model.keepsOnTop = memory.keepsOnTop
        model.setKeepsOnTop = { [weak self] on in self?.setKeepsOnTop(on) }
        // Keep on Top gives way while another of the app's windows has the focus, and comes
        // back when the focus goes to the window or to another app.
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSApplication.didResignActiveNotification] {
            focusObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateWindowLevel() }
            })
        }
    }

    private var focusObservers: [any NSObjectProtocol] = []

    // MARK: - Keep on Top

    private func setKeepsOnTop(_ on: Bool) {
        model.keepsOnTop = on
        memory.keepsOnTop = on
        updateWindowLevel()
    }

    /// The broken-out window's level, by `ChatSurfaceWindowLevel`.
    private func updateWindowLevel() {
        guard let window else { return }
        let key = NSApp.isActive ? NSApp.keyWindow : nil
        let anotherHasFocus = key.map { $0 !== window && $0.sheetParent !== window } ?? false
        let level = ChatSurfaceWindowLevel.level(keepsOnTop: model.keepsOnTop, anotherAppWindowHasFocus: anotherHasFocus)
        let wanted: NSWindow.Level = level == .floating ? .floating : .normal
        if window.level != wanted { window.level = wanted }
    }

    // MARK: - Requests

    /// Carries out a request to show an agent's chat. False when there is no agent to show,
    /// so the menu bar icon shows the launcher instead.
    @discardableResult
    func handle(_ request: ChatSurfaceRequest, agents: [String]) -> Bool {
        let window = window
        let state = presence.state(
            for: request, click: request == .menuBarIcon ? Self.currentClickNumber() : nil,
            windowHasFocus: window?.isKeyWindow == true && NSApp.isActive, agentID: model.agentID)
        guard let action = ChatSurfaceRouting.action(for: request, given: state, agents: agents, defaultAgentID: defaultAgentID())
        else { return true }
        if action == .showLauncher { return false }
        carryOut(action)
        return true
    }

    private func carryOut(_ action: ChatSurfaceAction) {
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
        switch presence.shape {
        case .docked: showPopover()
        case .brokenOut: showWindow()
        }
        presence.record(.show(agentID: id))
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
        switch presence.shape {
        case .docked: popover?.performClose(nil)
        case .brokenOut: window?.orderOut(nil)
        }
        presence.record(.hide)
    }

    /// Closes the popover and orders the window out, keeping the shape, as when the agent it
    /// shows is deleted and there is no other.
    func hideEverything() {
        discardPopovers()
        window?.orderOut(nil)
        presence.hidAll()
    }

    /// Whether the owner has this agent's chat in front: shown, and focused. Read when a reply
    /// arrives, to tell whether it is unread.
    func isAttending(_ id: String) -> Bool {
        guard model.agentID == id, NSApp.isActive else { return false }
        switch presence.shape {
        case .docked: return presence.popoverIsOpen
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
        if model.session?.dismissHint() == true { return }
        if presence.shape == .docked { hide() }
    }

    // MARK: - The two shapes

    private func showPopover() {
        guard let anchor = anchor() else { return }
        NSApp.activate()
        // Already open, as when the agents menu changes agents: it stays, and takes the focus.
        if presence.popoverIsOpen, let popover, popover.isShown {
            popover.contentViewController?.view.window?.makeKey()
            return
        }
        discardPopovers()
        let popover = makePopover()
        self.popover = popover
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func makePopover() -> NSPopover {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        let size = ChatSurfaceSize.clamped(memory.popoverSize, visibleHeight: visibleHeight())
        popover.contentSize = size
        let host = ChatSurfaceHostingController(rootView: ChatSurfaceView(model: model, container: .popover), model: model)
        host.sizingOptions = []
        let container = ChatSurfacePopoverContent(host: host, size: size)
        container.resize = { [weak self, weak popover] phase in
            guard let self, let popover else { return }
            self.resizePopover(popover, phase)
        }
        popover.contentViewController = container
        popover.delegate = self
        return popover
    }

    /// The height of the visible part of the screen the menu bar icon is on.
    private func visibleHeight() -> CGFloat {
        (anchor()?.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? ChatSurfaceSize.standard.height + ChatSurfaceSize.screenMargin
    }

    /// The size the popover started a drag at.
    private var resizeStart: CGSize?

    /// A drag on the popover's bottom edge or a bottom corner. The popover follows the pointer
    /// without animating, and keeps the size it is left at.
    private func resizePopover(_ popover: NSPopover, _ phase: ChatSurfacePopoverContent.ResizePhase) {
        switch phase {
        case .began:
            resizeStart = popover.contentSize
            popover.animates = false
        case .changed(let edge, let dx, let dy):
            guard let start = resizeStart else { return }
            popover.contentSize = ChatSurfaceSize.resized(from: start, edge: edge, dx: dx, dy: dy, visibleHeight: visibleHeight())
        case .ended:
            resizeStart = nil
            popover.animates = true
            memory.popoverSize = popover.contentSize
        }
    }

    /// Closes the popover still on screen or closing, and any dragged away, at once and without
    /// telling the controller, which has already recorded what it did.
    private func discardPopovers() {
        isDiscardingPopovers = true
        defer { isDiscardingPopovers = false }
        for old in [popover].compactMap({ $0 }) + detachedPopovers {
            old.delegate = nil
            old.animates = false
            if old.isShown { old.close() }
        }
        popover = nil
        detachedPopovers = []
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
        switch presence.shape {
        case .docked: breakOut()
        case .brokenOut: dock()
        }
    }

    private func breakOut() {
        let popoverFrame = popover?.contentViewController.flatMap(Self.screenFrame(of:))
        presence.brokeOut()
        rememberShape()
        let window = window ?? makeWindow(placedAt: popoverFrame)
        discardPopovers()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        model.session?.panelDidAppear()
    }

    private func dock() {
        presence.docked()
        rememberShape()
        window?.orderOut(nil)
        discardPopovers()
        if let id = model.agentID { show(agentID: id) }
    }

    private func rememberShape() {
        model.shape = presence.shape
        memory.shape = presence.shape
    }

    /// The window the surface breaks out into: titled, resizable, with the app's name centered
    /// in its title bar. The first time, without a size and place of its own, it opens where
    /// the popover was.
    private func makeWindow(placedAt frame: CGRect? = nil) -> ChatSurfaceWindow {
        let host = ChatSurfaceHostingController(rootView: ChatSurfaceView(model: model, container: .window), model: model)
        let window = ChatSurfaceWindow(
            content: host, size: ChatSurfaceSize.clamped(memory.popoverSize, visibleHeight: visibleHeight()),
            remembersFrame: remembersFrame)
        window.delegate = self
        if !window.hasSavedFrame {
            if let frame {
                window.setFrame(window.frameRect(forContentRect: frame), display: false)
            } else {
                window.center()
            }
        }
        self.window = window
        updateWindowLevel()
        return window
    }

    /// Where a popover's content is on screen, without its arrow and border, so the window it
    /// breaks out into opens at the popover's size.
    private static func screenFrame(of controller: NSViewController) -> CGRect? {
        guard let window = controller.view.window else { return nil }
        return window.convertToScreen(controller.view.convert(controller.view.bounds, to: nil))
    }

    /// The number of the mouse click that is being handled, which a mouse-down and its mouse-up
    /// share. Nil when the event is not a left click, as for VoiceOver's press.
    private static func currentClickNumber() -> Int? {
        guard let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp].contains(event.type) else { return nil }
        return event.eventNumber
    }

    /// The press on the menu bar icon under way, if there is one: the mouse-down being handled,
    /// if it is in the icon's window, or else the left button held down over the icon.
    private func iconPressUnderWay() -> ChatSurfacePresence.IconPress? {
        guard let button = anchor(), let buttonWindow = button.window else { return nil }
        if let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseDragged].contains(event.type),
           event.window === buttonWindow
        {
            return .numbered(event.eventNumber)
        }
        let frame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        if NSEvent.pressedMouseButtons & 1 != 0, frame.contains(NSEvent.mouseLocation) { return .unnumbered }
        return nil
    }

    // MARK: - NSPopoverDelegate

    /// The popover starts to close: by a click outside it, the menu bar icon's press among
    /// them, or by Escape, or by the controller. Only the current popover's calls count.
    func popoverWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSPopover, closing === popover else { return }
        presence.popoverClosed(duringIconPress: iconPressUnderWay())
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === popover else { return }
        popover = nil
    }

    /// Dragging the popover away from the menu bar breaks it out, as a popover on macOS does.
    func popoverShouldDetach(_ popover: NSPopover) -> Bool { true }

    /// The window a dragged-away popover becomes: the surface's own, so it is the same window
    /// the header's button breaks out into. The popover is set aside, and closed when the
    /// surface docks again, so nothing it says from here on counts.
    func detachableWindow(for popover: NSPopover) -> NSWindow? {
        let window = window ?? makeWindow(placedAt: popover.contentViewController.flatMap(Self.screenFrame(of:)))
        if popover === self.popover {
            detachedPopovers.append(popover)
            self.popover = nil
        }
        presence.brokeOut()
        rememberShape()
        DispatchQueue.main.async { [weak self] in self?.model.session?.panelDidAppear() }
        return window
    }

    // MARK: - NSWindowDelegate

    /// Closing the window docks the surface again. The chat is not lost: the next click on the
    /// menu bar icon opens it in the popover.
    func windowWillClose(_ notification: Notification) {
        guard presence.shape == .brokenOut, !isDiscardingPopovers else { return }
        presence.windowClosed()
        rememberShape()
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

    /// - Parameter size: Its content's size the first time, before it has a size of its own:
    ///   the popover's.
    /// - Parameter title: The title in the middle of the title bar: the app's name for the chat,
    ///   "Incognito" for the incognito window.
    /// - Parameter frameName: Where its size and place are kept.
    init(
        content: NSViewController, size: CGSize = ChatSurfaceView.popoverSize, remembersFrame: Bool,
        title: String = AppName.display(), frameName: String = ChatSurfaceWindow.frameName
    ) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        // Brought forward, it comes to the Space in front, as the popover opens there.
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        self.title = title
        titleVisibility = .hidden
        titlebarAppearsTransparent = false
        titlebarSeparatorStyle = .line
        if let host = content as? NSHostingController<ChatSurfaceView> { host.sizingOptions = [] }
        contentViewController = content
        setContentSize(size)
        contentMinSize = ChatSurfaceView.windowMinimumSize
        if remembersFrame {
            hasSavedFrame = setFrameUsingName(frameName)
            setFrameAutosaveName(frameName)
        }
        addCenteredTitle(title)
    }

    /// The title in the middle of the title bar, in the title bar's font and the secondary
    /// label color.
    private func addCenteredTitle(_ title: String) {
        guard let bar = standardWindowButton(.closeButton)?.superview else { return }
        let label = NSTextField(labelWithString: title)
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

/// The popover's content: the surface, with its bottom edge and two bottom corners resizing the
/// popover. There is no grip to see. Over the edge and the corners the pointer becomes the resize
/// pointer, as on a window's edge.
final class ChatSurfacePopoverContent: NSViewController {
    enum ResizePhase {
        case began
        case changed(ChatSurfaceSize.Edge, dx: CGFloat, dy: CGFloat)
        case ended
    }

    /// How far into the popover the edge reaches, and how wide a corner is.
    static let edgeThickness: CGFloat = 5
    static let cornerLength: CGFloat = 14

    private let host: NSViewController
    private let size: CGSize
    /// A drag on an edge. Set by the controller.
    var resize: (ResizePhase) -> Void = { _ in }

    init(host: NSViewController, size: CGSize) {
        self.host = host
        self.size = size
        super.init(nibName: nil, bundle: nil)
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        let view = NSView(frame: NSRect(origin: .zero, size: size))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.width, .height]
        view.addSubview(host.view)
        let thickness = Self.edgeThickness
        let corner = Self.cornerLength
        let edges: [(ChatSurfaceSize.Edge, NSRect, NSView.AutoresizingMask)] = [
            (.bottom, NSRect(x: corner, y: 0, width: size.width - 2 * corner, height: thickness), [.width, .maxYMargin]),
            (.bottomLeft, NSRect(x: 0, y: 0, width: corner, height: corner), [.maxXMargin, .maxYMargin]),
            (.bottomRight, NSRect(x: size.width - corner, y: 0, width: corner, height: corner), [.minXMargin, .maxYMargin]),
        ]
        for (edge, frame, mask) in edges {
            let handle = PopoverResizeEdge(edge: edge, frame: frame)
            handle.autoresizingMask = mask
            handle.resize = { [weak self] phase in self?.resize(phase) }
            view.addSubview(handle)
        }
        self.view = view
    }
}

/// One edge or corner of the popover that resizes it, with the resize pointer over it.
final class PopoverResizeEdge: NSView {
    let edge: ChatSurfaceSize.Edge
    var resize: (ChatSurfacePopoverContent.ResizePhase) -> Void = { _ in }
    /// Where the drag started, on screen.
    private var start: CGPoint?

    init(edge: ChatSurfaceSize.Edge, frame: NSRect) {
        self.edge = edge
        super.init(frame: frame)
        setAccessibilityElement(false)
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var cursor: NSCursor {
        switch edge {
        case .bottom: .frameResize(position: .bottom, directions: .all)
        case .bottomLeft: .frameResize(position: .bottomLeft, directions: .all)
        case .bottomRight: .frameResize(position: .bottomRight, directions: .all)
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: cursor)
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        start = NSEvent.mouseLocation
        resize(.began)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let location = NSEvent.mouseLocation
        resize(.changed(edge, dx: location.x - start.x, dy: location.y - start.y))
        cursor.set()
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        start = nil
        resize(.ended)
        window?.invalidateCursorRects(for: self)
    }
}
