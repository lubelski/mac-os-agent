import AppKit
import MacOSAgentCore
import ObjectiveC
import SwiftUI
import Testing
@testable import mac_os_agent

/// Command-W, sent as a real key press through the real main menu, with each of these windows as
/// the key window: the incognito window closes or asks, and Settings closes.
///
/// No window here goes on screen, so none can really become key, and making one key would take
/// keyboard focus from the owner. `StandInKeyWindow` makes `NSApp.keyWindow` answer the test's
/// window instead, which is where AppKit looks for the target of a menu item with none. The
/// press then takes the app's own route: the key window's `performKeyEquivalent(with:)`, and,
/// when nothing in the window takes it, the main menu's, which validates the item before it
/// sends the action.
@MainActor
@Suite(.serialized) struct CommandWTests {
    init() { _ = NSApplication.shared }

    private static func commandW() throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
            characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13))
    }

    /// Presses Command-W with `window` as the key window, the way the app hands a Command key
    /// press on: to the key window first, then to the main menu. Returns whether something took
    /// it, and whether the Close item was enabled when the menu was asked.
    @discardableResult
    private static func pressCommandW(in window: NSWindow) throws -> (handled: Bool, closeEnabled: Bool) {
        let previous = NSApp.mainMenu
        let menu = MainMenu.make()
        NSApp.mainMenu = menu
        defer { NSApp.mainMenu = previous }
        let close = try #require(TextInputTests.item(in: menu, key: "w", modifiers: .command))
        let event = try commandW()
        return StandInKeyWindow.with(window) {
            if window.performKeyEquivalent(with: event) { return (true, close.isEnabled) }
            let handled = menu.performKeyEquivalent(with: event)
            return (handled, close.isEnabled)
        }
    }

    // MARK: - The incognito window

    private func makeIncognito(provider: EchoProvider) -> IncognitoWindowController {
        let controller = IncognitoWindowController(makeSession: {
            AgentSession(
                incognito: {
                    AgentLoop(provider: provider, thread: InMemoryThreadStore(), tools: [], episodeTimeout: { .infinity })
                },
                account: ModelAccount(signedIn: true))
        })
        controller.orderIn = { _ in }
        controller.orderAway = { _ in }
        return controller
    }

    @Test func commandWClosesTheIncognitoWindowWithNoTask() throws {
        let controller = makeIncognito(provider: EchoProvider())
        controller.open()
        let window = try #require(controller.window)

        let press = try Self.pressCommandW(in: window)
        #expect(press.closeEnabled)
        #expect(press.handled)
        #expect(!controller.isOpen, "the window closes and its conversation is discarded")
        #expect(controller.session == nil)
    }

    @Test func commandWAsksBeforeDiscardingARunningTask() async throws {
        let provider = EchoProvider()
        provider.holds = true
        let controller = makeIncognito(provider: provider)
        controller.open()
        let window = try #require(controller.window)
        let session = try #require(controller.session)
        session.draft = "a secret"
        session.submit()
        #expect(session.isRunning)

        let press = try Self.pressCommandW(in: window)
        #expect(press.closeEnabled)
        #expect(session.pendingDiscard == .close, "it asks, as Close and Discard in its menu does")
        #expect(controller.isOpen)
        #expect(session.isRunning)

        session.confirmDiscard()
        #expect(!controller.isOpen)
        session.stop()
        await session.waitUntilIdle()
    }

    // MARK: - Settings

    @Test func commandWStillClosesSettings() throws {
        let harness = try SettingsWindowHarness(section: .general)
        defer { harness.tearDown() }
        harness.layOut()
        let window = harness.window
        var closed = false
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { _ in
            closed = true
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let press = try Self.pressCommandW(in: window)
        #expect(press.closeEnabled)
        #expect(press.handled)
        #expect(closed, "Settings closes")
    }

    // MARK: - The other window items

    /// The Window menu has Minimize, which a chat answers, and Close. The app has no File menu.
    @Test func theWindowMenuHasMinimizeAndClose() {
        let menu = MainMenu.make()
        #expect(menu.items.map(\.title) == ["mac-os-agent", "Edit", "Task", "Window"])
        #expect(MainMenu.windowMenu().items.map(\.title) == ["Minimize", "Close"])
    }
}

/// Makes `NSApp.keyWindow` answer a window of the test's while `body` runs, so a menu item with
/// no target finds it as it would find the real key window. `body` must not suspend: the
/// stand-in is process-wide while it is in place.
@MainActor
enum StandInKeyWindow {
    static func with<T>(_ window: NSWindow, _ body: () throws -> T) rethrows -> T {
        let selector = #selector(getter: NSApplication.keyWindow)
        let method = class_getInstanceMethod(NSApplication.self, selector)!
        let original = method_getImplementation(method)
        let standIn: @convention(block) (NSApplication) -> NSWindow? = { _ in window }
        method_setImplementation(method, imp_implementationWithBlock(standIn))
        defer { method_setImplementation(method, original) }
        return try body()
    }
}
