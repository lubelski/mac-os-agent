import AppKit
import ApplicationServices
import Foundation

/// What the launcher does to running apps beyond opening them: whether one runs, its windows,
/// and hiding, quitting, and raising. Tests stand in their own.
@MainActor
public protocol LauncherApplications: AnyObject {
    func state(of application: InstalledApplication) -> LauncherApplicationState
    func windows(of application: InstalledApplication) -> LauncherWindowList
    func hide(_ application: InstalledApplication)
    func quit(_ application: InstalledApplication)
    /// Brings one window forward and the app with it. Returns false when it could not.
    @discardableResult
    func raise(_ window: LauncherWindow, of application: InstalledApplication) -> Bool
}

/// The real Mac. Whether an app runs, hiding, and quitting come from `NSRunningApplication` and
/// need no permission. Listing and raising another app's windows goes through the
/// Accessibility API, which works only once the owner has given mac-os-agent Accessibility
/// access in System Settings. This never asks for it: without it, `windows(of:)` says so and the
/// launcher shows a row saying why.
@MainActor
public final class SystemLauncherApplications: LauncherApplications {
    /// How long one Accessibility call may wait on an app that does not answer, in seconds.
    nonisolated static let messagingTimeout: Float = 0.5

    public init() {}

    /// Whether this process may use the Accessibility API on other apps. Asks nothing.
    public var hasAccessibilityAccess: Bool { AXIsProcessTrusted() }

    private func running(_ application: InstalledApplication) -> NSRunningApplication? {
        let path = application.url.standardizedFileURL.plainPath
        return NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular && $0.bundleURL?.standardizedFileURL.plainPath == path
        }
    }

    public func state(of application: InstalledApplication) -> LauncherApplicationState {
        guard let app = running(application) else { return .notRunning }
        return .running(isHidden: app.isHidden)
    }

    public func windows(of application: InstalledApplication) -> LauncherWindowList {
        guard let app = running(application) else { return .notRunning }
        guard hasAccessibilityAccess else { return .needsAccessibility }
        return .listed(axWindows(of: app).enumerated().map { index, element in
            LauncherWindow(
                index: index, title: Self.string(element, kAXTitleAttribute) ?? "",
                isMinimized: Self.bool(element, kAXMinimizedAttribute) ?? false)
        })
    }

    public func hide(_ application: InstalledApplication) {
        running(application)?.hide()
    }

    public func quit(_ application: InstalledApplication) {
        running(application)?.terminate()
    }

    @discardableResult
    public func raise(_ window: LauncherWindow, of application: InstalledApplication) -> Bool {
        guard let app = running(application), hasAccessibilityAccess else { return false }
        let elements = axWindows(of: app)
        // The same place with the same title, or else the first with the title.
        let element = elements.indices.contains(window.index)
            && (Self.string(elements[window.index], kAXTitleAttribute) ?? "") == window.title
            ? elements[window.index]
            : elements.first { (Self.string($0, kAXTitleAttribute) ?? "") == window.title }
        guard let element else { return false }
        if Self.bool(element, kAXMinimizedAttribute) == true {
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        if app.isHidden { app.unhide() }
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        // Since macOS 14 an app can only bring another to the front if it gives up being active.
        NSApp?.yieldActivation(to: app)
        app.activate()
        return true
    }

    private func axWindows(of app: NSRunningApplication) -> [AXUIElement] {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return [] }
        // Only standard windows, not sheets, panels, or the app's own floating bits.
        return windows.filter { Self.string($0, kAXSubroleAttribute) == (kAXStandardWindowSubrole as String) }
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return (value as? NSNumber)?.boolValue
    }
}
