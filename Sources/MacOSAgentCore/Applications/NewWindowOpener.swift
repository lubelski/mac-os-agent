import ApplicationServices
import Foundation

/// A browser the launcher opens as a new window while it runs. Another one is a case here, and
/// its own way to make a window in `BrowserScripting`.
public enum NewWindowBrowser: String, Sendable, CaseIterable {
    case chrome = "com.google.Chrome"

    public init?(_ application: InstalledApplication) {
        guard let identifier = application.bundleIdentifier else { return nil }
        self.init(rawValue: identifier)
    }
}

/// Why a new window could not be made.
public enum NewWindowFailure: Error, Equatable {
    /// The owner has not let the app control the browser.
    case notAllowed
    /// An earlier new window is not done, as while macOS is asking the owner.
    case stillWaiting
    case noAnswer
    /// Any other Apple event error.
    case failed(Int)

    init(code: Int) {
        self = switch code {
        case Int(errAEEventNotPermitted), Int(errAEEventWouldRequireUserConsent): .notAllowed
        case Int(errAETimeout): .noAnswer
        default: .failed(code)
        }
    }

    /// What happened and what to do, for the problems in Debugging.
    public func message(for application: String) -> String {
        let whatToDo = switch self {
        case .notAllowed:
            "Allow \(AppBuild.displayName()) to control \(application) in System Settings, Privacy & Security, Automation."
        case .stillWaiting:
            "An earlier new window is not done. If macOS is asking whether \(AppBuild.displayName()) can control \(application), choose Allow."
        case .noAnswer:
            "\(application) did not answer. Try again, or quit and reopen it."
        case .failed(let code):
            "\(application) gave error \(code). Try again, or quit and reopen it."
        }
        return "Could not open a new \(application) window. \(whatToDo)"
    }
}

/// What opening a new window needs from the Mac. Tests stand in their own.
@MainActor
public protocol NewWindowSystem: AnyObject {
    func isRunning(_ application: InstalledApplication) -> Bool
    /// The display under the pointer now.
    func displayUnderPointer() -> Display?
    /// Opens a new window of a running browser in the middle of a display, on the Space showing
    /// there, and brings it forward. Throws a `NewWindowFailure` when it could not.
    func openWindow(of application: InstalledApplication, on display: Display) async throws
}

/// Opens an app the owner took in the launcher or on the instant row. Google Chrome, while it
/// runs, opens a new window on the Space the owner is on. Every other app, and Chrome when
/// that cannot be done, opens as usual, so something always opens.
@MainActor
public final class NewWindowOpener {
    private let system: any NewWindowSystem
    private let openAsUsual: @MainActor (InstalledApplication) async throws -> Void
    private let onFailure: @MainActor (InstalledApplication, NewWindowFailure) -> Void

    /// - Parameter onFailure: told when Chrome opens as usual because a new window could not be
    ///   made.
    public init(
        system: any NewWindowSystem,
        openAsUsual: @escaping @MainActor (InstalledApplication) async throws -> Void,
        onFailure: @escaping @MainActor (InstalledApplication, NewWindowFailure) -> Void
    ) {
        self.system = system
        self.openAsUsual = openAsUsual
        self.onFailure = onFailure
    }

    public func open(_ application: InstalledApplication) async throws {
        // The pointer is read here, before anything that waits.
        if NewWindowBrowser(application) != nil, system.isRunning(application), let display = system.displayUnderPointer() {
            do {
                return try await system.openWindow(of: application, on: display)
            } catch {
                onFailure(application, error as? NewWindowFailure ?? NewWindowFailure(code: (error as NSError).code))
            }
        }
        try await openAsUsual(application)
    }
}
