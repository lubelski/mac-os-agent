import AppKit
import Foundation
import MacOSAgentCore
import Testing
@testable import mac_os_agent

/// The drawer's layouts and leaving it, the menu bar icon's unread dot, and the app's name.
/// Real panels on stand-in screens with a defaults suite of their own. No window goes on
/// screen, and nothing reads or writes the owner's preferences.
@MainActor
@Suite(.serialized) struct NamedAgentsPolishTests {
    init() { _ = NSApplication.shared }

    private let data = FileManager.default.temporaryDirectory
        .appending(path: "mac-os-agent-polish-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let suiteName = "mac-os-agent-polish-\(UUID().uuidString)"
    private let standIn = StandInScreens()
    private let recorder = WindowRecorder()

    private struct Harness {
        let chats: AgentChats
        let defaults: UserDefaults
        let roster: AgentRoster
        let add: (AgentEntry) -> Void
    }

    private func makeHarness(mode: ChatsOpenIn, agents: [AgentEntry]? = nil, defaults existing: UserDefaults? = nil) throws -> Harness {
        let defaults = try existing ?? #require(UserDefaults(suiteName: suiteName))
        let roster = AgentRoster.inMemory(agents ?? [
            AgentEntry(.first, model: "gpt-6-luna"),
            AgentEntry(id: "bob", name: "Bob", subtitle: "Files and folders", model: "gpt-6.2-sol"),
        ])
        let factory = AgentFactory(
            providerAccess: .gateway(URL(string: "http://127.0.0.1:9")!), installationID: UUID(), dataFolder: data,
            skills: SkillLibrary(folder: data.appending(path: "skills"), settingsFile: data.appending(path: "skill-settings.json")),
            usageLog: nil, images: ImageFolder(folder: data.appending(path: "images", directoryHint: .isDirectory)),
            runScriptHelper: nil)
        let shared = AgentSession.Shared(toolSources: [:], instantActions: InstantActions(), skillCommands: nil)
        let standIn = standIn
        let recorder = recorder
        let chats = AgentChats(roster: roster, usageLog: nil, defaults: defaults) { session, keys in
            let panel = SummonPanel(
                session: session, remembersFrame: false, placementDefaults: defaults, placementKeys: keys,
                screens: { standIn.screens }, mouseLocation: { standIn.mouse })
            panel.orderIn = { _, makeKey in recorder.orderedIn.append(makeKey) }
            panel.orderAway = { _ in recorder.orderedAway += 1 }
            panel.drivesSlidesWithTheDisplay = false
            panel.reduceMotion = { true }
            return panel
        }
        chats.mode = mode
        let add: (AgentEntry) -> Void = { entry in
            chats.add(AgentRuntime(
                entry, factory: factory, roster: roster, account: ModelAccount(signedIn: true), problems: ProblemLog(),
                mcpSettings: nil, shared: shared))
        }
        for entry in roster.agents { add(entry) }
        return Harness(chats: chats, defaults: defaults, roster: roster, add: add)
    }

    private func tearDown(_ harness: Harness) {
        for id in harness.chats.order { harness.chats.remove(agentID: id) }
        harness.defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: data)
    }

    // MARK: - Layouts beside the drawer

    @Test func thePanelMenuGreysSlideOverAndSaysWhy() {
        let reason = AgentChats.slideOverUnavailableReason
        let menu = PanelMenu(current: .centered, slideOverUnavailable: reason).menu
        for preset in PanelPreset.allCases {
            let item = menu.items.first { $0.representedObject as? String == preset.rawValue }
            #expect(item?.isEnabled == (preset.slideOverEdge == nil), "\(preset)")
        }
        #expect(menu.items.contains { $0.title == reason && !$0.isEnabled })
        // Without a reason, every layout can be chosen.
        let open = PanelMenu(current: .centered).menu
        let allEnabled = open.items.filter { $0.representedObject != nil }.allSatisfy { $0.isEnabled }
        #expect(allEnabled)
        #expect(!open.items.contains { $0.title == reason })
    }

    /// A chat in the drawer stays Centered and keeps its own layout to go back to.
    @Test func aChatInTheDrawerIsCenteredAndGoesBackToItsLayout() throws {
        let harness = try makeHarness(mode: .windowEach)
        defer { tearDown(harness) }
        let bob = try #require(harness.chats.panel(for: "bob"))
        bob.choose(.slideOverRight)
        harness.chats.mode = .drawer
        #expect(bob.placement.preset == .centered)
        #expect(bob.placement.slideOverUnavailable == AgentChats.slideOverUnavailableReason)
        bob.choose(.slideOverLeft)
        #expect(bob.placement.preset == .centered, "slide over cannot be chosen beside the drawer")
        harness.chats.mode = .windowEach
        #expect(bob.placement.preset == .slideOverRight)
        #expect(bob.placement.slideOverUnavailable == nil)
    }

    // MARK: - Leaving the drawer

    /// Each chat goes back to its own frame, so they no longer sit on top of each other.
    @Test func leavingTheDrawerPutsEachChatBackWhereItWas() throws {
        let harness = try makeHarness(mode: .windowEach)
        defer { tearDown(harness) }
        let mac = try #require(harness.chats.panel(for: "first"))
        let bob = try #require(harness.chats.panel(for: "bob"))
        harness.chats.showChat(agentID: "first")
        harness.chats.showChat(agentID: "bob")
        let macOwn = try #require(mac.placedFrame)
        let bobOwn = try #require(bob.placedFrame)
        #expect(macOwn != bobOwn)

        harness.chats.mode = .drawer
        harness.chats.showChat(agentID: "bob")
        #expect(bob.placedFrame == macOwn, "Bob took the drawer's frame")
        harness.chats.mode = .windowEach
        #expect(mac.placedFrame == macOwn)
        #expect(bob.placedFrame == bobOwn)
        #expect(harness.chats.savedPlaces.isEmpty)
        #expect(harness.defaults.object(forKey: AgentChats.savedPlacesKey) == nil)
    }

    /// The places are kept across a launch with the drawer on.
    @Test func theSavedPlacesOutlastALaunch() throws {
        let harness = try makeHarness(mode: .windowEach)
        defer { tearDown(harness) }
        harness.chats.showChat(agentID: "first")
        harness.chats.showChat(agentID: "bob")
        let bobOwn = try #require(harness.chats.panel(for: "bob")?.placedFrame)
        harness.chats.mode = .drawer
        let read = AgentChats.readSavedPlaces(harness.defaults)
        #expect(read["bob"] == AgentChats.SavedPlace(preset: .centered, frame: bobOwn))
        #expect(read.keys.sorted() == ["bob", "first"])
    }

    /// An agent added while the drawer is on has no place of its own, so it cascades from the
    /// one before it when the drawer goes.
    @Test func anAgentAddedInTheDrawerCascadesOnTheWayOut() throws {
        let harness = try makeHarness(mode: .drawer)
        defer { tearDown(harness) }
        harness.chats.showChat(agentID: "first")
        let jane = AgentEntry(id: "jane", name: "Jane", subtitle: "Research and writing", model: "gpt-6-luna")
        harness.roster.update { $0.agents.append(jane) }
        harness.add(jane)
        harness.chats.showChat(agentID: "jane")
        #expect(harness.chats.savedPlaces["jane"]?.frame == nil)
        // Mac is the chat on screen when the drawer goes, so Jane is put away with no place.
        harness.chats.showChat(agentID: "first")
        harness.chats.mode = .windowEach
        harness.chats.showChat(agentID: "bob")
        let bob = try #require(harness.chats.panel(for: "bob")?.placedFrame)
        harness.chats.showChat(agentID: "jane")
        let janeFrame = try #require(harness.chats.panel(for: "jane")?.placedFrame)
        #expect(janeFrame.minX == bob.minX + PanelGeometry.cascadeStep)
        #expect(janeFrame.maxY == bob.maxY - PanelGeometry.cascadeStep)
    }

    // MARK: - The menu bar icon

    @Test func theIconHasADotWhileRepliesAreUnreadAndStaysATemplate() throws {
        let plain = StatusIcon.image(.idle, description: "mac-os-agent", unread: false)
        let dotted = StatusIcon.image(.idle, description: "mac-os-agent", unread: true)
        #expect(plain.isTemplate && dotted.isTemplate)
        // Every state on one canvas, so nothing in the menu bar moves when it changes.
        for state in StatusIcon.State.allCases {
            #expect(StatusIcon.image(state, description: "mac-os-agent", unread: false).size == StatusIcon.canvas)
        }
        #expect(dotted.size == StatusIcon.canvas)
        #expect(plain.accessibilityDescription == "mac-os-agent")
        #expect(dotted.accessibilityDescription == "mac-os-agent, with unread replies")
        // Its top right corner is drawn, where the dot is, and the plain one's is not.
        #expect(alpha(dotted, atTopRight: true) > 0.5)
        if let folder = ProcessInfo.processInfo.environment["MAC_OS_AGENT_RENDER_STATUS_ICON"] {
            try writePNG(plain, to: URL(filePath: folder).appending(path: "status-icon.png"))
            try writePNG(dotted, to: URL(filePath: folder).appending(path: "status-icon-unread.png"))
        }
    }

    /// The dot follows the session: a reply while its window is away tells the app, and so
    /// does the window coming back.
    @Test func anUnreadChangeTellsTheApp() async throws {
        let thread = try ThreadStore(fileURL: data.appending(path: "thread.jsonl"))
        defer { try? FileManager.default.removeItem(at: data) }
        let session = AgentSession(
            loop: AgentLoop(provider: EchoProvider(), thread: thread, tools: []), account: ModelAccount(signedIn: true))
        var changes = 0
        session.onStatusChange = { changes += 1 }
        session.windowIsAttended = { false }
        session.draft = "hello"
        session.submit()
        await session.waitUntilIdle()
        #expect(session.unreadReplies.count == 1)
        let before = changes
        session.windowAttended()
        #expect(changes == before + 1)
        session.windowAttended()
        #expect(changes == before + 1, "nothing to clear the second time")
    }

    // MARK: - The app's name

    @Test func theMenuNamesTheAppByTheBundlesName() throws {
        // The bundle the app ships with names it "mac-os-agent", display name and name alike.
        let plist = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Resources/Info.plist")
        if let data = try? Data(contentsOf: plist),
           let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        {
            #expect(info["CFBundleDisplayName"] as? String == "mac-os-agent")
        }
        // A run with no app bundle, as here, reads the same name.
        #expect(AppName.display() == "mac-os-agent")
    }

    // MARK: - Helpers

    private func alpha(_ image: NSImage, atTopRight: Bool) -> CGFloat {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(image.size.width), pixelsHigh: Int(image.size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: CGRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        let x = Int(image.size.width) - Int(StatusIcon.dotSize / 2) - 1
        let y = Int(StatusIcon.dotSize / 2) + 1
        return rep.colorAt(x: x, y: y)?.alphaComponent ?? 0
    }

    private func writePNG(_ image: NSImage, to url: URL) throws {
        let scale: CGFloat = 4
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
