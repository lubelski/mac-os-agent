import ApplicationServices
import Foundation

/// Opens a window in a running browser through Apple events, the way AppleScript does.
///
/// The events are sent to a process rather than a bundle identifier, so one is never sent to
/// another copy, and never launches the browser. Everything that sends waits for an answer, so
/// call it off the main thread.
struct BrowserScripting: Sendable {
    /// How long the browser may take to answer one event, in seconds.
    static let timeout: TimeInterval = 5

    let process: pid_t

    // MARK: - Sending

    /// Whether macOS lets this app control the browser, as `noErr`. The first time, macOS asks
    /// the owner, and this waits for their answer.
    func isAllowed() -> OSStatus {
        let target = NSAppleEventDescriptor(processIdentifier: process)
        // The address points inside `target`, which has to outlive the wait.
        return withExtendedLifetime(target) {
            guard let address = target.aeDesc else { return OSStatus(procNotFound) }
            return AEDeterminePermissionToAutomateTarget(address, AEEventClass(typeWildCard), AEEventID(typeWildCard), true)
        }
    }

    /// Makes a window in the middle of a display. It is on the Space showing there, since the
    /// browser has not come forward yet. `activate` is what brings it forward, and it has to
    /// be after. Throws only when there is no new window: one that could not be moved is still
    /// one the owner can use.
    func openWindow(on display: Display) throws {
        let reply = try send(makeWindowEvent())
        guard let window = reply.paramDescriptor(forKeyword: keyDirectObject) else { return }
        guard let current = try? send(boundsEvent(of: window)).paramDescriptor(forKeyword: keyDirectObject),
              let bounds = Self.rect(from: current) else { return }
        _ = try? send(setBoundsEvent(of: window, to: display.centered(bounds.size)))
    }

    /// Brings the browser to the front.
    func activate() throws {
        _ = try send(activateEvent())
    }

    private func send(_ event: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: Self.timeout)
        // An event that arrived and could not be carried out says so in its reply.
        if let error = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, error != 0 {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(error))
        }
        return reply
    }

    // MARK: - The events

    /// `make new window`
    func makeWindowEvent() -> NSAppleEventDescriptor {
        let event = event(AEEventClass(kAECoreSuite), AEEventID(kAECreateElement))
        event.setParam(NSAppleEventDescriptor(typeCode: DescType(cWindow)), forKeyword: AEKeyword(keyAEObjectClass))
        return event
    }

    /// `get bounds of window`
    func boundsEvent(of window: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let event = event(AEEventClass(kAECoreSuite), AEEventID(kAEGetData))
        event.setParam(Self.bounds(of: window), forKeyword: keyDirectObject)
        return event
    }

    /// `set bounds of window to {left, top, right, bottom}`
    func setBoundsEvent(of window: NSAppleEventDescriptor, to rect: CGRect) -> NSAppleEventDescriptor {
        let event = event(AEEventClass(kAECoreSuite), AEEventID(kAESetData))
        event.setParam(Self.bounds(of: window), forKeyword: keyDirectObject)
        event.setParam(Self.list(for: rect), forKeyword: AEKeyword(keyAEData))
        return event
    }

    /// `activate`
    func activateEvent() -> NSAppleEventDescriptor {
        event(AEEventClass(kAEMiscStandards), AEEventID(kAEActivate))
    }

    private func event(_ eventClass: AEEventClass, _ id: AEEventID) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(
            eventClass: eventClass, eventID: id,
            targetDescriptor: NSAppleEventDescriptor(processIdentifier: process),
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    /// The object specifier for a window's bounds.
    private static func bounds(of window: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let specifier = NSAppleEventDescriptor.record()
        specifier.setDescriptor(NSAppleEventDescriptor(typeCode: DescType(cProperty)), forKeyword: AEKeyword(keyAEDesiredClass))
        specifier.setDescriptor(window, forKeyword: AEKeyword(keyAEContainer))
        specifier.setDescriptor(NSAppleEventDescriptor(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
        specifier.setDescriptor(NSAppleEventDescriptor(typeCode: DescType(pBounds)), forKeyword: AEKeyword(keyAEKeyData))
        return specifier.coerce(toDescriptorType: DescType(typeObjectSpecifier)) ?? specifier
    }

    // MARK: - Rectangles

    /// A rectangle as AppleScript writes one: left, top, right, bottom.
    static func list(for rect: CGRect) -> NSAppleEventDescriptor {
        let list = NSAppleEventDescriptor.list()
        for value in [rect.minX, rect.minY, rect.maxX, rect.maxY] {
            list.insert(NSAppleEventDescriptor(int32: Int32(value.rounded())), at: 0)
        }
        return list
    }

    /// A rectangle from a reply, which is a QuickDraw one or a list.
    static func rect(from descriptor: NSAppleEventDescriptor) -> CGRect? {
        let edges: (left: Int, top: Int, right: Int, bottom: Int)
        if descriptor.descriptorType == DescType(typeQDRectangle) {
            // Four 16-bit numbers in an order of their own.
            let size = 2
            let data = descriptor.data
            guard data.count == 4 * size else { return nil }
            let numbers = data.withUnsafeBytes { bytes in
                (0..<4).map { Int(bytes.loadUnaligned(fromByteOffset: $0 * size, as: Int16.self)) }
            }
            edges = (left: numbers[1], top: numbers[0], right: numbers[3], bottom: numbers[2])
        } else if descriptor.descriptorType == DescType(typeAEList), descriptor.numberOfItems == 4 {
            let numbers = (1...4).map { Int(descriptor.atIndex($0)?.int32Value ?? 0) }
            edges = (left: numbers[0], top: numbers[1], right: numbers[2], bottom: numbers[3])
        } else {
            return nil
        }
        guard edges.right > edges.left, edges.bottom > edges.top else { return nil }
        return CGRect(x: edges.left, y: edges.top, width: edges.right - edges.left, height: edges.bottom - edges.top)
    }
}
