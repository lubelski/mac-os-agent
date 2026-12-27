import Foundation

/// How the go-ahead card shows a shell script in a chat: the same height for any script. A
/// script that fits shows whole. A longer one shows its first lines, the next one faded, and
/// how many lines are left, and offers the whole script in a window of its own.
public struct GoAheadScriptPreview: Equatable, Sendable {
    /// The lines shown in full.
    public static let shownLines = 3
    /// A line longer than this is cut short in the card, so the window is offered for it.
    public static let longestLine = 80

    public var lines: [String]
    /// The line after the shown ones, drawn fading out. Nil when the script fits.
    public var faded: String?
    /// The lines after the faded one, counted in the card as "3 more lines".
    public var remaining: Int
    /// True when the card cannot show the whole script, so it offers the window.
    public var offersWindow: Bool

    public init(_ script: String) {
        let all = script.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let trimmed = Array(all.reversed().drop { $0.trimmingCharacters(in: .whitespaces).isEmpty }.reversed())
        let lines = trimmed.isEmpty ? [""] : trimmed
        let fits = lines.count <= Self.shownLines + 1
        if fits {
            self.lines = lines
            faded = nil
            remaining = 0
        } else {
            self.lines = Array(lines.prefix(Self.shownLines))
            faded = lines[Self.shownLines]
            remaining = lines.count - Self.shownLines - 1
        }
        offersWindow = !fits || lines.contains { $0.count > Self.longestLine }
    }

    /// "1 more line", "3 more lines", or nil when none are left.
    public var remainingText: String? {
        switch remaining {
        case 0: nil
        case 1: "1 more line"
        default: "\(remaining) more lines"
        }
    }

    /// The whole script's lines, numbered from 1, for the window.
    public static func numbered(_ script: String) -> [(number: Int, text: String)] {
        script.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { ($0.offset + 1, String($0.element)) }
    }
}
