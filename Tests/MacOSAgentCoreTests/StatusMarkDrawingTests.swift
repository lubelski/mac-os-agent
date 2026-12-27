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

    @Test func theTrianglesUprightEdgeIsAWholePixelAt1xAnd2x() throws {
        let left = StatusMarkDrawing.left
        for scale: CGFloat in [1, 2] {
            let image = try #require(StatusMarkDrawing.image(.idle, scale: scale))
            let middle = Int(StatusMarkDrawing.canvas.height / 2 * scale)
            #expect(try alpha(image, x: Int(left * scale), y: middle) == 255, "scale \(scale)")
            #expect(try alpha(image, x: Int(left * scale) - 1, y: middle) == 0, "scale \(scale)")
        }
    }

    @Test func theTriangleLooksCenteredBySittingALittleRightOfTheMiddle() {
        // Its box's middle is right of the canvas's, by less than a point and a half.
        let width = StatusMarkDrawing.side * (3 as CGFloat).squareRoot() / 2
        let boxMiddle = StatusMarkDrawing.left + width / 2
        #expect(boxMiddle > StatusMarkDrawing.canvas.width / 2)
        #expect(boxMiddle - StatusMarkDrawing.canvas.width / 2 < 1.5)
    }

    @Test func workingIsThreeTrianglesInARowWithinTheCanvas() throws {
        let scale: CGFloat = 2
        let image = try #require(StatusMarkDrawing.image(.working, scale: scale))
        let middle = Int((StatusMarkDrawing.canvas.height - StatusMarkDrawing.workingMidY) * scale)
        let width = StatusMarkDrawing.workingSide * (3 as CGFloat).squareRoot() / 2
        #expect(StatusMarkDrawing.workingLefts.count == 3)
        #expect((StatusMarkDrawing.workingLefts.last ?? 0) + width <= StatusMarkDrawing.canvas.width)
        for left in StatusMarkDrawing.workingLefts {
            // Each one is drawn just right of its upright edge, and the gap after it is clear.
            #expect(try alpha(image, x: Int(left * scale) + 1, y: middle) > 100)
            #expect(try alpha(image, x: Int((left + width) * scale) + 1, y: middle) == 0)
        }
    }
}
