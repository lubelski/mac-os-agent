import CoreGraphics
import Foundation

/// A browser the launcher opens on the current Space. Another one is a case here, and its own
/// way to make a window in `BrowserScripting`.
public enum CurrentSpaceBrowser: String, Sendable, CaseIterable {
    case chrome = "com.google.Chrome"

    public init?(_ application: InstalledApplication) {
        guard let identifier = application.bundleIdentifier else { return nil }
        self.init(rawValue: identifier)
    }
}

/// One window of a running app.
public struct ApplicationWindow {
    /// In top-left coordinates, as `DisplayLayout`'s. Nil when it could not be read.
    public var frame: CGRect?
    /// An ordinary window, not a panel, a sheet, or picture in picture.
    public var isStandard: Bool
    public var isMinimized: Bool
    /// Brings it and its app to the front. False when it could not.
    public var bringForward: @MainActor () async -> Bool

    public init(
        frame: CGRect?, isStandard: Bool = true, isMinimized: Bool = false,
        bringForward: @escaping @MainActor () async -> Bool
    ) {
        self.frame = frame
        self.isStandard = isStandard
        self.isMinimized = isMinimized
        self.bringForward = bringForward
    }
}

/// What is known of an app's windows.
public enum ApplicationWindows {
    case notRunning
    /// It runs, and its windows cannot be read: no Accessibility access, or it does not answer.
    case unreadable
    /// Its windows on the Spaces showing now, frontmost first.
    case listed([ApplicationWindow])
}

/// How a browser is opened so the owner stays on the Space they are on.
public enum CurrentSpaceOpening: Equatable {
    /// As any other app is opened.
    case asUsual
    /// Bring forward the window at this place in the list.
    case bringForward(index: Int)
    /// Open a new window in the middle of this display.
    case newWindow(Display)

    /// A window counts as here when it is standard, not minimized, and mostly on the display
    /// under the pointer. The list already leaves out other Spaces, but it has every
    /// display's Space, so it is narrowed to the one display.
    public static func decide(_ windows: ApplicationWindows, in layout: DisplayLayout) -> CurrentSpaceOpening {
        guard case .listed(let windows) = windows, let display = layout.displayUnderPointer else { return .asUsual }
        let here = windows.firstIndex { window in
            guard window.isStandard, !window.isMinimized, let frame = window.frame else { return false }
            return layout.display(holdingMostOf: frame) == display
        }
        return here.map { .bringForward(index: $0) } ?? .newWindow(display)
    }
}

/// What opening on the current Space needs from the Mac. Tests stand in their own.
@MainActor
public protocol CurrentSpaceSystem: AnyObject {
    /// The displays and the pointer, as they are now.
    func displayLayout() -> DisplayLayout
    func windows(of application: InstalledApplication) async -> ApplicationWindows
    /// Opens a new window of a running browser in the middle of a display's Space and brings
    /// it forward. False when it could not.
    func openWindow(of application: InstalledApplication, on display: Display) async -> Bool
}

/// Opens an app the owner took in the launcher or on the instant row. Google Chrome opens on
/// the Space the owner is on: its frontmost window there comes forward, or a new one opens.
/// Every other app, and Chrome whenever that cannot be done, opens as usual, so something
/// always opens.
@MainActor
public final class CurrentSpaceOpener {
    private let system: any CurrentSpaceSystem
    private let openAsUsual: @MainActor (InstalledApplication) async throws -> Void

    public init(
        system: any CurrentSpaceSystem,
        openAsUsual: @escaping @MainActor (InstalledApplication) async throws -> Void
    ) {
        self.system = system
        self.openAsUsual = openAsUsual
    }

    public func open(_ application: InstalledApplication) async throws {
        if CurrentSpaceBrowser(application) != nil, await openOnCurrentSpace(application) { return }
        try await openAsUsual(application)
    }

    private func openOnCurrentSpace(_ application: InstalledApplication) async -> Bool {
        // Read first: the pointer can move to another display while the app is asked.
        let layout = system.displayLayout()
        let windows = await system.windows(of: application)
        switch CurrentSpaceOpening.decide(windows, in: layout) {
        case .asUsual:
            return false
        case .bringForward(let index):
            guard case .listed(let windows) = windows else { return false }
            return await windows[index].bringForward()
        case .newWindow(let display):
            return await system.openWindow(of: application, on: display)
        }
    }
}
