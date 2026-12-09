import Foundation

/// What an agent is doing now, as the About window says it.
public enum AgentActivity: Equatable, Sendable {
    case idle
    /// A task runs. The command is the running tool's summary, when one runs.
    case working(command: String?)
    /// A task waits for the owner's go-ahead on this command.
    case waitingForGoAhead(command: String)

    /// The task's state from a session's: a go-ahead first, then a running task.
    public init(isRunning: Bool, goAheadCommand: String?, runningCommand: String?) {
        if let goAheadCommand {
            self = .waitingForGoAhead(command: goAheadCommand)
        } else if isRunning {
            self = .working(command: runningCommand.flatMap { $0.isEmpty ? nil : $0 })
        } else {
            self = .idle
        }
    }

    /// One line in sentence style.
    public var title: String {
        switch self {
        case .idle: "Idle"
        case .working: "Working"
        case .waitingForGoAhead: "Paused for a go-ahead"
        }
    }

    /// The command it is on, when there is one.
    public var detail: String? {
        switch self {
        case .idle: nil
        case .working(let command): command
        case .waitingForGoAhead(let command): command
        }
    }
}

/// An agent's chat in figures, for the About window: the messages in its thread and the
/// tokens its requests used, from the usage log's lines with its id.
public struct AgentChatFigures: Equatable, Sendable {
    /// The owner's messages and the agent's replies. A quick action run or an app opened is
    /// not a message.
    public var messages: Int
    /// Input and output tokens over the agent's requests, cached input included.
    public var tokens: Int
    public var requests: Int

    public init(messages: Int, tokens: Int, requests: Int) {
        self.messages = messages
        self.tokens = tokens
        self.requests = requests
    }

    public init(entries: some Sequence<ThreadEntry>, usage: some Sequence<UsageRecord>, agentID: String) {
        var messages = 0
        for entry in entries {
            switch entry.item {
            case .userMessage(_, _, let action, _) where action == nil: messages += 1
            case .assistantMessage(let message) where !message.text.isEmpty: messages += 1
            default: break
            }
        }
        var tokens = 0
        var requests = 0
        for record in usage where record.agentID == agentID {
            tokens += record.input + record.output
            requests += 1
        }
        self.init(messages: messages, tokens: tokens, requests: requests)
    }

    /// "1.2M tokens", "8,400 tokens", or "No tokens yet".
    public static func describe(tokens: Int, locale: Locale = .current) -> String {
        switch tokens {
        case 0: return "No tokens yet"
        case 1: return "1 token"
        case ..<100_000: return "\(tokens.formatted(.number.locale(locale))) tokens"
        default:
            let compact = tokens.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(locale))
            return "\(compact) tokens"
        }
    }
}

/// How many of an agent's replies arrived while its chat window was not in front of the
/// owner, as a person's chat counts unread messages. Showing the window clears it.
public struct UnreadReplies: Equatable, Sendable {
    public private(set) var count = 0

    public init() {}

    /// A thread entry arrived. A reply with text counts when the window is hidden or another
    /// window has focus.
    public mutating func entryArrived(_ item: ThreadItem, windowIsAttended: Bool) {
        guard !windowIsAttended, case .assistantMessage(let message) = item, !message.text.isEmpty else { return }
        count += 1
    }

    /// The window was shown or took focus.
    public mutating func windowAttended() {
        count = 0
    }
}
