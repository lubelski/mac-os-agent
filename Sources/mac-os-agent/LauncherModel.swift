import AppKit
import MacOSAgentCore
import Observation

/// The launcher's state as its window draws it, and what its rows do. The rules for moving
/// through the levels are `LauncherNavigation`'s, in the core. This holds that value, gives it
/// the instant matches and the running apps, and carries out what Return picks.
///
/// Behind the launcher experiment. See `Experiment.launcherWithStackedPanels`.
@MainActor
@Observable
final class LauncherModel: LauncherSource {
    private(set) var navigation: LauncherNavigation!
    /// Changes every time the launcher is shown, so the field takes focus again.
    private(set) var focusRequest = 0

    @ObservationIgnored let instantActions: InstantActions
    @ObservationIgnored let applications: any LauncherApplications
    /// Hides the launcher. Set by its window.
    @ObservationIgnored var close: () -> Void = {}
    /// Takes an app or quick action from the results. The app sets it to the session's.
    @ObservationIgnored var takeInstant: (InstantActionCandidate, String) -> Void = { _, _ in }
    /// Hands a request to the agent in the panel. The app sets it to the session's.
    @ObservationIgnored var askAgent: (String) -> Void = { _ in }
    /// Opens System Settings at Accessibility. Previews and tests stand in their own.
    @ObservationIgnored var openAccessibilitySettings: () -> Void = {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    init(instantActions: InstantActions, applications: any LauncherApplications) {
        self.instantActions = instantActions
        self.applications = applications
        navigation = LauncherNavigation(source: self)
    }

    // MARK: - LauncherSource

    func matches(for text: String) -> [InstantActionCandidate] {
        instantActions.launcherMatches(for: text)
    }

    func state(of application: InstalledApplication) -> LauncherApplicationState {
        applications.state(of: application)
    }

    func windows(of application: InstalledApplication) -> LauncherWindowList {
        applications.windows(of: application)
    }

    // MARK: - Keys

    var text: String { navigation.text }

    /// Starts over when the launcher is shown: nothing typed, only the results, and the list
    /// of apps read again.
    func prepareToShow() {
        instantActions.refresh()
        navigation.reset()
        focusRequest += 1
    }

    func type(_ text: String) { navigation.type(text) }

    @discardableResult
    func move(by offset: Int) -> Bool { navigation.move(by: offset) }

    func select(_ index: Int) { navigation.select(index) }

    /// →. False when the selected row has no level, so the key moves the caret.
    @discardableResult
    func openSelected() -> Bool { navigation.openSelected() }

    /// ←. False with only the results open.
    @discardableResult
    func goBack() -> Bool { navigation.goBack() }

    /// Escape: back one level, or closes the launcher with only the results open.
    func escape() {
        if navigation.escape() == .close { close() }
    }

    /// Return.
    func submit() {
        if let action = navigation.submit() { perform(action) }
    }

    /// Command and a digit, on the results.
    func performResult(_ number: Int) -> Bool {
        guard let action = navigation.action(atResult: number) else { return false }
        perform(action)
        return true
    }

    /// A click on a row of the top panel: selects it and does what Return does.
    func click(_ index: Int) {
        navigation.select(index)
        submit()
    }

    func perform(_ action: LauncherAction) {
        switch action {
        case .takeInstant(let candidate, let typed):
            close()
            instantActions.learnFromLauncher(candidate, typed: typed)
            takeInstant(candidate, typed)
        case .askAgent(let text):
            close()
            askAgent(text)
        case .open(let application):
            close()
            takeInstant(InstantActionCandidate(
                id: "application:\(application.path)", title: application.name, strength: .exact, score: 0,
                target: .application(application)), "")
        case .hide(let application):
            close()
            applications.hide(application)
        case .quit(let application):
            close()
            applications.quit(application)
        case .showInFinder(let application):
            close()
            NSWorkspace.shared.activateFileViewerSelecting([application.url])
        case .raise(let window, let application):
            close()
            applications.raise(window, of: application)
        case .openAccessibilitySettings:
            close()
            openAccessibilitySettings()
        }
    }
}
