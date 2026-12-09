import AppKit
import MacOSAgentCore
import Observation
import SwiftUI

/// What an agent's About window shows, read live from its session and the roster, with the
/// chat's figures read from its thread and the usage log when the window opens.
@MainActor
@Observable
final class AgentAboutModel {
    let agentID: String
    @ObservationIgnored let session: AgentSession
    @ObservationIgnored let roster: AgentRoster
    /// The agent's bundles and tools, as "4 bundles · 20 tools", read from what it was last
    /// built with.
    @ObservationIgnored let tools: () -> String
    /// "On", "On, with shared memory", or "Off", read the same way.
    @ObservationIgnored let memory: () -> String
    /// Nil until read, and in a preview that gives them.
    private(set) var figures: AgentChatFigures?
    /// Opens Settings › Agents at this agent's pane, for "Edit in Settings…". Set by the app.
    @ObservationIgnored var editInSettings: () -> Void = {}
    /// The agent's own shortcut as menus show it, such as `⌥⇧2`, or nil with none. Read each
    /// time the window draws.
    @ObservationIgnored var shortcut: () -> String? = { nil }
    @ObservationIgnored private let readFigures: () async -> AgentChatFigures?

    init(
        agentID: String, session: AgentSession, roster: AgentRoster, tools: @escaping () -> String,
        memory: @escaping () -> String,
        figures: AgentChatFigures? = nil, readFigures: @escaping () async -> AgentChatFigures? = { nil }
    ) {
        self.agentID = agentID
        self.session = session
        self.roster = roster
        self.tools = tools
        self.memory = memory
        self.figures = figures
        self.readFigures = readFigures
    }

    /// The model for a runtime: its figures from its thread and the usage log's lines with its id.
    convenience init(runtime: AgentRuntime, roster: AgentRoster, usageLog: UsageLog?) {
        let thread = runtime.thread
        let id = runtime.definition.id
        self.init(
            agentID: id, session: runtime.session, roster: roster,
            tools: { [weak runtime] in runtime?.bundlesText ?? "" },
            memory: { [weak runtime] in runtime.map { Self.memoryText($0.parts.settings) } ?? "" },
            readFigures: {
                let entries = await thread?.entries ?? []
                let usage = await Task.detached { usageLog?.records() ?? [] }.value
                return AgentChatFigures(entries: entries, usage: usage, agentID: id)
            })
    }

    /// The memory line for what an agent was built with.
    static func memoryText(_ settings: AgentBuildSettings) -> String {
        settings.sharedMemory ? "On, with shared memory" : settings.memory ? "On" : "Off"
    }

    var entry: AgentEntry? { roster.agent(agentID) }
    var name: String { entry?.name ?? session.chatTitle?.name ?? "Agent" }

    /// Reads the chat's figures again, as when the window is shown.
    func reload() async {
        if let fresh = await readFigures() { figures = fresh }
    }
}

extension AgentSession {
    /// What the task is doing now, for the About window.
    var activity: AgentActivity {
        func command(_ id: String) -> String? {
            guard case .tool(let command, _, _) = transcript.rows.first(where: { $0.id == id })?.kind else { return nil }
            return command
        }
        let running = transcript.rows.last { row in
            if case .tool(_, .running, _) = row.kind { return true }
            return false
        }
        return AgentActivity(
            isRunning: isRunning,
            goAheadCommand: pendingConfirmation.map { command($0.callID) ?? "" },
            runningCommand: running.flatMap { command($0.id) })
    }
}

/// An agent's About window: what it is doing, its model and thinking, its tools, its memory,
/// and its chat in figures. Read-only. It is a plain window, not the panel's glass.
struct AgentAboutView: View {
    let model: AgentAboutModel

    var body: some View {
        VStack(spacing: 0) {
            facts
        }
        .frame(width: AgentAboutWindowController.width)
        .fixedSize(horizontal: false, vertical: true)
        .task { await model.reload() }
    }

    @ViewBuilder private var facts: some View {
        Form {
            Section("Now") {
                let activity = model.session.activity
                LabeledContent(activity.title) {
                    if let detail = activity.detail, !detail.isEmpty {
                        Text(detail)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            Section("Model") {
                LabeledContent("Model", value: model.entry.map { ModelSetting.displayName(id: $0.model) } ?? "None")
                LabeledContent("Thinking", value: model.entry.map { $0.thinking.rawValue.capitalized } ?? "None")
            }
            Section("Tools") {
                LabeledContent("Tool bundles", value: model.tools())
            }
            Section("Keyboard") {
                LabeledContent("Show or hide the chat", value: model.shortcut() ?? "None")
            }
            Section("Memory") {
                LabeledContent("Memory", value: model.memory())
            }
            Section("This chat") {
                LabeledContent("Messages", value: model.figures.map { "\($0.messages)" } ?? "…")
                LabeledContent("Tokens", value: model.figures.map { AgentChatFigures.describe(tokens: $0.tokens) } ?? "…")
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        // Under the facts, as a way to change them.
        HStack {
            Spacer()
            Button("Edit in Settings…") { model.editInSettings() }
                .help("Opens Settings › Agents at \(model.name)")
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
    }
}

/// The window that holds an agent's About view. One per agent, made the first time ⓘ is
/// clicked and kept, so it comes back where it was left.
@MainActor
final class AgentAboutWindowController {
    static let width: CGFloat = 340
    let window: NSWindow
    let model: AgentAboutModel

    /// - Parameter remembersFrame: False for previews, so they never write the owner's saved frame.
    init(model: AgentAboutModel, remembersFrame: Bool = true) {
        self.model = model
        let hosting = NSHostingController(rootView: AgentAboutView(model: model))
        hosting.sizingOptions = .preferredContentSize
        window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable]
        window.title = "About \(model.name)"
        window.isReleasedWhenClosed = false
        // It comes back where the owner left it, and opens centered the first time.
        let name = "AgentAbout.\(model.agentID)"
        if !remembersFrame || !window.setFrameUsingName(name) { window.center() }
        if remembersFrame { window.setFrameAutosaveName(name) }
    }

    func show() {
        window.title = "About \(model.name)"
        Task { await model.reload() }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}
