import AppKit
import os

/// The real Mac: its displays, and a browser's new window through Apple events. macOS asks the
/// owner to allow that the first time.
@MainActor
public final class SystemNewWindows: NewWindowSystem {
    private let log = Logger(subsystem: AppBuild.forThisRun().bundleIdentifier, category: "new-window")
    /// True while a window is being made, which can wait on macOS asking the owner.
    private var isOpeningWindow = false

    public init() {}

    public func isRunning(_ application: InstalledApplication) -> Bool { running(application) != nil }

    private func running(_ application: InstalledApplication) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular && $0.bundleURL?.plainPath == application.path
        }
    }

    public func displayUnderPointer() -> Display? {
        Display(
            underPointer: NSEvent.mouseLocation,
            screens: NSScreen.screens.map { (frame: $0.frame, visibleFrame: $0.visibleFrame) })
    }

    public func openWindow(of application: InstalledApplication, on display: Display) async throws {
        do {
            try await makeWindow(of: application, on: display)
        } catch {
            log.notice("Opening \(application.name, privacy: .public) as usual: \(error.message(for: application.name), privacy: .public)")
            throw error
        }
    }

    private func makeWindow(of application: InstalledApplication, on display: Display) async throws(NewWindowFailure) {
        // With macOS still asking about an earlier one, this opens as usual.
        guard !isOpeningWindow else { throw .stillWaiting }
        guard let app = running(application) else { throw NewWindowFailure(code: Int(procNotFound)) }
        isOpeningWindow = true
        defer { isOpeningWindow = false }
        let browser = BrowserScripting(process: app.processIdentifier)
        let code = await offMainThread {
            let status = browser.isAllowed()
            return status == noErr ? Self.errorCode { try browser.openWindow(on: display) } : Int(status)
        }
        if code != 0 { throw NewWindowFailure(code: code) }
        // Since macOS 14 an app can only bring another to the front if it gives up being active.
        NSApp?.yieldActivation(to: app)
        let activation = await offMainThread { Self.errorCode { try browser.activate() } }
        if activation != 0, !app.activate() { throw NewWindowFailure(code: activation) }
    }

    /// The code of the error thrown, or 0.
    private nonisolated static func errorCode(_ work: () throws -> Void) -> Int {
        do {
            try work()
            return 0
        } catch {
            return (error as NSError).code
        }
    }
}

/// Runs work that waits on another app, off the main thread and off Swift's own threads.
private func offMainThread<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
    }
}
