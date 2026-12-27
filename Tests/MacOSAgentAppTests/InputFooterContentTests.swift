import AppKit
import MacOSAgentCore
import SwiftUI
import Testing
@testable import mac_os_agent

/// What the line of key hints under the field says in each state, for each setting that
/// changes it.
@MainActor
struct InputFooterContentTests {
    private func make(_ state: InputFooterContent.State, recall: Bool = true) -> InputFooterContent {
        .make(state, recallsMessages: recall)
    }

    @Test func idleSaysWhatAnEmptyFieldCanDo() {
        let content = make(.idle)
        #expect(content.leading.map(\.text) == ["↑ earlier messages", "/ commands"])
        #expect(content.trailing == nil, "the model's name is in the title bar")
        #expect(make(.idle, recall: false).leading.map(\.text) == ["/ commands"], "only hints that are true for the settings")
    }

    @Test func typingAMessage() {
        let content = make(.typing)
        #expect(content.leading.map(\.text) == ["↵ send", "⇧↵ new line"])
        #expect(content.trailing == nil)
    }

    /// How to stop at the left, and how to queue at the right. There is no hint for steering.
    @Test func whileATaskRuns() {
        #expect(make(.running(queuedCount: 0)).leading.map(\.text) == ["⌘. stop"])
        #expect(make(.running(queuedCount: 0)).trailing?.text == "↵ queue")
        #expect(make(.running(queuedCount: 2)).leading.map(\.text) == ["⌘. stop", "↑ edit queued"])
        #expect(make(.running(queuedCount: 2)).spoken == "Command-Period, stop. Up Arrow, edit queued. Return, queue")
        for queued in [0, 2] {
            let content = make(.running(queuedCount: queued))
            #expect(!(content.leading + [content.trailing].compactMap { $0 }).contains { $0.text.contains("steer") })
        }
    }

    @Test func withTheSlashList() {
        #expect(make(.commands(count: 3, completes: true)).leading.map(\.text) == ["↵ complete", "↑↓ choose", "esc close"])
        #expect(make(.commands(count: 1, completes: false)).leading.map(\.text) == ["↵ run", "esc close"])
    }

    @Test func voiceOverReadsTheKeysInWords() {
        let content = make(.running(queuedCount: 1))
        #expect(content.spoken == "Command-Period, stop. Up Arrow, edit queued. Return, queue")
    }

    @Test func theModelIsShownByItsName() {
        #expect(InputFooterContent.modelName(id: "gpt-6-luna") == "GPT-6 Luna")
        #expect(InputFooterContent.modelName(id: "some-custom-model") == "some-custom-model")
    }
}
