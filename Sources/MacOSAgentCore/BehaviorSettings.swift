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
public enum Experiment: String, CaseIterable, Sendable, Identifiable {
    /// The summon shortcut shows a launcher instead of the panel: a fixed bar with the text
    /// field, the instant matches in a panel under it, and each deeper level, such as an app's
    /// actions and then its windows, a panel that slides in from the right over the one before.
    /// A request typed in it goes to the agent in the panel, which holds the one conversation.
    /// The menu bar icon still shows the panel. Read at each press of the shortcut, so it takes
    /// effect now. See `LauncherNavigation` and `planning/launcher-with-stacked-panels.md`.
    case launcherWithStackedPanels
    /// Each agent in the roster gets a chat window of its own, with its name and subtitle in
    /// the title bar and ⓘ for an About window. Chats are only chats: no instant actions and no
    /// lines for apps opened or quick actions run, which start in the launcher. So it turns the
    /// launcher on too: the summon shortcut shows it, and a request typed there goes to the
    /// default agent's chat. Read at launch, since it decides which windows exist. Settings
    /// reads it live: an Agents section, in place of the top-level Instructions and Memory
    /// sections, which move into each agent's pane. See `planning/named-agents.md`.
    case namedAgents

    public var id: String { rawValue }

    /// The switch's title in Settings, Experiments.
    public var title: String {
        switch self {
        case .launcherWithStackedPanels: "Launcher with a bar and stacked panels"
        case .namedAgents: "Named agents"
        }
    }

    /// When a change to the switch takes effect, in a sentence. An experiment that changes the
    /// tool list or the instructions would be read at launch, since both stay fixed for a run,
    /// and would say so here.
    public var whenAChangeTakesEffect: String {
        switch self {
        case .launcherWithStackedPanels: "Now."
        case .namedAgents: "At the next launch."
        }
    }

    /// Every experiment is off until the owner turns it on.
    public var defaultValue: Bool { false }

    public var key: String {
        switch self {
        case .launcherWithStackedPanels: "ExperimentLauncherWithStackedPanels"
        case .namedAgents: "ExperimentNamedAgents"
        }
    }

    /// Whether the summon shortcut shows the launcher: its own switch, or Named agents, which
    /// reaches agents from the launcher.
    public static func launcherIsOn(_ defaults: UserDefaults = .standard) -> Bool {
        launcherWithStackedPanels.isOn(defaults) || namedAgents.isOn(defaults)
    }

    public func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) == nil ? defaultValue : defaults.bool(forKey: key)
    }

    public func set(_ on: Bool, _ defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: key)
    }
}
