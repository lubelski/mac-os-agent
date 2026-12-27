import CoreGraphics
import Foundation
import MacOSAgentCore
import Testing

@Suite struct ChatSurfaceSizeTests {
    /// A laptop's visible height, below the menu bar.
    let visible: CGFloat = 870

    @Test func itStartsAtTodaysSizeAndTheWindowsMinimum() {
        #expect(ChatSurfaceSize.standard == CGSize(width: 420, height: 560))
        #expect(ChatSurfaceSize.minimum == CGSize(width: 360, height: 420))
    }

    @Test func theBottomEdgeChangesOnlyTheHeight() {
        let size = ChatSurfaceSize.resized(from: ChatSurfaceSize.standard, edge: .bottom, dx: 40, dy: -100, visibleHeight: visible)
        #expect(size == CGSize(width: 420, height: 660))
    }

    @Test func aCornerWidensOnBothSidesSoItStaysUnderThePointer() {
        let right = ChatSurfaceSize.resized(from: ChatSurfaceSize.standard, edge: .bottomRight, dx: 30, dy: 0, visibleHeight: visible)
        #expect(right == CGSize(width: 480, height: 560))
        let left = ChatSurfaceSize.resized(from: ChatSurfaceSize.standard, edge: .bottomLeft, dx: -30, dy: 0, visibleHeight: visible)
        #expect(left == CGSize(width: 480, height: 560))
        let narrower = ChatSurfaceSize.resized(from: ChatSurfaceSize.standard, edge: .bottomLeft, dx: 20, dy: 50, visibleHeight: visible)
        #expect(narrower == CGSize(width: 380, height: 510))
    }

    @Test func itStaysWithinTheLimits() {
        let small = ChatSurfaceSize.resized(from: ChatSurfaceSize.standard, edge: .bottomRight, dx: -500, dy: 500, visibleHeight: visible)
        #expect(small == ChatSurfaceSize.minimum)
        let large = ChatSurfaceSize.resized(from: ChatSurfaceSize.standard, edge: .bottomRight, dx: 500, dy: -2000, visibleHeight: visible)
        #expect(large == CGSize(width: 720, height: visible - ChatSurfaceSize.screenMargin))
    }

    @Test func aKeptSizeTooLargeForThisScreenIsClampedWhereItIsShownNotForgotten() throws {
        let defaults = try #require(UserDefaults(suiteName: "ChatSurfaceSizeTests-\(UUID().uuidString)"))
        let memory = ChatSurfaceMemory(defaults: defaults)
        #expect(memory.popoverSize == ChatSurfaceSize.standard)
        memory.popoverSize = CGSize(width: 700, height: 1300)
        // A small screen shows it shorter.
        #expect(ChatSurfaceSize.clamped(memory.popoverSize, visibleHeight: 760) == CGSize(width: 700, height: 712))
        // What is kept is unchanged, so a taller screen gets it back.
        #expect(memory.popoverSize == CGSize(width: 700, height: 1300))
        #expect(ChatSurfaceSize.clamped(memory.popoverSize, visibleHeight: 1400) == CGSize(width: 700, height: 1300))
    }

    @Test func aScreenShorterThanTheMinimumStillGetsTheMinimum() {
        #expect(ChatSurfaceSize.maximumHeight(visibleHeight: 300) == ChatSurfaceSize.minimum.height)
        #expect(ChatSurfaceSize.clamped(ChatSurfaceSize.standard, visibleHeight: 300).height == ChatSurfaceSize.minimum.height)
    }

    @Test func aBadKeptSizeReadsAsTheStandardOne() throws {
        let defaults = try #require(UserDefaults(suiteName: "ChatSurfaceSizeTests-\(UUID().uuidString)"))
        defaults.set([0.0, -3.0], forKey: ChatSurfaceMemory.popoverSizeKey)
        #expect(ChatSurfaceMemory(defaults: defaults).popoverSize == ChatSurfaceSize.standard)
        defaults.set("wide", forKey: ChatSurfaceMemory.popoverSizeKey)
        #expect(ChatSurfaceMemory(defaults: defaults).popoverSize == ChatSurfaceSize.standard)
        #expect(ChatSurfaceMemory(defaults: nil).popoverSize == ChatSurfaceSize.standard)
    }
}
