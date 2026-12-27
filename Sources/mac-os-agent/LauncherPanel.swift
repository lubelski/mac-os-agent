import AppKit
import MacOSAgentCore
import SwiftUI

/// The launcher's window: one borderless panel the size of the whole stack, clear where no
/// piece is, so a level that opens never resizes or moves it. It takes keyboard focus without
/// bringing the app forward, as the panel does, and hides when it loses focus, on Escape at the
/// results, and once a row has done what it does.
///
/// Where it sits: the bar centered across the screen with the mouse, a fifth of the way down
/// its visible area, moved left or up just enough to keep the whole stack on that screen. See
/// `LauncherLayout.barTopLeft(in:)`.
///
/// Behind the launcher experiment. With it off the app never makes one.
@MainActor
final class LauncherPanel: ActiveAppearancePanel {
    let model: LauncherModel
    /// The visible areas of the screens and the mouse, so previews and tests can stand in their own.
    /// A screen as the launcher sees it: its whole frame, and the part the menu bar and the Dock
    /// leave free.
    struct Screen: Equatable {
        var frame: CGRect
        var visible: CGRect
    }

    var screens: () -> [Screen] = { NSScreen.screens.map { .init(frame: $0.frame, visible: $0.visibleFrame) } }
    var mouseLocation: () -> CGPoint = { NSEvent.mouseLocation }
    private(set) var isShown = false

    init(model: LauncherModel) {
        self.model = model
        let size = LauncherLayout.windowSize
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: true)
        isFloatingPanel = true
        level = .floating
        // Over a full screen app and on every Space, as the panel is.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        // Each piece draws its own shadow.
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        let host = NSHostingView(rootView: AnyView(LauncherView(model: model).themedWithoutSurface()))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        contentView = host
        setContentSize(size)
        model.close = { [weak self] in self?.hide() }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The summon shortcut with the experiment on: shows the launcher, or hides it when it is up.
    func toggle() {
        if isShown, isKeyWindow { hide() } else { show() }
    }

    /// Starts over and shows the launcher with the field ready.
    func show() {
        model.prepareToShow()
        place()
        // Draws the empty state before the window is ordered in, so no level is seen closing.
        contentView?.layoutSubtreeIfNeeded()
        isShown = true
        makeKeyAndOrderFront(nil)
    }

    /// Takes the launcher away and starts it over at once, while it is off screen, so the next
    /// show appears already empty.
    func hide() {
        if isShown {
            isShown = false
            orderOut(nil)
        }
        model.startOver()
    }

    /// Lays the launcher out on the screen with the mouse, for a show or a render.
    func place() {
        let screens = screens()
        let mouse = mouseLocation()
        guard let screen = screens.first(where: { $0.frame.contains(mouse) }) ?? screens.first else { return }
        setFrame(LauncherLayout.windowFrame(barTopLeft: LauncherLayout.barTopLeft(in: screen.visible)), display: false)
    }

    /// A click in another app, or a window of this one, takes focus: the launcher goes, as
    /// Spotlight does.
    override func resignKey() {
        super.resignKey()
        hide()
    }

    override func cancelOperation(_ sender: Any?) {
        model.escape()
    }

    /// Command and a digit runs that result, while only the results are open.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let characters = event.charactersIgnoringModifiers, let number = Int(characters),
           (1...9).contains(number), model.performResult(number)
        {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
