import Foundation

/// Turns presses on the button board's keys into what the fn key would have sent, so the board
/// and the keyboard share `FnChordMachine`'s rules and never disagree.
///
/// The mic key is fn itself: hold to dictate, let go to paste, tap twice to keep recording
/// hands-free (the machine's own double-tap rule). The agent key is ⇧ fn when held. A mouse can't
/// hold three modifiers, so a double tap on the agent key stands in for the ⇧⌃⌥ fn chord: the
/// second tap's release adds ⌃⌥ before fn comes up, and the machine takes it from there.
public struct BoardChords: Sendable {
    public enum Key: Hashable, Sendable {
        case talk
        case agent
    }

    public var minHold: TimeInterval = 0.3
    public var doubleTapWindow: TimeInterval = 0.45

    private var press: (key: Key, since: TimeInterval)?
    private var lastAgentTapEnd: TimeInterval = -.infinity

    public init() {}

    /// A key is held right now.
    public var isPressed: Bool { press != nil }

    /// The modifiers to send with `fnDown` for a press of `key`.
    public mutating func down(_ key: Key, at time: TimeInterval) -> FnChordMachine.Modifiers {
        press = (key, time)
        return key == .agent ? FnChordMachine.commandChord : []
    }

    /// Modifiers to add (`modifiersChanged`) before `fnUp`, when this release completes a double
    /// tap on the agent key; nil otherwise. The mic key's double tap is the machine's own business.
    public mutating func up(at time: TimeInterval) -> FnChordMachine.Modifiers? {
        guard let p = press else { return nil }
        press = nil
        guard p.key == .agent, time - p.since < minHold else {
            lastAgentTapEnd = -.infinity
            return nil
        }
        if time - lastAgentTapEnd < doubleTapWindow {
            lastAgentTapEnd = -.infinity
            return FnChordMachine.handsFreeCommandChord
        }
        lastAgentTapEnd = time
        return nil
    }
}
