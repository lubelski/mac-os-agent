import ApplicationServices
import Foundation
import Testing
@testable import MacOSAgentCore

/// Google Chrome opens on the Space the owner is on. Nothing here opens, raises, or scripts an
/// app, or reads a real screen: the Mac is `StandInSystem`, and Apple events are built and
/// never sent.

/// Two displays as AppKit describes them: a primary 1000 by 800 with a 30 point menu bar, and
/// one to its right, 600 by 1000, whose bottom is 100 points under the primary's.
private let primary = (frame: CGRect(x: 0, y: 0, width: 1000, height: 800), visibleFrame: CGRect(x: 0, y: 50, width: 1000, height: 720))
private let right = (frame: CGRect(x: 1000, y: -100, width: 600, height: 1000), visibleFrame: CGRect(x: 1000, y: -100, width: 600, height: 970))

private func layout(pointer: CGPoint) -> DisplayLayout { DisplayLayout(screens: [primary, right], pointer: pointer) }

private let onPrimary = CGPoint(x: 500, y: 400)
private let onRight = CGPoint(x: 1200, y: 0)
private let primaryDisplay = layout(pointer: onPrimary).displays[0]
private let rightDisplay = layout(pointer: onPrimary).displays[1]
/// Frames in top-left coordinates, one well inside each display.
private let primaryFrame = CGRect(x: 100, y: 100, width: 600, height: 500)
private let rightFrame = CGRect(x: 1050, y: 50, width: 500, height: 500)

@MainActor private func window(_ frame: CGRect?, isStandard: Bool = true, isMinimized: Bool = false) -> ApplicationWindow {
    ApplicationWindow(frame: frame, isStandard: isStandard, isMinimized: isMinimized) { true }
}

@Suite struct DisplayLayoutTests {
    @Test func screensAreTurnedOverToTheTopLeft() {
        #expect(primaryDisplay.frame == CGRect(x: 0, y: 0, width: 1000, height: 800))
        // The menu bar is now at the top, and the Dock's 50 points at the bottom.
        #expect(primaryDisplay.visibleFrame == CGRect(x: 0, y: 30, width: 1000, height: 720))
        // Its top is 100 points above the primary's.
        #expect(rightDisplay.frame == CGRect(x: 1000, y: -100, width: 600, height: 1000))
        #expect(rightDisplay.visibleFrame == CGRect(x: 1000, y: -70, width: 600, height: 970))
    }

    @Test func thePointersDisplay() {
        #expect(layout(pointer: onPrimary).displayUnderPointer == primaryDisplay)
        #expect(layout(pointer: onRight).displayUnderPointer == rightDisplay)
        // Where the two meet, the one that holds the point.
        #expect(layout(pointer: CGPoint(x: 1000, y: 400)).displayUnderPointer == rightDisplay)
        // Against the far right edge and the very top.
        #expect(layout(pointer: CGPoint(x: 1600, y: 400)).displayUnderPointer == rightDisplay)
        #expect(layout(pointer: CGPoint(x: 500, y: 800)).displayUnderPointer == primaryDisplay)
        // On none of them, the primary.
        #expect(layout(pointer: CGPoint(x: -500, y: 400)).displayUnderPointer == primaryDisplay)
        #expect(DisplayLayout(screens: [], pointer: .zero).displayUnderPointer == nil)
    }

    @Test func theDisplayThatHoldsMostOfAWindow() {
        let displays = layout(pointer: onPrimary)
        #expect(displays.display(holdingMostOf: primaryFrame) == primaryDisplay)
        #expect(displays.display(holdingMostOf: rightFrame) == rightDisplay)
        // Across both, 100 points on the primary and 300 on the right.
        #expect(displays.display(holdingMostOf: CGRect(x: 900, y: 100, width: 400, height: 300)) == rightDisplay)
        #expect(displays.display(holdingMostOf: CGRect(x: 5000, y: 5000, width: 400, height: 300)) == nil)
    }

    @Test func aWindowIsCenteredInTheVisiblePartAndMadeToFit() {
        #expect(primaryDisplay.centered(CGSize(width: 600, height: 500)) == CGRect(x: 200, y: 140, width: 600, height: 500))
        #expect(rightDisplay.centered(CGSize(width: 600, height: 500)) == CGRect(x: 1000, y: 165, width: 600, height: 500))
        // Too wide and too tall.
        #expect(rightDisplay.centered(CGSize(width: 1400, height: 1200)) == rightDisplay.visibleFrame)
        // A size that does not halve evenly still lands on whole points.
        #expect(primaryDisplay.centered(CGSize(width: 601.5, height: 501)) == CGRect(x: 200, y: 140, width: 601, height: 501))
    }
}

@MainActor
@Suite struct CurrentSpaceDecisionTests {
    @Test func aWindowOnThePointersDisplayComesForward() {
        let windows = ApplicationWindows.listed([window(rightFrame), window(primaryFrame), window(primaryFrame)])
        // The frontmost of the ones there, whatever is in front on another display.
        #expect(CurrentSpaceOpening.decide(windows, in: layout(pointer: onPrimary)) == .bringForward(index: 1))
        #expect(CurrentSpaceOpening.decide(windows, in: layout(pointer: onRight)) == .bringForward(index: 0))
    }

    @Test func withNoWindowThereANewOneOpens() {
        func decide(_ windows: [ApplicationWindow]) -> CurrentSpaceOpening {
            CurrentSpaceOpening.decide(.listed(windows), in: layout(pointer: onPrimary))
        }
        let new = CurrentSpaceOpening.newWindow(primaryDisplay)
        #expect(decide([]) == new)
        #expect(decide([window(rightFrame)]) == new, "on another display")
        #expect(decide([window(primaryFrame, isMinimized: true)]) == new)
        #expect(decide([window(primaryFrame, isStandard: false)]) == new, "picture in picture, for one")
        #expect(decide([window(nil)]) == new)
    }

    @Test func notRunningOrUnreadableOpensAsUsual() {
        #expect(CurrentSpaceOpening.decide(.notRunning, in: layout(pointer: onPrimary)) == .asUsual)
        #expect(CurrentSpaceOpening.decide(.unreadable, in: layout(pointer: onPrimary)) == .asUsual)
        #expect(CurrentSpaceOpening.decide(.listed([]), in: DisplayLayout(screens: [], pointer: .zero)) == .asUsual)
    }
}

@MainActor
@Suite struct CurrentSpaceOpenerTests {
    /// What happened, in order.
    final class Recorder {
        var events: [String] = []
    }

    final class StandInSystem: CurrentSpaceSystem {
        let recorder: Recorder
        var found: ApplicationWindows = .notRunning
        var opensWindows = true

        init(_ recorder: Recorder) { self.recorder = recorder }

        func displayLayout() -> DisplayLayout {
            recorder.events.append("pointer")
            return layout(pointer: onPrimary)
        }

        func windows(of application: InstalledApplication) async -> ApplicationWindows {
            recorder.events.append("windows")
            return found
        }

        func openWindow(of application: InstalledApplication, on display: Display) async -> Bool {
            recorder.events.append(display == primaryDisplay ? "new window" : "new window elsewhere")
            return opensWindows
        }
    }

    private static func app(_ name: String, _ identifier: String?) -> InstalledApplication {
        InstalledApplication(name: name, bundleIdentifier: identifier, url: URL(filePath: "/Applications/\(name).app"))
    }

    private static let chrome = app("Google Chrome", "com.google.Chrome")

    private func opening(
        _ application: InstalledApplication = chrome, found: ApplicationWindows = .notRunning, opensWindows: Bool = true
    ) async throws -> [String] {
        let recorder = Recorder()
        let system = StandInSystem(recorder)
        system.found = found
        system.opensWindows = opensWindows
        let opener = CurrentSpaceOpener(system: system) { recorder.events.append("as usual: \($0.name)") }
        try await opener.open(application)
        return recorder.events
    }

    @Test func otherAppsOpenAsUsualAndNothingIsLookedAt() async throws {
        #expect(try await opening(Self.app("Safari", "com.apple.Safari")) == ["as usual: Safari"])
        #expect(try await opening(Self.app("Google Chrome Canary", "com.google.Chrome.canary")) == ["as usual: Google Chrome Canary"])
        #expect(try await opening(Self.app("Google Chrome", nil)) == ["as usual: Google Chrome"])
    }

    @Test func aWindowHereComesForwardAndNothingElseOpens() async throws {
        var raised = 0
        let here = ApplicationWindow(frame: primaryFrame) { raised += 1; return true }
        #expect(try await opening(found: .listed([window(rightFrame), here])) == ["pointer", "windows"])
        #expect(raised == 1)
    }

    @Test func aNewWindowOpensOnThePointersDisplay() async throws {
        #expect(try await opening(found: .listed([window(rightFrame)])) == ["pointer", "windows", "new window"])
    }

    @Test func chromeOpensAsUsualWhenItIsNotRunningOrCannotBeRead() async throws {
        #expect(try await opening(found: .notRunning) == ["pointer", "windows", "as usual: Google Chrome"])
        #expect(try await opening(found: .unreadable) == ["pointer", "windows", "as usual: Google Chrome"])
    }

    /// Something always opens.
    @Test func chromeOpensAsUsualWhenTheOtherWayFails() async throws {
        #expect(try await opening(found: .listed([]), opensWindows: false)
            == ["pointer", "windows", "new window", "as usual: Google Chrome"])
        let stuck = ApplicationWindow(frame: primaryFrame) { false }
        #expect(try await opening(found: .listed([stuck])) == ["pointer", "windows", "as usual: Google Chrome"])
    }

    @Test func aFailureToOpenIsStillReported() async {
        let opener = CurrentSpaceOpener(system: StandInSystem(Recorder())) { _ in throw CocoaError(.fileNoSuchFile) }
        await #expect(throws: CocoaError.self) { try await opener.open(Self.chrome) }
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
