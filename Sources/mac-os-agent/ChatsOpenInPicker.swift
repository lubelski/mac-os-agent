import MacOSAgentCore
import SwiftUI

/// "Chats open in" at the top of Settings › Agents: a window each, or one window with a drawer
/// of agents. A change applies at once. See `ChatsOpenIn` and `AgentChats`.
struct ChatsOpenInPicker: View {
    @AppStorage(ChatsOpenIn.key) private var choice = ChatsOpenIn.default.rawValue

    var body: some View {
        Picker("Chats open in", selection: $choice) {
            ForEach(ChatsOpenIn.allCases) { option in
                Text(option.title).tag(option.rawValue)
            }
        }
    }
}
