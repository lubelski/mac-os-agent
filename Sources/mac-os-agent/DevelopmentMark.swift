import AppKit
import MacOSAgentCore
import SwiftUI

/// The mark of a development build: "Dev" in a solid orange capsule, the orange of its Dock
/// icon. It is the same in the launcher, the chat, the incognito window, and Settings. A place
/// that shows it adds this view and asks nothing, since in a release build it is empty and
/// takes no room. The menu bar icon's own mark is in `StatusIcon`.
struct DevelopmentMark: View {
    static let help = "A development build, with its own data, apart from the release"

    /// The orange the Dock icon's background starts at, so the two read as one thing.
    static let color: Color = {
        let top = AppIconDrawing.Design.development.gradient.top
        return Color(.sRGB, red: top[0], green: top[1], blue: top[2])
    }()

    var build = AppBuild.shown

    var body: some View {
        if build == .development {
            Text("Dev")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 7)
                .frame(height: 18)
                .background(Self.color, in: .capsule)
                .fixedSize()
                .help(Self.help)
                .accessibilityLabel("Development build")
        }
    }
}
