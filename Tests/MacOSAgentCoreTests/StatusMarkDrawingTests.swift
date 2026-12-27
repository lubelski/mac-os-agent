import CoreGraphics
import Foundation
import MacOSAgentCore
import Testing

@Suite struct StatusMarkDrawingTests {
    /// The alpha of one pixel, counted from the top left.
    private func alpha(_ image: CGImage, x: Int, y: Int) throws -> UInt8 {
        let data = try #require(image.dataProvider?.data as Data?)
        return data[y * image.bytesPerRow + x * 4 + 3]
    }

    @Test func everyStateHasTheSameCanvasAtEveryScale() throws {
        for scale: CGFloat in [1, 2, 4] {
            for state in StatusMarkDrawing.State.allCases {
                let image = try #require(StatusMarkDrawing.image(state, scale: scale))
                #expect(image.width == Int(StatusMarkDrawing.canvas.width * scale))
                #expect(image.height == Int(StatusMarkDrawing.canvas.height * scale))
            }
        }
    }

    @Test func theBarsStraightEdgesAreWholePixelsAt1xAnd2x() throws {
        let bar = StatusMarkDrawing.bar
        for scale: CGFloat in [1, 2] {
            let image = try #require(StatusMarkDrawing.image(.idle, scale: scale))
            let line = Int(StatusMarkDrawing.lineWidth(scale: scale) * scale)
            // Down the middle of the bottom edge: the outline's pixels solid, the next clear.
            let x = Int(bar.midX * scale)
            let bottom = Int((StatusMarkDrawing.canvas.height - bar.minY) * scale) - 1
            for offset in 0..<line {
                #expect(try alpha(image, x: x, y: bottom - offset) == 255, "scale \(scale)")
            }
            #expect(try alpha(image, x: x, y: bottom - line) == 0, "scale \(scale)")
            #expect(try alpha(image, x: x, y: bottom + 1) == 0, "scale \(scale)")
        }
    }

    @Test func idleHasTheCursorAndWorkingHasDotsInItsPlace() throws {
        let scale: CGFloat = 2
        let bar = StatusMarkDrawing.bar
        let middle = Int((StatusMarkDrawing.canvas.height - bar.midY) * scale)
        let cursorX = Int((bar.minX + 4) * scale) + 1
        let idle = try #require(StatusMarkDrawing.image(.idle, scale: scale))
        let working = try #require(StatusMarkDrawing.image(.working, scale: scale))
        // Near the cursor's top, above where the dots run.
        let upper = middle - 4
        #expect(try alpha(idle, x: cursorX, y: upper) == 255)
        #expect(try alpha(working, x: cursorX, y: upper) == 0)
        #expect(try alpha(working, x: Int(bar.midX * scale), y: middle) > 200)
        #expect(try alpha(idle, x: Int(bar.midX * scale), y: middle) == 0)
    }
}
