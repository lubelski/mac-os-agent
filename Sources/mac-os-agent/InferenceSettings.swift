import AppKit
import MacOSAgentCore
import SwiftUI

// MARK: - Inference

/// What bears on the model: the ChatGPT account, where each agent's model is chosen, the
/// models Ollama serves on this Mac, and when a new episode starts, since that decides what the
/// model is sent.
struct InferenceSettingsView: View {
    typealias Entry = SettingsSearchEntry.Inference

    let account: ModelAccount
    let localModels: @Sendable () async -> [String]
    let openAgents: () -> Void
    /// Nil until the list has been read.
    @State private var ollamaModels: [String]?
    @AppStorage(EpisodeTimeoutSetting.key) private var episodeTimeout = EpisodeTimeoutSetting.defaultMinutes

    var body: some View {
        Form {
            Section {
                ChatGPTAccountRow(account: account)
                    .settingsSearchMark(Entry.account, Entry.chatGPT)
            } header: {
                Text(Entry.chatGPT.label)
            } footer: {
                if account.access == .gateway {
                    Text("\(AppName.display()) was launched with \(ModelAccess.gatewayArgument), so it has no sign-in of its own. It sends every model request through inference-gateway at \(InferenceGateway.address()).")
                        .foregroundStyle(.secondary)
                }
            }
            .settingsSearchGroup(Entry.account)
            Section {
                LabeledContent {
                    Button("Open Agents", action: openAgents)
                } label: {
                    Text(Entry.modelAndThinking.label)
                    Text("Each agent has its own, chosen in its pane in Agents.")
                }
                .settingsSearchMark(Entry.modelAndThinking)
                LabeledContent {
                    Text(ollamaStatus)
                } label: {
                    Text(Entry.ollama.label)
                    Text(ollamaDetail)
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
                .settingsSearchMark(Entry.ollama)
            } header: {
                Text("Models")
            }
            .settingsSearchGroup(Entry.modelAndThinking)
            Section {
                Picker(Entry.episodeTimeout.label, selection: $episodeTimeout) {
                    ForEach(EpisodeTimeoutSetting.choices, id: \.self) { minutes in
                        Text(EpisodeTimeoutSetting.describe(TimeInterval(minutes * 60))).tag(minutes)
                    }
                    if !EpisodeTimeoutSetting.choices.contains(episodeTimeout) {
                        Text(EpisodeTimeoutSetting.describe(TimeInterval(episodeTimeout * 60))).tag(episodeTimeout)
                    }
                }
                .settingsSearchMark(Entry.episodeTimeout)
            } header: {
                Text("Episodes")
            } footer: {
                Text("A message sent after this long without activity starts a new episode, and the agent sees only the current one. Type /new to start one sooner.")
                    .foregroundStyle(.secondary)
            }
            .settingsSearchGroup(Entry.episodeTimeout)
        }
        .formStyle(.grouped)
        .task { ollamaModels = await localModels() }
    }

    private var ollamaStatus: String {
        switch ollamaModels?.count {
        case nil: "Checking…"
        case 0: "No models found"
        case 1: "1 model"
        case let count?: "\(count) models"
        }
    }

    private var ollamaDetail: String {
        guard let ollamaModels, !ollamaModels.isEmpty else { return "Served on this Mac when Ollama is running." }
        return ollamaModels.map { $0.hasSuffix(":latest") ? String($0.dropLast(":latest".count)) : $0 }.joined(separator: ", ")
    }
}

/// The ChatGPT sign-in: signed in or not, Sign In and Sign Out, or with `--inference-gateway`, the
/// gateway it goes through instead.
struct ChatGPTAccountRow: View {
    let account: ModelAccount

    var body: some View {
        if account.access == .gateway {
            LabeledContent(SettingsSearchEntry.Inference.account.label, value: "Through inference-gateway")
        } else {
            LabeledContent(SettingsSearchEntry.Inference.account.label) {
                switch account.signInState {
                case .signedIn:
                    HStack {
                        Text("Signed in")
                        Button("Sign Out") { account.signOut() }
                    }
                case .signingIn:
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Waiting for the browser…")
                        Button("Cancel") { account.cancelSignIn() }
                    }
                case .signedOut:
                    HStack {
                        Button("Sign in with ChatGPT…") { account.signIn() }
                        // A sign-in reuses this Mac's registration, which belongs to one
                        // account. Another account needs a registration of its own.
                        if account.hasRegistration {
                            Button("Use a Different Account…") { account.signIn(differentAccount: true) }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Core Tools

/// The few tools basic enough to set up first: web search, and whether macOS lets the agent
/// use Calendars and Reminders. The section's name is `SettingsSection.coreTools.title`.
struct CoreToolsSettingsView: View {
    typealias Entry = SettingsSearchEntry.CoreTools

    let webSearch: WebSearchSettingsModel
    let tools: ToolsSettingsModel

    var body: some View {
        Form {
            WebSearchSettingsSection(model: webSearch)
            Section {
                PrivacyAccessRow(kind: .calendars, status: tools.access[.calendars] ?? .notDetermined, entry: Entry.calendars)
                PrivacyAccessRow(kind: .reminders, status: tools.access[.reminders] ?? .notDetermined, entry: Entry.reminders)
            } header: {
                Text("Calendars and Reminders")
            } footer: {
                Text("macOS decides whether the agent may read and change these. The buttons open the pane in Privacy & Security where you allow it.")
                    .foregroundStyle(.secondary)
            }
            .settingsSearchGroup(Entry.calendars)
        }
        .formStyle(.grouped)
        // The status only, which never asks the owner for anything.
        .onAppear { tools.reloadAccess() }
    }
}

/// Whether macOS has given the app one kind of personal data, read without asking, with a
/// button to that pane of Privacy & Security.
private struct PrivacyAccessRow: View {
    let kind: PrivacyAccessKind
    let status: PrivacyAccessStatus
    let entry: SettingsSearchEntry

    var body: some View {
        LabeledContent(entry.label) {
            HStack {
                Text(status.label)
                    .foregroundStyle(status == .fullAccess ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                Button("Open Privacy Settings") { NSWorkspace.shared.open(kind.systemSettingsURL) }
            }
        }
        .settingsSearchMark(entry)
    }
}
