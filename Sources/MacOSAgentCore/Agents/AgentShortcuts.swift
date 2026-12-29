import Carbon.HIToolbox
import Foundation

/// An agent's own global shortcut, which shows or hides its chat, as the roster keeps it.
///
/// Missing from `agents.json` means the default for the agent's place in the list, so a file
/// from before shortcuts gives Mac ⌥⇧1 with nothing written. The owner removing it is kept as
/// "none", so it stays removed.
public enum AgentShortcut: Equatable, Hashable, Sendable {
    /// The default for the agent's place in the list now. See `AgentShortcuts.defaultChord(at:)`.
    case standard
    /// The owner removed it.
    case none
    /// One the owner recorded.
    case chord(KeyChord)

    /// Reads it from `agents.json`, in the shape the launcher's shortcut is kept in the
    /// preferences: `{"kind":"keyChord","keyCode":18,"modifierFlags":655360}` or
    /// `{"kind":"none"}`. Nil for a shape it cannot read, which the roster reads as the default,
    /// with a problem.
    init?(json: JSONValue) {
        switch json["kind"]?.stringValue {
        case "none":
            self = .none
        case "keyChord":
            guard let code = json["keyCode"]?.numberValue, let flags = json["modifierFlags"]?.numberValue,
                  code >= 0, code < 0xFFFF, flags >= 0
            else { return nil }
            self = .chord(KeyChord(keyCode: UInt16(code), modifiers: KeyChord.Modifiers(eventFlags: UInt(flags))))
        default:
            return nil
        }
    }
}

extension AgentShortcut: Codable {
    private enum Keys: String, CodingKey { case kind, keyCode, modifierFlags }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        switch try container.decode(String.self, forKey: .kind) {
        case "none": self = .none
        case "keyChord":
            let code = try container.decode(UInt16.self, forKey: .keyCode)
            let flags = try container.decode(UInt.self, forKey: .modifierFlags)
            self = .chord(KeyChord(keyCode: code, modifiers: KeyChord.Modifiers(eventFlags: flags)))
        default: self = .standard
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        switch self {
        case .standard:
            break
        case .none:
            try container.encode("none", forKey: .kind)
        case .chord(let chord):
            try container.encode("keyChord", forKey: .kind)
            try container.encode(chord.keyCode, forKey: .keyCode)
            try container.encode(chord.modifiers.rawValue, forKey: .modifierFlags)
        }
    }
}

/// Which chord each agent's shortcut is, from the roster and the launcher's shortcut.
///
/// A default follows the agent's place in the list now: the first agent's is ⌥⇧1, the
/// second's ⌥⇧2, the third's ⌥⇧3. So deleting Mac makes Bob first, and Bob's default
/// becomes ⌥⇧1, the way ⌘1 always means the first tab. A shortcut the owner recorded stays
/// with its agent wherever it moves.
///
/// No two hold the same chord. A recorded shortcut wins over a default, and the launcher's
/// wins over both: a default whose chord another holds is set aside, and the agent has none
/// until the owner records one. Two recorded shortcuts on one chord, as from a hand edit, go to
/// the earlier agent in the list.
public enum AgentShortcuts {
    /// The default for a place in the list, from 0: ⌥⇧1, ⌥⇧2, ⌥⇧3. Nil past the third. The
    /// owner's choice, since ⌘1 to ⌘3 would take tab switching from browsers and other apps.
    /// A development build's add Control, as its launcher's does.
    public static func defaultChord(at index: Int, build: AppBuild = .shown) -> KeyChord? {
        let keys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3]
        guard keys.indices.contains(index) else { return nil }
        return KeyChord(keyCode: UInt16(keys[index]), modifiers: build.shortcutModifiers)
    }

    /// Every default there is, for allowing them in the recorder.
    public static let defaultChords: Set<KeyChord> = Set((0..<AgentRoster.limit).compactMap { defaultChord(at: $0) })

    /// What holds a chord, as a refusal names it.
    public enum Holder: Equatable, Sendable {
        case launcher
        case agent(id: String, name: String)
    }

    /// One agent's shortcut as it is in effect.
    public enum Resolved: Equatable, Sendable {
        /// This chord. `isDefault` when it is the default for the agent's place.
        case chord(KeyChord, isDefault: Bool)
        /// The owner removed it, or the agent is past the third place.
        case none
        /// Its default chord, which another holds, so it has none.
        case setAside(KeyChord, heldBy: Holder)

        /// The chord in effect, if any.
        public var chord: KeyChord? {
            if case .chord(let chord, _) = self { chord } else { nil }
        }
    }

    /// Each agent's shortcut in effect, by id.
    ///
    /// - Parameter launcher: The launcher's shortcut, which no agent's can be.
    public static func resolve(_ contents: AgentRoster.Contents, launcher: KeyChord?) -> [String: Resolved] {
        var result: [String: Resolved] = [:]
        var held: [KeyChord: Holder] = [:]
        if let launcher { held[launcher] = .launcher }
        // Recorded shortcuts first, in the list's order, then the defaults.
        for agent in contents.agents {
            guard case .chord(let chord) = agent.shortcut else { continue }
            if let holder = held[chord] {
                result[agent.id] = .setAside(chord, heldBy: holder)
            } else {
                held[chord] = .agent(id: agent.id, name: agent.name)
                result[agent.id] = .chord(chord, isDefault: false)
            }
        }
        for (index, agent) in contents.agents.enumerated() {
            switch agent.shortcut {
            case .chord: continue
            case .none: result[agent.id] = Resolved.none
            case .standard:
                guard let chord = defaultChord(at: index) else {
                    result[agent.id] = Resolved.none
                    continue
                }
                if let holder = held[chord] {
                    result[agent.id] = .setAside(chord, heldBy: holder)
                } else {
                    held[chord] = .agent(id: agent.id, name: agent.name)
                    result[agent.id] = .chord(chord, isDefault: true)
                }
            }
        }
        return result
    }

    /// What holds a chord now, other than the agent asking, or nil when nothing does.
    public static func holder(
        of chord: KeyChord, in contents: AgentRoster.Contents, launcher: KeyChord?, except agentID: String? = nil
    ) -> Holder? {
        if chord == launcher { return .launcher }
        let resolved = resolve(contents, launcher: launcher)
        for agent in contents.agents where agent.id != agentID && resolved[agent.id]?.chord == chord {
            return .agent(id: agent.id, name: agent.name)
        }
        return nil
    }

    /// Why a chord cannot be an agent's shortcut, in a sentence for the recorder, or nil.
    ///
    /// The launcher's rules apply (see `KeyChordRules`), except that ⌥⇧ with a digit, the
    /// defaults' own shape, is allowed. Then a chord the launcher or another agent holds is
    /// refused, naming which.
    public static func rejection(
        for chord: KeyChord, agentID: String, in contents: AgentRoster.Contents, launcher: KeyChord?,
        keys: any KeyCharacterSource
    ) -> String? {
        if !defaultChords.contains(chord), let reason = KeyChordRules.rejection(for: chord, keys: keys) {
            return reason
        }
        return refusal(for: chord, holder: holder(of: chord, in: contents, launcher: launcher, except: agentID), keys: keys)
    }

    /// "⌥⇧1 shows or hides Mac's chat. Choose another." Nil for no holder.
    public static func refusal(for chord: KeyChord, holder: Holder?, keys: any KeyCharacterSource) -> String? {
        let name = chord.displayName(keys: keys)
        switch holder {
        case nil: return nil
        case .launcher: return "\(name) shows the launcher. Choose another."
        case .agent(_, let agent): return "\(name) shows or hides \(agent)'s chat. Choose another."
        }
    }

    /// Why an agent has no shortcut although it has a default, as its pane says it.
    public static func setAsideNote(_ chord: KeyChord, heldBy holder: Holder, agentName: String, keys: any KeyCharacterSource) -> String {
        let name = chord.displayName(keys: keys)
        let by = switch holder {
        case .launcher: "the launcher's shortcut"
        case .agent(_, let agent): "\(agent)'s shortcut"
        }
        return "\(name) is \(by), so \(agentName) has none. Record another."
    }
}
