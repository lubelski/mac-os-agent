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
    /// Return while a task runs queues the message, and the queue is sent one message per turn
    /// when the task finishes. See `MessageQueue`.
    case queueMessagesWhileRunning
    /// The instant action and the slash commands are offered in the text field itself, with a
    /// footer under it that says what the keys do, and Down Arrow grows the footer into a short
    /// list of matches. The row above the field is not shown. See `InputFooter`.
    case suggestionsInFieldAndFooter
    /// Tools from MCP servers listed in `mcp-servers.json`, and the MCP Servers section in
    /// Settings. A change takes effect in the tool list at the next launch. See `MCPServerPool`.
    case mcpServers
    /// The panel's frame redrawn as bar, conversation, band: a title bar with the model's name,
    /// "MacOS Agent", and the menu, and a band at the bottom holding the text field as a pill
    /// with the app's logo as its mark, and a status line under it. It uses the suggestions
    /// experiment's gray completion and status line whether or not that switch is on. See
    /// `PanelFrame`.
    case panelWithBarsAndInputPill
    /// `run_script`, a tool that runs JavaScript calling the agent's other tools, at the end of
    /// the tool list. Read at launch, since it changes the tool list. See `RunScriptTool`.
    case scripts
    /// Models served by Ollama on this Mac join the model pickers, and choosing one sends the
    /// agent's requests to it instead of OpenAI. See `Ollama`.
    case localModelsThroughOllama
    /// `find_tools` and `use_tool` at the end of the built-in tools, with the settings group
    /// behind them: `read_settings` and `change_settings`, for the app's MCP servers and
    /// experiments. Read at launch, since it changes the tool list and the instructions. See
    /// `OnDemandToolGroup` and `SettingsToolGroup`.
    case settingsTools
    /// A first press of the main button on the panel or the incognito window while it is on
    /// screen without focus gives it focus and then does what was clicked, anywhere on it: a
    /// link in a reply, a button, a tool row, the field, the top bar's controls. Off, the first
    /// click only gives it focus, except on the top bar's drag area. Takes effect now. See
    /// `SummonPanel.sendEvent`.
    case firstClickActsOnPanel
    /// Settings is one pane stack for the whole window: the section list is its base pane, the
    /// chosen section slides over it, and a section's own panes continue the same stack. Off,
    /// the section list is a fixed sidebar beside the section. Takes effect now. See
    /// `SettingsPaneStack`.
    case settingsAsOneStackOfPanes
    /// The summon shortcut shows a launcher instead of the panel: a fixed bar with the text
    /// field, the instant matches in a panel under it, and each deeper level, such as an app's
    /// actions and then its windows, a panel that slides in from the right over the one before.
    /// A request typed in it goes to the agent in the panel, which holds the one conversation.
    /// The menu bar icon still shows the panel. Read at each press of the shortcut, so it takes
    /// effect now. See `LauncherNavigation` and `planning/launcher-with-stacked-panels.md`.
    case launcherWithStackedPanels

    public var id: String { rawValue }

    /// The switch's title in Settings, Experiments.
    public var title: String {
        switch self {
        case .queueMessagesWhileRunning: "Queue messages while a task runs"
        case .suggestionsInFieldAndFooter: "Suggestions in the field and a footer"
        case .mcpServers: "MCP servers"
        case .panelWithBarsAndInputPill: "Panel with bars and an input pill"
        case .scripts: "Scripts that call tools"
        case .localModelsThroughOllama: "Local models through Ollama"
        case .settingsTools: "Settings the agent can change"
        case .firstClickActsOnPanel: "First click acts on the panel"
        case .settingsAsOneStackOfPanes: "Settings as One Stack of Panes"
        case .launcherWithStackedPanels: "Launcher with a bar and stacked panels"
        }
    }

    /// When a change to the switch takes effect, in a sentence. An experiment that changes the
    /// tool list or the instructions is read at launch, since both stay fixed for a run.
    public var whenAChangeTakesEffect: String {
        switch self {
        case .queueMessagesWhileRunning, .suggestionsInFieldAndFooter, .localModelsThroughOllama, .firstClickActsOnPanel,
             .settingsAsOneStackOfPanes, .launcherWithStackedPanels:
            "Now."
        case .mcpServers:
            "The servers start or stop now. Their tools join or leave the tool list at the next launch."
        case .panelWithBarsAndInputPill:
            "The panel's look changes now. set_links and its rule in the instructions come or go at the next launch."
        case .scripts, .settingsTools:
            "At the next launch, since it changes the tool list."
        }
    }

    /// True when some of what the switch does is read only at launch, so this run keeps what
    /// the switch was then.
    public var isReadAtLaunch: Bool {
        switch self {
        case .queueMessagesWhileRunning, .suggestionsInFieldAndFooter, .localModelsThroughOllama, .firstClickActsOnPanel,
             .settingsAsOneStackOfPanes, .launcherWithStackedPanels: false
        case .mcpServers, .panelWithBarsAndInputPill, .scripts, .settingsTools: true
        }
    }

    /// Every experiment is off until the owner turns it on.
    public var defaultValue: Bool { false }

    public var key: String {
        switch self {
        case .queueMessagesWhileRunning: "ExperimentQueueMessagesWhileRunning"
        case .suggestionsInFieldAndFooter: "ExperimentSuggestionsInFieldAndFooter"
        case .mcpServers: "ExperimentMCPServers"
        case .panelWithBarsAndInputPill: "ExperimentPanelWithBarsAndInputPill"
        case .scripts: "ExperimentScripts"
        case .localModelsThroughOllama: "ExperimentLocalModelsThroughOllama"
        case .settingsTools: "ExperimentSettingsTools"
        case .firstClickActsOnPanel: "ExperimentFirstClickActsOnPanel"
        case .settingsAsOneStackOfPanes: "ExperimentSettingsAsOneStackOfPanes"
        case .launcherWithStackedPanels: "ExperimentLauncherWithStackedPanels"
        }
    }

    public func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) == nil ? defaultValue : defaults.bool(forKey: key)
    }

    public func set(_ on: Bool, _ defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: key)
    }
}
