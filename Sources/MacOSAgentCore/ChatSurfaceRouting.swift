import Foundation

// The chat surface, where every agent's chat shows: one surface that shows one
// agent's chat at a time, in one of two shapes. See `planning/menu-bar-popover.md`.

/// The two shapes of the chat surface.
public enum ChatSurfaceShape: String, Sendable, Equatable, CaseIterable {
    /// A popover under the menu bar icon.
    case docked
    /// An ordinary window.
    case brokenOut

    /// The other shape: what the header's button and dragging the popover away change to.
    public var toggled: ChatSurfaceShape { self == .docked ? .brokenOut : .docked }
}

/// The surface as a request finds it.
public struct ChatSurfaceState: Equatable, Sendable {
    public var shape: ChatSurfaceShape
    /// On screen now: the popover open, or the window ordered in.
    public var isShown: Bool
    /// Has keyboard focus. Only the window reads it: a popover closes when focus leaves it.
    public var hasFocus: Bool
    /// The agent it shows, or showed last. Nil before it has shown any.
    public var agentID: String?

    public init(shape: ChatSurfaceShape, isShown: Bool, hasFocus: Bool = false, agentID: String? = nil) {
        self.shape = shape
        self.isShown = isShown
        self.hasFocus = hasFocus
        self.agentID = agentID
    }
}

/// What asked to show an agent's chat.
public enum ChatSurfaceRequest: Equatable, Sendable {
    /// A click on the menu bar icon.
    case menuBarIcon
    /// An agent's own shortcut.
    case agentShortcut(String)
    /// An agent's row in the menu bar menu or the launcher, or a request sent to the agent from
    /// the launcher. These never hide the surface.
    case show(String)
}

/// What the surface does about a request.
public enum ChatSurfaceAction: Equatable, Sendable {
    /// Shows the surface on this agent with its field ready, in the shape it has: opens the
    /// popover, or brings the window to the Space in front with focus. Already shown on
    /// another agent, it changes to this one.
    case show(agentID: String)
    /// Closes the popover, or orders the window out. A window ordered out stays broken out,
    /// and the next request brings it back.
    case hide
    /// There is no agent to show, so the menu bar icon shows the launcher, as it does today.
    case showLauncher
}

/// The rule for what a request to show an agent's chat does, given the surface's shape,
/// whether it is shown, and which agent it shows. It has no window in it, so it is tested
/// here. The app's `ChatSurfaceController` carries the action out.
public enum ChatSurfaceRouting {
    /// The agent the menu bar icon shows: the one the surface showed last while it is still an
    /// agent, otherwise the default agent, otherwise the first. Nil with no agents.
    public static func agentForMenuBarIcon(lastShown: String?, agents: [String], defaultAgentID: String?) -> String? {
        if let lastShown, agents.contains(lastShown) { return lastShown }
        if let defaultAgentID, agents.contains(defaultAgentID) { return defaultAgentID }
        return agents.first
    }

    /// What `request` does to a surface in `state`, with these agents in the roster. Nil when
    /// it does nothing, such as a shortcut for an agent that is gone.
    ///
    /// - The menu bar icon opens the popover and a second click closes it. Broken out, it
    ///   brings the window to the Space in front, and with the window already in front and
    ///   focused, it orders the window out.
    /// - An agent's shortcut shows that agent's chat, changing agents when the surface shows
    ///   another. Pressed while the surface shows that agent, it hides it: the popover closes,
    ///   and the window, unless it is behind another app's, is ordered out.
    /// - A menu or launcher row, and a send, always show the agent.
    public static func action(
        for request: ChatSurfaceRequest, given state: ChatSurfaceState, agents: [String], defaultAgentID: String?
    ) -> ChatSurfaceAction? {
        switch request {
        case .menuBarIcon:
            guard let agent = agentForMenuBarIcon(lastShown: state.agentID, agents: agents, defaultAgentID: defaultAgentID)
            else { return state.isShown ? .hide : .showLauncher }
            return toggled(state, agent: agent)
        case .agentShortcut(let id):
            guard agents.contains(id) else { return nil }
            guard state.isShown, state.agentID == id else { return .show(agentID: id) }
            return toggled(state, agent: id)
        case .show(let id):
            guard agents.contains(id) else { return nil }
            return .show(agentID: id)
        }
    }

    /// Hides a shown surface, or shows a hidden one. A window that is shown behind another
    /// app's is brought forward instead.
    private static func toggled(_ state: ChatSurfaceState, agent: String) -> ChatSurfaceAction {
        guard state.isShown else { return .show(agentID: agent) }
        switch state.shape {
        case .docked: return .hide
        case .brokenOut: return state.hasFocus ? .hide : .show(agentID: agent)
        }
    }
}

/// What the surface keeps across launches: its shape, the agent it showed last, the popover's
/// size, and Keep on Top for the broken-out window. Kept in the app's preferences. The
/// window's size and place are kept by the window itself.
public struct ChatSurfaceMemory {
    public static let shapeKey = "ChatSurfaceShape"
    public static let agentKey = "ChatSurfaceAgent"
    public static let popoverSizeKey = "ChatSurfacePopoverSize"
    /// Its own key. The themed panel's `SummonPanelKeepsOnTop`, which went with that panel, is
    /// left in the preferences unread.
    public static let keepsOnTopKey = "ChatSurfaceKeepsOnTop"

    private let defaults: UserDefaults?

    /// - Parameter defaults: Where to keep it. Nil keeps nothing, as for a preview or a test.
    public init(defaults: UserDefaults?) {
        self.defaults = defaults
    }

    /// The shape the surface had, docked on a first launch.
    public var shape: ChatSurfaceShape {
        get { defaults?.string(forKey: Self.shapeKey).flatMap(ChatSurfaceShape.init(rawValue:)) ?? .docked }
        nonmutating set { defaults?.set(newValue.rawValue, forKey: Self.shapeKey) }
    }

    /// The popover's size as the owner left it, standard on a first launch. Kept as it was
    /// resized, and clamped to the screen where it is shown.
    public var popoverSize: CGSize {
        get {
            guard let values = defaults?.array(forKey: Self.popoverSizeKey) as? [Double], values.count == 2,
                  values.allSatisfy({ $0.isFinite && $0 > 0 })
            else { return ChatSurfaceSize.standard }
            return CGSize(width: values[0], height: values[1])
        }
        nonmutating set { defaults?.set([Double(newValue.width), Double(newValue.height)], forKey: Self.popoverSizeKey) }
    }

    /// The agent the surface showed last, by id.
    public var agentID: String? {
        get { defaults?.string(forKey: Self.agentKey) }
        nonmutating set { defaults?.set(newValue, forKey: Self.agentKey) }
    }

    /// Keep on Top for the broken-out window. Off on a first launch.
    public var keepsOnTop: Bool {
        get { defaults?.bool(forKey: Self.keepsOnTopKey) ?? false }
        nonmutating set { defaults?.set(newValue, forKey: Self.keepsOnTopKey) }
    }
}

/// The broken-out window's level. Keep on Top is offered only in that shape: a popover is
/// above everything while it is open and closes on a click outside it, so it has nothing to
/// keep.
public enum ChatSurfaceWindowLevel: Equatable, Sendable {
    /// An ordinary window, which other apps' windows cover.
    case normal
    /// Above other apps' windows, with or without the focus, and whether the app is active or
    /// not.
    case floating

    /// Whether the header's menu offers Keep on Top in this shape.
    public static func offersKeepOnTop(in shape: ChatSurfaceShape) -> Bool { shape == .brokenOut }

    /// With Keep on Top on, the window floats, except while another of the app's own windows
    /// has the focus, such as Settings or an About window, which it would otherwise cover. It
    /// floats again when the focus goes back to it or to another app.
    public static func level(keepsOnTop: Bool, anotherAppWindowHasFocus: Bool) -> ChatSurfaceWindowLevel {
        keepsOnTop && !anotherAppWindowHasFocus ? .floating : .normal
    }
}
