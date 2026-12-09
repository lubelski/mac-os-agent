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
public enum Experiment: CaseIterable, Hashable, Sendable, Identifiable {
    // No feature is being tried now. A new one is a case here, with its title, when a change
    // takes effect, and its key below, and the raw value its key's name, as
    // `launcherWithStackedPanels` and `namedAgents` were before they graduated (2026-12-08).
    // Their keys, `ExperimentLauncherWithStackedPanels` and `ExperimentNamedAgents`, are left in
    // the owner's preferences and never read.

    /// The name the agent's settings tools and previews know the experiment by.
    public var rawValue: String {
        switch self {}
    }

    public init?(rawValue: String) {
        guard let match = Self.named(rawValue) else { return nil }
        self = match
    }

    /// The experiment with this key's name, among every case there is.
    private static func named(_ rawValue: String) -> Experiment? {
        allCases.first { $0.rawValue == rawValue }
    }

    public var id: String { rawValue }

    /// The switch's title in Settings, Experiments.
    public var title: String {
        switch self {}
    }

    /// When a change to the switch takes effect, in a sentence. An experiment that changes the
    /// tool list or the instructions would be read at launch, since both stay fixed for a run,
    /// and would say so here.
    public var whenAChangeTakesEffect: String {
        switch self {}
    }

    /// Every experiment is off until the owner turns it on.
    public var defaultValue: Bool { false }

    public var key: String {
        switch self {}
    }

    public func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) == nil ? defaultValue : defaults.bool(forKey: key)
    }

    public func set(_ on: Bool, _ defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: key)
    }
}
