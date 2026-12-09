import AppKit
import MacOSAgentCore
import QuartzCore
import SwiftUI

/// The floating panel the hotkey toggles. It takes keyboard focus without bringing the app
/// forward, like Spotlight. It stays up when the owner clicks another app, and hides only on
/// the hotkey, the menu bar icon, Hide Panel in its top bar's menu, Escape, or Command-W.
/// Hiding never stops a running task.
///
/// It lives in one of the layout presets in `PanelPreset`, chosen from the menu in its top bar
/// and kept in the defaults:
/// - Centered: the owner moves and resizes it, and it appears and disappears in place. Its
///   frame is saved under `frameName`, so it opens where it was left.
/// - Slide over: full height and flush against the left or right edge of its screen's visible
///   area, with square corners on that side. It slides in from the edge when summoned and back
///   out past it when hidden. Only the free edge resizes, and the width is kept.
///
/// In slide over the window reaches the edge of the screen's visible area. The glass slides
/// inside the window, which cuts it off at that edge. That is how it leaves at the edge instead
/// of travelling across a display beside this one.
///
/// The corners on a side flush against the screen's edge are square, on the glass and on the
/// clip of its layer alike, and rounded again once the panel moves off it. See `squareEdges`.
///
/// A double click on the top bar puts it back at its preset's frame and forgets the frame or
/// width it remembered for that preset. See `resetToDefaultPlace()`.
///
/// It is above other windows only while it has focus, or always when Keep on Top is on, and
/// the app's own windows, such as Settings, always come in front of it. Once another window
/// is brought forward it layers like an ordinary window and stays open underneath. See
/// `PanelLayering` and the layering section below.
///
/// The match card always opens downward, in a window of its own below the panel. Where there is too little room below for it, the panel makes room for a
/// while: a centered panel moves up, and a slide over panel's bottom edge rises. It goes back
/// when the field is cleared or sent, or the panel hides, and the place the owner left it in is
/// never saved over. See the match card section below.
///
/// The incognito window is the same panel with the `.incognito` role. It has no layouts and
/// no slide, keeps nothing about its place, and opens beside the main panel. Closing it, with
/// Close and Discard in its top bar's menu or Command-W, discards its conversation, so Escape
/// never closes it.
@MainActor
final class SummonPanel: ActiveAppearancePanel {
    /// Which window this is.
    enum Role: Equatable {
        /// The main panel the hotkey and the menu bar icon toggle.
        case main
        /// The incognito window, opened beside the main panel.
        case incognito
    }

    /// The incognito window's size when it opens. It is for opening apps and short questions,
    /// so it is smaller than the main panel.
    static let incognitoSize = NSSize(width: 480, height: 500)
    static let defaultSize = NSSize(width: 640, height: 560)
    static let minimumSize = NSSize(width: 440, height: 300)
    static let frameName = "SummonPanel"
    static let presetKey = "SummonPanelPreset"
    static let centeredFrameKey = "SummonPanelCenteredFrame"
    static let slideOverWidthKey = "SummonPanelSlideOverWidth"
    /// Where PR #17 kept the dock state and the frame from before docking. Read once, moved to
    /// the keys above, and removed.
    static let legacyDockKey = "SummonPanelDock"
    static let legacyUndockedFrameKey = "SummonPanelUndockedFrame"
    /// The names a window keeps its place under: its frame, its layout, the frame it comes back
    /// to from slide over, and its slide over width. The main panel and the first agent's chat
    /// use the names the panel always had, so Mac's window opens where the panel did. Each other
    /// agent's chat has names of its own.
    struct PlacementKeys: Equatable {
        var frameName: String
        var preset: String
        var centeredFrame: String
        var slideOverWidth: String

        /// The same names as `SummonPanel.frameName`, `presetKey`, `centeredFrameKey`, and
        /// `slideOverWidthKey`.
        static let main = PlacementKeys(
            frameName: "SummonPanel", preset: "SummonPanelPreset",
            centeredFrame: "SummonPanelCenteredFrame", slideOverWidth: "SummonPanelSlideOverWidth")

        /// An agent's chat window's names: the main panel's for the first agent, and the same
        /// names with the agent's id after them for any other.
        static func agent(_ id: String) -> PlacementKeys {
            guard id != AgentDefinition.firstID else { return .main }
            return PlacementKeys(
                frameName: "\(main.frameName).\(id)", preset: "\(main.preset).\(id)",
                centeredFrame: "\(main.centeredFrame).\(id)", slideOverWidth: "\(main.slideOverWidth).\(id)")
        }
    }

    /// The preferences previews and tests read, such as the model and the experiments, so they never read
    /// the owner's.
    static let previewPreferences = UserDefaults(suiteName: "dev.lubelski.mac-os-agent.preview") ?? .standard

    /// What the hotkey and the menu bar icon do, given the panel's state.
    enum ToggleAction: Equatable {
        /// Hidden, or on its way out: show it with keyboard focus.
        case show
        /// Showing while another app has keyboard focus: give the panel focus.
        case focus
        /// Showing with keyboard focus, or on its way in: hide it.
        case hide

        /// - Parameter isVisible: whether the panel is showing or on its way in. A panel on its
        ///   way out counts as hidden, so a press brings it back.
        static func given(isVisible: Bool, isKey: Bool) -> ToggleAction {
            guard isVisible else { return .show }
            return isKey ? .hide : .focus
        }
    }

    /// A screen as the panel sees it: its whole frame, and the part the menu bar and the Dock
    /// leave free.
    struct Screen: Equatable {
        var frame: CGRect
        var visible: CGRect
    }

    let role: Role
    /// The names this window keeps its place under. See `PlacementKeys`.
    let placementKeys: PlacementKeys
    let session: AgentSession
    let placement = PanelPlacement()
    /// For the incognito window: the main panel's frame when it has one, to open beside it.
    var mainPanelFrame: () -> CGRect? = { nil }
    /// The tool call inspector beside the panel, and the call it shows.
    let inspector = ToolInspector()
    private(set) var inspectorWindow: ToolInspectorWindow!
    /// Holds the glass and cuts it off while it slides. The window's content view.
    private let container = SlideContainerView()
    private let hostingController: NSHostingController<AnyView>
    /// The SwiftUI content on its glass, inside `container`.
    private var host: NSView { hostingController.view }
    /// Where the preset and the remembered frames are kept. Nil keeps them in memory only, for
    /// previews and tests.
    private let defaults: UserDefaults?
    /// The screens, and the mouse, so tests can stand in their own.
    var screens: () -> [Screen]
    var mouseLocation: () -> CGPoint
    /// Whether to fade instead of slide. Defaults to the Reduce Motion setting.
    var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Puts the window on screen, with keyboard focus when asked. Tests stand in a recorder,
    /// so nothing shows and nothing takes focus.
    var orderIn: (SummonPanel, _ makeKey: Bool) -> Void = { panel, makeKey in
        if makeKey { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
    }
    /// Takes the window off screen.
    var orderAway: (SummonPanel) -> Void = { $0.orderOut(nil) }
    /// Sends a chat to the Dock, and brings it back. AppKit then posts the window's
    /// miniaturize notifications, which call `didMiniaturize()` and `didDeminiaturize()`. Tests
    /// stand in a recorder that calls them as AppKit would, so nothing goes to the Dock.
    var miniaturizeWindow: (SummonPanel) -> Void = { $0.miniaturize(nil) }
    var deminiaturizeWindow: (SummonPanel) -> Void = { $0.deminiaturize(nil) }
    /// False in tests, which move a slide on with `advanceSlide(by:)` instead of the display.
    var drivesSlidesWithTheDisplay = true
    /// Stretches every slide in time, for a preview that shows the motion slowly.
    var slideTimeScale: Double = 1

    /// Keep on Top, shared by both panels. Only the main panel's top bar menu changes it.
    let keepOnTop: KeepOnTopSetting
    /// Whether the panel or its inspector has keyboard focus. Tests stand in their own.
    var hasFocus: (SummonPanel) -> Bool = { $0.isKeyWindow || $0.inspectorWindow.isKeyWindow }
    /// True when focus has gone to another app: no window of this app is key and the
    /// frontmost app is another one.
    var anotherApplicationHasFocus: () -> Bool = {
        NSApp.keyWindow == nil
            && NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier
    }
    /// The window number of the frontmost app's front ordinary window, to order the panel
    /// below when it drops behind that app.
    var frontmostApplicationWindow: () -> Int? = { SummonPanel.frontWindowOfFrontmostApplication() }
    /// Orders the panel below a window, by window number. Tests stand in a recorder.
    var orderBelow: (SummonPanel, Int) -> Void = { panel, number in panel.order(.below, relativeTo: number) }
    /// Holds the panel above ordinary windows without focus, for previews, which never take
    /// focus and are captured over whatever is on screen.
    var floatsWithoutFocus = false
    /// The layer the panel is in now.
    private(set) var layer: PanelLayer = .ordinary
    /// The app's own window, such as Settings, that took focus after the panel did.
    private var ownWindowInFront = OwnWindowInFront<ObjectIdentifier>()
    private weak var ownWindowInFrontWindow: NSWindow?
    private var layeringUpdateIsScheduled = false

    /// True once the panel has a frame on screen, restored or placed.
    private var hasBeenPlaced = false
    /// True while the panel moves itself, so the move is not taken for the owner's drag.
    private var isPlacing = false
    /// The centered frame to come back to from slide over.
    private var centeredFrame: CGRect?
    /// The width the owner left the slide over panel at.
    private var slideOverWidth: CGFloat?
    /// The strip the window has beyond the glass on its edge side. None now that slide over is
    /// flush against the edge, but kept for a frame that does not reach it.
    private var inset: (edge: PanelEdge, width: CGFloat)?
    /// The slide under way, if any.
    private(set) var slide: PanelSlide?
    private var displayLink: CADisplayLink?
    private var lastFrameTime: CFTimeInterval?
    /// True while the window is ordered in, including on its way out.
    private(set) var isOrderedIn = false
    /// True when the panel is showing or on its way in. False when hidden or on its way out.
    private(set) var isPresented = false
    /// True while a chat is minimized to the Dock. It counts as hidden: not presented and not
    /// ordered in, so its replies count as unread, and every way of showing it brings it back
    /// from the Dock. See `minimize()`.
    private(set) var isMinimized = false
    /// The frame autosave name, set aside while the panel is moved for the match card so the
    /// moved frame is never saved.
    private var suspendedAutosaveName: NSWindow.FrameAutosaveName?
    /// The part of the match card below the panel, with the panel with bars on, made when first
    /// needed. See `MatchCard`.
    private var matchCardWindow: MatchCardWindow?
    /// The preferences the panel's content reads, which the match card's window reads too.
    private let contentPreferences: UserDefaults
    /// How the panel moved to make room for the match card below it, until it goes back. See
    /// `updateMatchCardMove()`.
    private var matchCardMove: MatchCardMove?
    /// True once the owner moved or resized the panel while the match card was open, so the
    /// panel does not move for the card again until the field is cleared or the panel hides.
    private var matchCardMoveIsHeld = false
    /// The panel's way to or from the place it moved to for the match card, while under way.
    private(set) var matchCardMotion: MatchListRoom.Motion?
    private var matchCardDisplayLink: CADisplayLink?
    private var lastMatchCardFrameTime: CFTimeInterval?
    /// For a render: draw the bottom of the screen's visible area under the panel, so a render
    /// shows where the panel and its match card are on the screen.
    var rendersScreenBottom = false

    /// A move the panel made to make room for the match card.
    private struct MatchCardMove {
        /// The window's frame before it moved, which a centered panel goes back to.
        var restingFrame: CGRect
        /// The glass's frame it moved to.
        var movedGlass: CGRect
        /// True for a slide over panel, whose bottom edge rose. Its place is still its edge at the
        /// full height, so `panelFrame` reaches down to `restingFrame.minY` the whole time.
        var isPinned: Bool
        /// The content size limits from before. A slide over panel's hold its height, so they
        /// are set to the shorter height while it is shortened.
        var contentMinSize: NSSize
        var contentMaxSize: NSSize
    }

    /// - Parameters:
    ///   - role: the main panel, or the incognito window. The incognito window never reads or
    ///     writes the defaults, whatever the other arguments say.
    ///   - remembersFrame: false for preview runs, so they neither read nor overwrite the frame
    ///     or the preset the owner left the panel with.
    ///   - placementDefaults: where to keep the preset. Defaults to the standard defaults when
    ///     the panel remembers its frame, and to memory only when it does not.
    ///   - screens: the screens to place the panel on. Defaults to the connected displays.
    ///   - mouseLocation: where the mouse is. Defaults to the real one.
    ///   - keepOnTop: Keep on Top. Defaults to the shared setting when the panel remembers its
    ///     frame, and to one in memory only, off, when it does not.
    init(
        session: AgentSession, role: Role = .main, remembersFrame: Bool = true, placementDefaults: UserDefaults? = nil,
        keepOnTop: KeepOnTopSetting? = nil, placementKeys: PlacementKeys = .main,
        screens: @escaping () -> [Screen] = { NSScreen.screens.map { Screen(frame: $0.frame, visible: $0.visibleFrame) } },
        mouseLocation: @escaping () -> CGPoint = { NSEvent.mouseLocation }
    ) {
        self.role = role
        self.placementKeys = placementKeys
        self.session = session
        self.screens = screens
        self.mouseLocation = mouseLocation
        self.keepOnTop = keepOnTop ?? (remembersFrame ? .shared : KeepOnTopSetting(defaults: nil))
        let remembersFrameArgument = remembersFrame
        // Remembering where the incognito window was would be a trace of it.
        let remembersFrame = remembersFrame && role == .main
        defaults = role == .incognito ? nil : placementDefaults ?? (remembersFrame ? .standard : nil)
        // A preview reads its settings from the preview preferences, never the owner's.
        contentPreferences = remembersFrameArgument ? UserDefaults.standard : Self.previewPreferences
        hostingController = NSHostingController(rootView: AnyView(EmptyView()))
        // The window's size is the owner's to choose, not the content's.
        hostingController.sizingOptions = []
        let size = role == .incognito ? Self.incognitoSize : Self.defaultSize
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            // A chat can go to the Dock. A borderless window has no buttons, so this adds none:
            // the top bar draws its own minimize control. Nothing zooms or goes full screen.
            styleMask: role == .main
                ? [.nonactivatingPanel, .borderless, .resizable, .fullSizeContentView, .miniaturizable]
                : [.nonactivatingPanel, .borderless, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: true)
        isFloatingPanel = true
        // On every Space and over a full screen app, because it stays up while the owner works
        // in other apps. Mission Control leaves it out. Its level follows focus, Keep on Top,
        // and the app's own windows: see `updateLayering()`.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        // Dragging inside the panel selects text. The bar along the top moves it.
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        contentMinSize = Self.minimumSize

        session.hidePanel = { [weak self] in self?.dismiss() }
        // In front of the owner: shown, and it or its inspector has keyboard focus.
        session.windowIsAttended = { [weak self] in
            guard let self else { return false }
            return isPresented && isOrderedIn && hasFocus(self)
        }
        session.showPanel = { [weak self] in self?.summon() }
        placement.choose = { [weak self] preset in self?.choose(preset) }
        placement.close = { [weak self] in self?.closeButtonPressed() }
        if role == .main { placement.minimize = { [weak self] in self?.minimize() } }
        placement.resetToDefault = { [weak self] in self?.resetToDefaultPlace() }
        placement.offersLayouts = role == .main
        placement.keepsOnTop = self.keepOnTop.isOn
        if role == .main {
            // The incognito window shows that Keep on Top is on but never changes it, since it
            // writes nothing to the preferences.
            let setting = self.keepOnTop
            placement.setKeepsOnTop = { setting.set($0) }
        }
        inspectorWindow = ToolInspectorWindow(inspector: inspector, session: session, defaults: defaults)
        inspector.callIDs = { [weak session] in session?.transcript.toolCallIDs ?? [] }
        inspector.onChange = { [weak self] in self?.updateInspector() }
        inspectorWindow.onResize = { [weak self] in self?.placeInspector() }
        let preferences = contentPreferences
        hostingController.rootView = AnyView(SummonView(session: session, onDismiss: { [weak self] in
            self?.escape()
        }).environment(placement).environment(inspector).defaultAppStorage(preferences))

        container.frame = NSRect(origin: .zero, size: size)
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        contentView = container
        setContentSize(size)
        Self.giveRoundedShape(to: host)

        if remembersFrame {
            hasBeenPlaced = setFrameUsingName(placementKeys.frameName)
            setFrameAutosaveName(placementKeys.frameName)
        }
        if let defaults {
            if placementKeys == .main { Self.migrateLegacyDock(in: defaults) }
            placement.preset = defaults.string(forKey: placementKeys.preset).flatMap(PanelPreset.init(rawValue:)) ?? .centered
            centeredFrame = defaults.string(forKey: placementKeys.centeredFrame).map { NSRectFromString($0) }
            let width = defaults.double(forKey: placementKeys.slideOverWidth)
            slideOverWidth = width > 0 ? width : nil
        }
        if placement.preset.slideOverEdge != nil {
            hasBeenPlaced = true
            applyPreset()
        }
        updatePlacementFrames()

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(frameDidChange), name: NSWindow.didMoveNotification, object: self)
        center.addObserver(self, selector: #selector(frameDidChange), name: NSWindow.didResizeNotification, object: self)
        center.addObserver(self, selector: #selector(screensDidChange), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(windowDidBecomeKey(_:)), name: NSWindow.didBecomeKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(windowDidResignKey(_:)), name: NSWindow.didResignKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(windowWillClose(_:)), name: NSWindow.willCloseNotification, object: nil)
        center.addObserver(self, selector: #selector(windowDidMiniaturize(_:)), name: NSWindow.didMiniaturizeNotification, object: self)
        center.addObserver(self, selector: #selector(windowDidDeminiaturize(_:)), name: NSWindow.didDeminiaturizeNotification, object: self)
        center.addObserver(self, selector: #selector(keepOnTopDidChange), name: KeepOnTopSetting.didChange, object: self.keepOnTop)
        applyLayer(PanelLayering.layer(for: layeringState))
        session.suggestionList.layoutNeedsUpdate = { [weak self] in self?.updateMatchCard() }
        observeSuggestionList()
        updateSquareEdges()
    }

    /// An owner who had docked the panel with PR #17 finds it in the matching slide over, and
    /// the frame from before docking becomes the centered frame to come back to.
    static func migrateLegacyDock(in defaults: UserDefaults) {
        let dock = defaults.string(forKey: legacyDockKey)
        let undocked = defaults.string(forKey: legacyUndockedFrameKey)
        guard dock != nil || undocked != nil else { return }
        if defaults.string(forKey: presetKey) == nil, let preset = PanelPreset(legacyDock: dock) {
            defaults.set(preset.rawValue, forKey: presetKey)
        }
        if defaults.string(forKey: centeredFrameKey) == nil, let undocked {
            defaults.set(undocked, forKey: centeredFrameKey)
        }
        defaults.removeObject(forKey: legacyDockKey)
        defaults.removeObject(forKey: legacyUndockedFrameKey)
    }

    /// Liquid Glass draws a soft shadow a little outside its shape. In a window exactly the
    /// size of the glass, that shadow is cut off at the window's rectangular edge. It leaves a
    /// faint square fill in each corner, and the window server traces its own shadow and edge
    /// around that square. Clipping the content to the glass's rounded shape keeps the corners
    /// fully transparent, so the window's shape, and so its shadow, is the rounded glass.
    /// The clip lives on the layer, so it follows the glass through every resize and slide.
    static func giveRoundedShape(to view: NSView) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        layer.backgroundColor = .clear
        PanelShape.clipToSurface(layer)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// A click on the panel while it does not have focus gives it focus and then does what the
    /// click would do with focus. Without this, AppKit spends the click on giving the panel
    /// focus, and passes it on only to a view that accepts the first click, such as the top
    /// bar's drag area. The selectable text of a reply does not, so a link in it did nothing.
    override func sendEvent(_ event: NSEvent) {
        takeFocusBeforeAFirstClick(event.type)
        super.sendEvent(event)
    }

    /// Whether the panel is on screen, for the first click. Tests stand in their own,
    /// so nothing has to show.
    var isOnScreenForAFirstClick: (SummonPanel) -> Bool = { $0.isVisible }
    /// Gives the panel focus before a first click is handled. Tests stand in a recorder, so
    /// nothing takes focus.
    var takeFocusForAFirstClick: (SummonPanel) -> Void = { $0.makeKey() }

    /// The step `sendEvent` takes before AppKit handles an event: a press of the main button
    /// while the panel is on screen without focus gives it focus.
    func takeFocusBeforeAFirstClick(_ type: NSEvent.EventType) {
        let takesFocus = Self.takesFocusFirst(for: type, hasFocus: isKeyWindow, isVisible: isOnScreenForAFirstClick(self))
        if takesFocus { takeFocusForAFirstClick(self) }
    }

    /// Whether an event makes the panel take focus before it is handled: a press of the main
    /// button on the panel while it is on screen without focus. A right click keeps opening its
    /// menu without taking focus.
    nonisolated static func takesFocusFirst(for type: NSEvent.EventType, hasFocus: Bool, isVisible: Bool) -> Bool {
        type == .leftMouseDown && !hasFocus && isVisible
    }

    /// The glass's frame on screen when it is in place: the window's frame less any strip on
    /// the edge side. Everything that remembers or reasons about the panel's place reads this.
    ///
    /// A slide over panel whose bottom edge rose for the match card still reads as reaching the
    /// bottom of the screen here, since that is its place. A centered panel that moved up for it
    /// reads where it is, so what follows it, such as the inspector, moves with it.
    var panelFrame: CGRect {
        var glass = frame
        if let matchCardMove, matchCardMove.isPinned {
            glass.size.height = glass.maxY - matchCardMove.restingFrame.minY
            glass.origin.y = matchCardMove.restingFrame.minY
        }
        guard let inset else { return glass }
        glass.size.width -= inset.width
        if inset.edge == .left { glass.origin.x += inset.width }
        return glass
    }

    /// Where the glass is drawn now, in screen coordinates. Away from `panelFrame` only while
    /// it slides, and while a slide over panel's bottom edge is raised for the match card.
    var glassFrameOnScreen: CGRect {
        host.frame.offsetBy(dx: frame.minX, dy: frame.minY)
    }

    /// The glass's frame when it is not sliding: `panelFrame`, with a slide over panel's bottom
    /// edge where it is now.
    private var glassFrameInPlace: CGRect {
        var glass = panelFrame
        guard let matchCardMove, matchCardMove.isPinned else { return glass }
        glass.size.height = glass.maxY - frame.minY
        glass.origin.y = frame.minY
        return glass
    }

    // MARK: - Showing and hiding

    /// The hotkey and the menu bar icon. A first press while another app has focus gives the
    /// panel focus, so the owner can type. A press while it has focus hides it. A press during
    /// a slide turns it around.
    func toggle() {
        // The inspector is part of the panel: focus in it counts as focus in the panel.
        let isKey = isKeyWindow || inspectorWindow.isKeyWindow
        switch ToggleAction.given(isVisible: isPresented && isOrderedIn, isKey: isKey) {
        case .show: summon()
        case .focus: focus()
        case .hide: dismiss()
        }
    }

    /// Shows the panel with the text field ready. The field takes focus at once, not when a
    /// slide ends.
    func summon() {
        let comesBackFromTheDock = isMinimized
        present(makeKey: true)
        // Coming back from the Dock, `didDeminiaturize()` does the rest, as for a click on its tile.
        if !comesBackFromTheDock { session.panelDidAppear() }
    }

    /// Gives the panel keyboard focus where it is, with the text field ready.
    func focus() {
        willPresent?()
        raiseForFocus()
        orderIn(self, true)
        scheduleLayeringUpdate()
        isOrderedIn = true
        session.panelDidAppear()
        didPresent?()
    }

    /// Called as the panel is about to show, and once it shows, however it was asked to. The
    /// chats' drawer uses them to keep one agent's chat in its window and to stay beside it.
    var willPresent: (() -> Void)?
    var didPresent: (() -> Void)?
    /// For a render: more windows drawn with the panel, where they are beside it, such as the
    /// chats' drawer.
    var renderAlongside: () -> [NSWindow] = { [] }

    /// Puts the glass at this frame at once, as the owner would by moving and resizing it, as
    /// when another agent's chat takes this window's place in the drawer.
    func move(to glass: CGRect) {
        place(glass)
    }

    /// Forgets where the panel was, so its next showing places it as a first one does, such as
    /// cascaded from the window before it.
    func forgetPlacement() {
        hasBeenPlaced = false
    }

    /// Shows the panel for a screenshot without making it key, so the frontmost app keeps
    /// keyboard focus. A slide over panel slides in as it would on a summon.
    func showForPreview() {
        floatsWithoutFocus = true
        updateLayering()
        if PreviewRender.isRendering {
            prepareForRender()
        } else {
            present(makeKey: false)
        }
    }

    /// Everything `present` does to place and lay out the panel, without ordering it in, so a
    /// render draws it as it would look and nothing appears on screen. See `PreviewRender`.
    private func prepareForRender() {
        if placement.preset.slideOverEdge != nil {
            applyPreset()
        } else if !hasBeenPlaced {
            placeOnActiveScreen()
        }
        isPresented = true
        session.suggestionListFollowsDraft()
        updateMatchCard()
        // The part of the match card below the panel is a window of its own, drawn with it.
        let screenBottom = rendersScreenBottom ? currentScreen()?.visible.minY : nil
        PreviewRender.render(self, screenBottom: screenBottom) { [weak self] in
            (self?.matchCardWindowForRender().map { [$0] } ?? []) + (self?.renderAlongside() ?? [])
        }
    }

    /// For a preview: puts a centered panel at the very bottom of the visible area of the screen
    /// with the mouse, centered across it, as if the owner had left it there.
    func placeAtTheBottomForPreview() {
        guard placement.preset.slideOverEdge == nil, let visible = mouseScreen(screens())?.visible else { return }
        var target = PanelGeometry.defaultFrame(size: panelFrame.size, in: visible)
        target.origin.y = visible.minY
        place(target)
    }

    private func present(makeKey: Bool) {
        if isMinimized {
            // Every way of showing a minimized chat brings it back the way its Dock tile does,
            // and `didDeminiaturize()` marks it shown, so the state is the same whichever it was.
            deminiaturizeWindow(self)
            return
        }
        willPresent?()
        defer { didPresent?() }
        // A summon brings the panel to the front, over a full screen app too. It is raised
        // before it is ordered in, so its first frame is already in front.
        if makeKey { raiseForFocus() }
        if isOrderedIn, var slide, slide.target == .hidden {
            // On its way out: turn around from where it is.
            slide.retarget(.shown)
            self.slide = slide
            isPresented = true
            orderIn(self, makeKey)
            scheduleLayeringUpdate()
            return
        }
        let wasOrderedIn = isOrderedIn
        if placement.preset.slideOverEdge != nil {
            applyPreset()
        } else if !hasBeenPlaced || !isReachable {
            placeOnActiveScreen()
        }
        isPresented = true
        if !wasOrderedIn, placement.preset.slideOverEdge != nil {
            // Off past the edge before the window is ordered in, so the first frame drawn is
            // the start of the slide.
            startSlide(to: .shown)
        }
        orderIn(self, makeKey)
        isOrderedIn = true
        invalidateShadow()
        updateInspector()
        if slide == nil { reportMotion() }
        scheduleLayeringUpdate()
        // A list of slash commands still showing for the draft comes back with the panel, and
        // so does the match card for a match in the field.
        session.suggestionListFollowsDraft()
        updateMatchCard()
    }

    /// Hides the panel. In slide over it slides out past its edge first. It never stops a task.
    func dismiss() {
        if isMinimized {
            // Off the Dock too, as when the drawer shows another agent's chat in its place.
            isMinimized = false
            orderAway(self)
            return
        }
        guard isPresented || isOrderedIn else { return }
        // Hiding closes the match card before the panel goes.
        session.closeSuggestionList()
        isPresented = false
        updateMatchCard()
        if var slide {
            slide.retarget(.hidden)
            self.slide = slide
        } else if isOrderedIn, placement.preset.slideOverEdge != nil {
            startSlide(to: .hidden)
        } else {
            finishHiding()
        }
    }

    /// Escape dismisses an instant action suggestion or the list of slash commands first when
    /// one is showing, then closes the inspector when it is open, and hides the main panel on
    /// the next press.
    ///
    /// In the incognito window it never goes further than the inspector. Closing that window
    /// discards its conversation, so a reflex press of Escape must not do it. A question about
    /// closing while a task runs is answered no.
    func escape() {
        if session.pendingDiscard != nil {
            session.cancelDiscard()
            return
        }
        if session.dismissSuggestionOrHint() { return }
        if inspector.isOpen {
            inspector.close()
        } else if role == .main {
            dismiss()
        }
    }

    override func cancelOperation(_ sender: Any?) {
        escape()
    }

    /// Command-Period goes to the main menu's Stop before the window's views, so no button whose
    /// shortcut is Escape, such as the go-ahead card's Deny, takes it as Escape.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if MainMenu.isStopShortcut(event), let menu = NSApp.mainMenu {
            return menu.performKeyEquivalent(with: event)
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Stop in the main menu, Command-Period: stops this window's task.
    @objc func stopTask(_ sender: Any?) {
        session.stop()
    }

    /// Close in the Window menu is always enabled. AppKit's own check turns it down for a
    /// window without the standard close button, which this borderless panel is, and a disabled
    /// item takes Command-W and does nothing.
    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == MainMenu.stopTaskAction { return session.isRunning }
        if item.action == #selector(performClose(_:)) { return true }
        // AppKit's own check turns Minimize down for a window with no minimize button.
        if item.action == #selector(performMiniaturize(_:)) { return role == .main && isPresented && isOrderedIn }
        return super.validateMenuItem(item)
    }

    /// Command-W, from the Window menu. The last item in the top bar's menu does the same.
    override func performClose(_ sender: Any?) {
        closeButtonPressed()
    }

    /// The top bar menu's last item and Command-W. The main panel hides and its task keeps
    /// going. The incognito window closes and discards its conversation, after asking when a
    /// task runs.
    private func closeButtonPressed() {
        switch role {
        case .main: dismiss()
        case .incognito: session.requestDiscard(.close)
        }
    }

    // MARK: - Minimizing

    /// Called as a chat goes to the Dock, so the chats' drawer goes with it.
    var willMinimize: (() -> Void)?

    /// The top bar's minimize control and Command-M: sends a shown chat to the Dock. Its task
    /// keeps going. The incognito window never minimizes.
    func minimize() {
        guard role == .main, isPresented, isOrderedIn, slide == nil, !isMinimized else { return }
        willMinimize?()
        session.closeSuggestionList()
        hideInspectorWindow()
        hideMatchCard()
        // The pointer leaves with the window, as when it hides.
        placement.barIsHovered = false
        miniaturizeWindow(self)
    }

    /// The window went to the Dock. It counts as hidden from here, however it went.
    func didMiniaturize() {
        isMinimized = true
        isPresented = false
        isOrderedIn = false
        endSlide()
        reportMotion(position: 0)
    }

    /// The window came back from the Dock, by its tile or by any of the app's ways of showing a
    /// chat, which all deminiaturize it first. It is shown and in front, as after a summon.
    func didDeminiaturize() {
        guard isMinimized else { return }
        isMinimized = false
        willPresent?()
        raiseForFocus()
        isPresented = true
        orderIn(self, true)
        isOrderedIn = true
        invalidateShadow()
        updateInspector()
        reportMotion()
        scheduleLayeringUpdate()
        session.panelDidAppear()
        didPresent?()
    }

    @objc private func windowDidMiniaturize(_ notification: Notification) {
        didMiniaturize()
    }

    @objc private func windowDidDeminiaturize(_ notification: Notification) {
        didDeminiaturize()
    }

    /// Minimize in the Window menu, Command-M. A borderless window has no minimize button, for
    /// which AppKit would only beep, so a chat minimizes itself.
    override func performMiniaturize(_ sender: Any?) {
        guard role == .main else { return super.performMiniaturize(sender) }
        minimize()
    }

    /// Anything that takes the window off screen leaves it hidden, with no slide left running.
    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        if isOrderedIn || slide != nil {
            isOrderedIn = false
            isPresented = false
            endSlide()
        }
    }

    /// The window server keeps the shadow it traced at the old size until told otherwise.
    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        let resized = frameRect.size != frame.size
        super.setFrame(frameRect, display: flag)
        if resized { invalidateShadow() }
    }

    /// Hides the panel, and the inspector with it. The inspector keeps its call, so it comes
    /// back with the panel.
    private func finishHiding() {
        hideInspectorWindow()
        hideMatchCard()
        // The pointer leaves with the window, and no exit comes for it, so the close button
        // is hidden again when the panel next shows.
        placement.barIsHovered = false
        endSlide()
        isPresented = false
        orderAway(self)
        isOrderedIn = false
        reportMotion(position: 0)
    }

    // MARK: - Sliding

    private func startSlide(to target: PanelSlide.Target) {
        slide = PanelSlide(style: reduceMotion() ? .fade : .slide, to: target)
        lastFrameTime = nil
        drawSlide()
        guard drivesSlidesWithTheDisplay, displayLink == nil else { return }
        let link = displayLink(target: self, selector: #selector(displayFrame(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func displayFrame(_ link: CADisplayLink) {
        let now = link.timestamp
        let elapsed = lastFrameTime.map { now - $0 } ?? 0
        lastFrameTime = now
        // A long gap between frames, such as after the Mac slept, does not skip the slide.
        advanceSlide(by: min(elapsed, 0.05))
    }

    /// Moves the slide on by this much time, and finishes it when it arrives.
    func advanceSlide(by seconds: TimeInterval) {
        guard var slide else { return }
        slide.advance(by: seconds / max(slideTimeScale, 0.01))
        self.slide = slide
        drawSlide()
        guard slide.isFinished else { return }
        if slide.target == .hidden {
            finishHiding()
        } else {
            endSlide()
            reportMotion()
        }
    }

    /// Stops any slide and puts the glass back in place, fully opaque.
    private func endSlide() {
        displayLink?.invalidate()
        displayLink = nil
        lastFrameTime = nil
        slide = nil
        layoutHost(offset: 0)
        alphaValue = 1
        inspectorWindow?.alphaValue = 1
        placeInspector()
        updateMatchCard()
    }

    /// Draws the glass where the slide has it: moved toward the edge, or faded.
    private func drawSlide() {
        guard let slide, let edge = placement.preset.slideOverEdge, let visible = currentScreen()?.visible else { return }
        let resting = panelFrame
        let moved = PanelGeometry.slidFrame(
            panel: resting, companion: restingInspectorPlacement(in: visible)?.frame, edge: edge, in: visible,
            travel: slide.travel)
        layoutHost(offset: moved.minX - resting.minX)
        alphaValue = slide.alpha
        invalidateShadow()
        placeInspector()
        placement.onMotion?(PanelMotionFrame(
            glass: moved, resting: resting, clip: visible, alpha: slide.alpha, position: slide.position))
    }

    /// Tells a window that follows the panel where it is at rest, shown or hidden.
    private func reportMotion(position: Double = 1) {
        guard let onMotion = placement.onMotion else { return }
        let resting = panelFrame
        let clip = currentScreen()?.visible ?? resting
        onMotion(PanelMotionFrame(glass: resting, resting: resting, clip: clip, alpha: position, position: position))
    }

    /// Lays the glass out in the window: beside the strip on the edge side, and moved sideways
    /// by `offset` while it slides. Its size never changes on the way, so nothing reflows.
    private func layoutHost(offset: CGFloat) {
        var glass = container.bounds
        if let inset {
            glass.size.width -= inset.width
            if inset.edge == .left { glass.origin.x += inset.width }
        }
        glass.origin.x += offset
        if host.frame != glass { host.frame = glass }
    }

    // MARK: - Presets

    /// Puts the panel back at its preset's default frame: Centered at the default size in the
    /// middle of its screen, slide over flush against its edge at the full height and the width
    /// it was left at. The same as choosing the current preset again from the layout menu, so
    /// `placement.choose(placement.preset)` does it from the panel's content. The frames come
    /// from `PanelGeometry.presetFrame`.
    func returnToPresetFrame() {
        choose(placement.preset)
    }

    /// Moves the panel to a preset. Centered comes back to the frame it had before slide over,
    /// or, when it is already centered, goes to the default size in the middle of its screen.
    /// A slide over preset slides in from its edge when the panel is showing.
    func choose(_ preset: PanelPreset) {
        // A layout the window cannot take now, such as slide over beside the chats' drawer.
        if preset.slideOverEdge != nil, placement.slideOverUnavailable != nil { return }
        closeMatchCard()
        let previous = placement.preset
        if let slide {
            if slide.target == .hidden { finishHiding() } else { endSlide() }
        }
        if previous == .centered, preset != .centered {
            centeredFrame = panelFrame
        }
        placement.preset = preset
        if preset == .centered {
            setInset(nil)
            contentMinSize = Self.minimumSize
            contentMaxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            if let visible = currentScreen()?.visible {
                if previous != .centered, let centeredFrame {
                    place(PanelGeometry.clamped(centeredFrame, minimumSize: Self.minimumSize, in: visible))
                } else {
                    place(presetFrame(.centered, in: visible))
                }
            }
        } else {
            applyPreset()
            if isPresented, isOrderedIn, preset != previous {
                startSlide(to: .shown)
            }
        }
        save()
        updatePlacementFrames()
        placeInspector()
        if slide == nil, isPresented { reportMotion() }
    }

    /// A double click on the top bar. The panel goes back to its preset's frame on the screen
    /// it is on, as if the owner had never moved or resized it there, and forgets what it
    /// remembered for that preset. The frames come from `returnToPresetFrame()`, so they are
    /// the ones the layout menu uses.
    /// - Centered: the default size in the middle of the screen. The frame from before slide
    ///   over is forgotten too.
    /// - Slide over: the default width against its edge, which replaces the remembered width,
    ///   so the panel comes back at it from Centered too.
    /// - The incognito window: its opening size, beside the main panel. It remembers nothing.
    ///
    /// It moves at once, as choosing a preset does: the layouts have no animated move to share.
    func resetToDefaultPlace() {
        guard role == .main else {
            closeMatchCard()
            placeOnActiveScreen(size: Self.incognitoSize)
            updatePlacementFrames()
            placeInspector()
            return
        }
        if placement.preset.slideOverEdge != nil {
            slideOverWidth = Self.defaultSize.width
        } else {
            centeredFrame = nil
        }
        returnToPresetFrame()
    }

    /// Puts a slide over panel in place at its edge of its screen, at the full height and the
    /// width the owner left it at. The height is held there, so only the free edge resizes.
    private func applyPreset() {
        guard let edge = placement.preset.slideOverEdge, let visible = currentScreen()?.visible else { return }
        let glass = presetFrame(placement.preset, in: visible)
        let window = PanelGeometry.slideOverWindowFrame(panel: glass, edge: edge, in: visible)
        let strip = window.width - glass.width
        inset = strip > 0 ? (edge, strip) : nil
        contentMinSize = NSSize(width: min(Self.minimumSize.width, glass.width) + strip, height: window.height)
        contentMaxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: window.height)
        place(window)
        if slide != nil { drawSlide() }
    }

    /// Drops the strip beside the glass, and shrinks the window to the glass where it is.
    private func setInset(_ newInset: (edge: PanelEdge, width: CGFloat)?) {
        let glass = panelFrame
        inset = newInset
        if newInset == nil, frame != glass {
            place(glass)
        }
        layoutHost(offset: 0)
    }

    /// Where a preset puts the panel on a screen, from `PanelGeometry.presetFrame`.
    private func presetFrame(_ preset: PanelPreset, in visible: CGRect) -> CGRect {
        PanelGeometry.presetFrame(
            preset, centeredSize: Self.defaultSize, slideOverWidth: slideOverWidth ?? panelFrame.width,
            minimumWidth: Self.minimumSize.width, in: visible)
    }

    private func place(_ target: CGRect) {
        // The target is a place for the panel itself. A move for the match card is dropped.
        forgetMatchCardMove(restoringContentSize: false)
        hasBeenPlaced = true
        isPlacing = true
        setFrame(target, display: true)
        isPlacing = false
        layoutHost(offset: 0)
        updatePlacementFrames()
    }

    private func save() {
        guard let defaults else { return }
        defaults.set(placement.preset.rawValue, forKey: placementKeys.preset)
        defaults.set(centeredFrame.map { NSStringFromRect($0) }, forKey: placementKeys.centeredFrame)
        if let slideOverWidth {
            defaults.set(Double(slideOverWidth), forKey: placementKeys.slideOverWidth)
        } else {
            defaults.removeObject(forKey: placementKeys.slideOverWidth)
        }
    }

    /// Keeps what a follower reads about the panel's place current.
    private func updatePlacementFrames() {
        let glass = panelFrame
        if placement.panelFrame != glass { placement.panelFrame = glass }
        let visible = currentScreen()?.visible ?? glass
        if placement.visibleFrame != visible { placement.visibleFrame = visible }
        updateSquareEdges()
        updateMatchCardRoom()
    }

    /// The sides whose corners are square now, because they are flush against the screen's
    /// edge. The glass reads them from `placement`.
    private(set) var squareEdges: Set<PanelEdge> = []
    /// The radius the glass's layer is clipped to now. See `PanelPlacement.cornerRadius`.
    private var clippedCornerRadius = PanelShape.cornerRadius

    /// Squares the clip on the glass's layer on the sides flush against the screen's edge, and
    /// rounds it again when the panel moves off. The window server traces the shadow from what
    /// the window draws, so it is traced again now and once more after the glass has redrawn
    /// in its new shape. That keeps the shadow on the rounded corners, not on a square fill.
    private func updateSquareEdges() {
        let edges = placement.squareEdges
        let radius = placement.cornerRadius
        guard edges != squareEdges || radius != clippedCornerRadius else { return }
        squareEdges = edges
        clippedCornerRadius = radius
        if let layer = host.layer { PanelShape.clipToSurface(layer, squareEdges: edges, radius: radius) }
        invalidateShadow()
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.invalidateShadow() }
        }
    }

    /// A move or resize by the owner. Resizing the free edge of a slide over panel keeps it
    /// there and remembers the width. Dragging it away makes it Centered where it was dropped.
    @objc private func frameDidChange() {
        defer {
            updatePlacementFrames()
            placeInspector()
            updateMatchCard()
        }
        guard !isPlacing, matchCardMotion == nil, slide == nil else { return }
        ownerMovedWithMatchCard()
        guard let edge = placement.preset.slideOverEdge, let visible = currentScreen()?.visible else { return }
        if PanelGeometry.isInSlideOver(panelFrame, at: edge, in: visible) {
            slideOverWidth = panelFrame.width
            save()
        } else {
            placement.preset = .centered
            contentMinSize = Self.minimumSize
            contentMaxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            save()
            dropStripWhenTheMouseIsUp()
        }
    }

    /// A panel dragged out of slide over keeps its edge strip until the drag ends, so the
    /// window under the pointer is not resized mid drag. Then the window shrinks to the glass.
    private func dropStripWhenTheMouseIsUp() {
        guard inset != nil, placement.preset.slideOverEdge == nil else { return }
        if NSEvent.pressedMouseButtons & 1 != 0 {
            Timer.scheduledTimer(withTimeInterval: 0.05, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.dropStripWhenTheMouseIsUp() }
            }
            return
        }
        setInset(nil)
    }

    /// A display was connected, unplugged, or changed resolution, or the Dock moved. A slide
    /// over panel goes back in place on its screen. A centered one that ended up off every
    /// screen comes back.
    @objc func screensDidChange() {
        closeMatchCard()
        if let slide {
            if slide.target == .hidden { finishHiding() } else { endSlide() }
        }
        if placement.preset.slideOverEdge != nil {
            applyPreset()
        } else if !isReachable, let visible = currentScreen()?.visible {
            place(PanelGeometry.clamped(panelFrame, minimumSize: Self.minimumSize, in: visible))
        }
        updatePlacementFrames()
        placeInspector()
    }

    // MARK: - Room for the match card

    /// The least room left below the match card, so it never ends flush with the bottom of the
    /// screen.
    static let matchCardMargin: CGFloat = 8

    /// Sets the frame autosave aside while the panel is moved for the match card, so the moved
    /// frame is never saved as the panel's place.
    private func suspendFrameAutosave() {
        guard suspendedAutosaveName == nil, !frameAutosaveName.isEmpty else { return }
        suspendedAutosaveName = frameAutosaveName
        setFrameAutosaveName("")
    }

    /// Saves the frame again once the panel is no longer moved for the match card.
    private func resumeFrameAutosave() {
        guard matchCardMove == nil, matchCardMotion == nil else { return }
        guard let name = suspendedAutosaveName else { return }
        suspendedAutosaveName = nil
        setFrameAutosaveName(name)
        saveFrame(usingName: name)
    }

    /// Closes the match card and puts the panel back from any move for it, before the panel is
    /// moved to another place.
    private func closeMatchCard() {
        session.closeSuggestionList()
        matchCardMoveIsHeld = false
        settleMatchCardMove(animated: false)
    }

    /// Follows changes to the match card that come from typing, a turn after they happen, since
    /// they arrive while the text field is still processing the edit.
    private func observeSuggestionList() {
        withObservationTracking {
            _ = session.showsMatchCard
            _ = session.draft
            _ = session.matchCardVisibleRows
            _ = session.matchCardPartRowHeight
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.updateMatchCard()
                    self.observeSuggestionList()
                }
            }
        }
    }

    // MARK: - The match card

    /// Keeps the room below the panel that the match card opens into current. The card is
    /// shortened to fit it. While the panel moves for the card, it is the room where the panel
    /// is going, so the card is its final size on the way. None while hidden and while sliding.
    private func updateMatchCardRoom() {
        var room: CGFloat = 0
        if isPresented, slide == nil, let visible = currentScreen()?.visible {
            room = session.suggestionList.previewRoomBelow
                ?? MatchCard.roomBelow(panel: matchCardMove?.movedGlass ?? glassFrameInPlace, visible: visible)
        }
        if session.suggestionList.roomBelow != room { session.suggestionList.roomBelow = room }
    }

    /// Where the part of the match card below the panel goes on screen, or nil when there is no
    /// card. It is never part of `panelFrame`.
    var matchCardFrame: CGRect? {
        guard session.showsMatchCard else { return nil }
        let pill = session.suggestionList.pillFrame
        guard pill.width > 0, pill.height > 0 else { return nil }
        let content = host.frame.offsetBy(dx: frame.minX, dy: frame.minY)
        return MatchCard.frameBelow(
            pill: pill, content: content, rows: session.matchCardVisibleRows, partRowHeight: session.matchCardPartRowHeight)
    }

    /// Shows the part of the match card below the panel, under the pill, while there is a card
    /// and the panel is up, and hides it otherwise. It is a child window, so it moves with the
    /// panel and is ordered with it. First the panel makes room for it, or goes back.
    func updateMatchCard() {
        updateMatchCardMove()
        updateMatchCardRoom()
        guard let target = matchCardFrame, isVisible, isPresented, slide == nil else {
            hideMatchCard()
            return
        }
        let card = matchCardWindow ?? MatchCardWindow(session: session, preferences: contentPreferences)
        matchCardWindow = card
        card.appearance = effectiveAppearance
        card.level = level
        if card.frame != target {
            card.setFrame(target, display: true)
            card.invalidateShadow()
        }
        if card.parent == nil { addChildWindow(card, ordered: .above) }
        if !card.isVisible { card.orderFront(nil) }
    }

    /// Makes room below the panel for the match card, or goes back once it is gone for good. The
    /// card always opens downward (the owner's direction, 2026-11-27).
    ///
    /// - It moves when a card shows with less room below than its minimum, two rows and a part
    ///   (`MatchCard.minimumReach`). It makes room for that minimum of the longest list,
    ///   `MatchCard.roomMade`, so the card keeps its room as matches come and go while the owner
    ///   types, and the panel moves once. Where the panel is by `MatchListRoom`: a centered panel
    ///   moves up, and a slide over panel's bottom edge rises.
    /// - It goes back when the field is empty, as after sending or clearing it, and at once when
    ///   the panel hides or changes layout. Until then it stays, even while no card shows, so it
    ///   does not move up and down as the owner types.
    /// - A centered panel goes back to the frame it had, which is the one kept: the autosave is
    ///   set aside while it is moved. If the owner moves or resizes it in the meantime, where they
    ///   leave it is the panel's place, and it does not move for the card again until the field is
    ///   empty. A slide over panel goes back to the screen's full height, at any width the owner
    ///   gave it in the meantime.
    private func updateMatchCardMove() {
        guard !isPlacing else { return }
        if matchCardMove != nil || matchCardMoveIsHeld {
            guard !isPresented || session.draft.isEmpty else { return }
            matchCardMoveIsHeld = false
            settleMatchCardMove(animated: isPresented)
            return
        }
        guard isPresented, slide == nil, matchCardMotion == nil,
              session.suggestionList.previewRoomBelow == nil, let visible = currentScreen()?.visible else { return }
        let rows = min(session.matchCardRows.count, MatchCard.visibleLimit)
        let glass = glassFrameInPlace
        guard rows > 0, MatchCard.roomBelow(panel: glass, visible: visible) < MatchCard.minimumReach(rows: rows) else { return }
        let pinned = placement.preset.slideOverEdge != nil
        let target = MatchCard.frameMakingRoom(panel: glass, visible: visible, slideOver: pinned)
        guard target != glass else { return }
        // The window's frame, with any strip beside the glass kept.
        var window = frame
        window.origin.y += target.minY - glass.minY
        window.size.height += target.height - glass.height
        matchCardMove = MatchCardMove(
            restingFrame: frame, movedGlass: target, isPinned: pinned, contentMinSize: contentMinSize,
            contentMaxSize: contentMaxSize)
        suspendFrameAutosave()
        if pinned {
            // Slide over holds the window at the full height while the owner resizes its free
            // edge. While shortened, it holds it at the shorter one.
            contentMinSize = NSSize(width: contentMinSize.width, height: window.height)
            contentMaxSize = NSSize(width: contentMaxSize.width, height: window.height)
        }
        moveForMatchCard(to: window, animated: true)
    }

    /// Goes back from a move for the match card: a centered panel to the frame it had, a slide
    /// over panel to the screen's full height.
    private func settleMatchCardMove(animated: Bool) {
        guard let move = matchCardMove else { return }
        var target = move.restingFrame
        if move.isPinned {
            contentMinSize = move.contentMinSize
            contentMaxSize = move.contentMaxSize
            // At the width the owner may have given it since.
            target = frame
            target.size.height = frame.maxY - move.restingFrame.minY
            target.origin.y = move.restingFrame.minY
        }
        matchCardMove = nil
        moveForMatchCard(to: target, animated: animated)
    }

    /// Drops a move for the match card where the panel is: the owner moved it, or it is being put
    /// somewhere else.
    private func forgetMatchCardMove(restoringContentSize: Bool) {
        stopMatchCardMotion()
        guard let move = matchCardMove else { return }
        matchCardMove = nil
        if restoringContentSize, move.isPinned {
            contentMinSize = move.contentMinSize
            contentMaxSize = move.contentMaxSize
        }
        resumeFrameAutosave()
    }

    /// The owner moved or resized the panel. While it is moved for the match card, or a card
    /// shows, where they leave it is theirs: a centered panel's move is dropped and the frame
    /// saved where it is, and the panel does not move for the card again until the field is
    /// empty. A slide over panel keeps its raised bottom edge while the owner resizes its free
    /// edge, and drops it once they drag it out of slide over.
    private func ownerMovedWithMatchCard() {
        guard matchCardMove != nil || session.showsMatchCard else { return }
        if !session.draft.isEmpty { matchCardMoveIsHeld = true }
        guard let move = matchCardMove else { return }
        if move.isPinned, let edge = placement.preset.slideOverEdge, let visible = currentScreen()?.visible,
           PanelGeometry.isInSlideOver(panelFrame, at: edge, in: visible)
        {
            return
        }
        forgetMatchCardMove(restoringContentSize: true)
    }

    /// Puts the window at a frame for the match card or back from it: on the way there with a
    /// slide's motion when the panel is on screen, and at once with Reduce Motion, while hidden,
    /// and in a render.
    private func moveForMatchCard(to target: CGRect, animated: Bool) {
        stopMatchCardMotion()
        guard animated, isOrderedIn, !reduceMotion(), !PreviewRender.isRendering, frame != target else {
            setFrameForMatchCard(target)
            resumeFrameAutosave()
            return
        }
        matchCardMotion = MatchListRoom.Motion(from: frame, to: target)
        guard drivesSlidesWithTheDisplay else { return }
        let link = displayLink(target: self, selector: #selector(matchCardMotionFrame(_:)))
        link.add(to: .main, forMode: .common)
        matchCardDisplayLink = link
    }

    @objc private func matchCardMotionFrame(_ link: CADisplayLink) {
        let now = link.timestamp
        let elapsed = lastMatchCardFrameTime.map { now - $0 } ?? 0
        lastMatchCardFrameTime = now
        advanceMatchCardMotion(by: min(elapsed, 0.05))
    }

    /// Moves the panel on by this much time on its way for the match card, and finishes there.
    func advanceMatchCardMotion(by seconds: TimeInterval) {
        guard var motion = matchCardMotion else { return }
        motion.advance(by: seconds / max(slideTimeScale, 0.01))
        matchCardMotion = motion
        setFrameForMatchCard(motion.frame)
        guard motion.isFinished else { return }
        stopMatchCardMotion()
        resumeFrameAutosave()
        updateMatchCard()
    }

    private func stopMatchCardMotion() {
        matchCardDisplayLink?.invalidate()
        matchCardDisplayLink = nil
        lastMatchCardFrameTime = nil
        matchCardMotion = nil
    }

    private func setFrameForMatchCard(_ target: CGRect) {
        guard frame != target else { return }
        isPlacing = true
        setFrame(target, display: true)
        isPlacing = false
        layoutHost(offset: 0)
        updatePlacementFrames()
        placeInspector()
        updateMatchCard()
    }

    /// For a render: the part of the match card below the panel, sized and placed under the
    /// pill as `updateMatchCard` places it, but never ordered in. Nil when the card does not
    /// open downward. See `PreviewRender`.
    private func matchCardWindowForRender() -> NSWindow? {
        updateMatchCardRoom()
        guard let target = matchCardFrame else { return nil }
        let card = matchCardWindow ?? MatchCardWindow(session: session, preferences: contentPreferences)
        matchCardWindow = card
        card.appearance = effectiveAppearance
        card.setFrame(target, display: false)
        return card
    }

    private func hideMatchCard() {
        guard let matchCardWindow else { return }
        if matchCardWindow.parent != nil { removeChildWindow(matchCardWindow) }
        if matchCardWindow.isVisible { matchCardWindow.orderOut(nil) }
    }

    // MARK: - The inspector

    /// Shows the inspector beside the panel while it has a call and the panel is up, and hides
    /// it otherwise. It is a child window, so AppKit orders it with the panel.
    func updateInspector() {
        guard inspector.isOpen, isVisible else {
            hideInspectorWindow()
            return
        }
        placeInspector()
        inspectorWindow.level = level
        if inspectorWindow.parent == nil {
            addChildWindow(inspectorWindow, ordered: .above)
        }
        if !inspectorWindow.isVisible {
            inspectorWindow.orderFront(nil)
        }
    }

    private func hideInspectorWindow() {
        guard let inspectorWindow else { return }
        if inspectorWindow.isKeyWindow, isVisible { makeKey() }
        if inspectorWindow.parent != nil { removeChildWindow(inspectorWindow) }
        inspectorWindow.orderOut(nil)
    }

    /// Where the inspector goes when the panel is in place, or nil when it is closed.
    private func restingInspectorPlacement(in visible: CGRect) -> InspectorPlacement? {
        guard let inspectorWindow, inspector.isOpen else { return nil }
        return PanelGeometry.inspectorPlacement(
            panel: panelFrame, freeSide: placement.freeSide, width: inspectorWindow.preferredWidth, in: visible)
    }

    /// Beside the panel on its free side, at the panel's height: the inward side in slide
    /// over. See `PanelGeometry.inspectorPlacement`. While the panel slides, the inspector
    /// moves with its glass as one unit, takes its opacity, and is cut off at the same screen
    /// edge, so it never shows on a display beside this one.
    func placeInspector() {
        guard let inspectorWindow, let visible = currentScreen()?.visible,
              let placement = restingInspectorPlacement(in: visible) else { return }
        if inspector.side != placement.side { inspector.side = placement.side }
        if let slide, let edge = self.placement.preset.slideOverEdge {
            let offset = PanelGeometry.slideOffset(
                panel: panelFrame, companion: placement.frame, edge: edge, in: visible, travel: slide.travel)
            inspectorWindow.place(placement.frame.offsetBy(dx: offset, dy: 0), clip: visible)
            inspectorWindow.alphaValue = slide.alpha
        } else {
            inspectorWindow.place(placement.frame)
        }
    }

    /// The screen that holds most of the panel, or the one with the mouse when none does.
    private func currentScreen() -> Screen? {
        let screens = screens()
        if let index = PanelGeometry.screenIndex(for: panelFrame, among: screens.map(\.frame)) {
            return screens[index]
        }
        return mouseScreen(screens)
    }

    private func mouseScreen(_ screens: [Screen]) -> Screen? {
        PanelGeometry.screenIndex(containing: mouseLocation(), among: screens.map(\.frame)).map { screens[$0] } ?? screens.first
    }

    /// False when the saved frame is on a display that is no longer connected.
    private var isReachable: Bool {
        PanelGeometry.isReachable(panelFrame, on: screens().map(\.visible))
    }

    /// The default place on the screen that has the mouse. The incognito window goes beside
    /// the main panel instead, on the main panel's screen, when the main panel has a place.
    private func placeOnActiveScreen(size: CGSize? = nil) {
        let screens = screens()
        let size = size ?? panelFrame.size
        // A chat window opening for the first time steps down and right from the one it follows.
        if !hasBeenPlaced, let previous = cascadesFrom?(),
           let index = PanelGeometry.screenIndex(for: previous, among: screens.map(\.frame))
        {
            place(PanelGeometry.cascadedFrame(size: size, after: previous, in: screens[index].visible))
            return
        }
        if role == .incognito, let main = mainPanelFrame(),
           let index = PanelGeometry.screenIndex(for: main, among: screens.map(\.frame))
        {
            place(PanelGeometry.besideFrame(size: size, beside: main, in: screens[index].visible))
            return
        }
        guard let visible = mouseScreen(screens)?.visible else { return }
        place(PanelGeometry.defaultFrame(size: size, in: visible))
    }

    /// Where the panel is when it has been placed, for a window that opens beside it.
    var placedFrame: CGRect? { hasBeenPlaced ? panelFrame : nil }

    /// For an agent's chat window that has never been placed: the frame of the one it follows,
    /// so it opens cascaded from it. Nil places it as the main panel would be.
    var cascadesFrom: (() -> CGRect?)?

    // MARK: - Layering

    /// What decides the panel's layer now. See `PanelLayering`.
    var layeringState: PanelLayeringState {
        if let window = ownWindowInFrontWindow, !window.isVisible {
            ownWindowInFront.windowClosed(ObjectIdentifier(window))
            ownWindowInFrontWindow = nil
        }
        if ownWindowInFrontWindow == nil, let id = ownWindowInFront.window {
            ownWindowInFront.windowClosed(id)
        }
        return PanelLayeringState(
            hasFocus: hasFocus(self), keepsOnTop: keepOnTop.isOn || floatsWithoutFocus,
            ownWindowInFront: ownWindowInFront.window != nil)
    }

    /// Puts the panel, and its inspector with it, in the layer its state calls for. When it
    /// drops to the ordinary windows it goes below the window that took focus from it, since
    /// a change of level alone would leave it in front of that window.
    func updateLayering() {
        layeringUpdateIsScheduled = false
        let state = layeringState
        let old = layer
        let new = PanelLayering.layer(for: state)
        applyLayer(new)
        guard isVisible, let lowering = PanelLayering.lowering(
            from: old, to: new, ownWindowInFront: state.ownWindowInFront,
            anotherApplicationIsFrontmost: anotherApplicationHasFocus())
        else { return }
        switch lowering {
        case .belowOwnWindow:
            if let window = ownWindowInFrontWindow { orderBelow(self, window.windowNumber) }
        case .belowFrontmostApplication:
            if let number = frontmostApplicationWindow() { orderBelow(self, number) }
        case .inPlace:
            break
        }
    }

    /// Focus moves in steps, such as from the panel to its inspector, and the window that
    /// takes focus may be ordered front just after. The layer is worked out once things settle,
    /// on the next turn of the run loop.
    func scheduleLayeringUpdate() {
        guard !layeringUpdateIsScheduled else { return }
        layeringUpdateIsScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.updateLayering() }
        }
    }

    /// Raises the panel at once for a summon, before it has focus, so it is ordered in on top.
    private func raiseForFocus() {
        ownWindowInFront.panelTookFocus()
        ownWindowInFrontWindow = nil
        applyLayer(.floating)
    }

    private func applyLayer(_ new: PanelLayer) {
        layer = new
        let level: NSWindow.Level = new == .floating ? .floating : .normal
        if self.level != level { self.level = level }
        if let inspectorWindow, inspectorWindow.level != level { inspectorWindow.level = level }
        if let matchCardWindow, matchCardWindow.level != level { matchCardWindow.level = level }
        if placement.keepsOnTop != keepOnTop.isOn { placement.keepsOnTop = keepOnTop.isOn }
    }

    /// Whether a window is part of a summoned panel: a panel or an inspector, this one's or
    /// the other window's. Focus moving between them is not the app's own window in front.
    private static func isPartOfAPanel(_ window: NSWindow) -> Bool {
        window is SummonPanel || window is ToolInspectorWindow
    }

    @objc private func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === self || window === inspectorWindow {
            ownWindowInFront.panelTookFocus()
            ownWindowInFrontWindow = nil
            session.windowAttended()
        } else if !Self.isPartOfAPanel(window) {
            // Settings, a sheet on it, an alert, or a file panel.
            ownWindowInFront.ownWindowTookFocus(ObjectIdentifier(window))
            ownWindowInFrontWindow = window
        }
        scheduleLayeringUpdate()
    }

    @objc private func windowDidResignKey(_ notification: Notification) {
        scheduleLayeringUpdate()
    }

    @objc private func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window !== self else { return }
        ownWindowInFront.windowClosed(ObjectIdentifier(window))
        if ownWindowInFrontWindow === window { ownWindowInFrontWindow = nil }
        scheduleLayeringUpdate()
    }

    @objc private func keepOnTopDidChange() {
        updateLayering()
    }

    /// The front ordinary window of the frontmost app, from the window server's list, which
    /// is front to back. It reports window numbers, layers, and owners without Screen
    /// Recording permission.
    static func frontWindowOfFrontmostApplication() -> Int? {
        guard let application = NSWorkspace.shared.frontmostApplication,
              application.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return nil }
        let window = list.first { info in
            (info[kCGWindowOwnerPID as String] as? Int32) == application.processIdentifier
                && (info[kCGWindowLayer as String] as? Int) == 0
                && ((info[kCGWindowAlpha as String] as? Double) ?? 1) > 0
        }
        return window?[kCGWindowNumber as String] as? Int
    }
}

/// The window's content view. It draws nothing, and it cuts the glass off at its bounds while
/// the glass slides, which in slide over is the edge of the screen.
final class SlideContainerView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = .clear
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The strip beside the glass in slide over is not part of the panel. A click there goes
    /// to whatever is behind it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}
