import Foundation

/// A habit from terminal coding agents, such as Claude Code, pi, and Codex, that the panel's text
/// field can follow. Each is a switch in Settings, Behaviors, kept in the app's preferences.
/// The incognito window reads them and never writes them: they say only how keys behave, so
/// they are not a trace.
public enum HarnessBehavior: String, CaseIterable, Sendable, Identifiable {
    /// Up Arrow on the field's first line recalls the owner's earlier messages, and Down Arrow
    /// on its last line comes forward again. See `MessageRecall`.
    case recallEarlierMessages
    /// Control-C stops the running task, or with none running clears the field.
    case controlCStopsOrClears
    /// Delete twice in quick succession in an empty field does what `/new` does. See `DoubleDelete`.
    case doubleDeleteStartsNewEpisode

    public var id: String { rawValue }

    public var key: String {
        switch self {
        case .recallEarlierMessages: "BehaviorUpArrowRecallsMessages"
        case .controlCStopsOrClears: "BehaviorControlCStopsOrClears"
        case .doubleDeleteStartsNewEpisode: "BehaviorDoubleDeleteStartsNewEpisode"
        }
    }

    public var defaultValue: Bool {
        switch self {
        case .recallEarlierMessages: true
        case .controlCStopsOrClears: false
        case .doubleDeleteStartsNewEpisode: true
        }
    }

    public func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) == nil ? defaultValue : defaults.bool(forKey: key)
    }

    public func set(_ on: Bool, _ defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: key)
    }
}

/// A feature being tried, behind a switch in Settings, Experiments. Every experiment is off
/// until the owner turns it on, and may change or go. Kept in the app's preferences.
public enum Experiment: String, CaseIterable, Hashable, Sendable, Identifiable {
    /// A click on the menu bar icon opens an agent's chat in a popover under the icon, on the
    /// Space in front, drawn with system styling and not the theme. It breaks out into an
    /// ordinary window and docks back. Everything that showed an agent's chat window shows it
    /// instead. Read at each click, shortcut, and send, so it takes effect now. See
    /// `ChatSurfaceRouting` and `planning/menu-bar-popover.md`.
    //
    // The raw value is the key's name. The keys of earlier experiments,
    // `ExperimentLauncherWithStackedPanels` and `ExperimentNamedAgents`, graduated on
    // 2026-12-08, are left in the owner's preferences and never read.
    case chatInMenuBarPopover
    /// The chat surface's field completes an app's name as it is typed, and Return opens the
    /// app without asking the agent. Only on the chat surface, so only with
    /// `chatInMenuBarPopover` on too. See `ChatFieldAppCompletion`.
    case openAppsFromChatField

    public var id: String { rawValue }

    /// The switch's title in Settings, Experiments.
    public var title: String {
        switch self {
        case .chatInMenuBarPopover: "Chat in a menu bar popover"
        case .openAppsFromChatField: "Open apps from the chat's field"
        }
    }

    /// When a change to the switch takes effect, in a sentence. An experiment that changes the
    /// tool list or the instructions would be read at launch, since both stay fixed for a run,
    /// and would say so here.
    public var whenAChangeTakesEffect: String {
        switch self {
        case .chatInMenuBarPopover: "Now."
        case .openAppsFromChatField: "Now."
        }
    }

    /// Every experiment is off until the owner turns it on.
    public var defaultValue: Bool { false }

    public var key: String {
        switch self {
        case .chatInMenuBarPopover: "ExperimentChatInMenuBarPopover"
        case .openAppsFromChatField: "ExperimentOpenAppsFromChatField"
        }
    }

    public func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) == nil ? defaultValue : defaults.bool(forKey: key)
    }

    public func set(_ on: Bool, _ defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: key)
    }
}
