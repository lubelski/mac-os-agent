import Foundation
import Testing
@testable import MacOSAgentCore

/// A development build runs beside the release on one Mac, so nothing that names one of them
/// may name the other.
@Suite struct AppBuildTests {
    private static let feed = ["SUFeedURL": "https://example.com/appcast.xml", "SUPublicEDKey": "a-public-key"]

    @Test func theUpdateFeedMakesARelease() {
        #expect(AppBuild.forBuild(hasFeed: AppUpdates.hasFeed(Self.feed)) == .release)
        #expect(AppBuild.forBuild(hasFeed: AppUpdates.hasFeed([:])) == .development)
        // The tests have no feed, so they never open the release's data folder.
        #expect(AppBuild.forThisRun() == .development)
    }

    /// These are what an installed release is found by: its preferences, permission grants,
    /// updates, and data. Changing one loses them.
    @Test func theReleaseKeepsItsNames() {
        #expect(AppBuild.release.name == "mac-os-agent")
        #expect(AppBuild.release.executableName == "mac-os-agent")
        #expect(AppBuild.release.bundleIdentifier == "dev.lubelski.mac-os-agent")
        #expect(AppBuild.release.scriptRunnerIdentifier == "dev.lubelski.mac-os-agent.script-runner")
        #expect(AppBuild.release.dataFolderName == "mac-os-agent")
    }

    @Test func theTwoBuildsShareNothing() {
        let names: [KeyPath<AppBuild, String>] = [
            \.name, \.executableName, \.bundleIdentifier, \.scriptRunnerIdentifier, \.dataFolderName,
        ]
        for name in names {
            #expect(AppBuild.release[keyPath: name] != AppBuild.development[keyPath: name])
        }
        #expect(AppBuild.release.shortcutModifiers != AppBuild.development.shortcutModifiers)
        let chords = { (build: AppBuild) in (0..<3).compactMap { AgentShortcuts.defaultChord(at: $0, build: build) } }
        #expect(chords(.release).allSatisfy { !chords(.development).contains($0) })
    }

    /// macOS keeps 16 characters of a process's name. A longer one would be cut, and
    /// `pkill -x` with the whole name would not find it.
    @Test(arguments: AppBuild.allCases)
    func theProcessNameIsNotCut(build: AppBuild) {
        #expect(build.executableName.utf8.count <= 16)
    }

    @Test func eachBuildHasItsOwnDataFolder() {
        #expect(AgentPaths.applicationSupport(arguments: ["app"], build: .release).path.hasSuffix("/Application Support/mac-os-agent"))
        #expect(AgentPaths.applicationSupport(arguments: ["app"], build: .development).path.hasSuffix("/Application Support/mac-os-agent-dev"))
        for build in AppBuild.allCases {
            #expect(AgentPaths.applicationSupport(arguments: ["app", "--data-folder", "/tmp/elsewhere"], build: build).path == "/tmp/elsewhere")
        }
    }

    @Test func onlyADevelopmentBuildStartedAsTheAppIsInTheDock() {
        #expect(AppBuild.development.showsInDock(arguments: ["app"]))
        #expect(AppBuild.development.showsInDock(arguments: ["app", "--data-folder", "/tmp/elsewhere"]))
        #expect(!AppBuild.release.showsInDock(arguments: ["app"]))
        for arguments in [["--preview-panel", "launcher-rest"], ["--preview-settings", "general"], ["--render-to", "/tmp/a.png"], ["--check-mcp-servers"]] {
            #expect(!AppBuild.development.showsInDock(arguments: ["app"] + arguments))
        }
    }

    @Test func aPreviewLooksLikeTheReleaseUnlessAsked() {
        let preview = ["app", "--preview-panel", "launcher-rest"]
        #expect(AppBuild.shown(arguments: ["app"], thisRun: .development) == .development)
        #expect(AppBuild.shown(arguments: ["app"], thisRun: .release) == .release)
        #expect(AppBuild.shown(arguments: preview, thisRun: .development) == .release)
        #expect(AppBuild.shown(arguments: preview + ["--preview-build", "development"], thisRun: .development) == .development)
        #expect(AppBuild.shown(arguments: preview + ["--preview-build"], thisRun: .development) == .release)
    }

    /// scripts/bundle.sh writes the names into the bundle, and decides which kind of build it
    /// is making by the same feed and key.
    @Test(arguments: AppBuild.allCases)
    func theBundleScriptUsesTheSameNames(build: AppBuild) throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var environment = ProcessInfo.processInfo.environment
        environment["MAC_OS_AGENT_FEED_URL"] = build == .release ? "https://example.com/appcast.xml" : nil
        environment["MAC_OS_AGENT_PUBLIC_KEY"] = build == .release ? "a-public-key" : nil
        let process = Process()
        process.executableURL = URL(filePath: "/bin/bash")
        process.arguments = [root.appending(path: "scripts/bundle.sh").path, "--print-identity"]
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let lines = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map(String.init)
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        let icon = build == .release ? "AppIcon" : "AppIconDevelopment"
        #expect(lines == [
            "name=\(build.name)", "executable=\(build.executableName)", "identifier=\(build.bundleIdentifier)",
            "script-runner=\(build.scriptRunnerIdentifier)", "icon=\(icon)", "app=build/\(build.name).app",
            "install=\(NSHomeDirectory())/Applications/\(build.name).app",
        ])
    }
}
