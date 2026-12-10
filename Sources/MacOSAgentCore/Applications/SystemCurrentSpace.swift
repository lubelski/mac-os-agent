import AppKit
import ApplicationServices
import os

/// The real Mac: its displays, an app's windows through the Accessibility API, and a new window
/// through Apple events. Both need the owner's permission. This never asks for Accessibility
/// access, and macOS asks about Automation the first time a window is made.
@MainActor
public final class SystemCurrentSpace: CurrentSpaceSystem {
    private let log = Logger(subsystem: "dev.lubelski.mac-os-agent", category: "current-space")
    /// True while a window is being made, which can wait on macOS asking the owner.
    private var isOpeningWindow = false

    public init() {}

    public func displayLayout() -> DisplayLayout {
        DisplayLayout(
            screens: NSScreen.screens.map { (frame: $0.frame, visibleFrame: $0.visibleFrame) },
            pointer: NSEvent.mouseLocation)
    }

    private func running(_ application: InstalledApplication) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular && $0.bundleURL?.plainPath == application.path
        }
    }

    public func windows(of application: InstalledApplication) async -> ApplicationWindows {
        guard let app = running(application) else { return .notRunning }
        let process = app.processIdentifier
        guard let elements = await offMainThread({ WindowElement.all(of: process) }) else {
            log.notice("Opening \(application.name, privacy: .public) as usual: its windows could not be read")
            return .unreadable
        }
        return .listed(elements.map { element in
            ApplicationWindow(frame: element.frame, isStandard: element.isStandard, isMinimized: element.isMinimized) {
                if app.isHidden { app.unhide() }
                guard await offMainThread({ element.raise() }) else { return false }
                // Since macOS 14 an app can only bring another to the front if it gives up being
                // active.
                NSApp?.yieldActivation(to: app)
                return app.activate()
            }
        })
    }

    public func openWindow(of application: InstalledApplication, on display: Display) async -> Bool {
        // With macOS still asking about an earlier one, this opens as usual.
        guard !isOpeningWindow, let app = running(application) else { return false }
        isOpeningWindow = true
        defer { isOpeningWindow = false }
        let browser = BrowserScripting(process: app.processIdentifier)
        let failure = await offMainThread { () -> String? in
            let status = browser.isAllowed()
            guard status == noErr else { return "Automation access \(status)" }
            do {
                try browser.openWindow(on: display)
                return nil
            } catch {
                return "no new window, \((error as NSError).code)"
            }
        }
        if let failure {
            log.notice("Opening \(application.name, privacy: .public) as usual: \(failure, privacy: .public)")
            return false
        }
        NSApp?.yieldActivation(to: app)
        if await offMainThread({ (try? browser.activate()) != nil }) { return true }
        return app.activate()
    }
}

/// Runs work that waits on another app, off the main thread and off Swift's own threads.
private func offMainThread<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
    }
}

/// A window the Accessibility API listed. The element can be used from any thread.
private struct WindowElement: @unchecked Sendable {
    let element: AXUIElement
    let frame: CGRect?
    let isStandard: Bool
    let isMinimized: Bool

    /// An app's windows on the Spaces showing now, or nil with no Accessibility access or when
    /// the app does not answer.
    static func all(of process: pid_t) -> [WindowElement]? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(process)
        AXUIElementSetMessagingTimeout(app, SystemLauncherApplications.messagingTimeout)
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) {
        case .success: break
        case .noValue: return []
        default: return nil
        }
        guard let elements = value as? [AXUIElement] else { return nil }
        var windows: [WindowElement] = []
        for element in elements {
            var values: CFArray?
            let attributes = [kAXSubroleAttribute, kAXMinimizedAttribute, kAXPositionAttribute, kAXSizeAttribute]
            AXUIElementSetMessagingTimeout(element, SystemLauncherApplications.messagingTimeout)
            let error = AXUIElementCopyMultipleAttributeValues(
                element, attributes as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &values)
            // Stuck, so the rest would each wait their own turn.
            if error == .cannotComplete { return nil }
            // Any other error is a window that has just closed. An attribute it does not have
            // is an error value in that attribute's place.
            guard error == .success, let values = values as? [AnyObject], values.count == attributes.count else { continue }
            windows.append(WindowElement(
                element: element, frame: frame(position: values[2], size: values[3]),
                isStandard: values[0] as? String == kAXStandardWindowSubrole,
                isMinimized: (values[1] as? NSNumber)?.boolValue ?? false))
        }
        return windows
    }

    /// Makes it its app's main window, in front of the app's others.
    func raise() -> Bool {
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        return AXUIElementPerformAction(element, kAXRaiseAction as CFString) == .success
    }

    private static func frame(position: AnyObject, size: AnyObject) -> CGRect? {
        guard CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &frame.origin),
              AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &frame.size) else { return nil }
        return frame
    }
}
