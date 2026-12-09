import Foundation

/// Where the agents' chats open, with named agents on: a window each, or one window with a
/// drawer of agents down its left side. A setting in Settings › Agents, kept in the
/// preferences. A change applies at once.
public enum ChatsOpenIn: String, CaseIterable, Sendable, Identifiable {
    case windowEach
    case drawer

    public static let key = "ChatsOpenIn"
    public static let `default` = ChatsOpenIn.windowEach

    public var id: String { rawValue }

    /// The choice's name in Settings.
    public var title: String {
        switch self {
        case .windowEach: "A Window Each"
        case .drawer: "One Window with a Drawer"
        }
    }

    public static func current(_ defaults: UserDefaults = .standard) -> ChatsOpenIn {
        defaults.string(forKey: key).flatMap(ChatsOpenIn.init(rawValue:)) ?? .default
    }

    public static func set(_ value: ChatsOpenIn, _ defaults: UserDefaults = .standard) {
        defaults.set(value.rawValue, forKey: key)
    }
}

/// How the go-ahead card shows a shell script in a chat: the same height for any script. A
/// script that fits shows whole. A longer one shows its first lines, the next one faded, and
/// how many lines are left, and offers the whole script in a window of its own.
public struct GoAheadScriptPreview: Equatable, Sendable {
    /// The lines shown in full.
    public static let shownLines = 3
    /// A line longer than this is cut short in the card, so the window is offered for it.
    public static let longestLine = 80

    public var lines: [String]
    /// The line after the shown ones, drawn fading out. Nil when the script fits.
    public var faded: String?
    /// The lines after the faded one, counted in the card as "3 more lines".
    public var remaining: Int
    /// True when the card cannot show the whole script, so it offers the window.
    public var offersWindow: Bool

    public init(_ script: String) {
        let all = script.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let trimmed = Array(all.reversed().drop { $0.trimmingCharacters(in: .whitespaces).isEmpty }.reversed())
        let lines = trimmed.isEmpty ? [""] : trimmed
        let fits = lines.count <= Self.shownLines + 1
        if fits {
            self.lines = lines
            faded = nil
            remaining = 0
        } else {
            self.lines = Array(lines.prefix(Self.shownLines))
            faded = lines[Self.shownLines]
            remaining = lines.count - Self.shownLines - 1
        }
        offersWindow = !fits || lines.contains { $0.count > Self.longestLine }
    }

    /// "1 more line", "3 more lines", or nil when none are left.
    public var remainingText: String? {
        switch remaining {
        case 0: nil
        case 1: "1 more line"
        default: "\(remaining) more lines"
        }
    }

    /// The whole script's lines, numbered from 1, for the window.
    public static func numbered(_ script: String) -> [(number: Int, text: String)] {
        script.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { ($0.offset + 1, String($0.element)) }
    }
}

/// The agents in the app's menu: each one's name, its subtitle under it, what shows at its
/// right, and its own global shortcut, which works from any app, as its key equivalent.
public struct AppMenuAgentItem: Equatable, Sendable {
    /// What an agent's item shows at its right: its unread count, else a dot while it works,
    /// else nothing.
    public enum Mark: Equatable, Sendable {
        case none
        case working
        case unread(Int)
    }

    public var id: String
    public var title: String
    public var subtitle: String
    public var mark: Mark
    /// The agent's own shortcut. Nil for an agent with none.
    public var shortcut: KeyChord?

    /// - Parameter shortcuts: Each agent's shortcut in effect, by id.
    public static func items(_ agents: [LauncherAgent], shortcuts: [String: KeyChord] = [:]) -> [AppMenuAgentItem] {
        agents.map { agent in
            AppMenuAgentItem(
                id: agent.id, title: agent.name, subtitle: agent.subtitle,
                mark: agent.unread > 0 ? .unread(agent.unread) : agent.isWorking ? .working : .none,
                shortcut: shortcuts[agent.id])
        }
    }
}
