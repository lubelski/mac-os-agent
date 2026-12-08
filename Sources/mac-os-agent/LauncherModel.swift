import AppKit
import MacOSAgentCore
import Observation
import SwiftUI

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

    /// Whether levels fade instead of sliding. Defaults to the Reduce Motion setting.
    @ObservationIgnored var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Starts over when the launcher is shown: nothing typed, only the results, and the list
    /// of apps read again.
    func prepareToShow() {
        instantActions.refresh()
        startOver()
        focusRequest += 1
    }

    /// Back to nothing typed and only the results, at once, with no level sliding out. The
    /// window does this as it hides, so the next show finds it already empty, and again as it
    /// shows. Only going back with ← or Escape animates.
    func startOver() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { navigation.reset() }
    }

    /// The motion of a level opening or closing: the Settings pane stack's spring, so the two
    /// stacks move alike, or a short fade with Reduce Motion on. See `PaneStackMotion`.
    var levelAnimation: Animation {
        let motion = PaneStackMotion.standard
        return reduceMotion()
            ? .easeInOut(duration: motion.reduceMotionFadeDuration)
            : .spring(duration: motion.slideDuration, bounce: motion.slideBounce)
    }

    /// A change that may open or close a level, animated with `levelAnimation`.
    private func movingLevels<Result>(_ change: () -> Result) -> Result {
        withAnimation(levelAnimation, change)
    }

    func type(_ text: String) { navigation.type(text) }

    @discardableResult
    func move(by offset: Int) -> Bool { navigation.move(by: offset) }

    func select(_ index: Int) { navigation.select(index) }

    /// Opens the selected row's level, whatever has focus.
    @discardableResult
    func openSelected() -> Bool { movingLevels { navigation.openSelected() } }

    /// →. False with focus in the field, so the key moves the caret.
    func arrowRight() -> Bool { movingLevels { navigation.arrowRight() } }

    /// ←. False with focus in the field, so the key moves the caret.
    func arrowLeft() -> Bool { movingLevels { navigation.arrowLeft() } }

    /// ←. False with only the results open.
    @discardableResult
    func goBack() -> Bool { movingLevels { navigation.goBack() } }

    /// Escape: back one level, or closes the launcher with only the results open.
    func escape() {
        if movingLevels({ navigation.escape() }) == .close { close() }
    }

    /// Return.
    func submit() {
        // Return on a row that only opens its level slides it in. A row's action runs outside
        // the animation, so the launcher closing after it starts over at once.
        if let action = movingLevels({ navigation.submit() }) { perform(action) }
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
