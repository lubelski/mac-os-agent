import MacOSAgentCore
import SwiftUI

// MARK: - Behaviors

/// Habits from terminal coding agents, each a switch with a line saying exactly what the keys
/// do. They apply in the main panel and the incognito window. See `HarnessBehavior`.
struct BehaviorsSettingsView: View {
    @AppStorage(HarnessBehavior.recallEarlierMessages.key)
    private var recallsMessages = HarnessBehavior.recallEarlierMessages.defaultValue
    @AppStorage(HarnessBehavior.controlCStopsOrClears.key)
    private var controlCStopsOrClears = HarnessBehavior.controlCStopsOrClears.defaultValue
    @AppStorage(HarnessBehavior.doubleDeleteStartsNewEpisode.key)
    private var doubleDeleteStartsNewEpisode = HarnessBehavior.doubleDeleteStartsNewEpisode.defaultValue

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $recallsMessages) {
                    Text("Up Arrow recalls earlier messages")
                    Text("Up Arrow on the field's first line puts your previous message in it, and each press goes further back. Down Arrow on the last line comes forward, then brings back what you were typing.")
                }
                Toggle(isOn: $controlCStopsOrClears) {
                    Text("Control-C stops or clears")
                    Text("Control-C stops the running task, as Command-Period does. With no task running, it clears the field. Command-C still copies.")
                }
                Toggle(isOn: $doubleDeleteStartsNewEpisode) {
                    Text("Delete twice starts a new episode")
                    Text("Pressing Delete twice quickly in an empty field does what /new does: a new episode, or in the incognito window a cleared conversation. Holding Delete down does not.")
                }
            } header: {
                Text("Habits from terminal coding agents such as Claude Code, pi, and Codex.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .textCase(nil)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Experiments

/// Features being tried, each a switch, off until the owner turns it on. See `Experiment`.
struct ExperimentsSettingsView: View {
    @AppStorage(Experiment.launcherWithStackedPanels.key) private var launcher = false
    @AppStorage(Experiment.namedAgents.key) private var namedAgents = false

    /// An experiment's key (`Experiment.rawValue`) to scroll to when the section appears, for
    /// `--preview-settings experiments --preview-item <key>`. Used by previews only.
    @MainActor static var previewScrollTarget: String?

    var body: some View {
        ScrollViewReader { proxy in
            form
                .task {
                    try? await Task.sleep(for: .milliseconds(100))
                    if let target = Self.previewScrollTarget { proxy.scrollTo(target, anchor: .top) }
                }
        }
    }

    private var form: some View {
        Form {
            Section {
                Toggle(isOn: $launcher) {
                    Text(Experiment.launcherWithStackedPanels.title)
                    Text("The summon shortcut shows a launcher instead of the panel: a bar with the text field, and the apps and quick actions it matches in a panel under it. Right Arrow on an app slides in what you can do with it, and its windows after that, each over the one before. Left Arrow or Escape goes back. A request goes to the agent in the panel. The menu bar icon still shows the panel. Listing another app's windows needs Accessibility access.")
                }
                .id(Experiment.launcherWithStackedPanels.rawValue)
                Toggle(isOn: $namedAgents) {
                    Text(Experiment.namedAgents.title)
                    Text("Each agent gets a chat window of its own, with its name and what it is for at the top, and ⓘ for what it is doing, its model, and its tools. A chat is only a chat: apps and quick actions are opened from the launcher, which this turns on too. A request typed there goes to the default agent's chat, and the menu bar icon shows that chat. The chats take effect at the next launch. Settings gets an Agents section at once, where agents are added, changed, and deleted, and each agent's instructions and memory move into its pane.")
                }
                .id(Experiment.namedAgents.rawValue)
            } header: {
                Text("Features being tried. They may change or go.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .textCase(nil)
            }
        }
        .formStyle(.grouped)
    }
}
