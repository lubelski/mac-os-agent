import Foundation
import MacOSAgentCore

/// Stand-in conversations for previews and tests: placeholder exchanges written as thread
/// entries, with nothing read from the real thread.
@MainActor
enum StandInConversations {
    /// A reply that uses most of what a reply draws from Markdown.
    static let markdownReply = """
        ## Disk use

        Movies is the **big one**. Caches are *safe* to clear, and ~~Downloads~~ is mostly installers. See [About Storage](https://support.apple.com/en-us/102624).

        | Folder | Size | Note |
        |:--|--:|:--|
        | `~/Movies` | 38 GB | Screen recordings from last spring, most of them over 2 GB each |
        | `~/Downloads` | 12 GB | Installers |
        | `~/Library/Caches` | 4.1 GB | Cleared by macOS when space runs low |

        To see the largest files yourself:

        ```sh
        du -sh ~/Movies/* | sort -hr | head -20
        ```

        1. Move recordings you want to keep to the external drive.
        2. Empty the Trash.
           - [x] Downloads checked
           - [ ] Caches left alone

        > Nothing was deleted.
        """

    struct StandInThread {
        let now: Date
        var entries: [ThreadEntry] = []
        private var clock: Date
        private var nextCall = 1

        init(now: Date) {
            self.now = now
            clock = now
        }

        mutating func user(_ text: String, minutesAgo: Double) {
            clock = now.addingTimeInterval(-minutesAgo * 60)
            entries.append(ThreadEntry(date: clock, item: .userMessage(text: text)))
        }

        @discardableResult
        mutating func tool(_ command: String, output: String?) -> String {
            let callID = "call_\(nextCall)"
            nextCall += 1
            let arguments: JSONValue = ["command": .string(command), "destructive": false]
            entries.append(ThreadEntry(date: tick(), item: .toolCall(.init(
                callID: callID, name: "run_shell_command", arguments: arguments.encodedString(),
                provider: "openai", model: "gpt-6-luna"))))
            if let output {
                entries.append(ThreadEntry(date: tick(), item: .toolResult(.init(callID: callID, output: output))))
            }
            return callID
        }

        /// A call to any tool, with its result and run details when given.
        mutating func call(_ callID: String, name: String, arguments: JSONValue, output: String?, details: ToolRunDetails?) {
            entries.append(ThreadEntry(date: tick(), item: .toolCall(.init(
                callID: callID, name: name, arguments: arguments.encodedString(), provider: "openai", model: "gpt-6-luna"))))
            if let output {
                entries.append(ThreadEntry(date: tick(), item: .toolResult(.init(callID: callID, output: output, details: details))))
            }
        }

        /// A web search the model ran on OpenAI's side, kept as its provider item.
        mutating func hostedSearch(_ id: String, action: JSONValue) {
            let payload: JSONValue = ["type": "web_search_call", "id": .string(id), "status": "completed", "action": action]
            entries.append(ThreadEntry(date: tick(), item: .providerItem(.init(provider: "openai", model: "gpt-6-luna", payload: payload))))
        }

        /// A call the model has begun, whose arguments have not arrived.
        mutating func startedCall() -> String {
            let callID = "call_\(nextCall)"
            nextCall += 1
            return callID
        }

        mutating func newEpisode(minutesAgo: Double) {
            entries.append(ThreadEntry(date: now.addingTimeInterval(-minutesAgo * 60), item: .episodeStart(.init(reason: .timeout))))
        }

        mutating func reply(_ text: String) {
            entries.append(ThreadEntry(date: tick(), item: .assistantMessage(.init(text: text, provider: "openai", model: "gpt-6-luna"))))
        }

        private mutating func tick() -> Date {
            clock = clock.addingTimeInterval(2)
            return clock
        }

        /// A few exchanges from the past days, so a preview shows a thread with history.
        mutating func earlierExchanges() {
            user("what's eating my disk space", minutesAgo: 3 * 24 * 60 + 40)
            tool("du -sh ~/Library/Caches ~/Downloads ~/Movies 2>/dev/null | sort -hr",
                 output: " 38G\t/Users/owner/Movies\n 12G\t/Users/owner/Downloads\n4.1G\t/Users/owner/Library/Caches\n[exit status 0]")
            reply("Movies is the big one at 38 GB, then Downloads at 12 GB. Caches are 4.1 GB, and macOS clears those on its own when space runs low.")
            user("turn on dark mode", minutesAgo: 26 * 60)
            tool("osascript -e 'tell application \"System Events\" to tell appearance preferences to set dark mode to true'", output: "[exit status 0]")
            reply("Dark mode is on.")
            user("how long until my battery is full", minutesAgo: 95)
            tool("pmset -g batt", output: "Now drawing from 'AC Power'\n -InternalBattery-0 (id=1234)\t81%; charging; 0:42 remaining present: true\n[exit status 0]")
            reply("About 42 minutes. It’s at 81% and charging.")
        }
    }
}
