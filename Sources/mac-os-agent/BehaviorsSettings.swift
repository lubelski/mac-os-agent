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
                    Text(SettingsSearchEntry.Behaviors.recallEarlierMessages.label)
                    Text("Up Arrow on the field's first line puts your previous message in it, and each press goes further back. Down Arrow on the last line comes forward, then brings back what you were typing.")
                }
                .settingsSearchMark(SettingsSearchEntry.Behaviors.recallEarlierMessages)
                Toggle(isOn: $controlCStopsOrClears) {
                    Text(SettingsSearchEntry.Behaviors.controlCStopsOrClears.label)
                    Text("Control-C stops the running task, as Command-Period does. With no task running, it clears the field. Command-C still copies.")
                }
                .settingsSearchMark(SettingsSearchEntry.Behaviors.controlCStopsOrClears)
                Toggle(isOn: $doubleDeleteStartsNewEpisode) {
                    Text(SettingsSearchEntry.Behaviors.doubleDeleteStartsNewEpisode.label)
                    Text("Pressing Delete twice quickly in an empty field does what /new does: a new episode, or in the incognito window a cleared conversation. Holding Delete down does not.")
                }
                .settingsSearchMark(SettingsSearchEntry.Behaviors.doubleDeleteStartsNewEpisode)
            } header: {
                Text("Habits from terminal coding agents such as Claude Code, pi, and Codex.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .textCase(nil)
            }
            .settingsSearchGroup(SettingsSearchEntry.Behaviors.recallEarlierMessages)
        }
        .formStyle(.grouped)
    }
}

// MARK: - Experiments

/// Features being tried, each a switch, off until the owner turns it on. See `Experiment`.
/// With none being tried, it says so. A new experiment adds its switch to the list here.
struct ExperimentsSettingsView: View {
    @AppStorage(Experiment.chatInMenuBarPopover.key) private var chatInMenuBarPopover = false
    @AppStorage(Experiment.openAppsFromChatField.key) private var openAppsFromChatField = false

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
                Toggle(isOn: $chatInMenuBarPopover) {
                    Text(Experiment.chatInMenuBarPopover.title)
                    Text("A click on the menu bar icon opens an agent's chat in a popover under the icon, on whichever Space is in front, drawn in the system's own style instead of the theme. A button in its header, or dragging it away, breaks it out into a window, and the same button puts it back. Each agent's shortcut, the menu's agents, and requests from the launcher open it too. Takes effect now.")
                }
                .id(Experiment.chatInMenuBarPopover.rawValue)
                Toggle(isOn: $openAppsFromChatField) {
                    Text(Experiment.openAppsFromChatField.title)
                    Text("In the popover's chat, typing the start of an app's name, such as \"saf\", completes it in gray, and Return opens the app without asking the agent. Only a clear match on a short draft counts, never a sentence. Escape puts the completion away, so Return sends the text. Needs Chat in a menu bar popover. Takes effect now.")
                }
                .id(Experiment.openAppsFromChatField.rawValue)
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
