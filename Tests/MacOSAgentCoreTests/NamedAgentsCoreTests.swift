import Foundation
import Testing
@testable import MacOSAgentCore

@Suite struct ChatTranscriptTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private var entries: [ThreadEntry] {
        let action = ThreadItem.QuickActionRun(
            id: "focus", name: "Focus", stepCount: 0, steps: [], failedStep: nil, message: "The owner ran Focus.")
        return [
            ThreadEntry(date: now, item: .userMessage(text: "hello")),
            ThreadEntry(date: now.addingTimeInterval(2), item: .assistantMessage(.init(text: "Hi.", provider: "p", model: "m"))),
            ThreadEntry(date: now.addingTimeInterval(4), item: .appOpened(.init(
                name: "Calendar", bundleIdentifier: "com.apple.iCal", path: "/System/Applications/Calendar.app",
                message: "The owner opened Calendar."))),
            ThreadEntry(date: now.addingTimeInterval(6), item: .userMessage(text: "focus", action: action)),
            ThreadEntry(date: now.addingTimeInterval(8), item: .userMessage(text: "thanks")),
        ]
    }

    private func lines(_ transcript: Transcript) -> Int {
        transcript.rows.filter { if case .line = $0.kind { true } else { false } }.count
    }

    @Test func aChatShowsNothingForAppsOpenedOrQuickActionsRun() {
        let panel = Transcript(entries: entries, showsLines: true)
        let chat = Transcript(entries: entries, showsLines: true, showsOwnerActions: false)
        #expect(lines(panel) == 2)
        #expect(lines(chat) == 0)
        // The messages are all there.
        let messages = chat.rows.filter {
            switch $0.kind {
            case .user, .assistant: true
            default: false
            }
        }
        #expect(messages.count == 3)
    }

    @Test func anEpisodeThatShowsNothingLeavesNoDateLine() {
        func opened(_ offset: TimeInterval) -> [ThreadEntry] {
            [ThreadEntry(date: now.addingTimeInterval(offset), item: .episodeStart(.init(reason: .timeout))),
             ThreadEntry(date: now.addingTimeInterval(offset + 1), item: .appOpened(.init(
                name: "Calendar", bundleIdentifier: "com.apple.iCal", path: "/System/Applications/Calendar.app",
                message: "The owner opened Calendar.")))]
        }
        let last = now.addingTimeInterval(30_000)
        let entries = opened(0) + opened(10_000) + opened(20_000) + [
            ThreadEntry(date: last, item: .episodeStart(.init(reason: .timeout))),
            ThreadEntry(date: last.addingTimeInterval(1), item: .userMessage(text: "hello")),
        ]
        let chat = Transcript(entries: entries, showsLines: true, showsOwnerActions: false)
        let dates = chat.rows.compactMap { if case .episodeStart(let date) = $0.kind { date } else { nil } }
        #expect(dates == [last])
        #expect(chat.rows.count == 2)
        #expect(chat.currentEpisodeStartRow == 0)
        // Where openings show as lines, every episode has a row and keeps its date line.
        let panel = Transcript(entries: entries, showsLines: true)
        #expect(panel.rows.filter { if case .episodeStart = $0.kind { true } else { false } }.count == 4)
    }

    @Test func aRunningQuickActionShowsNothingInAChat() {
        var chat = Transcript(showsLines: true, showsOwnerActions: false)
        chat.beginActionRun(QuickActionRunStart(entryID: UUID(), date: now, text: "focus", name: "Focus"))
        #expect(chat.rows.allSatisfy { if case .line = $0.kind { false } else { true } })
    }
}

@Suite struct CascadeTests {
    let visible = CGRect(x: 0, y: 0, width: 1512, height: 949)

    @Test func aWindowStepsDownAndRightFromTheOneBefore() {
        let previous = CGRect(x: 300, y: 200, width: 640, height: 560)
        let next = PanelGeometry.cascadedFrame(size: CGSize(width: 640, height: 560), after: previous, in: visible)
        #expect(next.minX == previous.minX + PanelGeometry.cascadeStep)
        #expect(next.maxY == previous.maxY - PanelGeometry.cascadeStep)
        #expect(next.size == CGSize(width: 640, height: 560))
    }

    @Test func pastTheRightOrBottomItStartsAgainAtTheMargin() {
        let corner = CGRect(x: 860, y: 12, width: 640, height: 560)
        let next = PanelGeometry.cascadedFrame(size: CGSize(width: 640, height: 560), after: corner, in: visible)
        let room = visible.insetBy(dx: PanelGeometry.screenMargin, dy: PanelGeometry.screenMargin)
        #expect(room.contains(next))
        #expect(next.minX == room.minX)
        #expect(next.maxY == room.maxY)
    }
}

@Suite struct AgentAboutFactsTests {
    @Test func whatTheAgentIsDoing() {
        #expect(AgentActivity(isRunning: false, goAheadCommand: nil, runningCommand: nil) == .idle)
        #expect(AgentActivity(isRunning: true, goAheadCommand: nil, runningCommand: "ls") == .working(command: "ls"))
        #expect(AgentActivity(isRunning: true, goAheadCommand: nil, runningCommand: "") == .working(command: nil))
        #expect(AgentActivity(isRunning: true, goAheadCommand: "rm x", runningCommand: "ls") == .waitingForGoAhead(command: "rm x"))
        #expect(AgentActivity.idle.title == "Idle")
        #expect(AgentActivity.waitingForGoAhead(command: "rm x").title == "Paused for a go-ahead")
        #expect(AgentActivity.waitingForGoAhead(command: "rm x").detail == "rm x")
    }

    private func record(_ agent: String?, input: Int, output: Int) -> UsageRecord {
        var record = UsageRecord(
            date: Date(), provider: "openai", model: "m",
            usage: TokenUsage(inputTokens: input, cachedInputTokens: 0, outputTokens: output))
        record.agent = agent
        return record
    }

    /// The tokens are the agent's own: lines from before agents are the first agent's, and the
    /// incognito window's and other agents' are left out.
    @Test func theChatInFigures() {
        let now = Date()
        let action = ThreadItem.QuickActionRun(id: "f", name: "F", stepCount: 0, steps: [], failedStep: nil, message: "ran")
        let entries = [
            ThreadEntry(date: now, item: .userMessage(text: "hello")),
            ThreadEntry(date: now, item: .assistantMessage(.init(text: "Hi.", provider: "p", model: "m"))),
            ThreadEntry(date: now, item: .assistantMessage(.init(text: "", provider: "p", model: "m"))),
            ThreadEntry(date: now, item: .userMessage(text: "f", action: action)),
        ]
        let usage = [
            record(nil, input: 100, output: 10),
            record("first", input: 200, output: 20),
            record(AgentDefinition.incognitoUsageID, input: 5_000, output: 500),
            record("bob", input: 7_000, output: 700),
        ]
        let first = AgentChatFigures(entries: entries, usage: usage, agentID: AgentDefinition.firstID)
        #expect(first == AgentChatFigures(messages: 2, tokens: 330, requests: 2))
        let bob = AgentChatFigures(entries: [], usage: usage, agentID: "bob")
        #expect(bob.tokens == 7_700)
        #expect(bob.messages == 0)
    }

    @Test func tokensReadShort() {
        let locale = Locale(identifier: "en_US")
        #expect(AgentChatFigures.describe(tokens: 0, locale: locale) == "No tokens yet")
        #expect(AgentChatFigures.describe(tokens: 1, locale: locale) == "1 token")
        #expect(AgentChatFigures.describe(tokens: 8_400, locale: locale) == "8,400 tokens")
        #expect(AgentChatFigures.describe(tokens: 1_240_000, locale: locale) == "1.2M tokens")
    }

    @Test func noAgentCanTakeTheIncognitoWindowsID() {
        #expect(!AgentDefinition.isValidID(AgentDefinition.incognitoUsageID))
    }
}

@Suite struct UnreadRepliesTests {
    private let reply = ThreadItem.assistantMessage(.init(text: "Done.", provider: "p", model: "m"))

    @Test func repliesWhileTheWindowIsAwayCountAndShowingItClearsThem() {
        var unread = UnreadReplies()
        unread.entryArrived(reply, windowIsAttended: true)
        #expect(unread.count == 0)
        unread.entryArrived(reply, windowIsAttended: false)
        unread.entryArrived(reply, windowIsAttended: false)
        #expect(unread.count == 2)
        unread.windowAttended()
        #expect(unread.count == 0)
    }

    @Test func onlyAReplyWithTextCounts() {
        var unread = UnreadReplies()
        unread.entryArrived(.userMessage(text: "hi"), windowIsAttended: false)
        unread.entryArrived(.assistantMessage(.init(text: "", provider: "p", model: "m")), windowIsAttended: false)
        unread.entryArrived(.toolCall(.init(callID: "c", name: "t", arguments: "{}", provider: "p", model: "m")), windowIsAttended: false)
        #expect(unread.count == 0)
    }
}
