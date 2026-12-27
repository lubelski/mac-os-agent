import Foundation
import MacOSAgentCore

/// Stand-in apps and quick actions for the launcher's previews and for tests. They are a
/// made-up list, so nothing reads the real ones.
@MainActor
enum InstantActionPreview {
    /// Stand-in quick actions, never read from the quick actions folder.
    static let actions: [QuickAction] = [
        QuickAction(
            id: "start-screensaver", name: "Start Screensaver", description: "Starts the screen saver.",
            phrases: ["screensaver", "screen saver"],
            steps: [.init(tool: "open_application", arguments: ["bundle_identifier_or_path": "/System/Library/CoreServices/ScreenSaverEngine.app"])]),
        QuickAction(
            id: "spotify-focus", name: "Spotify Focus", description: "Opens Spotify and hides the other apps.",
            steps: [
                .init(tool: "open_application", arguments: ["bundle_identifier_or_path": "com.spotify.client"]),
                .init(tool: "run_shell_command", arguments: ["command": "osascript -e 'tell application \"System Events\" to set visible of every process whose frontmost is false to false'", "destructive": false]),
            ]),
    ]

    static let applications: [InstalledApplication] = [
        ("Safari", "com.apple.Safari"), ("Safari Technology Preview", "com.apple.SafariTechnologyPreview"),
        ("Calendar", "com.apple.iCal"), ("Calculator", "com.apple.calculator"), ("Notion Calendar", "com.cron.electron"),
        ("Slack", "com.tinyspeck.slackmacgap"), ("Spotify", "com.spotify.client"), ("Xcode", "com.apple.dt.Xcode"),
    ].map { name, identifier in
        InstalledApplication(name: name, bundleIdentifier: identifier,
                             url: URL(filePath: "/Applications/\(name).app", directoryHint: .isDirectory))
    }
}
