import Foundation

/// Whether the chat surface is on screen, in which shape, as the app's `ChatSurfaceController`
/// keeps it from its own calls and the popover's and the window's delegate calls. The controller
/// does not ask the `NSPopover` whether it is shown: a popover that is closing, or that was
/// dragged away into a window, can still say it is, and trusting that left a press of a shortcut
/// doing nothing and the popover unable to open again after a drag out and back.
///
/// It has no window in it, so the sequences between the shapes are tested here, with
/// `ChatSurfaceRouting` deciding each request as the app does.
public struct ChatSurfacePresence: Equatable, Sendable {
    /// A press of the mouse on the menu bar icon. AppKit numbers a mouse-down and the mouse-up
    /// that ends it alike, so the click that closed the popover is known again when its action
    /// arrives. Unnumbered when the press was seen only as the button held over the icon.
    public enum IconPress: Equatable, Sendable {
        case numbered(Int)
        case unnumbered
    }

    public private(set) var shape: ChatSurfaceShape
    /// The popover is open, from when it is asked to show until it starts to close.
    public private(set) var popoverIsOpen = false
    /// The window is ordered in, minimized or not, from when it is shown or a dragged popover
    /// becomes it until it is ordered out or closed.
    public private(set) var windowIsOpen = false
    /// The press on the menu bar icon that closed the popover, kept until that click's action
    /// reads it. A transient popover closes on the press, before the icon's action runs on the
    /// release, and that click must count as closing it, not as opening it again.
    private var closingIconPress: IconPress?

    public init(shape: ChatSurfaceShape) {
        self.shape = shape
    }

    // MARK: - Reading

    /// The surface as `request` finds it. For the menu bar icon, `click` is the number of the
    /// mouse event that sent it, and a popover that the same click's press closed counts as
    /// shown, once. No other request sees that press.
    public mutating func state(
        for request: ChatSurfaceRequest, click: Int? = nil, windowHasFocus: Bool = false, agentID: String?
    ) -> ChatSurfaceState {
        switch shape {
        case .docked:
            var shown = popoverIsOpen
            if request == .menuBarIcon {
                if let press = closingIconPress, Self.press(press, isClick: click) { shown = true }
                closingIconPress = nil
            }
            return ChatSurfaceState(shape: .docked, isShown: shown, hasFocus: true, agentID: agentID)
        case .brokenOut:
            return ChatSurfaceState(shape: .brokenOut, isShown: windowIsOpen, hasFocus: windowIsOpen && windowHasFocus, agentID: agentID)
        }
    }

    private static func press(_ press: IconPress, isClick click: Int?) -> Bool {
        switch press {
        case .numbered(let number): number == click
        case .unnumbered: true
        }
    }

    // MARK: - What happened

    /// The controller carried out `action`: showed the surface in its shape, or hid it.
    public mutating func record(_ action: ChatSurfaceAction) {
        switch action {
        case .show:
            switch shape {
            case .docked:
                popoverIsOpen = true
                closingIconPress = nil
            case .brokenOut:
                windowIsOpen = true
            }
        case .hide:
            switch shape {
            case .docked: popoverClosed()
            case .brokenOut: windowIsOpen = false
            }
        case .showLauncher:
            break
        }
    }

    /// The popover started to close, by the controller's call or on its own, as on a click
    /// outside it or Escape. `iconPress` is the press on the menu bar icon under way as it
    /// closed, if there was one.
    public mutating func popoverClosed(duringIconPress iconPress: IconPress? = nil) {
        if popoverIsOpen, let iconPress { closingIconPress = iconPress }
        popoverIsOpen = false
    }

    /// Broken out, by the header's button or by dragging the popover away. Either way the
    /// popover is gone, and its chat is in the window, which is ordered in.
    public mutating func brokeOut() {
        shape = .brokenOut
        popoverIsOpen = false
        closingIconPress = nil
        windowIsOpen = true
    }

    /// Docked again by the header's button in the window: the window is ordered out. The
    /// popover opens when the controller then shows the chat.
    public mutating func docked() {
        shape = .docked
        windowIsOpen = false
    }

    /// The window was closed with its close button, which docks the surface. The popover
    /// stays closed until the next request.
    public mutating func windowClosed() {
        shape = .docked
        windowIsOpen = false
        popoverIsOpen = false
    }

    /// Everything was put away, keeping the shape, as when the switch is turned off.
    public mutating func hidAll() {
        popoverIsOpen = false
        windowIsOpen = false
        closingIconPress = nil
    }
}
