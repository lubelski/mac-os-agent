import ApplicationServices
import Foundation
import Testing
@testable import MacOSAgentCore

/// Google Chrome opens as a new window on the Space the owner is on. Nothing here opens or
/// scripts an app, or reads a real screen: the Mac is `StandInSystem`, and Apple events are
/// built and never sent.

@Suite struct DisplayTests {
    /// Two displays as AppKit describes them: a primary 1000 by 800 with a 30 point menu bar
    /// and a 50 point Dock, and one to its right, 600 by 1000, whose bottom is 100 points under
    /// the primary's.
    private let screens = [
        (frame: CGRect(x: 0, y: 0, width: 1000, height: 800), visibleFrame: CGRect(x: 0, y: 50, width: 1000, height: 720)),
        (frame: CGRect(x: 1000, y: -100, width: 600, height: 1000), visibleFrame: CGRect(x: 1000, y: -100, width: 600, height: 970)),
    ]
    /// Their visible frames turned over, from the top left: the primary's under its menu bar,
    /// and the right one's from a top 100 points above the primary's.
    private let primary = Display(visibleFrame: CGRect(x: 0, y: 30, width: 1000, height: 720))
    private let right = Display(visibleFrame: CGRect(x: 1000, y: -70, width: 600, height: 970))

    @Test func theDisplayUnderThePointer() {
        func display(_ x: CGFloat, _ y: CGFloat) -> Display? { Display(underPointer: CGPoint(x: x, y: y), screens: screens) }
        #expect(display(500, 400) == primary)
        #expect(display(1200, 0) == right)
        // Where the two meet, the one that holds the point.
        #expect(display(1000, 400) == right)
        // Against the far right edge and the very top.
        #expect(display(1600, 400) == right)
        #expect(display(500, 800) == primary)
        // On none of them, the primary.
        #expect(display(-500, 400) == primary)
        #expect(Display(underPointer: .zero, screens: []) == nil)
    }

    @Test func aWindowIsCenteredInTheVisiblePartAndMadeToFit() {
        #expect(primary.centered(CGSize(width: 600, height: 500)) == CGRect(x: 200, y: 140, width: 600, height: 500))
        #expect(right.centered(CGSize(width: 600, height: 500)) == CGRect(x: 1000, y: 165, width: 600, height: 500))
        // Too wide and too tall.
        #expect(right.centered(CGSize(width: 1400, height: 1200)) == right.visibleFrame)
        // A size that does not halve evenly still lands on whole points.
        #expect(primary.centered(CGSize(width: 601.5, height: 501)) == CGRect(x: 200, y: 140, width: 601, height: 501))
    }
}

@MainActor
@Suite struct NewWindowOpenerTests {
    private static let display = Display(visibleFrame: CGRect(x: 0, y: 30, width: 1000, height: 720))
    private static let chrome = app("Google Chrome", "com.google.Chrome")

    private static func app(_ name: String, _ identifier: String?) -> InstalledApplication {
        InstalledApplication(name: name, bundleIdentifier: identifier, url: URL(filePath: "/Applications/\(name).app"))
    }

    final class StandInSystem: NewWindowSystem {
        var running = true
        var display: Display? = NewWindowOpenerTests.display
        var failure: NewWindowFailure?
        var events: [String] = []

        func isRunning(_ application: InstalledApplication) -> Bool { running }
        func displayUnderPointer() -> Display? { display }
        func openWindow(of application: InstalledApplication, on display: Display) async throws {
            events.append("new window")
            #expect(display == self.display)
            if let failure { throw failure }
        }
    }

    /// What happens when an app is opened, in order.
    private func opening(_ application: InstalledApplication = chrome, _ system: StandInSystem = StandInSystem()) async throws -> [String] {
        let opener = NewWindowOpener(
            system: system, openAsUsual: { system.events.append("as usual: \($0.name)") },
            onFailure: { system.events.append("\($0.name) failed: \($1)") })
        try await opener.open(application)
        return system.events
    }

    @Test func chromeOpensANewWindowWhileItRuns() async throws {
        #expect(try await opening() == ["new window"])
    }

    @Test func chromeLaunchesAsUsualWhenItIsNotRunning() async throws {
        let system = StandInSystem()
        system.running = false
        #expect(try await opening(Self.chrome, system) == ["as usual: Google Chrome"])
    }

    @Test func withNoDisplayChromeOpensAsUsual() async throws {
        let system = StandInSystem()
        system.display = nil
        #expect(try await opening(Self.chrome, system) == ["as usual: Google Chrome"])
    }

    @Test func otherAppsOpenAsUsual() async throws {
        #expect(try await opening(Self.app("Safari", "com.apple.Safari")) == ["as usual: Safari"])
        #expect(try await opening(Self.app("Google Chrome Canary", "com.google.Chrome.canary")) == ["as usual: Google Chrome Canary"])
        #expect(try await opening(Self.app("Google Chrome", nil)) == ["as usual: Google Chrome"])
    }

    /// Something always opens, and what went wrong is said.
    @Test func whenTheWindowFailsChromeOpensAsUsualAndItIsReported() async throws {
        let system = StandInSystem()
        system.failure = .notAllowed
        #expect(try await opening(Self.chrome, system)
            == ["new window", "Google Chrome failed: notAllowed", "as usual: Google Chrome"])
    }

    @Test func aFailureToOpenIsStillThrown() async {
        let system = StandInSystem()
        system.running = false
        let opener = NewWindowOpener(system: system, openAsUsual: { _ in throw CocoaError(.fileNoSuchFile) }, onFailure: { _, _ in })
        await #expect(throws: CocoaError.self) { try await opener.open(Self.chrome) }
    }

    @Test func aFailureSaysWhatToDo() {
        #expect(NewWindowFailure(code: -1743) == .notAllowed)
        #expect(NewWindowFailure(code: -1744) == .notAllowed)
        #expect(NewWindowFailure(code: -1712) == .noAnswer)
        #expect(NewWindowFailure(code: -600) == .failed(-600))
        #expect(NewWindowFailure.notAllowed.message(for: "Google Chrome")
            == "Could not open a new Google Chrome window. Allow mac-os-agent to control Google Chrome in System Settings, Privacy & Security, Automation.")
    }
}

/// The Apple events, as built. None is sent.
@Suite struct BrowserScriptingTests {
    private let browser = BrowserScripting(process: 4321)
    /// A window as a browser's reply names one.
    private let window: NSAppleEventDescriptor = {
        let specifier = NSAppleEventDescriptor.record()
        specifier.setDescriptor(NSAppleEventDescriptor(typeCode: DescType(cWindow)), forKeyword: AEKeyword(keyAEDesiredClass))
        specifier.setDescriptor(.null(), forKeyword: AEKeyword(keyAEContainer))
        specifier.setDescriptor(NSAppleEventDescriptor(enumCode: OSType(formUniqueID)), forKeyword: AEKeyword(keyAEKeyForm))
        specifier.setDescriptor(NSAppleEventDescriptor(string: "77"), forKeyword: AEKeyword(keyAEKeyData))
        return specifier.coerce(toDescriptorType: DescType(typeObjectSpecifier))!
    }()

    @Test func everyEventGoesToTheProcess() {
        let events = [
            browser.makeWindowEvent(), browser.boundsEvent(of: window),
            browser.setBoundsEvent(of: window, to: .zero), browser.activateEvent(),
        ]
        for event in events {
            let address = event.attributeDescriptor(forKeyword: AEKeyword(keyAddressAttr))
            #expect(address?.descriptorType == DescType(typeKernelProcessID))
            #expect(address?.data == withUnsafeBytes(of: Int32(4321)) { Data($0) })
        }
    }

    @Test func makingAWindow() {
        let event = browser.makeWindowEvent()
        #expect(event.eventClass == AEEventClass(kAECoreSuite))
        #expect(event.eventID == AEEventID(kAECreateElement))
        #expect(event.paramDescriptor(forKeyword: AEKeyword(keyAEObjectClass))?.typeCodeValue == OSType(cWindow))
    }

    @Test func theBoundsAreTheNewWindows() throws {
        for event in [browser.boundsEvent(of: window), browser.setBoundsEvent(of: window, to: .zero)] {
            let object = try #require(event.paramDescriptor(forKeyword: keyDirectObject))
            #expect(object.descriptorType == DescType(typeObjectSpecifier))
            let fields = try #require(object.coerce(toDescriptorType: DescType(typeAERecord)))
            #expect(fields.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue == OSType(pBounds))
            let container = try #require(fields.forKeyword(AEKeyword(keyAEContainer)))
            #expect(container.data == window.data)
        }
        #expect(browser.boundsEvent(of: window).eventID == AEEventID(kAEGetData))
        let set = browser.setBoundsEvent(of: window, to: CGRect(x: 1000, y: -70, width: 600, height: 500))
        #expect(set.eventID == AEEventID(kAESetData))
        let list = try #require(set.paramDescriptor(forKeyword: AEKeyword(keyAEData)))
        // Left, top, right, bottom.
        #expect((1...4).map { list.atIndex($0)?.int32Value } == [1000, -70, 1600, 430])
    }

    @Test func readingBounds() throws {
        let rect = CGRect(x: 1000, y: -70, width: 600, height: 500)
        #expect(BrowserScripting.rect(from: BrowserScripting.list(for: rect)) == rect)
        // A QuickDraw rectangle: top, left, bottom, right.
        let numbers: [Int16] = [-70, 1000, 430, 1600]
        let data = numbers.withUnsafeBytes { Data($0) }
        let quickDraw = try #require(NSAppleEventDescriptor(descriptorType: DescType(typeQDRectangle), data: data))
        #expect(BrowserScripting.rect(from: quickDraw) == rect)
        // Nothing usable.
        #expect(BrowserScripting.rect(from: BrowserScripting.list(for: .zero)) == nil)
        #expect(BrowserScripting.rect(from: NSAppleEventDescriptor(string: "bounds")) == nil)
    }
}
