import Foundation

/// An app the chat surface's field would open on Return, with the rest of its name to draw
/// after the insertion point.
public struct ChatFieldAppMatch: Sendable, Equatable {
    /// The candidate Return takes, as the instant actions have it.
    public var candidate: InstantActionCandidate
    public var application: InstalledApplication
    /// The rest of the name after what is typed, such as "ari" after "saf" for Safari, or "ome"
    /// after "chr" for Google Chrome. Empty once the name, or the word, is typed in full.
    public var rest: String

    public init(candidate: InstantActionCandidate, application: InstalledApplication, rest: String) {
        self.candidate = candidate
        self.application = application
        self.rest = rest
    }
}

/// When the chat surface's field reads as an app to open, as an autocomplete: the "Open apps
/// from the chat's field" experiment. It is stricter than the main panel's instant row, since
/// the surface is for talking to an agent, and a message must never be taken for an app.
///
/// A draft is an app only when every one of these holds:
/// - It is one line, with no image attached, of at least `minimumLength` characters.
/// - The whole draft, ignoring case and accents, is the start of the app's name, or of the
///   name from one of its words on: "saf" for Safari, "chr" or "google c" for Google Chrome.
///   "open safari" is not, and neither is "open safari and find my tabs".
/// - The instant actions' rule offers the app, and only it: the draft passes the panel's guards
///   against short everyday words and sentence fragments, and the app is the matcher's clear
///   first choice, with no close second to choose between. So "find" offers neither Finder nor
///   Find My, and "s" offers nothing.
/// - It is an app, not a quick action.
///
/// It reads only what the instant actions already hold in memory, so it never waits and never
/// reads the disk.
public enum ChatFieldAppCompletion {
    /// The fewest characters that can match. One character is the start of most messages.
    public static let minimumLength = 2

    /// The match for a draft, given the apps-only suggestion the instant actions make for it,
    /// or nil when Return sends the draft to the agent.
    /// - Parameters:
    ///   - draft: the field's text, exactly as typed.
    ///   - hasAttachments: true while an image is attached, which always goes to the agent.
    ///   - suggestion: what the instant actions offer for `draft` from the apps alone.
    public static func match(draft: String, hasAttachments: Bool, suggestion: InstantActionSuggestion?) -> ChatFieldAppMatch? {
        guard !hasAttachments, draft.count >= minimumLength, !draft.contains(where: \.isNewline),
              draft.first?.isWhitespace == false,
              let suggestion, suggestion.input == draft, suggestion.phrase.verb == nil, suggestion.choices.count == 1,
              case .application(let application) = suggestion.top.target,
              let rest = rest(of: application.name, after: draft)
        else { return nil }
        return ChatFieldAppMatch(candidate: suggestion.top, application: application, rest: rest)
    }

    /// What follows `typed` in `name`, when `typed` is the start of the name or of the name from
    /// one of its words on, ignoring case and accents. Nil when it is neither.
    public static func rest(of name: String, after typed: String) -> String? {
        guard !typed.isEmpty else { return nil }
        let options: String.CompareOptions = [.anchored, .caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        for start in wordStarts(in: name) {
            if let found = name.range(of: typed, options: options, range: start..<name.endIndex) {
                return String(name[found.upperBound...])
            }
        }
        return nil
    }

    /// Where each word of a name starts: the start, and each letter or digit after a character
    /// that is neither, so "zoom.us" starts words at z and u.
    static func wordStarts(in name: String) -> [String.Index] {
        var starts: [String.Index] = []
        var previous: Character?
        for index in name.indices {
            let character = name[index]
            let isWordCharacter = character.isLetter || character.isNumber
            if index == name.startIndex || (isWordCharacter && !(previous?.isLetter == true || previous?.isNumber == true)) {
                starts.append(index)
            }
            previous = character
        }
        return starts
    }
}
