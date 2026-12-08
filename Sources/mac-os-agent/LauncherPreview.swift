import AppKit
import MacOSAgentCore

/// Stand-in states for the launcher, for `--preview-panel <name>` and
/// `scripts/render-previews.sh panel:<name>`. They use the made-up apps and quick actions of
/// `InstantActionPreview` and made-up windows, so nothing reads the real apps or asks the
/// Accessibility API anything.
@MainActor
enum LauncherPreview {
    static let names = [
        "launcher-rest", "launcher-results", "launcher-results-list", "launcher-app", "launcher-app-typing", "launcher-windows",
        "launcher-windows-no-access",
    ]

    /// The launcher in a state, with its keys pressed as the owner would to get there.
    static func model(named name: String) -> LauncherModel? {
        guard names.contains(name) else { return nil }
        let actions = InstantActions(applications: InstantActionPreview.applications)
        actions.setActions(InstantActionPreview.actions)
        let applications = StandInApplications(windowsNeedAccess: name == "launcher-windows-no-access")
        let model = LauncherModel(instantActions: actions, applications: applications)
        model.prepareToShow()
        switch name {
        case "launcher-rest":
            break
        case "launcher-results", "launcher-results-list":
            // Focus in the field, then with ↓ in the list.
            model.type("cal")
            if name == "launcher-results-list" { model.move(by: 1) }
        case "launcher-app", "launcher-app-typing":
            model.type("saf")
            model.openSelected()
            if name == "launcher-app-typing" { model.type("qu") }
        case "launcher-windows", "launcher-windows-no-access":
            model.type("saf")
            model.openSelected()
            model.move(by: 1)
            model.openSelected()
            if name == "launcher-windows" { model.move(by: 1) }
        default:
            return nil
        }
        return model
    }

    /// Safari runs with three windows, one of them minimized. Every other app is not running.
    final class StandInApplications: LauncherApplications {
        let windowsNeedAccess: Bool

        init(windowsNeedAccess: Bool) {
            self.windowsNeedAccess = windowsNeedAccess
        }

        func state(of application: InstalledApplication) -> LauncherApplicationState {
            application.name == "Safari" ? .running(isHidden: false) : .notRunning
        }

        func windows(of application: InstalledApplication) -> LauncherWindowList {
            guard application.name == "Safari" else { return .notRunning }
            if windowsNeedAccess { return .needsAccessibility }
            return .listed([
                LauncherWindow(index: 0, title: "Example Domain"),
                LauncherWindow(index: 1, title: "Project notes – Example Wiki"),
                LauncherWindow(index: 2, title: "Release checklist", isMinimized: true),
            ])
        }

        func hide(_ application: InstalledApplication) {}
        func quit(_ application: InstalledApplication) {}
        func raise(_ window: LauncherWindow, of application: InstalledApplication) -> Bool { true }
    }

    /// Shows or renders the launcher in a state, without taking keyboard focus.
    static func show(_ model: LauncherModel) -> LauncherPanel {
        let panel = LauncherPanel(model: model)
        panel.place()
        if PreviewRender.isRendering {
            PreviewRender.render(panel)
        } else {
            panel.orderFrontRegardless()
        }
        return panel
    }
}
