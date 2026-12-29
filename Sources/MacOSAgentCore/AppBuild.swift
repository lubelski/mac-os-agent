import Foundation

/// Which of the app's two builds a run is, and what tells them apart on a Mac that has both.
///
/// - A release build has the update feed. It is the one the owner uses every day.
/// - A development build has none. It runs beside the release and shares nothing with it: its
///   own bundle identifier (and so its own preferences and permission grants), name, process,
///   data folder, sign-in, and default shortcuts. It is in the Dock, and every window says
///   what it is.
///
/// `scripts/bundle.sh` writes the same names into the bundle. `AppBuildTests` asks it for them
/// and checks that they match.
public enum AppBuild: String, CaseIterable, Sendable {
    case release
    case development

    public static func forBuild(hasFeed: Bool) -> AppBuild {
        hasFeed ? .release : .development
    }

    /// The build this run is, from its Info.plist. A run with no bundle, such as the tests or a
    /// render, has no feed, so it never opens the release's data folder.
    public static func forThisRun(bundle: Bundle = .main) -> AppBuild {
        forBuild(hasFeed: AppUpdates.hasFeed(bundle.infoDictionary))
    }

    // MARK: - Names

    /// The name in the Dock, the menus, Finder, and System Settings, and the app's file name.
    public var name: String {
        switch self {
        case .release: "mac-os-agent"
        case .development: "mac-os-agent dev"
        }
    }

    /// The executable's name, which is the process's. No longer than the 16 characters macOS
    /// keeps, so `pkill -x` matches one build and never the other.
    public var executableName: String {
        switch self {
        case .release: "mac-os-agent"
        case .development: "mac-os-agent-dev"
        }
    }

    public var bundleIdentifier: String {
        switch self {
        case .release: "dev.lubelski.mac-os-agent"
        case .development: "dev.lubelski.mac-os-agent-dev"
        }
    }

    /// The script runner's identifier, which names its sandbox container.
    public var scriptRunnerIdentifier: String { bundleIdentifier + ".script-runner" }

    /// The data folder's name in Application Support.
    public var dataFolderName: String { executableName }

    /// The app's name in a sentence the owner or the agent reads, such as which app to allow in
    /// System Settings: the bundle's own. A run with no bundle, such as the tests, has none and
    /// reads as the release does, or as the build a preview shows.
    public static func displayName(_ bundle: Bundle = .main) -> String {
        let info = bundle.infoDictionary ?? [:]
        let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String)
        guard let name, !name.isEmpty, name != "xctest", !name.hasSuffix("PackageTests") else {
            return isPreview(CommandLine.arguments) ? shown.name : AppBuild.release.name
        }
        return name
    }

    // MARK: - What the owner sees

    /// The launch argument that shows a preview as one of the builds, `development` or
    /// `release`. A preview shows the release's look without it, whatever build draws it.
    public static let previewArgument = "--preview-build"

    /// The build a run looks like: the build it is, or for a preview, the one it was asked for.
    public static let shown = shown(arguments: CommandLine.arguments, thisRun: forThisRun())

    static func shown(arguments: [String], thisRun: AppBuild) -> AppBuild {
        guard isPreview(arguments) else { return thisRun }
        guard let index = arguments.firstIndex(of: previewArgument), index + 1 < arguments.count else { return .release }
        return AppBuild(rawValue: arguments[index + 1]) ?? .release
    }

    /// Whether a run only shows or draws a stand-in state.
    static func isPreview(_ arguments: [String]) -> Bool {
        arguments.contains { $0.hasPrefix("--preview-") }
    }

    /// Whether a run is an ordinary app, with a Dock icon and a menu bar. Only a development
    /// build started as the app is. A preview, a render, and `--check-mcp-servers` never are.
    public func showsInDock(arguments: [String]) -> Bool {
        self == .development && !Self.isPreview(arguments)
            && !arguments.contains("--render-to") && !arguments.contains(MCPServerCheck.argument)
    }

    /// The modifiers of the default shortcuts, the launcher's and each agent's. A shortcut
    /// belongs to one app at a time, so a development build adds Control to the release's.
    public var shortcutModifiers: KeyChord.Modifiers {
        switch self {
        case .release: [.option, .shift]
        case .development: [.control, .option, .shift]
        }
    }
}
